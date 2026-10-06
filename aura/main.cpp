#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QTimer>
#include <QVariantList>
#include <QString>
#include <QObject>
#include <QDebug>

#include <algorithm>
#include <cmath>
#include <complex>
#include <vector>

#ifdef _WIN32

#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <ksmedia.h>

#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Media.Control.h>

#pragma comment(lib, "windowsapp.lib")

#endif


// ============================================================
// PLAYER
// ============================================================

class Player : public QObject
{
    Q_OBJECT

    Q_PROPERTY(bool connected READ connected NOTIFY updated)
    Q_PROPERTY(bool playing READ playing NOTIFY updated)
    Q_PROPERTY(QString title READ title NOTIFY updated)
    Q_PROPERTY(QString artist READ artist NOTIFY updated)
    Q_PROPERTY(qint64 length READ length NOTIFY updated)
    Q_PROPERTY(qint64 position READ position NOTIFY updated)

public:

    explicit Player(QObject *parent = nullptr)
        : QObject(parent)
    {
#ifdef _WIN32
        QTimer::singleShot(
            1000,
            this,
            &Player::initialize
        );
#endif
    }

    bool connected() const
    {
        return m_connected;
    }

    bool playing() const
    {
        return m_playing;
    }

    QString title() const
    {
        return m_title;
    }

    QString artist() const
    {
        return m_artist;
    }

    qint64 length() const
    {
        return m_length;
    }

    qint64 position() const
    {
        return m_position;
    }

    Q_INVOKABLE void playPause()
    {
#ifdef _WIN32
        try {
            if (m_session)
                m_session.TryTogglePlayPauseAsync();
        }
        catch (...) {}
#endif
    }

    Q_INVOKABLE void next()
    {
#ifdef _WIN32
        try {
            if (m_session)
                m_session.TrySkipNextAsync();
        }
        catch (...) {}
#endif
    }

    Q_INVOKABLE void previous()
    {
#ifdef _WIN32
        try {
            if (m_session)
                m_session.TrySkipPreviousAsync();
        }
        catch (...) {}
#endif
    }

    Q_INVOKABLE void seek(qint64 milliseconds)
    {
#ifdef _WIN32
        try {

            if (!m_session)
                return;

            m_session.TryChangePlaybackPositionAsync(
                static_cast<int64_t>(milliseconds) *
                10000
            );
        }
        catch (...) {}
#endif
    }

signals:

    void updated();

private:

#ifdef _WIN32

    void initialize()
    {
        try {

            m_manager =
                winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSessionManager::
                RequestAsync().get();

            if (!m_manager)
                return;

            connect(
                &m_timer,
                &QTimer::timeout,
                this,
                &Player::poll
            );

            m_timer.start(250);

            poll();

        }
        catch (...) {

            qDebug()
                << "Aura: media initialization failed.";
        }
    }

    void poll()
    {
        try {

            if (!m_manager)
                return;

            auto sessions =
                m_manager.GetSessions();

            const uint32_t count =
                sessions.Size();

            winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSession
                spotify{ nullptr };

            winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSession
                fallback{ nullptr };

            for (
                uint32_t i = 0;
                i < count;
                ++i
            ) {

                auto session =
                    sessions.GetAt(i);

                if (!fallback)
                    fallback = session;

                try {

                    auto source =
                        session.SourceAppUserModelId();

                    QString name =
                        QString::fromStdWString(
                            std::wstring(
                                source.c_str()
                            )
                        );

                    if (
                        name.contains(
                            "Spotify",
                            Qt::CaseInsensitive
                        )
                    ) {

                        spotify = session;
                        break;
                    }

                }
                catch (...) {}
            }

            m_session =
                spotify
                ? spotify
                : fallback;

            if (!m_session) {

                m_connected = false;
                m_playing = false;

                emit updated();

                return;
            }

            auto properties =
                m_session
                    .TryGetMediaPropertiesAsync()
                    .get();

            if (properties) {

                m_title =
                    QString::fromStdWString(
                        std::wstring(
                            properties.Title().c_str()
                        )
                    );

                m_artist =
                    QString::fromStdWString(
                        std::wstring(
                            properties.Artist().c_str()
                        )
                    );
            }

            auto playback =
                m_session.GetPlaybackInfo();

            m_playing =
                playback &&
                playback.PlaybackStatus() ==
                winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSessionPlaybackStatus::
                Playing;

            auto timeline =
                m_session.GetTimelineProperties();

            m_position =
                timeline.Position().count() / 10000;

            m_length =
                timeline.EndTime().count() / 10000;

            m_connected =
                !m_title.isEmpty();

        }
        catch (...) {}

        emit updated();
    }

    QTimer m_timer;

    winrt::Windows::Media::Control::
        GlobalSystemMediaTransportControlsSessionManager
        m_manager{ nullptr };

    winrt::Windows::Media::Control::
        GlobalSystemMediaTransportControlsSession
        m_session{ nullptr };

#endif

    bool m_connected = false;
    bool m_playing = false;

    QString m_title;
    QString m_artist;

    qint64 m_position = 0;
    qint64 m_length = 0;
};


// ============================================================
// VISUALIZER
// ============================================================

class Viz : public QObject
{
    Q_OBJECT

    Q_PROPERTY(
        QVariantList bars
        READ bars
        NOTIFY barsChanged
    )

    Q_PROPERTY(
        double gain
        READ gain
        WRITE setGain
        NOTIFY settingsChanged
    )

    Q_PROPERTY(
        double sensitivity
        READ sensitivity
        WRITE setSensitivity
        NOTIFY settingsChanged
    )

    Q_PROPERTY(
        double bassBoost
        READ bassBoost
        WRITE setBassBoost
        NOTIFY settingsChanged
    )

    Q_PROPERTY(
        double smoothing
        READ smoothing
        WRITE setSmoothing
        NOTIFY settingsChanged
    )

    Q_PROPERTY(
        double energy
        READ energy
        NOTIFY barsChanged
    )

public:

    explicit Viz(QObject *parent = nullptr)
        : QObject(parent)
    {
        for (int i = 0; i < BAR_COUNT; ++i)
            m_bars.append(0.0);

#ifdef _WIN32

        QTimer::singleShot(
            1500,
            this,
            &Viz::initializeAudio
        );

#endif

        connect(
            &m_timer,
            &QTimer::timeout,
            this,
            &Viz::update
        );

        // 20 FPS is plenty for an audio visualizer.
        m_timer.start(50);
    }

    ~Viz()
    {
#ifdef _WIN32
        shutdownAudio();
#endif
    }

    QVariantList bars() const
    {
        return m_bars;
    }

    double gain() const
    {
        return m_gain;
    }

    void setGain(double value)
    {
        m_gain =
            std::clamp(
                value,
                0.1,
                4.0
            );

        emit settingsChanged();
    }

    double sensitivity() const
    {
        return m_sensitivity;
    }

    void setSensitivity(double value)
    {
        m_sensitivity =
            std::clamp(
                value,
                0.1,
                4.0
            );

        emit settingsChanged();
    }

    double bassBoost() const
    {
        return m_bassBoost;
    }

    void setBassBoost(double value)
    {
        m_bassBoost =
            std::clamp(
                value,
                0.0,
                3.0
            );

        emit settingsChanged();
    }

    double smoothing() const
    {
        return m_smoothing;
    }

    void setSmoothing(double value)
    {
        m_smoothing =
            std::clamp(
                value,
                0.0,
                0.95
            );

        emit settingsChanged();
    }

    double energy() const
    {
        return m_energy;
    }

signals:

    void barsChanged();
    void settingsChanged();

private:

    static constexpr int BAR_COUNT = 24;
    static constexpr int FFT_SIZE = 1024;

#ifdef _WIN32

    bool initializeAudio()
    {
        HRESULT hr =
            CoCreateInstance(
                __uuidof(MMDeviceEnumerator),
                nullptr,
                CLSCTX_ALL,
                IID_PPV_ARGS(
                    &m_enumerator
                )
            );

        if (FAILED(hr))
            return false;

        hr =
            m_enumerator
                ->GetDefaultAudioEndpoint(
                    eRender,
                    eConsole,
                    &m_device
                );

        if (FAILED(hr))
            return false;

        hr =
            m_device->Activate(
                __uuidof(IAudioClient),
                CLSCTX_ALL,
                nullptr,
                reinterpret_cast<void **>(
                    &m_client
                )
            );

        if (FAILED(hr))
            return false;

        hr =
            m_client->GetMixFormat(
                &m_format
            );

        if (FAILED(hr))
            return false;

        hr =
            m_client->Initialize(
                AUDCLNT_SHAREMODE_SHARED,
                AUDCLNT_STREAMFLAGS_LOOPBACK,
                10000000,
                0,
                m_format,
                nullptr
            );

        if (FAILED(hr))
            return false;

        hr =
            m_client->GetService(
                __uuidof(IAudioCaptureClient),
                reinterpret_cast<void **>(
                    &m_capture
                )
            );

        if (FAILED(hr))
            return false;

        hr =
            m_client->Start();

        if (FAILED(hr))
            return false;

        m_audioReady = true;

        qDebug()
            << "Aura: WASAPI audio capture ready.";

        return true;
    }

    void shutdownAudio()
    {
        if (m_client)
            m_client->Stop();

        if (m_capture) {
            m_capture->Release();
            m_capture = nullptr;
        }

        if (m_client) {
            m_client->Release();
            m_client = nullptr;
        }

        if (m_device) {
            m_device->Release();
            m_device = nullptr;
        }

        if (m_enumerator) {
            m_enumerator->Release();
            m_enumerator = nullptr;
        }

        if (m_format) {
            CoTaskMemFree(m_format);
            m_format = nullptr;
        }
    }

    bool isFloatFormat() const
    {
        if (!m_format)
            return false;

        if (
            m_format->wFormatTag ==
            WAVE_FORMAT_IEEE_FLOAT
        )
            return true;

        if (
            m_format->wFormatTag ==
            WAVE_FORMAT_EXTENSIBLE
        ) {

            const auto *ext =
                reinterpret_cast<
                    const WAVEFORMATEXTENSIBLE *
                >(m_format);

            return IsEqualGUID(
                ext->SubFormat,
                KSDATAFORMAT_SUBTYPE_IEEE_FLOAT
            );
        }

        return false;
    }

    void capture()
    {
        if (
            !m_audioReady ||
            !m_capture
        )
            return;

        UINT32 packets = 0;

        if (
            FAILED(
                m_capture->GetNextPacketSize(
                    &packets
                )
            )
        )
            return;

        const int channels =
            std::max(
                1,
                static_cast<int>(
                    m_format->nChannels
                )
            );

        const bool floatFormat =
            isFloatFormat();

        const int bits =
            m_format->wBitsPerSample;

        while (packets > 0) {

            BYTE *data = nullptr;
            UINT32 frames = 0;
            DWORD flags = 0;

            HRESULT hr =
                m_capture->GetBuffer(
                    &data,
                    &frames,
                    &flags,
                    nullptr,
                    nullptr
                );

            if (FAILED(hr))
                break;

            if (
                flags &
                AUDCLNT_BUFFERFLAGS_SILENT
            ) {

                for (
                    UINT32 i = 0;
                    i < frames;
                    ++i
                )
                    m_samples.push_back(0.0f);

            }
            else if (floatFormat) {

                const float *samples =
                    reinterpret_cast<
                        const float *
                    >(data);

                for (
                    UINT32 i = 0;
                    i < frames;
                    ++i
                ) {

                    float sum = 0.0f;

                    for (
                        int c = 0;
                        c < channels;
                        ++c
                    ) {

                        sum +=
                            samples[
                                i * channels + c
                            ];
                    }

                    m_samples.push_back(
                        sum /
                        static_cast<float>(
                            channels
                        )
                    );
                }

            }
            else if (bits == 16) {

                const int16_t *samples =
                    reinterpret_cast<
                        const int16_t *
                    >(data);

                for (
                    UINT32 i = 0;
                    i < frames;
                    ++i
                ) {

                    float sum = 0.0f;

                    for (
                        int c = 0;
                        c < channels;
                        ++c
                    ) {

                        sum +=
                            samples[
                                i * channels + c
                            ] /
                            32768.0f;
                    }

                    m_samples.push_back(
                        sum /
                        static_cast<float>(
                            channels
                        )
                    );
                }

            }

            m_capture
                ->ReleaseBuffer(
                    frames
                );

            if (
                FAILED(
                    m_capture
                        ->GetNextPacketSize(
                            &packets
                        )
                )
            )
                break;
        }

        if (
            m_samples.size() >
            4096
        ) {

            m_samples.erase(
                m_samples.begin(),
                m_samples.end() - 4096
            );
        }
    }

    void calculate()
    {
        constexpr double PI =
            3.14159265358979323846;

        if (
            m_samples.size() <
            FFT_SIZE
        )
            return;

        std::complex<double>
            fft[FFT_SIZE];

        const size_t start =
            m_samples.size() -
            FFT_SIZE;

        for (
            int i = 0;
            i < FFT_SIZE;
            ++i
        ) {

            const double window =
                0.5 *
                (
                    1.0 -
                    std::cos(
                        2.0 *
                        PI *
                        i /
                        (FFT_SIZE - 1)
                    )
                );

            fft[i] =
                m_samples[
                    start + i
                ] *
                window;
        }

        // FFT bit reversal.
        for (
            int i = 1,
            j = 0;
            i < FFT_SIZE;
            ++i
        ) {

            int bit =
                FFT_SIZE >> 1;

            while (j & bit) {
                j ^= bit;
                bit >>= 1;
            }

            j ^= bit;

            if (i < j)
                std::swap(
                    fft[i],
                    fft[j]
                );
        }

        // FFT.
        for (
            int length = 2;
            length <= FFT_SIZE;
            length <<= 1
        ) {

            const double angle =
                -2.0 *
                PI /
                length;

            const std::complex<double>
                step(
                    std::cos(angle),
                    std::sin(angle)
                );

            for (
                int i = 0;
                i < FFT_SIZE;
                i += length
            ) {

                std::complex<double> w(
                    1.0,
                    0.0
                );

                for (
                    int j = 0;
                    j < length / 2;
                    ++j
                ) {

                    const auto a =
                        fft[i + j];

                    const auto b =
                        fft[
                            i +
                            j +
                            length / 2
                        ] * w;

                    fft[i + j] =
                        a + b;

                    fft[
                        i +
                        j +
                        length / 2
                    ] =
                        a - b;

                    w *= step;
                }
            }
        }

        const double rate =
            m_format
            ? m_format->nSamplesPerSec
            : 48000.0;

        double energy = 0.0;

        for (
            int bar = 0;
            bar < BAR_COUNT;
            ++bar
        ) {

            // Logarithmic frequency spacing.
            const double startFreq =
                35.0 *
                std::pow(
                    12000.0 / 35.0,
                    static_cast<double>(bar) /
                    BAR_COUNT
                );

            const double endFreq =
                35.0 *
                std::pow(
                    12000.0 / 35.0,
                    static_cast<double>(bar + 1) /
                    BAR_COUNT
                );

            int low =
                std::max(
                    1,
                    static_cast<int>(
                        startFreq *
                        FFT_SIZE /
                        rate
                    )
                );

            int high =
                std::min(
                    FFT_SIZE / 2 - 1,
                    static_cast<int>(
                        endFreq *
                        FFT_SIZE /
                        rate
                    )
                );

            high =
                std::max(
                    high,
                    low + 1
                );

            double total = 0.0;
            int count = 0;

            for (
                int i = low;
                i <= high;
                ++i
            ) {

                total +=
                    std::abs(
                        fft[i]
                    );

                ++count;
            }

            double magnitude =
                count
                ? total / count
                : 0.0;

            double value =
                std::log1p(
                    magnitude *
                    1200.0
                );

            value *=
                m_gain *
                m_sensitivity;

            if (bar < 7) {

                const double bass =
                    1.0 -
                    static_cast<double>(bar) /
                    7.0;

                value *=
                    1.0 +
                    m_bassBoost *
                    bass;
            }

            value =
                std::clamp(
                    value,
                    0.0,
                    1.0
                );

            energy += value;

            const double old =
                m_bars[
                    bar
                ].toDouble();

            double result;

            if (value > old) {

                // Fast attack.
                result =
                    old * 0.15 +
                    value * 0.85;

            }
            else {

                // Controlled fall.
                result =
                    old * m_smoothing +
                    value *
                    (1.0 - m_smoothing);
            }

            m_bars[
                bar
            ] = result;
        }

        m_energy =
            std::clamp(
                energy /
                BAR_COUNT,
                0.0,
                1.0
            );
    }

#endif

    void update()
    {
#ifdef _WIN32

        if (m_audioReady) {

            capture();

            calculate();

        }

#endif

        emit barsChanged();
    }

    QTimer m_timer;

    QVariantList m_bars;

    double m_gain = 1.8;
    double m_sensitivity = 1.8;
    double m_bassBoost = 1.4;
    double m_smoothing = 0.70;

    double m_energy = 0.0;

#ifdef _WIN32

    IMMDeviceEnumerator *
        m_enumerator = nullptr;

    IMMDevice *
        m_device = nullptr;

    IAudioClient *
        m_client = nullptr;

    IAudioCaptureClient *
        m_capture = nullptr;

    WAVEFORMATEX *
        m_format = nullptr;

    bool m_audioReady = false;

    std::vector<float>
        m_samples;

#endif
};


// ============================================================
// AUTH
// ============================================================

class Auth : public QObject
{
    Q_OBJECT

    Q_PROPERTY(
        QString token
        READ token
        NOTIFY tokenChanged
    )

public:

    explicit Auth(QObject *parent = nullptr)
        : QObject(parent)
    {
    }

    QString token() const
    {
        return {};
    }

signals:

    void tokenChanged();
};


// ============================================================
// MAIN
// ============================================================

int main(
    int argc,
    char *argv[]
)
{
    QGuiApplication app(
        argc,
        argv
    );

    app.setOrganizationName(
        "Aura"
    );

    app.setApplicationName(
        "Aura"
    );

    Player player;
    Viz viz;
    Auth auth;

    QQmlApplicationEngine engine;

    engine.rootContext()
        ->setContextProperty(
            "player",
            &player
        );

    engine.rootContext()
        ->setContextProperty(
            "viz",
            &viz
        );

    engine.rootContext()
        ->setContextProperty(
            "auth",
            &auth
        );

    engine.loadFromModule(
        "Aura",
        "Main"
    );

    if (
        engine.rootObjects().isEmpty()
    )
        return 1;

    return app.exec();
}


#include "main.moc"
