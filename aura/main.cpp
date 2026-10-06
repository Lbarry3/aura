#include <QDebug>
#include <QElapsedTimer>
#include <QGuiApplication>
#include <QImage>
#include <QMutex>
#include <QMutexLocker>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickImageProvider>
#include <QQuickStyle>
#include <QString>
#include <QTimer>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <memory>
#include <mutex>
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
// ALBUM ART (shared between the media thread and QML)
// ============================================================

struct ArtStore
{
    QMutex mutex;
    QImage image;
};

class ArtProvider : public QQuickImageProvider
{
public:
    explicit ArtProvider(std::shared_ptr<ArtStore> store)
        : QQuickImageProvider(QQuickImageProvider::Image)
        , m_store(std::move(store))
    {
    }

    QImage requestImage(const QString &, QSize *size, const QSize &requested) override
    {
        QImage img;
        {
            QMutexLocker lock(&m_store->mutex);
            img = m_store->image;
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
            img = img.scaled(requested, Qt::KeepAspectRatioByExpanding, Qt::SmoothTransformation);
        }

        if (size)
            *size = img.size();
        return img;
    }

private:
    std::shared_ptr<ArtStore> m_store;
};


// ============================================================
// PLAYER  (Windows media session, polled on a worker thread)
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
    int artState = 0;       // 0 = unchanged, 1 = cleared, 2 = new image
    QString artUrl;
};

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
    Q_PROPERTY(QString artUrl READ artUrl NOTIFY artChanged)

public:
    explicit Player(std::shared_ptr<ArtStore> art, QObject *parent = nullptr)
        : QObject(parent)
        , m_art(std::move(art))
    {
        m_clock.start();

        // Smooth, locally-interpolated playback position for lyrics + progress bar.
        m_tick.setInterval(33);
        connect(&m_tick, &QTimer::timeout, this, [this] {
            if (m_playing)
                Q_EMIT positionChanged();
        });
        m_tick.start();

#ifdef _WIN32
        m_thread = std::thread([this] { mediaLoop(); });
#endif
    }

    ~Player() override
    {
        m_running = false;
#ifdef _WIN32
        if (m_thread.joinable())
            m_thread.join();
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
    QString artUrl() const { return m_artUrl; }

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

        // Optimistic UI update; the next poll corrects it if needed.
        m_basePos = position();
        m_clock.restart();
        m_playing = !m_playing;
        Q_EMIT updated();
        Q_EMIT positionChanged();
#endif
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
#ifdef _WIN32
        milliseconds = std::max<qint64>(0, milliseconds);
        try {
            if (auto s = session())
                (void)s.TryChangePlaybackPositionAsync(milliseconds * 10000);
        } catch (...) {}

        m_basePos = milliseconds;
        m_clock.restart();
        Q_EMIT positionChanged();
#else
        Q_UNUSED(milliseconds)
#endif
    }

Q_SIGNALS:
    void updated();
    void positionChanged();
    void artChanged();
    void trackChanged();

private:
    // ---------------- GUI thread ----------------

    void apply(const MediaSnapshot &s)
    {
        const bool trackChangedNow =
            s.connected && (s.title != m_title || s.artist != m_artist || s.album != m_album);

        const bool metaChanged = trackChangedNow
            || s.connected != m_connected
            || s.playing != m_playing
            || s.length != m_length
            || s.title != m_title;

        // Re-base the local clock only when the reported position really disagrees
        // with our interpolation - this keeps lyrics smooth.
        const qint64 expected = position();
        const bool rebase = trackChangedNow
            || s.playing != m_playing
            || !s.playing
            || qAbs(expected - s.position) > 250;

        m_connected = s.connected;
        m_playing = s.playing;
        m_title = s.title;
        m_artist = s.artist;
        m_album = s.album;
        m_length = s.length;

        if (rebase) {
            m_basePos = s.position;
            m_clock.restart();
        }

        if (s.artState == 1) {
            m_artUrl.clear();
            Q_EMIT artChanged();
        } else if (s.artState == 2) {
            m_artUrl = s.artUrl;
            Q_EMIT artChanged();
        }

        if (metaChanged)
            Q_EMIT updated();
        if (trackChangedNow)
            Q_EMIT trackChanged();
        if (rebase)
            Q_EMIT positionChanged();
    }

    void post(const MediaSnapshot &s)
    {
        QMetaObject::invokeMethod(this, [this, s]() { apply(s); }, Qt::QueuedConnection);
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

    void mediaLoop()
    {
        try {
            winrt::init_apartment(winrt::apartment_type::multi_threaded);
        } catch (...) {}

        while (m_running) {
            try {
                if (!m_manager) {
                    m_manager = wmc::GlobalSystemMediaTransportControlsSessionManager::
                        RequestAsync().get();
                }
                if (m_manager)
                    pollOnce();
            } catch (...) {}

            for (int i = 0; i < 5 && m_running; ++i)
                std::this_thread::sleep_for(std::chrono::milliseconds(50));
        }
    }

    bool fetchThumbnail(const wmc::GlobalSystemMediaTransportControlsSessionMediaProperties &props,
                        QImage &out)
    {
        try {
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

    void postDisconnected()
    {
        if (!w_wasConnected)
            return;

        w_wasConnected = false;
        w_key.clear();
        w_artLoaded = false;

        MediaSnapshot snap;
        snap.artState = 1;
        post(snap);
    }

    void pollOnce()
    {
        wmc::GlobalSystemMediaTransportControlsSession chosen{ nullptr };

        auto sessions = m_manager.GetSessions();
        for (auto const &s : sessions) {
            try {
                const QString id = toQ(s.SourceAppUserModelId());
                if (id.contains(QStringLiteral("spotify"), Qt::CaseInsensitive)) {
                    chosen = s;
                    break;
                }
            } catch (...) {}
        }

        if (!chosen)
            chosen = m_manager.GetCurrentSession();

        {
            std::lock_guard<std::mutex> lock(m_sessionMutex);
            m_session = chosen;
        }

        if (!chosen) {
            postDisconnected();
            return;
        }

        auto props = chosen.TryGetMediaPropertiesAsync().get();

        MediaSnapshot snap;
        snap.title = toQ(props.Title());
        snap.artist = toQ(props.Artist());
        snap.album = toQ(props.AlbumTitle());
        snap.connected = !snap.title.isEmpty();

        if (!snap.connected) {
            postDisconnected();
            return;
        }
        w_wasConnected = true;

        auto playback = chosen.GetPlaybackInfo();
        snap.playing = playback
            && playback.PlaybackStatus()
                == wmc::GlobalSystemMediaTransportControlsSessionPlaybackStatus::Playing;

        auto timeline = chosen.GetTimelineProperties();

        const qint64 startMs = timeline.StartTime().count() / 10000;
        const qint64 endMs = timeline.EndTime().count() / 10000;
        snap.length = std::max<qint64>(0, endMs - startMs);

        // The reported position is a snapshot taken at LastUpdatedTime:
        // add the time elapsed since then so we start from the true position.
        qint64 position = timeline.Position().count() / 10000;
        if (snap.playing) {
            const auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(
                winrt::clock::now() - timeline.LastUpdatedTime()).count();
            if (elapsed > 0 && elapsed < 6ll * 3600 * 1000)
                position += elapsed;
        }
        if (snap.length > 0)
            position = std::min(position, snap.length);
        snap.position = std::max<qint64>(0, position);

        // Album art straight from the media session.
        const QString key = snap.title + QChar(0x1f) + snap.artist + QChar(0x1f) + snap.album;
        if (key != w_key) {
            w_key = key;
            w_artTries = 0;
            w_artLoaded = false;
            snap.artState = 1;
        }

        if (!w_artLoaded && w_artTries < 8) {
            ++w_artTries;
            QImage img;
            if (fetchThumbnail(props, img)) {
                {
                    QMutexLocker lock(&m_art->mutex);
                    m_art->image = img;
                }
                w_artLoaded = true;
                snap.artState = 2;
                snap.artUrl = QStringLiteral("image://art/%1").arg(++w_artCounter);
            }
        }

        post(snap);
    }

    std::thread m_thread;
    std::mutex m_sessionMutex;

    wmc::GlobalSystemMediaTransportControlsSessionManager m_manager{ nullptr };
    wmc::GlobalSystemMediaTransportControlsSession m_session{ nullptr };

    // worker-thread-only state
    QString w_key;
    int w_artTries = 0;
    int w_artCounter = 0;
    bool w_artLoaded = false;
    bool w_wasConnected = true;

#endif

    std::shared_ptr<ArtStore> m_art;
    std::atomic<bool> m_running{ true };

    QTimer m_tick;
    QElapsedTimer m_clock;

    bool m_connected = false;
    bool m_playing = false;
    QString m_title;
    QString m_artist;
    QString m_album;
    QString m_artUrl;
    qint64 m_basePos = 0;
    qint64 m_length = 0;
};


// ============================================================
// VISUALIZER  (WASAPI loopback + FFT on a worker thread)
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

        // 200 ms buffer, polled every ~10 ms.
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
                int32_t v = (p[0] << 8) | (p[1] << 16) | (p[2] << 24);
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
    static constexpr int BAR_COUNT = 40;
    static constexpr int FFT_SIZE = 2048;

    explicit Viz(QObject *parent = nullptr)
        : QObject(parent)
    {
        m_bars.fill(0.0f);
        m_shared.fill(0.0f);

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
    double energy() const { return m_energy; }
    double bass() const { return m_bass; }

    Q_INVOKABLE double bar(int i) const
    {
        return (i >= 0 && i < BAR_COUNT) ? static_cast<double>(m_bars[i]) : 0.0;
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
    void publish(const std::array<float, BAR_COUNT> &bars)
    {
        {
            std::lock_guard<std::mutex> lock(m_sharedMutex);
            m_shared = bars;
        }

        // At most one pending UI update at a time - the UI thread never gets flooded.
        if (m_posted.exchange(true))
            return;

        QMetaObject::invokeMethod(this, [this]() {
            std::array<float, BAR_COUNT> b;
            {
                std::lock_guard<std::mutex> lock(m_sharedMutex);
                b = m_shared;
            }
            m_posted = false;
            m_bars = b;

            double e = 0.0;
            for (float v : b)
                e += v;
            m_energy = e / BAR_COUNT;

            double s = 0.0;
            for (int i = 0; i < 5; ++i)
                s += b[i];
            m_bass = s / 5.0;

            ++m_frame;
            Q_EMIT frameChanged();
        }, Qt::QueuedConnection);
    }

#ifdef _WIN32

    void audioLoop()
    {
        using namespace std::chrono_literals;
        using clock = std::chrono::steady_clock;

        const HRESULT coHr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);

        {
            Capture cap;
            Fft fft(FFT_SIZE);

            std::vector<float> ring(FFT_SIZE, 0.0f);
            std::vector<float> re(FFT_SIZE), im(FFT_SIZE), mags(FFT_SIZE / 2 + 1);
            std::vector<float> scratch;
            scratch.reserve(8192);

            std::array<float, BAR_COUNT> smooth{};
            size_t writePos = 0;
            double silence = 0.0;

            auto last = clock::now();
            auto lastOpen = last - 2s;
            auto lastCheck = last;

            constexpr double F_MIN = 40.0;
            constexpr double F_MAX = 14000.0;

            while (m_running) {
                const auto now = clock::now();
                const double dt = std::chrono::duration<double>(now - last).count();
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
                if (cap.ready) {
                    if (cap.read(scratch) < 0) {
                        cap.close();
                        scratch.clear();
                    }
                }

                if (!scratch.empty()) {
                    silence = 0.0;
                } else {
                    // Loopback delivers nothing while the device is idle:
                    // feed zeros so the bars fall back to rest instead of freezing.
                    silence += dt;
                    if (silence > 0.06) {
                        const size_t n = std::min<size_t>(FFT_SIZE, static_cast<size_t>(dt * cap.rate));
                        scratch.assign(n, 0.0f);
                    }
                }

                for (float s : scratch) {
                    ring[writePos] = s;
                    writePos = (writePos + 1) % FFT_SIZE;
                }

                // --- FFT over the latest window ---
                for (int i = 0; i < FFT_SIZE; ++i) {
                    re[i] = ring[(writePos + i) % FFT_SIZE] * fft.window[i];
                    im[i] = 0.0f;
                }
                fft.run(re.data(), im.data());

                for (int i = 0; i <= FFT_SIZE / 2; ++i)
                    mags[i] = std::sqrt(re[i] * re[i] + im[i] * im[i]);

                // --- map to log-spaced bars ---
                const double gain = m_gain.load();
                const double bassBoost = m_bassBoost.load();
                const double decay = m_smoothing.load();
                const double binW = cap.rate / FFT_SIZE;

                for (int b = 0; b < BAR_COUNT; ++b) {
                    const double f0 = F_MIN * std::pow(F_MAX / F_MIN, static_cast<double>(b) / BAR_COUNT);
                    const double f1 = F_MIN * std::pow(F_MAX / F_MIN, static_cast<double>(b + 1) / BAR_COUNT);
                    const double fc = std::sqrt(f0 * f1);

                    const double p0 = f0 / binW;
                    const double p1 = f1 / binW;

                    double mag = 0.0;
                    if (p1 - p0 < 1.0) {
                        // Band narrower than one FFT bin: interpolate.
                        const double p = std::clamp(fc / binW, 1.0, FFT_SIZE / 2 - 2.0);
                        const int i0 = static_cast<int>(p);
                        const double fr = p - i0;
                        mag = mags[i0] * (1.0 - fr) + mags[i0 + 1] * fr;
                    } else {
                        const int lo = std::max(1, static_cast<int>(std::ceil(p0)));
                        const int hi = std::min(FFT_SIZE / 2 - 1, static_cast<int>(std::floor(p1)));
                        for (int i = lo; i <= hi; ++i)
                            mag = std::max<double>(mag, mags[i]);
                    }

                    // Normalise: a full-scale sine -> 0 dB.
                    const double amp = mag / (FFT_SIZE / 4.0) * gain;
                    double db = 20.0 * std::log10(amp + 1e-7);

                    db += 1.5 * std::log2(fc / 700.0);               // gentle spectral tilt
                    if (fc < 250.0)
                        db += bassBoost * 3.0 * (1.0 - fc / 250.0);  // bass emphasis

                    double v = std::clamp((db + 80.0) / 58.0, 0.0, 1.0);
                    v = std::pow(v, 1.3);

                    const float old = smooth[b];
                    float result;
                    if (v > old)
                        result = old + static_cast<float>(v - old) * 0.65f;      // fast attack
                    else
                        result = static_cast<float>(old * decay + v * (1.0 - decay)); // controlled fall

                    smooth[b] = result;
                }

                publish(smooth);

                std::this_thread::sleep_for(8ms);
            }
        }

        if (SUCCEEDED(coHr))
            CoUninitialize();
    }

    std::thread m_thread;

#endif

    std::atomic<bool> m_running{ true };
    std::atomic<bool> m_posted{ false };

    std::mutex m_sharedMutex;
    std::array<float, BAR_COUNT> m_shared;

    // GUI-thread state
    std::array<float, BAR_COUNT> m_bars;
    double m_energy = 0.0;
    double m_bass = 0.0;
    int m_frame = 0;

    std::atomic<double> m_gain{ 1.0 };
    std::atomic<double> m_bassBoost{ 1.0 };
    std::atomic<double> m_smoothing{ 0.72 };
};


// ============================================================
// MAIN
// ============================================================

int main(int argc, char *argv[])
{
    // The native Windows style ignores custom backgrounds/handles - use Basic.
    QQuickStyle::setStyle(QStringLiteral("Basic"));

    QGuiApplication app(argc, argv);
    app.setOrganizationName(QStringLiteral("Aura"));
    app.setApplicationName(QStringLiteral("Aura"));

    auto artStore = std::make_shared<ArtStore>();

    Player player(artStore);
    Viz viz;

    QQmlApplicationEngine engine;
    engine.addImageProvider(QStringLiteral("art"), new ArtProvider(artStore));

    engine.rootContext()->setContextProperty(QStringLiteral("player"), &player);
    engine.rootContext()->setContextProperty(QStringLiteral("viz"), &viz);

    engine.loadFromModule("Aura", "Main");

    if (engine.rootObjects().isEmpty())
        return 1;

    return app.exec();
}

#include "main.moc"
