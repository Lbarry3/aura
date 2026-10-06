#include <QColor>
#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QGuiApplication>
#include <QImage>
#include <QMutex>
#include <QMutexLocker>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QPainter>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickImageProvider>
#include <QStandardPaths>
#include <QString>
#include <QTimer>
#include <QUrl>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#ifdef _WIN32

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <windows.h>
#include <unknwn.h>
#include <mmsystem.h>
#include <mmreg.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <wrl/client.h>

#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Media.Control.h>

namespace wmc = winrt::Windows::Media::Control;
namespace wss = winrt::Windows::Storage::Streams;

#endif


// ============================================================
// ALBUM ART  (decoded + prepared off the UI thread)
// ============================================================

struct ArtImages
{
    QImage cover;      // rounded square, shown next to the lyrics
    QImage backdrop;   // tiny, pre-blurred, used as the window background
    QColor accent;     // dominant vivid colour (invalid for greyscale art)
};

namespace art {

// Rounded corners are baked into the bitmap, so the GPU never needs a mask effect.
static QImage roundedSquare(const QImage &square, int size, double radiusFrac)
{
    const QImage scaled = square.scaled(size, size, Qt::IgnoreAspectRatio, Qt::SmoothTransformation)
                              .convertToFormat(QImage::Format_ARGB32_Premultiplied);

    QImage out(size, size, QImage::Format_ARGB32_Premultiplied);
    out.fill(Qt::transparent);

    QPainter p(&out);
    p.setRenderHint(QPainter::Antialiasing, true);
    p.setPen(Qt::NoPen);
    p.setBrush(QBrush(scaled));
    const double r = size * radiusFrac;
    p.drawRoundedRect(QRectF(0, 0, size, size), r, r);
    p.end();
    return out;
}

// Separable box blur on a tiny RGB32 image; a few passes approximate a gaussian.
static void boxBlur(QImage &img, int radius, int passes)
{
    const int w = img.width();
    const int h = img.height();
    std::vector<QRgb> tmp(static_cast<size_t>(std::max(w, h)));

    for (int pass = 0; pass < passes; ++pass) {
        for (int y = 0; y < h; ++y) {
            QRgb *line = reinterpret_cast<QRgb *>(img.scanLine(y));
            for (int x = 0; x < w; ++x) {
                int r = 0, g = 0, b = 0, n = 0;
                for (int k = -radius; k <= radius; ++k) {
                    const QRgb c = line[std::clamp(x + k, 0, w - 1)];
                    r += qRed(c);
                    g += qGreen(c);
                    b += qBlue(c);
                    ++n;
                }
                tmp[static_cast<size_t>(x)] = qRgb(r / n, g / n, b / n);
            }
            std::copy(tmp.begin(), tmp.begin() + w, line);
        }

        for (int x = 0; x < w; ++x) {
            for (int y = 0; y < h; ++y) {
                int r = 0, g = 0, b = 0, n = 0;
                for (int k = -radius; k <= radius; ++k) {
                    const int yy = std::clamp(y + k, 0, h - 1);
                    const QRgb c = reinterpret_cast<const QRgb *>(img.constScanLine(yy))[x];
                    r += qRed(c);
                    g += qGreen(c);
                    b += qBlue(c);
                    ++n;
                }
                tmp[static_cast<size_t>(y)] = qRgb(r / n, g / n, b / n);
            }
            for (int y = 0; y < h; ++y)
                reinterpret_cast<QRgb *>(img.scanLine(y))[x] = tmp[static_cast<size_t>(y)];
        }
    }
}

// Saturation-weighted average so the accent is the "colour" of the cover, not its grey.
static QColor dominantColor(const QImage &img)
{
    double sr = 0.0, sg = 0.0, sb = 0.0, sw = 0.0;

    for (int y = 0; y < img.height(); ++y) {
        for (int x = 0; x < img.width(); ++x) {
            const QColor c = QColor::fromRgb(img.pixel(x, y));
            const double v = c.valueF();
            if (v < 0.18)
                continue;
            const double s = c.saturationF();
            const double w = s * s * v;
            sr += w * c.redF();
            sg += w * c.greenF();
            sb += w * c.blueF();
            sw += w;
        }
    }

    if (sw < 0.5)
        return QColor();

    const QColor avg = QColor::fromRgbF(static_cast<float>(sr / sw),
                                        static_cast<float>(sg / sw),
                                        static_cast<float>(sb / sw));
    double h = avg.hsvHueF();
    if (h < 0.0)
        h = 0.0;
    const double s = std::clamp<double>(avg.hsvSaturationF() * 1.1, 0.5, 0.95);
    const double v = std::clamp<double>(avg.valueF() * 1.15, 0.85, 1.0);
    return QColor::fromHsvF(static_cast<float>(h), static_cast<float>(s), static_cast<float>(v));
}

static ArtImages process(const QImage &src)
{
    ArtImages out;
    if (src.isNull())
        return out;

    const QImage rgb = src.convertToFormat(QImage::Format_RGB32);
    const int side = std::min(rgb.width(), rgb.height());
    if (side < 8)
        return out;

    const QImage square = rgb.copy((rgb.width() - side) / 2, (rgb.height() - side) / 2, side, side);

    out.cover = roundedSquare(square, std::clamp(side, 96, 640), 0.075);

    const QImage tiny = square.scaled(32, 32, Qt::IgnoreAspectRatio, Qt::SmoothTransformation)
                            .convertToFormat(QImage::Format_RGB32);
    out.accent = dominantColor(tiny);

    QImage backdrop = square.scaled(64, 64, Qt::IgnoreAspectRatio, Qt::SmoothTransformation)
                          .convertToFormat(QImage::Format_RGB32);
    boxBlur(backdrop, 5, 3);
    out.backdrop = backdrop;

    return out;
}

} // namespace art

struct ArtStore
{
    QMutex mutex;
    QImage cover;
    QImage backdrop;
};

class ArtProvider : public QQuickImageProvider
{
public:
    explicit ArtProvider(std::shared_ptr<ArtStore> store)
        : QQuickImageProvider(QQuickImageProvider::Image)
        , m_store(std::move(store))
    {
    }

    // ids: "cover/<n>" or "bg/<n>"  (n only exists to bust QML's image cache)
    QImage requestImage(const QString &id, QSize *size, const QSize &requested) override
    {
        QImage img;
        {
            QMutexLocker lock(&m_store->mutex);
            img = id.startsWith(QLatin1String("bg")) ? m_store->backdrop : m_store->cover;
        }

        if (img.isNull()) {
            QImage blank(2, 2, QImage::Format_ARGB32);
            blank.fill(Qt::transparent);
            if (size)
                *size = blank.size();
            return blank;
        }

        if (requested.width() > 0 && requested.height() > 0
            && (img.width() > requested.width() || img.height() > requested.height())) {
            img = img.scaled(requested, Qt::KeepAspectRatio, Qt::SmoothTransformation);
        }

        if (size)
            *size = img.size();
        return img;
    }

private:
    std::shared_ptr<ArtStore> m_store;
};


// ============================================================
// PLAYER  (Windows media session - event driven)
// ============================================================

struct MediaSnapshot
{
    bool connected = false;
    bool playing = false;
    QString title;
    QString artist;
    QString album;
    qint64 position = 0;
    qint64 length = 0;
    qint64 stamp = 0;   // identifies one timeline report from the player
};

static QString makeKey(const QString &title, const QString &artist, const QString &album)
{
    return title + QChar(0x1f) + artist + QChar(0x1f) + album;
}

class Player : public QObject
{
    Q_OBJECT

    Q_PROPERTY(bool connected READ connected NOTIFY updated)
    Q_PROPERTY(bool playing READ playing NOTIFY updated)
    Q_PROPERTY(QString title READ title NOTIFY updated)
    Q_PROPERTY(QString artist READ artist NOTIFY updated)
    Q_PROPERTY(QString album READ album NOTIFY updated)
    Q_PROPERTY(qint64 length READ length NOTIFY updated)
    Q_PROPERTY(qint64 position READ position NOTIFY positionChanged)
    Q_PROPERTY(QString coverUrl READ coverUrl NOTIFY artChanged)
    Q_PROPERTY(QString backdropUrl READ backdropUrl NOTIFY artChanged)
    Q_PROPERTY(QColor artColor READ artColor NOTIFY artChanged)
    Q_PROPERTY(bool hasArt READ hasArt NOTIFY artChanged)

public:
    explicit Player(std::shared_ptr<ArtStore> store, QObject *parent = nullptr)
        : QObject(parent)
        , m_art(std::move(store))
    {
        m_clock.start();

#ifdef _WIN32
        m_thread = std::thread([this] { mediaLoop(); });
#endif
    }

    ~Player() override
    {
        m_running = false;
#ifdef _WIN32
        kick();
        if (m_thread.joinable())
            m_thread.join();

        unhookSession();
        try {
            if (m_manager) {
                m_manager.CurrentSessionChanged(m_tokCurrent);
                m_manager.SessionsChanged(m_tokSessions);
            }
        } catch (...) {}
        m_manager = nullptr;
        m_session = nullptr;
#endif
    }

    bool connected() const { return m_connected; }
    bool playing() const { return m_playing; }
    QString title() const { return m_title; }
    QString artist() const { return m_artist; }
    QString album() const { return m_album; }
    qint64 length() const { return m_length; }
    QString coverUrl() const { return m_coverUrl; }
    QString backdropUrl() const { return m_backdropUrl; }
    QColor artColor() const { return m_artColor; }
    bool hasArt() const { return !m_coverUrl.isEmpty(); }

    // Locally interpolated: QML samples this once per rendered frame.
    qint64 position() const
    {
        qint64 p = m_basePos;
        if (m_playing)
            p += m_clock.elapsed();
        if (m_length > 0)
            p = std::min(p, m_length);
        return std::max<qint64>(0, p);
    }

    Q_INVOKABLE void playPause()
    {
#ifdef _WIN32
        try {
            if (auto s = session())
                (void)s.TryTogglePlayPauseAsync();
        } catch (...) {}
#endif
        if (!m_connected)
            return;

        // Optimistic: the UI flips instantly, stale reports are ignored briefly.
        m_basePos = position();
        m_clock.restart();
        m_playing = !m_playing;
        m_toggled = true;
        m_toggleClock.start();
        Q_EMIT updated();
        Q_EMIT positionChanged();
    }

    Q_INVOKABLE void next()
    {
#ifdef _WIN32
        try {
            if (auto s = session())
                (void)s.TrySkipNextAsync();
        } catch (...) {}
#endif
    }

    Q_INVOKABLE void previous()
    {
#ifdef _WIN32
        try {
            if (auto s = session())
                (void)s.TrySkipPreviousAsync();
        } catch (...) {}
#endif
    }

    Q_INVOKABLE void seek(qint64 milliseconds)
    {
        milliseconds = std::max<qint64>(0, milliseconds);
        if (m_length > 0)
            milliseconds = std::min(milliseconds, m_length);

#ifdef _WIN32
        try {
            if (auto s = session())
                (void)s.TryChangePlaybackPositionAsync(milliseconds * 10000);
        } catch (...) {}
#endif
        m_basePos = milliseconds;
        m_clock.restart();
        Q_EMIT positionChanged();
    }

    // Used when the player provides no artwork: QML finds a URL, we do the rest.
    Q_INVOKABLE void fetchFallbackArt(const QString &url)
    {
        if (hasArt() || url.isEmpty())
            return;

        const QString key = m_key;
        QNetworkRequest req{ QUrl(url) };
        req.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                         QNetworkRequest::NoLessSafeRedirectPolicy);

        QNetworkReply *reply = m_net.get(req);
        connect(reply, &QNetworkReply::finished, this, [this, reply, key]() {
            reply->deleteLater();
            if (reply->error() != QNetworkReply::NoError || key != m_key || hasArt())
                return;

            QImage img;
            if (!img.loadFromData(reply->readAll()))
                return;

            ArtImages imgs = art::process(img);
            if (imgs.cover.isNull())
                return;

            {
                QMutexLocker lock(&m_art->mutex);
                m_art->cover = imgs.cover;
                m_art->backdrop = imgs.backdrop;
            }
            applyArtUrls(key, imgs.accent);
        });
    }

Q_SIGNALS:
    void updated();
    void positionChanged();
    void artChanged();
    void trackChanged();

private:
    // ---------------- GUI thread ----------------

    void clearArt()
    {
        if (m_coverUrl.isEmpty() && m_backdropUrl.isEmpty())
            return;
        m_coverUrl.clear();
        m_backdropUrl.clear();
        Q_EMIT artChanged();
    }

    void applyArtUrls(const QString &key, const QColor &accent)
    {
        if (key != m_key)
            return;

        ++m_artSeq;
        m_coverUrl = QStringLiteral("image://art/cover/%1").arg(m_artSeq);
        m_backdropUrl = QStringLiteral("image://art/bg/%1").arg(m_artSeq);
        if (accent.isValid())
            m_artColor = accent;
        Q_EMIT artChanged();
    }

    void apply(const MediaSnapshot &s)
    {
        const QString key = s.connected ? makeKey(s.title, s.artist, s.album) : QString();
        const bool trackNow = s.connected && key != m_key;

        bool playing = s.playing;
        if (m_toggled && m_toggleClock.elapsed() < 800)
            playing = m_playing;
        else
            m_toggled = false;

        const bool stateChanged = trackNow
            || s.connected != m_connected
            || playing != m_playing
            || s.length != m_length;

        // Only trust the player's position when it is a *new* report; our own
        // clock is smoother than re-reading the same stale value over and over.
        const qint64 expected = position();
        const bool fresh = s.stamp != m_stamp;
        const bool rebase = trackNow
            || playing != m_playing
            || !playing
            || (fresh && qAbs(expected - s.position) > 60);

        m_connected = s.connected;
        m_playing = playing;
        m_title = s.title;
        m_artist = s.artist;
        m_album = s.album;
        m_length = s.length;
        m_key = key;
        m_stamp = s.stamp;

        if (rebase) {
            m_basePos = s.position;
            m_clock.restart();
        }

        if (trackNow || !s.connected)
            clearArt();

        if (stateChanged)
            Q_EMIT updated();
        if (trackNow)
            Q_EMIT trackChanged();
        if (rebase)
            Q_EMIT positionChanged();
    }

    void post(const MediaSnapshot &s)
    {
        QMetaObject::invokeMethod(this, [this, s]() { apply(s); }, Qt::QueuedConnection);
    }

    void postArt(const QString &key, ArtImages imgs)
    {
        {
            QMutexLocker lock(&m_art->mutex);
            m_art->cover = imgs.cover;
            m_art->backdrop = imgs.backdrop;
        }
        const QColor accent = imgs.accent;
        QMetaObject::invokeMethod(this, [this, key, accent]() { applyArtUrls(key, accent); },
                                  Qt::QueuedConnection);
    }

#ifdef _WIN32

    // ---------------- media worker thread (MTA) ----------------

    static QString toQ(const winrt::hstring &h)
    {
        return QString::fromWCharArray(h.c_str(), static_cast<int>(h.size()));
    }

    wmc::GlobalSystemMediaTransportControlsSession session()
    {
        std::lock_guard<std::mutex> lock(m_sessionMutex);
        return m_session;
    }

    void kick()
    {
        {
            std::lock_guard<std::mutex> lock(m_wakeMutex);
            m_dirty = true;
        }
        m_wake.notify_one();
    }

    void unhookSession()
    {
        if (!m_hooked)
            return;
        try {
            m_hooked.MediaPropertiesChanged(m_tokProps);
            m_hooked.PlaybackInfoChanged(m_tokPlayback);
            m_hooked.TimelinePropertiesChanged(m_tokTimeline);
        } catch (...) {}
        m_hooked = nullptr;
    }

    // Subscribe to the session so changes wake the worker immediately.
    void hookSession(const wmc::GlobalSystemMediaTransportControlsSession &s)
    {
        if (s == m_hooked)
            return;

        unhookSession();
        m_hooked = s;
        w_haveProps = false;
        m_propsDirty = true;

        if (!s)
            return;

        try {
            m_tokProps = s.MediaPropertiesChanged([this](auto &&, auto &&) {
                m_propsDirty = true;
                kick();
            });
            m_tokPlayback = s.PlaybackInfoChanged([this](auto &&, auto &&) { kick(); });
            m_tokTimeline = s.TimelinePropertiesChanged([this](auto &&, auto &&) { kick(); });
        } catch (...) {}
    }

    void mediaLoop()
    {
        using namespace std::chrono_literals;

        try {
            winrt::init_apartment(winrt::apartment_type::multi_threaded);
        } catch (...) {}

        while (m_running) {
            try {
                if (!m_manager) {
                    m_manager = wmc::GlobalSystemMediaTransportControlsSessionManager::
                        RequestAsync().get();
                    if (m_manager) {
                        m_tokCurrent = m_manager.CurrentSessionChanged([this](auto &&, auto &&) { kick(); });
                        m_tokSessions = m_manager.SessionsChanged([this](auto &&, auto &&) { kick(); });
                    }
                }
                if (m_manager)
                    pollOnce();
            } catch (...) {}

            // Sleep until something happens (or 200 ms, to keep position fresh).
            std::unique_lock<std::mutex> lock(m_wakeMutex);
            m_wake.wait_for(lock, 200ms, [this] { return m_dirty || !m_running; });
            m_dirty = false;
        }
    }

    bool fetchThumbnail(const wmc::GlobalSystemMediaTransportControlsSessionMediaProperties &props,
                        QImage &out)
    {
        try {
            if (!props)
                return false;

            auto ref = props.Thumbnail();
            if (!ref)
                return false;

            auto stream = ref.OpenReadAsync().get();
            const uint64_t size = stream.Size();
            if (size == 0 || size > 16ull * 1024 * 1024)
                return false;

            wss::DataReader reader(stream);
            reader.LoadAsync(static_cast<uint32_t>(size)).get();

            std::vector<uint8_t> bytes(static_cast<size_t>(size));
            reader.ReadBytes(bytes);
            stream.Close();

            out.loadFromData(bytes.data(), static_cast<uint>(bytes.size()));
            return !out.isNull();
        } catch (...) {
            return false;
        }
    }

    void publishDisconnected()
    {
        if (w_posted && !w_last.connected)
            return;

        w_last = MediaSnapshot();
        w_posted = true;
        w_artKey.clear();
        post(w_last);
    }

    static bool sameSnapshot(const MediaSnapshot &a, const MediaSnapshot &b)
    {
        return a.connected == b.connected
            && a.playing == b.playing
            && a.title == b.title
            && a.artist == b.artist
            && a.album == b.album
            && a.length == b.length
            && a.stamp == b.stamp
            && (a.playing || a.position == b.position);
    }

    void pollOnce()
    {
        using namespace std::chrono;
        using namespace std::chrono_literals;

        wmc::GlobalSystemMediaTransportControlsSession chosen{ nullptr };

        auto sessions = m_manager.GetSessions();
        for (auto const &s : sessions) {
            try {
                if (toQ(s.SourceAppUserModelId()).contains(QStringLiteral("spotify"), Qt::CaseInsensitive)) {
                    chosen = s;
                    break;
                }
            } catch (...) {}
        }

        if (!chosen)
            chosen = m_manager.GetCurrentSession();

        hookSession(chosen);

        {
            std::lock_guard<std::mutex> lock(m_sessionMutex);
            m_session = chosen;
        }

        if (!chosen) {
            publishDisconnected();
            return;
        }

        const auto now = steady_clock::now();

        // Track metadata is the expensive call: only when the player says it changed
        // (plus a slow safety refresh).
        if (m_propsDirty.exchange(false) || !w_haveProps || now - w_lastProps > 1500ms) {
            auto props = chosen.TryGetMediaPropertiesAsync().get();
            w_props = props;
            w_title = toQ(props.Title());
            w_artist = toQ(props.Artist());
            w_album = toQ(props.AlbumTitle());
            w_haveProps = true;
            w_lastProps = now;
        }

        if (w_title.isEmpty()) {
            publishDisconnected();
            return;
        }

        MediaSnapshot snap;
        snap.connected = true;
        snap.title = w_title;
        snap.artist = w_artist;
        snap.album = w_album;

        auto playback = chosen.GetPlaybackInfo();
        snap.playing = playback
            && playback.PlaybackStatus()
                == wmc::GlobalSystemMediaTransportControlsSessionPlaybackStatus::Playing;

        auto timeline = chosen.GetTimelineProperties();
        if (timeline) {
            const qint64 startMs = timeline.StartTime().count() / 10000;
            const qint64 endMs = timeline.EndTime().count() / 10000;
            snap.length = std::max<qint64>(0, endMs - startMs);

            // The reported position is a snapshot taken at LastUpdatedTime:
            // add the time elapsed since then to get the true position.
            qint64 position = timeline.Position().count() / 10000;
            const auto reported = timeline.LastUpdatedTime();
            snap.stamp = reported.time_since_epoch().count();

            if (snap.playing) {
                const auto elapsed = duration_cast<milliseconds>(winrt::clock::now() - reported).count();
                if (elapsed > 0 && elapsed < 6ll * 3600 * 1000)
                    position += elapsed;
            }
            if (snap.length > 0)
                position = std::min(position, snap.length);
            snap.position = std::max<qint64>(0, position);
        }

        if (!w_posted || !sameSnapshot(snap, w_last)) {
            w_last = snap;
            w_posted = true;
            post(snap);
        }

        // Artwork comes after the text so the UI never waits on it.
        const QString key = makeKey(w_title, w_artist, w_album);
        if (key != w_artKey) {
            w_artKey = key;
            w_artDone = false;
            w_artTries = 0;
            w_nextArt = now;
        }

        if (!w_artDone && w_artTries < 12 && now >= w_nextArt) {
            ++w_artTries;
            QImage img;
            if (fetchThumbnail(w_props, img)) {
                ArtImages imgs = art::process(img);
                if (!imgs.cover.isNull()) {
                    w_artDone = true;
                    postArt(key, std::move(imgs));
                }
            }
            if (!w_artDone)
                w_nextArt = steady_clock::now() + 350ms;
        }
    }

    std::thread m_thread;
    std::mutex m_sessionMutex;

    std::mutex m_wakeMutex;
    std::condition_variable m_wake;
    bool m_dirty = false;
    std::atomic<bool> m_propsDirty{ true };

    wmc::GlobalSystemMediaTransportControlsSessionManager m_manager{ nullptr };
    wmc::GlobalSystemMediaTransportControlsSession m_session{ nullptr };
    wmc::GlobalSystemMediaTransportControlsSession m_hooked{ nullptr };
    winrt::event_token m_tokProps{};
    winrt::event_token m_tokPlayback{};
    winrt::event_token m_tokTimeline{};
    winrt::event_token m_tokCurrent{};
    winrt::event_token m_tokSessions{};

    // worker-thread-only state
    wmc::GlobalSystemMediaTransportControlsSessionMediaProperties w_props{ nullptr };
    QString w_title;
    QString w_artist;
    QString w_album;
    bool w_haveProps = false;
    std::chrono::steady_clock::time_point w_lastProps{};

    MediaSnapshot w_last;
    bool w_posted = false;

    QString w_artKey;
    bool w_artDone = false;
    int w_artTries = 0;
    std::chrono::steady_clock::time_point w_nextArt{};

#endif

    std::shared_ptr<ArtStore> m_art;
    std::atomic<bool> m_running{ true };
    QNetworkAccessManager m_net;

    QElapsedTimer m_clock;
    QElapsedTimer m_toggleClock;
    bool m_toggled = false;

    bool m_connected = false;
    bool m_playing = false;
    QString m_title;
    QString m_artist;
    QString m_album;
    QString m_key;
    QString m_coverUrl;
    QString m_backdropUrl;
    QColor m_artColor = QColor(168, 117, 255);
    int m_artSeq = 0;
    qint64 m_basePos = 0;
    qint64 m_length = 0;
    qint64 m_stamp = 0;
};


// ============================================================
// VISUALIZER  (WASAPI loopback -> FFT -> log-spaced bars)
// ============================================================

#ifdef _WIN32

namespace {

using Microsoft::WRL::ComPtr;

const GUID kSubtypePcm   = { 0x00000001, 0x0000, 0x0010, { 0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71 } };
const GUID kSubtypeFloat = { 0x00000003, 0x0000, 0x0010, { 0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71 } };

struct Fft
{
    int n;
    std::vector<float> cosT, sinT, window;
    std::vector<int> rev;

    explicit Fft(int size)
        : n(size), cosT(size / 2), sinT(size / 2), window(size), rev(size)
    {
        const double PI = 3.14159265358979323846;

        for (int i = 0; i < n / 2; ++i) {
            cosT[i] = static_cast<float>(std::cos(2.0 * PI * i / n));
            sinT[i] = static_cast<float>(-std::sin(2.0 * PI * i / n));
        }

        int bits = 0;
        while ((1 << bits) < n)
            ++bits;

        for (int i = 0; i < n; ++i) {
            int r = 0;
            for (int b = 0; b < bits; ++b)
                if (i & (1 << b))
                    r |= 1 << (bits - 1 - b);
            rev[i] = r;
        }

        for (int i = 0; i < n; ++i)
            window[i] = static_cast<float>(0.5 * (1.0 - std::cos(2.0 * PI * i / (n - 1))));
    }

    void run(float *re, float *im) const
    {
        for (int i = 0; i < n; ++i) {
            const int j = rev[i];
            if (i < j) {
                std::swap(re[i], re[j]);
                std::swap(im[i], im[j]);
            }
        }

        for (int len = 2; len <= n; len <<= 1) {
            const int half = len / 2;
            const int step = n / len;

            for (int i = 0; i < n; i += len) {
                for (int k = 0; k < half; ++k) {
                    const float wr = cosT[k * step];
                    const float wi = sinT[k * step];
                    const int a = i + k;
                    const int b = a + half;

                    const float tr = re[b] * wr - im[b] * wi;
                    const float ti = re[b] * wi + im[b] * wr;

                    re[b] = re[a] - tr;
                    im[b] = im[a] - ti;
                    re[a] += tr;
                    im[a] += ti;
                }
            }
        }
    }
};

// Loopback capture of the default output device.
struct Capture
{
    ComPtr<IMMDeviceEnumerator> enumerator;
    ComPtr<IMMDevice> device;
    ComPtr<IAudioClient> client;
    ComPtr<IAudioCaptureClient> capture;
    WAVEFORMATEX *format = nullptr;

    std::wstring deviceId;
    bool ready = false;
    bool isFloat = false;
    bool isPcm = false;
    int channels = 2;
    int bits = 32;
    double rate = 48000.0;

    ~Capture() { close(); }

    void close()
    {
        if (client)
            client->Stop();

        capture.Reset();
        client.Reset();
        device.Reset();

        if (format) {
            CoTaskMemFree(format);
            format = nullptr;
        }
        ready = false;
    }

    bool defaultChanged()
    {
        if (!enumerator)
            return false;

        ComPtr<IMMDevice> d;
        if (FAILED(enumerator->GetDefaultAudioEndpoint(eRender, eConsole, d.GetAddressOf())))
            return false;

        LPWSTR id = nullptr;
        if (FAILED(d->GetId(&id)))
            return false;

        const std::wstring now(id);
        CoTaskMemFree(id);
        return now != deviceId;
    }

    bool open()
    {
        close();

        if (!enumerator
            && FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                                       IID_PPV_ARGS(enumerator.GetAddressOf()))))
            return false;

        if (FAILED(enumerator->GetDefaultAudioEndpoint(eRender, eConsole, device.GetAddressOf())))
            return false;

        LPWSTR id = nullptr;
        if (SUCCEEDED(device->GetId(&id))) {
            deviceId = id;
            CoTaskMemFree(id);
        }

        if (FAILED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                                    reinterpret_cast<void **>(client.GetAddressOf()))))
            return false;

        if (FAILED(client->GetMixFormat(&format)))
            return false;

        // 200 ms buffer, drained every frame.
        if (FAILED(client->Initialize(AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_LOOPBACK,
                                      2000000, 0, format, nullptr)))
            return false;

        if (FAILED(client->GetService(__uuidof(IAudioCaptureClient),
                                      reinterpret_cast<void **>(capture.GetAddressOf()))))
            return false;

        channels = std::max<int>(1, format->nChannels);
        bits = format->wBitsPerSample;
        rate = format->nSamplesPerSec > 0 ? static_cast<double>(format->nSamplesPerSec) : 48000.0;

        if (format->wFormatTag == WAVE_FORMAT_EXTENSIBLE) {
            const auto *ext = reinterpret_cast<const WAVEFORMATEXTENSIBLE *>(format);
            isFloat = IsEqualGUID(ext->SubFormat, kSubtypeFloat) != 0;
            isPcm = IsEqualGUID(ext->SubFormat, kSubtypePcm) != 0;
        } else {
            isFloat = format->wFormatTag == WAVE_FORMAT_IEEE_FLOAT;
            isPcm = format->wFormatTag == WAVE_FORMAT_PCM;
        }

        if (FAILED(client->Start()))
            return false;

        ready = true;
        return true;
    }

    float sampleAt(const BYTE *data, size_t index) const
    {
        if (isFloat && bits == 32)
            return reinterpret_cast<const float *>(data)[index];

        if (isPcm) {
            if (bits == 16)
                return reinterpret_cast<const int16_t *>(data)[index] / 32768.0f;

            if (bits == 24) {
                const BYTE *p = data + index * 3;
                const int32_t v = static_cast<int32_t>((static_cast<uint32_t>(p[0]) << 8)
                                                       | (static_cast<uint32_t>(p[1]) << 16)
                                                       | (static_cast<uint32_t>(p[2]) << 24));
                return static_cast<float>(v) / 2147483648.0f;
            }

            if (bits == 32)
                return static_cast<float>(reinterpret_cast<const int32_t *>(data)[index]) / 2147483648.0f;
        }
        return 0.0f;
    }

    // Appends mono samples. Returns -1 when the device is gone.
    int read(std::vector<float> &mono)
    {
        int total = 0;
        UINT32 packet = 0;

        if (FAILED(capture->GetNextPacketSize(&packet)))
            return -1;

        while (packet > 0) {
            BYTE *data = nullptr;
            UINT32 frames = 0;
            DWORD flags = 0;

            if (FAILED(capture->GetBuffer(&data, &frames, &flags, nullptr, nullptr)))
                return -1;

            const bool silent = (flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0;

            for (UINT32 i = 0; i < frames; ++i) {
                float sum = 0.0f;
                if (!silent) {
                    for (int c = 0; c < channels; ++c)
                        sum += sampleAt(data, static_cast<size_t>(i) * channels + c);
                }
                mono.push_back(sum / static_cast<float>(channels));
            }

            capture->ReleaseBuffer(frames);
            total += static_cast<int>(frames);

            if (FAILED(capture->GetNextPacketSize(&packet)))
                return -1;
        }

        return total;
    }
};

} // namespace

#endif


class Viz : public QObject
{
    Q_OBJECT

    Q_PROPERTY(int barCount READ barCount CONSTANT)
    Q_PROPERTY(int frame READ frame NOTIFY frameChanged)
    Q_PROPERTY(double energy READ energy NOTIFY frameChanged)
    Q_PROPERTY(double bass READ bass NOTIFY frameChanged)

    Q_PROPERTY(double gain READ gain WRITE setGain NOTIFY settingsChanged)
    Q_PROPERTY(double bassBoost READ bassBoost WRITE setBassBoost NOTIFY settingsChanged)
    Q_PROPERTY(double smoothing READ smoothing WRITE setSmoothing NOTIFY settingsChanged)

public:
    static constexpr int BAR_COUNT = 64;
    static constexpr int FFT_SIZE = 4096;

    explicit Viz(QObject *parent = nullptr)
        : QObject(parent)
    {
#ifdef _WIN32
        m_thread = std::thread([this] { audioLoop(); });
#endif
    }

    ~Viz() override
    {
        m_running = false;
#ifdef _WIN32
        if (m_thread.joinable())
            m_thread.join();
#endif
    }

    int barCount() const { return BAR_COUNT; }
    int frame() const { return m_frame; }
    double energy() const { return m_ui.energy; }
    double bass() const { return m_ui.bass; }

    Q_INVOKABLE double bar(int i) const
    {
        return (i >= 0 && i < BAR_COUNT) ? static_cast<double>(m_ui.bars[i]) : 0.0;
    }

    Q_INVOKABLE double peak(int i) const
    {
        return (i >= 0 && i < BAR_COUNT) ? static_cast<double>(m_ui.peaks[i]) : 0.0;
    }

    double gain() const { return m_gain; }
    double bassBoost() const { return m_bassBoost; }
    double smoothing() const { return m_smoothing; }

    void setGain(double v)
    {
        m_gain = std::clamp(v, 0.1, 6.0);
        Q_EMIT settingsChanged();
    }

    void setBassBoost(double v)
    {
        m_bassBoost = std::clamp(v, 0.0, 4.0);
        Q_EMIT settingsChanged();
    }

    void setSmoothing(double v)
    {
        m_smoothing = std::clamp(v, 0.0, 0.95);
        Q_EMIT settingsChanged();
    }

Q_SIGNALS:
    void frameChanged();
    void settingsChanged();

private:
    struct Frame
    {
        std::array<float, BAR_COUNT> bars{};
        std::array<float, BAR_COUNT> peaks{};
        float energy = 0.0f;
        float bass = 0.0f;
    };

    void publish(const Frame &f)
    {
        {
            std::lock_guard<std::mutex> lock(m_sharedMutex);
            m_shared = f;
        }

        // At most one pending UI update at a time - the UI thread never gets flooded.
        if (m_posted.exchange(true))
            return;

        QMetaObject::invokeMethod(this, [this]() {
            Frame copy;
            {
                std::lock_guard<std::mutex> lock(m_sharedMutex);
                copy = m_shared;
            }
            m_posted = false;
            m_ui = copy;
            ++m_frame;
            Q_EMIT frameChanged();
        }, Qt::QueuedConnection);
    }

#ifdef _WIN32

    void audioLoop()
    {
        using namespace std::chrono_literals;
        using clock = std::chrono::steady_clock;

        timeBeginPeriod(1);   // 1 ms timer resolution -> a steady ~60 fps cadence
        const HRESULT coHr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);

        {
            Capture cap;
            Fft fft(FFT_SIZE);

            std::vector<float> ring(FFT_SIZE, 0.0f);
            std::vector<float> re(FFT_SIZE), im(FFT_SIZE), mags(FFT_SIZE / 2 + 1);
            std::vector<float> scratch;
            scratch.reserve(16384);

            std::array<float, BAR_COUNT> raw{};       // dB per band
            std::array<float, BAR_COUNT> target{};    // 0..1 before temporal smoothing
            std::array<float, BAR_COUNT> spread{};
            std::array<float, BAR_COUNT> smooth{};
            std::array<float, BAR_COUNT> peaks{};
            std::array<float, BAR_COUNT> hold{};

            size_t writePos = 0;
            double silence = 0.0;
            double agc = -45.0;   // slow "loudest recent band" reference, in dB

            constexpr double F_MIN = 35.0;
            constexpr double RANGE_DB = 44.0;
            constexpr double FLOOR_DB = -55.0;

            auto last = clock::now();
            auto next = last;
            auto lastOpen = last - 2s;
            auto lastCheck = last;

            while (m_running) {
                const auto now = clock::now();
                const double dt = std::clamp(std::chrono::duration<double>(now - last).count(), 0.001, 0.1);
                last = now;

                // --- device management (also follows output device changes) ---
                if (!cap.ready) {
                    if (now - lastOpen > 1s) {
                        lastOpen = now;
                        cap.open();
                    }
                } else if (now - lastCheck > 1s) {
                    lastCheck = now;
                    if (cap.defaultChanged())
                        cap.close();
                }

                // --- capture ---
                scratch.clear();
                if (cap.ready && cap.read(scratch) < 0) {
                    cap.close();
                    scratch.clear();
                }

                if (!scratch.empty()) {
                    silence = 0.0;
                } else {
                    // Loopback delivers nothing while the device is idle:
                    // feed zeros so the bars fall back to rest instead of freezing.
                    silence += dt;
                    if (silence > 0.05) {
                        const size_t n = std::min<size_t>(FFT_SIZE, static_cast<size_t>(dt * cap.rate));
                        scratch.assign(n, 0.0f);
                    }
                }

                for (float s : scratch) {
                    ring[writePos] = s;
                    writePos = (writePos + 1) % FFT_SIZE;
                }

                // --- FFT over the latest window (oldest sample first) ---
                for (int i = 0; i < FFT_SIZE; ++i) {
                    re[i] = ring[(writePos + static_cast<size_t>(i)) % FFT_SIZE] * fft.window[i];
                    im[i] = 0.0f;
                }
                fft.run(re.data(), im.data());

                for (int i = 0; i <= FFT_SIZE / 2; ++i)
                    mags[i] = std::sqrt(re[i] * re[i] + im[i] * im[i]);

                // --- bands: log-spaced, dB, tilted so highs are not buried ---
                const double rate = cap.rate;
                const double binW = rate / FFT_SIZE;
                const double fMax = std::min(16000.0, rate * 0.45);
                const double gainDb = 20.0 * std::log10(std::max(0.05, m_gain.load()));
                const double bassBoost = m_bassBoost.load();
                const double smoothing = m_smoothing.load();

                double frameMax = -200.0;

                for (int b = 0; b < BAR_COUNT; ++b) {
                    const double f0 = F_MIN * std::pow(fMax / F_MIN, static_cast<double>(b) / BAR_COUNT);
                    const double f1 = F_MIN * std::pow(fMax / F_MIN, static_cast<double>(b + 1) / BAR_COUNT);
                    const double fc = std::sqrt(f0 * f1);

                    const double p0 = f0 / binW;
                    const double p1 = f1 / binW;

                    double mag = 0.0;
                    if (p1 - p0 < 1.5) {
                        // Band narrower than ~1 FFT bin: interpolate between neighbours.
                        const double p = std::clamp(fc / binW, 1.0, FFT_SIZE / 2 - 2.0);
                        const int i0 = static_cast<int>(p);
                        const double fr = p - i0;
                        mag = mags[i0] * (1.0 - fr) + mags[i0 + 1] * fr;
                    } else {
                        const int lo = std::max(1, static_cast<int>(std::ceil(p0)));
                        const int hi = std::min(FFT_SIZE / 2 - 1, static_cast<int>(std::floor(p1)));
                        double mx = 0.0, sumsq = 0.0;
                        int count = 0;
                        for (int i = lo; i <= hi; ++i) {
                            mx = std::max<double>(mx, mags[i]);
                            sumsq += static_cast<double>(mags[i]) * mags[i];
                            ++count;
                        }
                        mag = count > 0 ? 0.6 * mx + 0.4 * std::sqrt(sumsq / count) : 0.0;
                    }

                    // A full-scale sine -> 0 dB (Hann window coherent gain is 0.5).
                    const double amp = mag / (FFT_SIZE / 4.0);
                    double db = 20.0 * std::log10(amp + 1e-9);

                    db += 4.0 * std::log2(fc / 500.0);                 // spectral tilt
                    if (fc < 180.0)
                        db += bassBoost * 4.0 * (1.0 - fc / 180.0);    // bass emphasis

                    raw[b] = static_cast<float>(db);
                    frameMax = std::max(frameMax, db);
                }

                // --- auto level: follows the loudest band, falls slowly, never amplifies silence ---
                if (frameMax > agc)
                    agc = frameMax;
                else
                    agc = std::max(FLOOR_DB, agc - 3.0 * dt);

                for (int b = 0; b < BAR_COUNT; ++b) {
                    double v = (raw[b] + gainDb - (agc - RANGE_DB)) / RANGE_DB;
                    v = std::clamp(v, 0.0, 1.0);
                    target[b] = static_cast<float>(std::pow(v, 1.7));
                }

                // light spatial smoothing so single bins do not spike
                for (int b = 0; b < BAR_COUNT; ++b) {
                    const float l = target[std::max(0, b - 1)];
                    const float r = target[std::min(BAR_COUNT - 1, b + 1)];
                    spread[b] = 0.25f * l + 0.5f * target[b] + 0.25f * r;
                }

                // --- time smoothing: instant-ish attack, controlled release, peak caps ---
                const double attackTau = 0.020;
                const double releaseTau = 0.05 + smoothing * 0.35;

                for (int b = 0; b < BAR_COUNT; ++b) {
                    const double old = smooth[b];
                    const double v = spread[b];
                    const double tau = v > old ? attackTau : releaseTau;
                    const double cur = old + (v - old) * (1.0 - std::exp(-dt / tau));
                    smooth[b] = static_cast<float>(cur);

                    if (cur >= peaks[b]) {
                        peaks[b] = static_cast<float>(cur);
                        hold[b] = 0.35f;
                    } else if (hold[b] > 0.0f) {
                        hold[b] -= static_cast<float>(dt);
                    } else {
                        peaks[b] = std::max(static_cast<float>(cur), peaks[b] - static_cast<float>(0.6 * dt));
                    }
                }

                Frame f;
                f.bars = smooth;
                f.peaks = peaks;

                double e = 0.0;
                for (float v : smooth)
                    e += v;
                f.energy = static_cast<float>(e / BAR_COUNT);

                double bs = 0.0;
                for (int b = 0; b < 12; ++b)
                    bs += smooth[b];
                f.bass = static_cast<float>(bs / 12.0);

                publish(f);

                // --- steady ~60 Hz ---
                next += 16ms;
                const auto after = clock::now();
                if (next < after)
                    next = after;
                std::this_thread::sleep_until(next);
            }
        }

        if (SUCCEEDED(coHr))
            CoUninitialize();
        timeEndPeriod(1);
    }

    std::thread m_thread;

#endif

    std::atomic<bool> m_running{ true };
    std::atomic<bool> m_posted{ false };

    std::mutex m_sharedMutex;
    Frame m_shared;

    // GUI-thread state
    Frame m_ui;
    int m_frame = 0;

    std::atomic<double> m_gain{ 1.0 };
    std::atomic<double> m_bassBoost{ 1.0 };
    std::atomic<double> m_smoothing{ 0.6 };
};


// ============================================================
// LOGGING  (the app has no console: errors go to a file)
// ============================================================

static QFile *g_log = nullptr;

static void logHandler(QtMsgType type, const QMessageLogContext &, const QString &msg)
{
    if (!g_log || !g_log->isOpen())
        return;

    static const char *names[] = { "debug", "warning", "critical", "fatal", "info" };
    const int idx = std::clamp(static_cast<int>(type), 0, 4);

    const QString line = QStringLiteral("%1 [%2] %3\n")
                             .arg(QDateTime::currentDateTime().toString(Qt::ISODate),
                                  QLatin1String(names[idx]),
                                  msg);
    g_log->write(line.toUtf8());
    g_log->flush();
}


// ============================================================
// MAIN
// ============================================================

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);
    app.setOrganizationName(QStringLiteral("Aura"));
    app.setApplicationName(QStringLiteral("Aura"));

    {
        const QString dir = QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation);
        QDir().mkpath(dir);
        static QFile file(dir + QStringLiteral("/aura.log"));
        if (file.open(QIODevice::WriteOnly | QIODevice::Truncate | QIODevice::Text)) {
            g_log = &file;
            qInstallMessageHandler(logHandler);
        }
    }

    auto artStore = std::make_shared<ArtStore>();

    Player player(artStore);
    Viz viz;

    QQmlApplicationEngine engine;
    engine.addImageProvider(QStringLiteral("art"), new ArtProvider(artStore));

    engine.rootContext()->setContextProperty(QStringLiteral("player"), &player);
    engine.rootContext()->setContextProperty(QStringLiteral("viz"), &viz);

    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app,
                     []() { QCoreApplication::exit(-1); }, Qt::QueuedConnection);

    engine.loadFromModule("Aura", "Main");

    if (engine.rootObjects().isEmpty())
        return 1;

    return app.exec();
}

#include "main.moc"
