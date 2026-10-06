#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QDesktopServices>
#include <QTimer>
#include <QVariantList>
#include <QUrl>
#include <QString>
#include <QObject>
#include <QDebug>

#include <cmath>
#include <algorithm>
#include <vector>
#include <complex>

#ifdef _WIN32

#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <avrt.h>
#include <ksmedia.h>

#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Media.Control.h>

#pragma comment(lib, "windowsapp.lib")
#pragma comment(lib, "avrt.lib")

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

            const int64_t ticks =
                static_cast<int64_t>(
                    milliseconds
                ) * 10000;

            m_session.TryChangePlaybackPositionAsync(
                ticks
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

            m_timer.start(150);

            poll();
        }
        catch (const winrt::hresult_error &e) {

            qDebug()
                << "Aura media error:"
                << QString::fromWCharArray(
                       e.message().c_str()
                   );

            qDebug()
                << "HRESULT:"
                << Qt::hex
                << static_cast<unsigned long>(
                       e.code().value
                   );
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

                    QString sourceName =
                        QString::fromStdWString(
                            std::wstring(
                                source.c_str()
                            )
                        );

                    if (
                        sourceName.contains(
                            "Spotify",
                            Qt::CaseInsensitive
                        )
                    ) {

                        spotify =
                            session;

                        break;
                    }

                }
                catch (...) {}
            }

            if (spotify)
                m_session = spotify;
            else
                m_session = fallback;

            if (!m_session) {

                m_connected = false;
                m_playing = false;

                m_title.clear();
                m_artist.clear();

                m_position = 0;
                m_length = 0;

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
        catch (...) {

            m_connected = false;
        }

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
// AUDIO VISUALIZER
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
        for (int i = 0; i < 48; ++i)
            m_bars.append(0.0);

#ifdef _WIN32
        QTimer::singleShot(
            1300,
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

        m_timer.start(25);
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
                5.0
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
                5.0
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
                4.0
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

#ifdef _WIN32

    bool initializeAudio()
    {
        HRESULT hr =
            CoCreateInstance(
                __uuidof(MMDeviceEnumerator),
                nullptr,
                CLSCTX_ALL,
                IID_PPV_ARGS(
                    &m_deviceEnumerator
                )
            );

        if (FAILED(hr))
            return false;

        hr =
            m_deviceEnumerator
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
                    &m_audioClient
                )
            );

        if (FAILED(hr))
            return false;

        hr =
            m_audioClient->GetMixFormat(
                &m_format
            );

        if (FAILED(hr))
            return false;

        REFERENCE_TIME buffer =
            10000000;

        hr =
            m_audioClient->Initialize(
                AUDCLNT_SHAREMODE_SHARED,
                AUDCLNT_STREAMFLAGS_LOOPBACK,
                buffer,
                0,
                m_format,
                nullptr
            );

        if (FAILED(hr))
            return false;

        hr =
            m_audioClient->GetService(
                __uuidof(IAudioCaptureClient),
                reinterpret_cast<void **>(
                    &m_captureClient
                )
            );

        if (FAILED(hr))
            return false;

        hr =
            m_audioClient->Start();

        if (FAILED(hr))
            return false;

        m_audioReady = true;

        qDebug()
            << "Aura: WASAPI visualizer active.";

        return true;
    }

    void shutdownAudio()
    {
        if (m_audioClient)
            m_audioClient->Stop();

        if (m_captureClient) {
            m_captureClient->Release();
            m_captureClient = nullptr;
        }

        if (m_audioClient) {
            m_audioClient->Release();
            m_audioClient = nullptr;
        }

        if (m_device) {
            m_device->Release();
            m_device = nullptr;
        }

        if (m_deviceEnumerator) {
            m_deviceEnumerator->Release();
            m_deviceEnumerator = nullptr;
        }

        if (m_format) {
            CoTaskMemFree(m_format);
            m_format = nullptr;
        }
    }

    bool formatIsFloat() const
    {
        if (!m_format)
            return false;

        if (
            m_format->wFormatTag ==
            WAVE_FORMAT_IEEE_FLOAT
        ) {
            return true;
        }

        if (
            m_format->wFormatTag ==
            WAVE_FORMAT_EXTENSIBLE
        ) {

            auto *ext =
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

    void collectAudio()
    {
        if (
            !m_audioReady ||
            !m_captureClient
        ) {
            return;
        }

        UINT32 packetLength = 0;

        if (
            FAILED(
                m_captureClient
                    ->GetNextPacketSize(
                        &packetLength
                    )
            )
        ) {
            return;
        }

        const int channels =
            std::max(
                1,
                static_cast<int>(
                    m_format->nChannels
                )
            );

        const bool isFloat =
            formatIsFloat();

        const int bits =
            m_format->wBitsPerSample;

        while (packetLength > 0) {

            BYTE *data = nullptr;
            UINT32 frames = 0;
            DWORD flags = 0;

            HRESULT hr =
                m_captureClient->GetBuffer(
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
                ) {
                    m_samples.push_back(0.0f);
                }

            }
            else if (isFloat) {

                const float *samples =
                    reinterpret_cast<
                        const float *
                    >(data);

                for (
                    UINT32 i = 0;
                    i < frames;
                    ++i
                ) {

                    double sum = 0.0;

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
                        static_cast<float>(
                            sum / channels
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

                    double sum = 0.0;

                    for (
                        int c = 0;
                        c < channels;
                        ++c
                    ) {

                        sum +=
                            samples[
                                i * channels + c
                            ] /
                            32768.0;
                    }

                    m_samples.push_back(
                        static_cast<float>(
                            sum / channels
                        )
                    );
                }

            }
            else {

                const int32_t *samples =
                    reinterpret_cast<
                        const int32_t *
                    >(data);

                for (
                    UINT32 i = 0;
                    i < frames;
                    ++i
                ) {

                    double sum = 0.0;

                    for (
                        int c = 0;
                        c < channels;
                        ++c
                    ) {

                        sum +=
                            samples[
                                i * channels + c
                            ] /
                            2147483648.0;
                    }

                    m_samples.push_back(
                        static_cast<float>(
                            sum / channels
                        )
                    );
                }
            }

            m_captureClient
                ->ReleaseBuffer(
                    frames
                );

            if (
                FAILED(
                    m_captureClient
                        ->GetNextPacketSize(
                            &packetLength
                        )
                )
            ) {
                break;
            }
        }

        constexpr size_t maxSamples =
            8192;

        if (
            m_samples.size() >
            maxSamples
        ) {

            m_samples.erase(
                m_samples.begin(),
                m_samples.end() -
                maxSamples
            );
        }
    }

    void calculateFFT()
    {
        constexpr int N = 2048;

        constexpr double PI =
            3.14159265358979323846;

        if (
            m_samples.size() <
            static_cast<size_t>(N)
        ) {
            return;
        }

        std::vector<
            std::complex<double>
        > data(N);

        const size_t start =
            m_samples.size() - N;

        for (
            int i = 0;
            i < N;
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
                        (N - 1)
                    )
                );

            data[i] =
                m_samples[
                    start + i
                ] *
                window;
        }

        for (
            int i = 1,
            j = 0;
            i < N;
            ++i
        ) {

            int bit =
                N >> 1;

            while (j & bit) {

                j ^= bit;

                bit >>= 1;
            }

            j ^= bit;

            if (i < j)
                std::swap(
                    data[i],
                    data[j]
                );
        }

        for (
            int len = 2;
            len <= N;
            len <<= 1
        ) {

            const double angle =
                -2.0 *
                PI /
                len;

            const std::complex<double>
                wlen(
                    std::cos(angle),
                    std::sin(angle)
                );

            for (
                int i = 0;
                i < N;
                i += len
            ) {

                std::complex<double> w(
                    1.0,
                    0.0
                );

                for (
                    int j = 0;
                    j < len / 2;
                    ++j
                ) {

                    const auto u =
                        data[i + j];

                    const auto v =
                        data[
                            i +
                            j +
                            len / 2
                        ] * w;

                    data[i + j] =
                        u + v;

                    data[
                        i +
                        j +
                        len / 2
                    ] =
                        u - v;

                    w *= wlen;
                }
            }
        }

        const double sampleRate =
            m_format
            ? static_cast<double>(
                  m_format->nSamplesPerSec
              )
            : 48000.0;

        double totalEnergy = 0.0;

        for (
            int bar = 0;
            bar < 48;
            ++bar
        ) {

            const double x0 =
                static_cast<double>(bar) /
                48.0;

            const double x1 =
                static_cast<double>(bar + 1) /
                48.0;

            const double lowFreq =
                30.0 *
                std::pow(
                    16000.0 / 30.0,
                    x0
                );

            const double highFreq =
                30.0 *
                std::pow(
                    16000.0 / 30.0,
                    x1
                );

            int lowBin =
                std::max(
                    1,
                    static_cast<int>(
                        lowFreq *
                        N /
                        sampleRate
                    )
                );

            int highBin =
                std::min(
                    N / 2 - 1,
                    static_cast<int>(
                        highFreq *
                        N /
                        sampleRate
                    )
                );

            highBin =
                std::max(
                    highBin,
                    lowBin + 1
                );

            double sum = 0.0;
            int amount = 0;

            for (
                int b = lowBin;
                b <= highBin;
                ++b
            ) {

                sum +=
                    std::abs(
                        data[b]
                    );

                ++amount;
            }

            double magnitude =
                amount
                ? sum / amount
                : 0.0;

            double value =
                std::log1p(
                    magnitude *
                    1800.0
                );

            value *=
                m_gain *
                m_sensitivity;

            if (bar < 10) {

                const double bass =
                    1.0 -
                    static_cast<double>(bar) /
                    10.0;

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

            totalEnergy += value;

            const double old =
                m_bars[
                    bar
                ].toDouble();

            if (value > old) {

                m_bars[
                    bar
                ] =
                    old * 0.18 +
                    value * 0.82;

            }
            else {

                m_bars[
                    bar
                ] =
                    old * m_smoothing +
                    value *
                    (
                        1.0 -
                        m_smoothing
                    );
            }
        }

        m_energy =
            std::clamp(
                totalEnergy / 48.0,
                0.0,
                1.0
            );
    }

#endif

    void update()
    {
#ifdef _WIN32

        if (m_audioReady) {

            collectAudio();

            calculateFFT();

        }
        else {

            m_phase += 0.16;

            for (
                int i = 0;
                i < 48;
                ++i
            ) {

                const double wave =
                    (
                        std::sin(
                            m_phase * 2.0 +
                            i * 0.55
                        ) + 1.0
                    ) * 0.18;

                m_bars[i] =
                    m_bars[i].toDouble() *
                    0.75 +
                    wave * 0.25;
            }

            m_energy = 0.25;
        }

#endif

        emit barsChanged();
    }

    QTimer m_timer;

    QVariantList m_bars;

    double m_phase = 0.0;
    double m_energy = 0.0;

    double m_gain = 2.3;
    double m_sensitivity = 2.0;
    double m_bassBoost = 1.8;
    double m_smoothing = 0.78;

#ifdef _WIN32

    IMMDeviceEnumerator *
        m_deviceEnumerator = nullptr;

    IMMDevice *
        m_device = nullptr;

    IAudioClient *
        m_audioClient = nullptr;

    IAudioCaptureClient *
        m_captureClient = nullptr;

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

    engine.rootContext()->setContextProperty(
        "player",
        &player
    );

    engine.rootContext()->setContextProperty(
        "viz",
        &viz
    );

    engine.rootContext()->setContextProperty(
        "auth",
        &auth
    );

    engine.loadFromModule(
        "Aura",
        "Main"
    );

    if (
        engine.rootObjects().isEmpty()
    ) {
        return 1;
    }

    return app.exec();
}


#include "main.moc"
