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
#include <memory>

#ifdef _WIN32

#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <avrt.h>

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
    Q_PROPERTY(QString artUrl READ artUrl NOTIFY updated)
    Q_PROPERTY(QString trackId READ trackId NOTIFY updated)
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

    ~Player() = default;

    bool connected() const { return m_connected; }
    bool playing() const { return m_playing; }
    QString title() const { return m_title; }
    QString artist() const { return m_artist; }
    QString artUrl() const { return m_artUrl; }
    QString trackId() const { return m_trackId; }
    qint64 length() const { return m_length; }
    qint64 position() const { return m_position; }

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
                static_cast<int64_t>(milliseconds) * 10000;

            m_session.TryChangePlaybackPositionAsync(ticks);
        }
        catch (...) {}
#endif
    }

    Q_INVOKABLE void openUri(const QString &uri)
    {
        QDesktopServices::openUrl(QUrl(uri));
    }

signals:

    void updated();

private:

#ifdef _WIN32

    void initialize()
    {
        qDebug() << "Aura: Initializing Windows media system...";

        try {

            m_manager =
                winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSessionManager::
                RequestAsync().get();

            if (!m_manager) {
                emit updated();
                return;
            }

            connect(
                &m_timer,
                &QTimer::timeout,
                this,
                &Player::poll
            );

            m_timer.start(250);

            poll();

        }
        catch (const winrt::hresult_error &e) {

            qDebug()
                << "Aura: WINRT ERROR:"
                << QString::fromWCharArray(e.message().c_str());

            qDebug()
                << "HRESULT:"
                << Qt::hex
                << static_cast<unsigned long>(e.code().value);

            emit updated();

        }
        catch (...) {

            qDebug()
                << "Aura: Unknown Windows media error.";

            emit updated();
        }
    }

    void poll()
    {
        try {

            if (!m_manager) {
                m_connected = false;
                emit updated();
                return;
            }

            auto sessions = m_manager.GetSessions();

            const uint32_t count = sessions.Size();

            winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSession
                spotifySession{ nullptr };

            winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSession
                fallbackSession{ nullptr };

            for (
                uint32_t i = 0;
                i < count;
                ++i
            ) {

                auto session = sessions.GetAt(i);

                if (!fallbackSession)
                    fallbackSession = session;

                try {

                    auto source =
                        session.SourceAppUserModelId();

                    QString sourceName =
                        QString::fromStdWString(
                            std::wstring(source.c_str())
                        );

                    if (
                        sourceName.contains(
                            QStringLiteral("Spotify"),
                            Qt::CaseInsensitive
                        )
                    ) {
                        spotifySession = session;
                        break;
                    }

                }
                catch (...) {}
            }

            if (spotifySession)
                m_session = spotifySession;
            else
                m_session = fallbackSession;

            if (!m_session) {

                m_connected = false;
                m_playing = false;

                m_title.clear();
                m_artist.clear();
                m_trackId.clear();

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

            if (playback) {

                m_playing =
                    playback.PlaybackStatus() ==
                    winrt::Windows::Media::Control::
                    GlobalSystemMediaTransportControlsSessionPlaybackStatus::
                    Playing;
            }
            else {
                m_playing = false;
            }

            m_trackId =
                m_title +
                QStringLiteral("|") +
                m_artist;

            auto timeline =
                m_session.GetTimelineProperties();

            m_position =
                timeline.Position().count() / 10000;

            m_length =
                timeline.EndTime().count() / 10000;

            m_connected = !m_title.isEmpty();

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

#else

    QTimer m_timer;

#endif

    bool m_connected = false;
    bool m_playing = false;

    QString m_title;
    QString m_artist;
    QString m_artUrl;
    QString m_trackId;

    qint64 m_position = 0;
    qint64 m_length = 0;
};


// ============================================================
// REAL AUDIO VISUALIZER
// Windows WASAPI LOOPBACK + FFT
// ============================================================

class Viz : public QObject
{
    Q_OBJECT

    Q_PROPERTY(QVariantList bars READ bars NOTIFY barsChanged)

    Q_PROPERTY(
        double gain
        READ gain
        WRITE setGain
        NOTIFY settingsChanged
    )

    Q_PROPERTY(
        double decay
        READ decay
        WRITE setDecay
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

public:

    explicit Viz(QObject *parent = nullptr)
        : QObject(parent)
    {
        for (int i = 0; i < 64; ++i)
            m_bars.append(0.0);

#ifdef _WIN32
        QTimer::singleShot(
            1200,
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

        m_timer.start(30);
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
        if (qFuzzyCompare(m_gain, value))
            return;

        m_gain = value;
        emit settingsChanged();
    }

    double decay() const
    {
        return m_decay;
    }

    void setDecay(double value)
    {
        if (qFuzzyCompare(m_decay, value))
            return;

        m_decay = value;
        emit settingsChanged();
    }

    double sensitivity() const
    {
        return m_sensitivity;
    }

    void setSensitivity(double value)
    {
        if (qFuzzyCompare(m_sensitivity, value))
            return;

        m_sensitivity = value;
        emit settingsChanged();
    }

    double bassBoost() const
    {
        return m_bassBoost;
    }

    void setBassBoost(double value)
    {
        if (qFuzzyCompare(m_bassBoost, value))
            return;

        m_bassBoost = value;
        emit settingsChanged();
    }

signals:

    void barsChanged();
    void settingsChanged();

private:

#ifdef _WIN32

    bool initializeAudio()
    {
        qDebug()
            << "Aura: Initializing WASAPI visualizer...";

        HRESULT hr =
            CoCreateInstance(
                __uuidof(MMDeviceEnumerator),
                nullptr,
                CLSCTX_ALL,
                IID_PPV_ARGS(&m_deviceEnumerator)
            );

        if (FAILED(hr)) {
            qDebug()
                << "Aura: Failed to create audio enumerator:"
                << Qt::hex << hr;
            return false;
        }

        hr =
            m_deviceEnumerator->GetDefaultAudioEndpoint(
                eRender,
                eConsole,
                &m_device
            );

        if (FAILED(hr)) {
            qDebug()
                << "Aura: Failed to get default audio device:"
                << Qt::hex << hr;
            return false;
        }

        hr =
            m_device->Activate(
                __uuidof(IAudioClient),
                CLSCTX_ALL,
                nullptr,
                reinterpret_cast<void **>(&m_audioClient)
            );

        if (FAILED(hr)) {
            qDebug()
                << "Aura: Failed to activate audio client:"
                << Qt::hex << hr;
            return false;
        }

        hr =
            m_audioClient->GetMixFormat(
                &m_format
            );

        if (FAILED(hr)) {
            qDebug()
                << "Aura: Failed to get audio format:"
                << Qt::hex << hr;
            return false;
        }

        REFERENCE_TIME bufferDuration =
            10000000;

        hr =
            m_audioClient->Initialize(
                AUDCLNT_SHAREMODE_SHARED,
                AUDCLNT_STREAMFLAGS_LOOPBACK,
                bufferDuration,
                0,
                m_format,
                nullptr
            );

        if (FAILED(hr)) {
            qDebug()
                << "Aura: WASAPI initialization failed:"
                << Qt::hex << hr;
            return false;
        }

        hr =
            m_audioClient->GetService(
                __uuidof(IAudioCaptureClient),
                reinterpret_cast<void **>(&m_captureClient)
            );

        if (FAILED(hr)) {
            qDebug()
                << "Aura: Failed to get capture client:"
                << Qt::hex << hr;
            return false;
        }

        hr =
            m_audioClient->Start();

        if (FAILED(hr)) {
            qDebug()
                << "Aura: Failed to start audio capture:"
                << Qt::hex << hr;
            return false;
        }

        m_audioReady = true;

        qDebug()
            << "Aura: Real audio visualizer ready.";

        return true;
    }


    void shutdownAudio()
    {
        if (m_audioClient) {
            m_audioClient->Stop();
        }

        if (m_format) {
            CoTaskMemFree(m_format);
            m_format = nullptr;
        }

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
    }


    void collectAudio()
    {
        if (!m_audioReady || !m_captureClient)
            return;

        UINT32 packetLength = 0;

        HRESULT hr =
            m_captureClient->GetNextPacketSize(
                &packetLength
            );

        if (FAILED(hr))
            return;

        while (packetLength > 0) {

            BYTE *data = nullptr;
            UINT32 frames = 0;
            DWORD flags = 0;

            hr =
                m_captureClient->GetBuffer(
                    &data,
                    &frames,
                    &flags,
                    nullptr,
                    nullptr
                );

            if (FAILED(hr))
                break;


            const int channels =
                std::max(
                    1,
                    static_cast<int>(
                        m_format->nChannels
                    )
                );


            if (!(flags & AUDCLNT_BUFFERFLAGS_SILENT)) {

                if (
                    m_format->wFormatTag ==
                    WAVE_FORMAT_IEEE_FLOAT
                ) {

                    const float *samples =
                        reinterpret_cast<const float *>(
                            data
                        );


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

                        float mono =
                            static_cast<float>(
                                sum / channels
                            );

                        m_samples.push_back(
                            mono
                        );
                    }
                }
                else {

                    const int16_t *samples =
                        reinterpret_cast<const int16_t *>(
                            data
                        );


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

                        float mono =
                            static_cast<float>(
                                sum / channels
                            );

                        m_samples.push_back(
                            mono
                        );
                    }
                }
            }
            else {

                for (
                    UINT32 i = 0;
                    i < frames;
                    ++i
                ) {
                    m_samples.push_back(0.0f);
                }
            }


            m_captureClient->ReleaseBuffer(
                frames
            );


            hr =
                m_captureClient->GetNextPacketSize(
                    &packetLength
                );

            if (FAILED(hr))
                break;
        }


        const size_t maximumSamples =
            4096;


        if (m_samples.size() > maximumSamples) {

            m_samples.erase(
                m_samples.begin(),
                m_samples.end() -
                maximumSamples
            );
        }
    }


    void calculateFFT()
    {
        constexpr int N = 2048;

        if (
            m_samples.size() <
            static_cast<size_t>(N)
        ) {
            return;
        }


        std::vector<double> magnitudes(
            N / 2,
            0.0
        );


        std::vector<
            std::complex<double>
        > data(N);


        const size_t start =
            m_samples.size() - N;


        for (int i = 0; i < N; ++i) {

            double sample =
                m_samples[
                    start + i
                ];


            // Hann window
            double window =
                0.5 *
                (
                    1.0 -
                    std::cos(
                        2.0 *
                        M_PI *
                        i /
                        (N - 1)
                    )
                );


            data[i] =
                sample * window;
        }


        // Cooley-Tukey FFT

        for (
            int i = 1,
            j = 0;
            i < N;
            ++i
        ) {

            int bit =
                N >> 1;


            for (
                ;
                j & bit;
                bit >>= 1
            ) {
                j ^= bit;
            }


            j ^= bit;


            if (i < j) {
                std::swap(
                    data[i],
                    data[j]
                );
            }
        }


        for (
            int len = 2;
            len <= N;
            len <<= 1
        ) {

            double angle =
                -2.0 *
                M_PI /
                len;


            std::complex<double> wlen(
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

                    auto u =
                        data[i + j];


                    auto v =
                        data[
                            i + j + len / 2
                        ] * w;


                    data[i + j] =
                        u + v;


                    data[
                        i + j + len / 2
                    ] =
                        u - v;


                    w *= wlen;
                }
            }
        }


        for (
            int i = 0;
            i < N / 2;
            ++i
        ) {

            magnitudes[i] =
                std::abs(
                    data[i]
                ) /
                static_cast<double>(N);
        }


        const double sampleRate =
            m_format
                ? static_cast<double>(
                    m_format->nSamplesPerSec
                )
                : 48000.0;


        for (int bar = 0; bar < 64; ++bar) {

            // Logarithmic frequency scale.
            double lowFreq =
                35.0 *
                std::pow(
                    10000.0 / 35.0,
                    static_cast<double>(bar) /
                    64.0
                );


            double highFreq =
                35.0 *
                std::pow(
                    10000.0 / 35.0,
                    static_cast<double>(bar + 1) /
                    64.0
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


            if (highBin <= lowBin)
                highBin = lowBin + 1;


            double sum = 0.0;

            int amount = 0;


            for (
                int b = lowBin;
                b <= highBin;
                ++b
            ) {

                sum += magnitudes[b];

                ++amount;
            }


            double magnitude =
                amount > 0
                ? sum / amount
                : 0.0;


            // Convert to something visually useful.
            double value =
                std::log10(
                    1.0 +
                    magnitude *
                    900.0
                );


            value *=
                m_sensitivity *
                m_gain;


            // Bass boost.
            double bassFactor =
                1.0;


            if (bar < 14) {

                bassFactor +=
                    m_bassBoost *
                    (
                        1.0 -
                        static_cast<double>(bar) /
                        14.0
                    );
            }


            value *= bassFactor;


            value =
                std::clamp(
                    value,
                    0.0,
                    1.0
                );


            double old =
                m_bars[bar].toDouble();


            double smoothing =
                std::clamp(
                    m_decay,
                    0.0,
                    0.99
                );


            // Rise quickly, fall according to decay.
            double result;

            if (value > old) {

                result =
                    old * 0.25 +
                    value * 0.75;

            }
            else {

                result =
                    old * smoothing +
                    value * (1.0 - smoothing);
            }


            m_bars[bar] =
                std::clamp(
                    result,
                    0.0,
                    1.0
                );
        }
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

            // Very subtle fallback animation while audio
            // capture is starting.
            m_phase += 0.08;

            for (int i = 0; i < 64; ++i) {

                double x =
                    static_cast<double>(i) / 64.0;

                double target =
                    (
                        std::sin(
                            m_phase * 1.7 +
                            x * 12.0
                        ) + 1.0
                    ) * 0.12;

                double old =
                    m_bars[i].toDouble();

                m_bars[i] =
                    old * 0.92 +
                    target * 0.08;
            }
        }

#endif

        emit barsChanged();
    }


    QTimer m_timer;

    QVariantList m_bars;

    double m_phase = 0.0;

    double m_gain = 1.5;

    double m_decay = 0.82;

    double m_sensitivity = 1.5;

    double m_bassBoost = 0.7;


#ifdef _WIN32

    IMMDeviceEnumerator *m_deviceEnumerator =
        nullptr;

    IMMDevice *m_device =
        nullptr;

    IAudioClient *m_audioClient =
        nullptr;

    IAudioCaptureClient *m_captureClient =
        nullptr;

    WAVEFORMATEX *m_format =
        nullptr;

    bool m_audioReady = false;

    std::vector<float> m_samples;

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

    Q_PROPERTY(
        QString savedClientId
        READ savedClientId
        CONSTANT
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

    QString savedClientId() const
    {
        return {};
    }

    Q_INVOKABLE void login(
        const QString &
    )
    {
        emit tokenChanged();
    }

    Q_INVOKABLE void logout()
    {
        emit tokenChanged();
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
        QStringLiteral("Aura")
    );

    app.setApplicationName(
        QStringLiteral("Aura")
    );

    Player player;

    Viz viz;

    Auth auth;

    QQmlApplicationEngine engine;

    engine.rootContext()->setContextProperty(
        QStringLiteral("player"),
        &player
    );

    engine.rootContext()->setContextProperty(
        QStringLiteral("viz"),
        &viz
    );

    engine.rootContext()->setContextProperty(
        QStringLiteral("auth"),
        &auth
    );

    engine.loadFromModule(
        QStringLiteral("Aura"),
        QStringLiteral("Main")
    );

    if (
        engine.rootObjects().isEmpty()
    ) {
        return 1;
    }

    return app.exec();
}


#include "main.moc"
