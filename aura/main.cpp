#include <QColor>
#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDesktopServices>
#include <QDateTime>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QGuiApplication>
#include <QHostAddress>
#include <QImage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QDebug>
#include <QMutex>
#include <QMutexLocker>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QPainter>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickImageProvider>
#include <QRandomGenerator>
#include <QSettings>
#include <QStandardPaths>
#include <QString>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTimer>
#include <QUrl>
#include <QUrlQuery>
#include <QVariantList>
#include <QVariantMap>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <functional>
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
#include <audiopolicy.h>
#include <objidl.h>
#include <propidl.h>
#include <tlhelp32.h>
#include <wrl/client.h>

#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Media.Control.h>

namespace wmc = winrt::Windows::Media::Control;
namespace wss = winrt::Windows::Storage::Streams;

namespace win {

using Microsoft::WRL::ComPtr;

// All running Spotify.exe processes; `root` receives the one that has no Spotify parent
// (capturing the root with "include process tree" also catches Chromium's audio child).
static std::vector<DWORD> spotifyPids(DWORD *root = nullptr)
{
    std::vector<std::pair<DWORD, DWORD>> procs;

    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE)
        return {};

    PROCESSENTRY32W e{};
    e.dwSize = sizeof(e);
    if (Process32FirstW(snap, &e)) {
        do {
            if (_wcsicmp(e.szExeFile, L"Spotify.exe") == 0)
                procs.emplace_back(e.th32ProcessID, e.th32ParentProcessID);
        } while (Process32NextW(snap, &e));
    }
    CloseHandle(snap);

    std::vector<DWORD> pids;
    for (const auto &p : procs)
        pids.push_back(p.first);

    if (root) {
        *root = 0;
        for (const auto &p : procs) {
            if (std::find(pids.begin(), pids.end(), p.second) == pids.end()) {
                *root = p.first;
                break;
            }
        }
    }
    return pids;
}

// Spotify's own volume in the Windows mixer (does not touch other apps).
static std::vector<ComPtr<ISimpleAudioVolume>> spotifyVolumes()
{
    std::vector<ComPtr<ISimpleAudioVolume>> out;

    const std::vector<DWORD> pids = spotifyPids();
    if (pids.empty())
        return out;

    ComPtr<IMMDeviceEnumerator> enumerator;
    if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                                IID_PPV_ARGS(enumerator.GetAddressOf()))))
        return out;

    ComPtr<IMMDevice> device;
    if (FAILED(enumerator->GetDefaultAudioEndpoint(eRender, eMultimedia, device.GetAddressOf())))
        return out;

    ComPtr<IAudioSessionManager2> manager;
    if (FAILED(device->Activate(__uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr,
                                reinterpret_cast<void **>(manager.GetAddressOf()))))
        return out;

    ComPtr<IAudioSessionEnumerator> list;
    if (FAILED(manager->GetSessionEnumerator(list.GetAddressOf())))
        return out;

    int count = 0;
    list->GetCount(&count);

    for (int i = 0; i < count; ++i) {
        ComPtr<IAudioSessionControl> ctl;
        if (FAILED(list->GetSession(i, ctl.GetAddressOf())))
            continue;

        ComPtr<IAudioSessionControl2> ctl2;
        if (FAILED(ctl.As(&ctl2)))
            continue;

        DWORD pid = 0;
        ctl2->GetProcessId(&pid);
        if (std::find(pids.begin(), pids.end(), pid) == pids.end())
            continue;

        ComPtr<ISimpleAudioVolume> vol;
        if (SUCCEEDED(ctl.As(&vol)))
            out.push_back(vol);
    }
    return out;
}

} // namespace win

#endif


// ============================================================
// ALBUM ART  (decoded + prepared off the UI thread)
// ============================================================

struct ArtImages
{
    QImage cover;      // rounded square, shown next to the lyrics
    QImage backdrop;   // small, lightly blurred, used as the window background
    QImage backdropSoft; // same picture, heavily blurred (the Blur setting fades between the two)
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

    QImage backdrop = square.scaled(128, 128, Qt::IgnoreAspectRatio, Qt::SmoothTransformation)
                          .convertToFormat(QImage::Format_RGB32);
    boxBlur(backdrop, 3, 2);
    out.backdrop = backdrop;

    // Heavy blur is done small and scaled back up, so it stays smooth (no visible blocks).
    QImage soft = square.scaled(40, 40, Qt::IgnoreAspectRatio, Qt::SmoothTransformation)
                      .convertToFormat(QImage::Format_RGB32);
    boxBlur(soft, 4, 3);
    out.backdropSoft = soft.scaled(128, 128, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);

    return out;
}

} // namespace art

struct ArtStore
{
    QMutex mutex;
    QImage cover;
    QImage backdrop;
    QImage backdropSoft;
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
            if (id.startsWith(QLatin1String("bgsoft")))
                img = m_store->backdropSoft;
            else if (id.startsWith(QLatin1String("bg")))
                img = m_store->backdrop;
            else
                img = m_store->cover;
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
    bool shuffle = false;
    int repeat = 0;     // 0 off, 1 track, 2 list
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
    Q_PROPERTY(bool shuffle READ shuffle NOTIFY updated)
    Q_PROPERTY(int repeatMode READ repeatMode NOTIFY updated)
    Q_PROPERTY(double volume READ volume WRITE setVolume NOTIFY volumeChanged)

public:
    explicit Player(std::shared_ptr<ArtStore> store, QObject *parent = nullptr)
        : QObject(parent)
        , m_art(std::move(store))
    {
        m_clock.start();

        connect(&m_volTimer, &QTimer::timeout, this, [this]() { refreshVolume(); });
        m_volTimer.start(2500);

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

    bool shuffle() const { return m_shuffle; }
    int repeatMode() const { return m_repeat; }
    double volume() const { return m_volume; }

    Q_INVOKABLE void toggleShuffle()
    {
        const bool target = !m_shuffle;
#ifdef _WIN32
        try {
            if (auto s = session())
                (void)s.TryChangeShuffleActiveAsync(target);
        } catch (...) {}
#endif
        m_shuffle = target;
        m_modeClock.start();
        m_modeLocked = true;
        Q_EMIT updated();
    }

    Q_INVOKABLE void cycleRepeat()
    {
        const int target = (m_repeat + 1) % 3;
#ifdef _WIN32
        try {
            if (auto s = session())
                (void)s.TryChangeAutoRepeatModeAsync(
                    static_cast<winrt::Windows::Media::MediaPlaybackAutoRepeatMode>(target));
        } catch (...) {}
#endif
        m_repeat = target;
        m_modeClock.start();
        m_modeLocked = true;
        Q_EMIT updated();
    }

    // Spotify's own slider in the Windows volume mixer: other apps are untouched.
    void setVolume(double v)
    {
        v = std::clamp(v, 0.0, 1.0);
        m_volume = v;
        m_volClock.start();
        m_volLocked = true;
        Q_EMIT volumeChanged();
#ifdef _WIN32
        for (auto &vol : win::spotifyVolumes())
            vol->SetMasterVolume(static_cast<float>(v), nullptr);
#endif
    }

    void refreshVolume()
    {
#ifdef _WIN32
        if (m_volLocked && m_volClock.elapsed() < 1500)
            return;
        m_volLocked = false;

        const auto vols = win::spotifyVolumes();
        if (vols.empty())
            return;

        float level = 1.0f;
        if (SUCCEEDED(vols.front()->GetMasterVolume(&level)) && std::abs(level - m_volume) > 0.005) {
            m_volume = level;
            Q_EMIT volumeChanged();
        }
#endif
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
                m_art->backdropSoft = imgs.backdropSoft;
            }
            applyArtUrls(key, imgs.accent);
        });
    }

Q_SIGNALS:
    void updated();
    void positionChanged();
    void artChanged();
    void trackChanged();
    void volumeChanged();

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

        bool shuffle = s.shuffle;
        int repeat = s.repeat;
        if (m_modeLocked && m_modeClock.elapsed() < 900) {
            shuffle = m_shuffle;
            repeat = m_repeat;
        } else {
            m_modeLocked = false;
        }

        const bool modesChanged = shuffle != m_shuffle || repeat != m_repeat;
        m_shuffle = shuffle;
        m_repeat = repeat;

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

        if (stateChanged || modesChanged)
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
                m_art->backdropSoft = imgs.backdropSoft;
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
            && a.shuffle == b.shuffle
            && a.repeat == b.repeat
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

        if (playback) {
            try {
                auto sh = playback.IsShuffleActive();
                snap.shuffle = sh && sh.Value();
                auto rp = playback.AutoRepeatMode();
                snap.repeat = rp ? static_cast<int>(rp.Value()) : 0;
            } catch (...) {}
        }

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
    QElapsedTimer m_modeClock;
    bool m_modeLocked = false;
    QElapsedTimer m_volClock;
    bool m_volLocked = false;
    QTimer m_volTimer;
    bool m_shuffle = false;
    int m_repeat = 0;
    double m_volume = 1.0;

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

// Same layout as AUDIOCLIENT_ACTIVATION_PARAMS (declared here so we do not depend on SDK gating).
struct ProcessLoopbackParams
{
    DWORD targetProcessId;
    int mode;                 // 0 = include target process tree
};

struct ActivationParams
{
    int activationType;       // 1 = process loopback
    ProcessLoopbackParams processLoopback;
};

constexpr const wchar_t *kProcessLoopbackDevice = L"VAD\\Process_Loopback";

class ActivationHandler : public IActivateAudioInterfaceCompletionHandler, public IAgileObject
{
public:
    HANDLE done = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    HRESULT result = E_FAIL;
    ComPtr<IAudioClient> client;

    ~ActivationHandler() { CloseHandle(done); }

    STDMETHODIMP QueryInterface(REFIID riid, void **ppv) override
    {
        if (riid == __uuidof(IUnknown) || riid == __uuidof(IActivateAudioInterfaceCompletionHandler))
            *ppv = static_cast<IActivateAudioInterfaceCompletionHandler *>(this);
        else if (riid == __uuidof(IAgileObject))
            *ppv = static_cast<IAgileObject *>(this);
        else {
            *ppv = nullptr;
            return E_NOINTERFACE;
        }
        AddRef();
        return S_OK;
    }

    STDMETHODIMP_(ULONG) AddRef() override { return ++m_ref; }

    STDMETHODIMP_(ULONG) Release() override
    {
        const ULONG r = --m_ref;
        if (r == 0)
            delete this;
        return r;
    }

    STDMETHODIMP ActivateCompleted(IActivateAudioInterfaceAsyncOperation *op) override
    {
        HRESULT activateResult = E_FAIL;
        IUnknown *unk = nullptr;
        const HRESULT hr = op->GetActivateResult(&activateResult, &unk);

        if (SUCCEEDED(hr) && SUCCEEDED(activateResult) && unk) {
            unk->QueryInterface(IID_PPV_ARGS(client.GetAddressOf()));
            result = client ? S_OK : E_NOINTERFACE;
        } else {
            result = FAILED(hr) ? hr : activateResult;
        }

        if (unk)
            unk->Release();
        SetEvent(done);
        return S_OK;
    }

private:
    std::atomic<ULONG> m_ref{ 1 };
};

// Audio capture: either the default output device (everything) or one app's process tree.
struct Capture
{
    ComPtr<IMMDeviceEnumerator> enumerator;
    ComPtr<IMMDevice> device;
    ComPtr<IAudioClient> client;
    ComPtr<IAudioCaptureClient> capture;
    WAVEFORMATEX *format = nullptr;

    std::wstring deviceId;
    HANDLE evt = nullptr;
    DWORD boundPid = 0;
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

        if (evt) {
            CloseHandle(evt);
            evt = nullptr;
        }
        boundPid = 0;

        if (format) {
            CoTaskMemFree(format);
            format = nullptr;
        }
        ready = false;
    }

    // Per-application loopback (Windows 10 2004+): only this process tree is captured.
    bool openProcess(DWORD pid)
    {
        close();

        // Try the friendly flags first, then the bare minimum.
        const DWORD flagSets[2] = {
            AUDCLNT_STREAMFLAGS_LOOPBACK | AUDCLNT_STREAMFLAGS_EVENTCALLBACK
                | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
            AUDCLNT_STREAMFLAGS_LOOPBACK | AUDCLNT_STREAMFLAGS_EVENTCALLBACK
        };

        for (const DWORD flags : flagSets) {
            ActivationParams params{};
            params.activationType = 1;
            params.processLoopback.targetProcessId = pid;
            params.processLoopback.mode = 0;

            PROPVARIANT pv{};
            pv.vt = VT_BLOB;
            pv.blob.cbSize = sizeof(params);
            pv.blob.pBlobData = reinterpret_cast<BYTE *>(&params);

            auto *handler = new ActivationHandler();
            ComPtr<IActivateAudioInterfaceAsyncOperation> op;
            const HRESULT hr = ActivateAudioInterfaceAsync(kProcessLoopbackDevice, __uuidof(IAudioClient),
                                                           &pv, handler, op.GetAddressOf());
            if (FAILED(hr)) {
                handler->Release();
                return false;
            }

            WaitForSingleObject(handler->done, 3000);
            ComPtr<IAudioClient> activated = handler->client;
            const HRESULT activation = handler->result;
            handler->Release();

            if (FAILED(activation) || !activated)
                return false;

            WAVEFORMATEX fmt{};
            fmt.wFormatTag = WAVE_FORMAT_IEEE_FLOAT;
            fmt.nChannels = 2;
            fmt.nSamplesPerSec = 48000;
            fmt.wBitsPerSample = 32;
            fmt.nBlockAlign = 8;
            fmt.nAvgBytesPerSec = 48000 * 8;
            fmt.cbSize = 0;

            if (FAILED(activated->Initialize(AUDCLNT_SHAREMODE_SHARED, flags, 200000, 0, &fmt, nullptr)))
                continue;   // client is spent: activate a fresh one with the next flag set

            evt = CreateEventW(nullptr, FALSE, FALSE, nullptr);
            if (!evt || FAILED(activated->SetEventHandle(evt))) {
                close();
                return false;
            }

            ComPtr<IAudioCaptureClient> cc;
            if (FAILED(activated->GetService(__uuidof(IAudioCaptureClient),
                                             reinterpret_cast<void **>(cc.GetAddressOf())))) {
                close();
                return false;
            }

            client = activated;
            capture = cc;
            channels = 2;
            bits = 32;
            rate = 48000.0;
            isFloat = true;
            isPcm = false;

            if (FAILED(client->Start())) {
                close();
                return false;
            }

            boundPid = pid;
            ready = true;
            return true;
        }
        return false;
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
    Q_PROPERTY(double treble READ treble NOTIFY frameChanged)
    Q_PROPERTY(double beat READ beat NOTIFY frameChanged)
    Q_PROPERTY(QString status READ status NOTIFY statusChanged)

    Q_PROPERTY(double gain READ gain WRITE setGain NOTIFY settingsChanged)
    Q_PROPERTY(double bassBoost READ bassBoost WRITE setBassBoost NOTIFY settingsChanged)
    Q_PROPERTY(double smoothing READ smoothing WRITE setSmoothing NOTIFY settingsChanged)
    Q_PROPERTY(int sourceMode READ sourceMode WRITE setSourceMode NOTIFY settingsChanged)   // 0 Spotify, 1 system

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
    double treble() const { return m_ui.treble; }
    double beat() const { return m_ui.beat; }
    QString status() const { return m_status; }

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
    int sourceMode() const { return m_sourceMode; }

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

    void setSourceMode(int v)
    {
        m_sourceMode = std::clamp(v, 0, 1);
        Q_EMIT settingsChanged();
    }

Q_SIGNALS:
    void frameChanged();
    void settingsChanged();
    void statusChanged();

private:
    struct Frame
    {
        std::array<float, BAR_COUNT> bars{};
        std::array<float, BAR_COUNT> peaks{};
        float energy = 0.0f;
        float bass = 0.0f;
        float treble = 0.0f;
        float beat = 0.0f;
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

    void postStatus(const QString &text)
    {
        QMetaObject::invokeMethod(this, [this, text]() {
            if (text == m_status)
                return;
            m_status = text;
            Q_EMIT statusChanged();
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
            double bassAvg = 0.0;
            double beat = 0.0;
            double beatCool = 0.0;
            int lastMode = -1;

            constexpr double F_MIN = 35.0;
            constexpr double RANGE_DB = 44.0;
            constexpr double FLOOR_DB = -55.0;

            auto last = clock::now();
            auto next = last;
            auto lastOpen = last - 5s;
            auto lastCheck = last;

            while (m_running) {
                const auto now = clock::now();
                const double dt = std::clamp(std::chrono::duration<double>(now - last).count(), 0.001, 0.1);
                last = now;

                // --- source management: Spotify only (default) or the whole system ---
                const int mode = m_sourceMode.load();
                if (mode != lastMode) {
                    cap.close();
                    lastMode = mode;
                    lastOpen = now - 5s;
                }

                if (!cap.ready) {
                    if (now - lastOpen > 1s) {
                        lastOpen = now;
                        if (mode == 0) {
                            DWORD root = 0;
                            win::spotifyPids(&root);
                            if (root == 0)
                                postStatus(QStringLiteral("Spotify isn't running"));
                            else if (cap.openProcess(root))
                                postStatus(QStringLiteral("Listening to Spotify only"));
                            else
                                postStatus(QStringLiteral("Can't capture Spotify's audio "
                                                          "(needs Windows 10 version 2004 or newer)"));
                        } else {
                            if (cap.open())
                                postStatus(QStringLiteral("Listening to all system audio"));
                            else
                                postStatus(QStringLiteral("No audio output device found"));
                        }
                    }
                } else if (now - lastCheck > 1s) {
                    lastCheck = now;
                    if (mode == 0) {
                        DWORD root = 0;
                        win::spotifyPids(&root);
                        if (root != cap.boundPid)
                            cap.close();
                    } else if (cap.defaultChanged()) {
                        cap.close();
                    }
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
                    // Nothing delivered (paused / idle): feed zeros so the bars fall back to rest.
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
                bs /= 12.0;
                f.bass = static_cast<float>(bs);

                double tr = 0.0;
                for (int b = 40; b < BAR_COUNT; ++b)
                    tr += smooth[b];
                f.treble = static_cast<float>(tr / (BAR_COUNT - 40));

                // --- beat pulse: bass jumping above its own running average ---
                bassAvg += (bs - bassAvg) * (1.0 - std::exp(-dt / 0.6));
                beatCool -= dt;
                if (bs > bassAvg * 1.22 + 0.04 && bs > 0.15 && beatCool <= 0.0) {
                    beat = 1.0;
                    beatCool = 0.14;
                } else {
                    beat *= std::exp(-dt / 0.16);
                }
                f.beat = static_cast<float>(beat);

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
    QString m_status = QStringLiteral("Starting…");

    std::atomic<double> m_gain{ 1.0 };
    std::atomic<double> m_bassBoost{ 1.0 };
    std::atomic<double> m_smoothing{ 0.6 };
    std::atomic<int> m_sourceMode{ 0 };
};


// ============================================================
// SPOTIFY WEB API  (playlists + "play this" - PKCE login, no secret needed)
// ============================================================

class Spotify : public QObject
{
    Q_OBJECT

    Q_PROPERTY(QString clientId READ clientId WRITE setClientId NOTIFY clientIdChanged)
    Q_PROPERTY(QString redirectUri READ redirectUri CONSTANT)
    Q_PROPERTY(QString authUrl READ authUrl NOTIFY stateChanged)
    Q_PROPERTY(bool loggedIn READ loggedIn NOTIFY stateChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY stateChanged)
    Q_PROPERTY(QString userName READ userName NOTIFY stateChanged)
    Q_PROPERTY(QString message READ message NOTIFY stateChanged)
    Q_PROPERTY(QVariantList playlists READ playlists NOTIFY playlistsChanged)
    Q_PROPERTY(QVariantList tracks READ tracks NOTIFY tracksChanged)
    Q_PROPERTY(bool loadingTracks READ loadingTracks NOTIFY tracksChanged)
    Q_PROPERTY(QString tracksMessage READ tracksMessage NOTIFY tracksChanged)

public:
    explicit Spotify(QObject *parent = nullptr)
        : QObject(parent)
    {
        QSettings settings;
        m_clientId = settings.value(QStringLiteral("spotify/clientId")).toString();
        m_refresh = settings.value(QStringLiteral("spotify/refresh")).toString();

        if (!m_clientId.isEmpty() && !m_refresh.isEmpty()) {
            m_busy = true;
            refreshToken([this](bool ok) {
                if (ok)
                    afterLogin();
                else {
                    m_busy = false;
                    Q_EMIT stateChanged();
                }
            });
        }
    }

    QString clientId() const { return m_clientId; }
    QString redirectUri() const { return QStringLiteral("http://127.0.0.1:8888/callback"); }
    QString authUrl() const { return m_authUrl; }
    bool loggedIn() const { return m_loggedIn; }
    bool busy() const { return m_busy; }
    QString userName() const { return m_userName; }
    QString message() const { return m_message; }
    QVariantList playlists() const { return m_playlists; }
    QVariantList tracks() const { return m_tracks; }
    bool loadingTracks() const { return m_loadingTracks; }
    QString tracksMessage() const { return m_tracksMessage; }

    void setClientId(const QString &id)
    {
        const QString trimmed = id.trimmed();
        if (trimmed == m_clientId)
            return;
        m_clientId = trimmed;
        QSettings().setValue(QStringLiteral("spotify/clientId"), m_clientId);
        Q_EMIT clientIdChanged();
    }

    Q_INVOKABLE void login()
    {
        qInfo() << "Spotify login() called, client id length" << m_clientId.size();
        setMessage(QStringLiteral("Starting login…"));
        if (m_clientId.isEmpty()) {
            setMessage(QStringLiteral("Paste your Spotify Client ID first."));
            return;
        }

        // A Client ID is exactly 32 hex characters. Catch the common mix-ups early.
        bool looksValid = m_clientId.size() == 32;
        for (const QChar c : m_clientId)
            if (!c.isDigit() && !(c.toLower() >= QLatin1Char('a') && c.toLower() <= QLatin1Char('f')))
                looksValid = false;
        if (!looksValid) {
            setMessage(m_clientId.contains(QLatin1String("://"))
                           ? QStringLiteral("That's a web address, not a Client ID. The Client ID is the 32-character code on your app's page in the Spotify dashboard.")
                           : QStringLiteral("That doesn't look like a Client ID. It is 32 letters/numbers (0-9, a-f), shown on your app's page in the Spotify dashboard."));
            return;
        }

        m_verifier = randomString(64);
        m_state = randomString(16);

        const QByteArray hash = QCryptographicHash::hash(m_verifier.toUtf8(), QCryptographicHash::Sha256);
        const QString challenge = QString::fromLatin1(
            hash.toBase64(QByteArray::Base64UrlEncoding | QByteArray::OmitTrailingEquals));

        if (!m_server) {
            m_server = new QTcpServer(this);
            connect(m_server, &QTcpServer::newConnection, this, [this]() { onConnection(); });
        }
        if (!m_server->isListening() && !m_server->listen(QHostAddress::LocalHost, 8888)) {
            setMessage(QStringLiteral("Port 8888 is in use by another program, so the login page can't reach Aura."));
            return;
        }

        QUrlQuery q;
        q.addQueryItem(QStringLiteral("client_id"), m_clientId);
        q.addQueryItem(QStringLiteral("response_type"), QStringLiteral("code"));
        q.addQueryItem(QStringLiteral("redirect_uri"), redirectUri());
        q.addQueryItem(QStringLiteral("code_challenge_method"), QStringLiteral("S256"));
        q.addQueryItem(QStringLiteral("code_challenge"), challenge);
        q.addQueryItem(QStringLiteral("state"), m_state);
        q.addQueryItem(QStringLiteral("scope"),
                       QStringLiteral("playlist-read-private playlist-read-collaborative "
                                      "user-modify-playback-state user-read-playback-state"));

        QUrl url(QStringLiteral("https://accounts.spotify.com/authorize"));
        url.setQuery(q);
        m_authUrl = url.toString(QUrl::FullyEncoded);

        m_busy = true;
        qInfo() << "Spotify login: opening browser for client" << m_clientId;
        setMessage(QStringLiteral("Approve Aura in the browser window that just opened…"));
        if (!QDesktopServices::openUrl(url)) {
            m_busy = false;
            setMessage(QStringLiteral("Couldn't open your browser."));
        }

        // Never leave the button stuck on "waiting" if the browser step is abandoned.
        QTimer::singleShot(120000, this, [this]() {
            if (m_busy && !m_loggedIn && m_server && m_server->isListening()) {
                m_server->close();
                m_busy = false;
                setMessage(QStringLiteral("Login timed out. Press Connect to try again."));
            }
        });
    }

    Q_INVOKABLE void logout()
    {
        m_token.clear();
        m_refresh.clear();
        m_expires = 0;
        m_loggedIn = false;
        m_busy = false;
        m_userName.clear();
        m_userId.clear();
        m_authUrl.clear();
        m_playlists.clear();
        m_tracks.clear();
        QSettings().remove(QStringLiteral("spotify/refresh"));
        setMessage(QString());
        Q_EMIT playlistsChanged();
        Q_EMIT tracksChanged();
    }

    Q_INVOKABLE void loadPlaylists()
    {
        if (!m_loggedIn)
            return;
        m_busy = true;
        m_playlistsAcc.clear();
        setMessage(QStringLiteral("Loading playlists…"));
        fetchPlaylists(QStringLiteral("/me/playlists?limit=50"));
    }

    Q_INVOKABLE void loadTracks(const QString &playlistId)
    {
        const int req = ++m_trackRequest;
        m_tracks.clear();
        m_tracksAcc.clear();
        m_loadingTracks = true;
        m_tracksMessage.clear();
        Q_EMIT tracksChanged();
        fetchTracks(req, QStringLiteral("/playlists/%1/items?limit=100&additional_types=track").arg(playlistId));
    }

    // Starts playback on your active Spotify device (the desktop app you already have open).
    Q_INVOKABLE void playContext(const QString &contextUri, const QString &trackUri = QString())
    {
        QJsonObject body;
        body.insert(QStringLiteral("context_uri"), contextUri);
        if (!trackUri.isEmpty()) {
            QJsonObject offset;
            offset.insert(QStringLiteral("uri"), trackUri);
            body.insert(QStringLiteral("offset"), offset);
        }

        api(QStringLiteral("PUT"), QStringLiteral("/me/player/play"),
            QJsonDocument(body).toJson(QJsonDocument::Compact),
            [this](int status, const QJsonDocument &doc) {
                if (status == 200 || status == 204)
                    setMessage(QString());
                else if (status == 404)
                    setMessage(QStringLiteral("No active Spotify device. Press play once in the Spotify app, then try again."));
                else if (status == 403)
                    setMessage(QStringLiteral("Spotify only allows starting playback from other apps on Premium accounts."));
                else
                    setMessage(errorText(status, doc));
            });
    }

Q_SIGNALS:
    void clientIdChanged();
    void stateChanged();
    void playlistsChanged();
    void tracksChanged();

private:
    static QString randomString(int n)
    {
        static const QString chars =
            QStringLiteral("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~");
        QString out;
        for (int i = 0; i < n; ++i)
            out.append(chars.at(static_cast<int>(QRandomGenerator::system()->bounded(chars.size()))));
        return out;
    }

    void setMessage(const QString &m)
    {
        m_message = m;
        Q_EMIT stateChanged();
    }

    static QString errorText(int status, const QJsonDocument &doc)
    {
        const QString detail = doc.object().value(QStringLiteral("error")).toObject()
                                   .value(QStringLiteral("message")).toString();
        if (status == 0)
            return QStringLiteral("Couldn't reach Spotify. Check your connection.");
        if (status == 429)
            return QStringLiteral("Spotify is rate limiting requests. Try again in a moment.");
        return detail.isEmpty() ? QStringLiteral("Spotify returned an error (%1).").arg(status) : detail;
    }

    void onConnection()
    {
        while (QTcpSocket *sock = m_server->nextPendingConnection()) {
            connect(sock, &QTcpSocket::disconnected, sock, &QObject::deleteLater);
            connect(sock, &QTcpSocket::readyRead, this, [this, sock]() {
                const QByteArray data = sock->readAll();
                const QList<QByteArray> lines = data.split('\n');
                const QList<QByteArray> parts = lines.isEmpty() ? QList<QByteArray>() : lines.first().split(' ');
                if (parts.size() < 2) {
                    sock->disconnectFromHost();
                    return;
                }

                const QUrl url = QUrl::fromEncoded(QByteArray("http://127.0.0.1") + parts.at(1));
                if (url.path() != QLatin1String("/callback")) {
                    sock->write("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                    sock->disconnectFromHost();
                    return;
                }

                const QUrlQuery q(url);
                qInfo() << "Spotify login: callback received, has code:" << q.hasQueryItem(QStringLiteral("code"))
                        << "error:" << q.queryItemValue(QStringLiteral("error"));
                const QString code = q.queryItemValue(QStringLiteral("code"));
                const QString err = q.queryItemValue(QStringLiteral("error"));
                const bool ok = !code.isEmpty() && q.queryItemValue(QStringLiteral("state")) == m_state;

                const QByteArray body = QByteArray(
                    "<html><body style='font-family:Segoe UI,sans-serif;background:#0b0c10;color:#fff;"
                    "display:flex;align-items:center;justify-content:center;height:100vh;margin:0'>")
                    + (ok ? "<h2>Aura is connected to Spotify. You can close this tab.</h2>"
                          : "<h2>Login didn't complete. You can close this tab and try again.</h2>")
                    + "</body></html>";

                sock->write("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nContent-Length: "
                            + QByteArray::number(body.size()) + "\r\n\r\n" + body);
                sock->disconnectFromHost();

                m_server->close();
                if (ok) {
                    exchangeCode(code);
                } else {
                    m_busy = false;
                    setMessage(err.isEmpty() ? QStringLiteral("Login was cancelled.")
                                             : QStringLiteral("Spotify said: %1").arg(err));
                }
            });
        }
    }

    void tokenRequest(const QUrlQuery &form, std::function<void(bool)> done)
    {
        QNetworkRequest req{ QUrl(QStringLiteral("https://accounts.spotify.com/api/token")) };
        req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/x-www-form-urlencoded"));

        QNetworkReply *reply = m_net.post(req, form.toString(QUrl::FullyEncoded).toUtf8());
        connect(reply, &QNetworkReply::finished, this, [this, reply, done]() {
            reply->deleteLater();
            const QJsonObject o = QJsonDocument::fromJson(reply->readAll()).object();

            if (reply->error() != QNetworkReply::NoError || !o.contains(QStringLiteral("access_token"))) {
                const QString why = o.value(QStringLiteral("error_description")).toString();
                qWarning() << "Spotify token request failed:" << reply->errorString() << why;
                setMessage(why.isEmpty() ? QStringLiteral("Spotify login failed.") : QStringLiteral("Spotify login failed: %1").arg(why));
                done(false);
                return;
            }

            m_token = o.value(QStringLiteral("access_token")).toString();
            m_expires = QDateTime::currentSecsSinceEpoch() + o.value(QStringLiteral("expires_in")).toInt(3600) - 60;

            const QString refresh = o.value(QStringLiteral("refresh_token")).toString();
            if (!refresh.isEmpty()) {
                m_refresh = refresh;
                QSettings().setValue(QStringLiteral("spotify/refresh"), m_refresh);
            }
            done(true);
        });
    }

    void exchangeCode(const QString &code)
    {
        QUrlQuery f;
        f.addQueryItem(QStringLiteral("grant_type"), QStringLiteral("authorization_code"));
        f.addQueryItem(QStringLiteral("code"), code);
        f.addQueryItem(QStringLiteral("redirect_uri"), redirectUri());
        f.addQueryItem(QStringLiteral("client_id"), m_clientId);
        f.addQueryItem(QStringLiteral("code_verifier"), m_verifier);

        tokenRequest(f, [this](bool ok) {
            if (ok)
                afterLogin();
            else {
                m_busy = false;
                Q_EMIT stateChanged();
            }
        });
    }

    void refreshToken(std::function<void(bool)> done)
    {
        QUrlQuery f;
        f.addQueryItem(QStringLiteral("grant_type"), QStringLiteral("refresh_token"));
        f.addQueryItem(QStringLiteral("refresh_token"), m_refresh);
        f.addQueryItem(QStringLiteral("client_id"), m_clientId);
        tokenRequest(f, std::move(done));
    }

    void ensureToken(std::function<void(bool)> cb)
    {
        if (!m_token.isEmpty() && QDateTime::currentSecsSinceEpoch() < m_expires) {
            cb(true);
            return;
        }
        if (m_refresh.isEmpty()) {
            cb(false);
            return;
        }
        refreshToken(std::move(cb));
    }

    void api(const QString &method, const QString &path, const QByteArray &body,
             std::function<void(int, const QJsonDocument &)> cb)
    {
        ensureToken([this, method, path, body, cb](bool ok) {
            if (!ok) {
                cb(0, QJsonDocument());
                return;
            }

            const QUrl url = path.startsWith(QLatin1String("http"))
                ? QUrl(path)
                : QUrl(QStringLiteral("https://api.spotify.com/v1") + path);

            QNetworkRequest req(url);
            req.setRawHeader("Authorization", "Bearer " + m_token.toUtf8());
            if (!body.isEmpty())
                req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));

            QNetworkReply *reply = (method == QLatin1String("GET"))
                ? m_net.get(req)
                : m_net.sendCustomRequest(req, method.toUtf8(), body);

            connect(reply, &QNetworkReply::finished, this, [reply, cb]() {
                const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
                const QJsonDocument doc = QJsonDocument::fromJson(reply->readAll());
                reply->deleteLater();
                cb(status, doc);
            });
        });
    }

    void afterLogin()
    {
        m_loggedIn = true;
        m_authUrl.clear();
        setMessage(QString());
        api(QStringLiteral("GET"), QStringLiteral("/me"), QByteArray(),
            [this](int status, const QJsonDocument &doc) {
                if (status == 200) {
                    const QJsonObject o = doc.object();
                    m_userId = o.value(QStringLiteral("id")).toString();
                    m_userName = o.value(QStringLiteral("display_name")).toString();
                    if (m_userName.isEmpty())
                        m_userName = m_userId;
                }
                Q_EMIT stateChanged();
                loadPlaylists();
            });
    }

    static QString smallestImage(const QJsonArray &images)
    {
        QString url;
        int best = 1 << 30;
        for (const QJsonValue &v : images) {
            const QJsonObject o = v.toObject();
            const int w = o.value(QStringLiteral("width")).toInt(1 << 20);
            if (w < best || url.isEmpty()) {
                best = w;
                url = o.value(QStringLiteral("url")).toString();
            }
        }
        return url;
    }

    void fetchPlaylists(const QString &path)
    {
        api(QStringLiteral("GET"), path, QByteArray(), [this](int status, const QJsonDocument &doc) {
            if (status != 200) {
                m_busy = false;
                setMessage(errorText(status, doc));
                return;
            }

            const QJsonObject o = doc.object();
            for (const QJsonValue &v : o.value(QStringLiteral("items")).toArray()) {
                if (!v.isObject())
                    continue;
                const QJsonObject p = v.toObject();
                const QJsonObject owner = p.value(QStringLiteral("owner")).toObject();

                // February 2026 API renamed "tracks" to "items"; read whichever is present.
                QJsonObject counts = p.value(QStringLiteral("items")).toObject();
                if (counts.isEmpty())
                    counts = p.value(QStringLiteral("tracks")).toObject();

                QVariantMap m;
                m.insert(QStringLiteral("id"), p.value(QStringLiteral("id")).toString());
                m.insert(QStringLiteral("name"), p.value(QStringLiteral("name")).toString());
                m.insert(QStringLiteral("uri"), p.value(QStringLiteral("uri")).toString());
                m.insert(QStringLiteral("image"), smallestImage(p.value(QStringLiteral("images")).toArray()));
                m.insert(QStringLiteral("owner"), owner.value(QStringLiteral("display_name")).toString());
                m.insert(QStringLiteral("owned"), owner.value(QStringLiteral("id")).toString() == m_userId);
                m.insert(QStringLiteral("count"), counts.value(QStringLiteral("total")).toInt());
                m_playlistsAcc.append(m);
            }

            const QString next = o.value(QStringLiteral("next")).toString();
            if (!next.isEmpty() && m_playlistsAcc.size() < 300) {
                fetchPlaylists(next);
                return;
            }

            m_playlists = m_playlistsAcc;
            m_busy = false;
            m_message = m_playlists.isEmpty() ? QStringLiteral("No playlists found on this account.") : QString();
            Q_EMIT playlistsChanged();
            Q_EMIT stateChanged();
        });
    }

    void fetchTracks(int req, const QString &path)
    {
        api(QStringLiteral("GET"), path, QByteArray(), [this, req](int status, const QJsonDocument &doc) {
            if (req != m_trackRequest)
                return;

            if (status != 200) {
                m_loadingTracks = false;
                m_tracksMessage = status == 403
                    ? QStringLiteral("Spotify only lets third-party apps read the songs of playlists you own or collaborate on. "
                                     "You can still press Play to start this playlist.")
                    : errorText(status, doc);
                Q_EMIT tracksChanged();
                return;
            }

            const QJsonObject o = doc.object();
            for (const QJsonValue &v : o.value(QStringLiteral("items")).toArray()) {
                const QJsonObject e = v.toObject();
                QJsonObject t = e.value(QStringLiteral("item")).toObject();
                if (t.isEmpty())
                    t = e.value(QStringLiteral("track")).toObject();
                if (t.isEmpty() || t.value(QStringLiteral("type")).toString() == QLatin1String("episode"))
                    continue;

                QStringList artists;
                for (const QJsonValue &a : t.value(QStringLiteral("artists")).toArray())
                    artists << a.toObject().value(QStringLiteral("name")).toString();

                const QJsonObject album = t.value(QStringLiteral("album")).toObject();

                QVariantMap m;
                m.insert(QStringLiteral("name"), t.value(QStringLiteral("name")).toString());
                m.insert(QStringLiteral("artist"), artists.join(QStringLiteral(", ")));
                m.insert(QStringLiteral("album"), album.value(QStringLiteral("name")).toString());
                m.insert(QStringLiteral("image"), smallestImage(album.value(QStringLiteral("images")).toArray()));
                m.insert(QStringLiteral("duration"), t.value(QStringLiteral("duration_ms")).toInt());
                m.insert(QStringLiteral("uri"), t.value(QStringLiteral("uri")).toString());
                m_tracksAcc.append(m);
            }

            const QString next = o.value(QStringLiteral("next")).toString();
            if (!next.isEmpty() && m_tracksAcc.size() < 500) {
                fetchTracks(req, next);
                return;
            }

            m_tracks = m_tracksAcc;
            m_loadingTracks = false;
            m_tracksMessage = m_tracks.isEmpty() ? QStringLiteral("This playlist has no songs we can show.") : QString();
            Q_EMIT tracksChanged();
        });
    }

    QNetworkAccessManager m_net;
    QTcpServer *m_server = nullptr;

    QString m_clientId;
    QString m_verifier;
    QString m_state;
    QString m_token;
    QString m_refresh;
    qint64 m_expires = 0;

    bool m_loggedIn = false;
    bool m_busy = false;
    QString m_userName;
    QString m_userId;
    QString m_message;
    QString m_authUrl;

    QVariantList m_playlists;
    QVariantList m_playlistsAcc;
    QVariantList m_tracks;
    QVariantList m_tracksAcc;
    bool m_loadingTracks = false;
    QString m_tracksMessage;
    int m_trackRequest = 0;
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
    Spotify spotify;

    QQmlApplicationEngine engine;
    engine.addImageProvider(QStringLiteral("art"), new ArtProvider(artStore));

    engine.rootContext()->setContextProperty(QStringLiteral("player"), &player);
    engine.rootContext()->setContextProperty(QStringLiteral("viz"), &viz);
    engine.rootContext()->setContextProperty(QStringLiteral("spotify"), &spotify);

    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app,
                     []() { QCoreApplication::exit(-1); }, Qt::QueuedConnection);

    engine.loadFromModule("Aura", "Main");

    if (engine.rootObjects().isEmpty())
        return 1;

    return app.exec();
}

#include "main.moc"
