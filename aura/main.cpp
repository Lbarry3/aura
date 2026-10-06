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

#ifdef _WIN32
#include <windows.h>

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
    Q_PROPERTY(QString artUrl READ artUrl NOTIFY updated)
    Q_PROPERTY(QString trackId READ trackId NOTIFY updated)
    Q_PROPERTY(qint64 length READ length NOTIFY updated)
    Q_PROPERTY(qint64 position READ position NOTIFY updated)

public:

    explicit Player(QObject *parent = nullptr)
        : QObject(parent)
    {
#ifdef _WIN32
        // Delay Windows Runtime initialization until Qt's
        // event loop has started.
        QTimer::singleShot(
            1000,
            this,
            &Player::initialize
        );
#endif
    }


    ~Player()
    {
#ifdef _WIN32
        if (m_initialized) {
            try {
                winrt::uninit_apartment();
            }
            catch (...) {
            }
        }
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


    QString artUrl() const
    {
        return m_artUrl;
    }


    QString trackId() const
    {
        return m_trackId;
    }


    qint64 length() const
    {
        return m_length;
    }


    qint64 position() const
    {
        return m_position;
    }


    // --------------------------------------------------------
    // PLAY / PAUSE
    // --------------------------------------------------------

    Q_INVOKABLE void playPause()
    {
#ifdef _WIN32
        try {
            if (m_session) {
                m_session.TryTogglePlayPauseAsync();
            }
        }
        catch (...) {
        }
#endif
    }


    // --------------------------------------------------------
    // NEXT
    // --------------------------------------------------------

    Q_INVOKABLE void next()
    {
#ifdef _WIN32
        try {
            if (m_session) {
                m_session.TrySkipNextAsync();
            }
        }
        catch (...) {
        }
#endif
    }


    // --------------------------------------------------------
    // PREVIOUS
    // --------------------------------------------------------

    Q_INVOKABLE void previous()
    {
#ifdef _WIN32
        try {
            if (m_session) {
                m_session.TrySkipPreviousAsync();
            }
        }
        catch (...) {
        }
#endif
    }


    // --------------------------------------------------------
    // SEEK
    // --------------------------------------------------------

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
        catch (...) {
        }
#endif
    }


    // --------------------------------------------------------
    // OPEN URI
    // --------------------------------------------------------

    Q_INVOKABLE void openUri(
        const QString &uri
    )
    {
        QDesktopServices::openUrl(
            QUrl(uri)
        );
    }


signals:

    void updated();


private:

#ifdef _WIN32

    // ========================================================
    // INITIALIZE WINDOWS MEDIA SESSION
    // ========================================================

    void initialize()
    {
        qDebug()
            << "========================================";

        qDebug()
            << "Aura: Initializing Windows media system...";

        qDebug()
            << "========================================";


        try {

            winrt::init_apartment(
                winrt::apartment_type::multi_threaded
            );

            m_initialized = true;


            qDebug()
                << "Aura: WinRT initialized.";


            m_manager =
                winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSessionManager::
                RequestAsync().get();


            qDebug()
                << "Aura: Media session manager obtained.";


            connect(
                &m_timer,
                &QTimer::timeout,
                this,
                &Player::poll
            );


            m_timer.start(500);


            // Run immediately rather than waiting for the
            // first timer tick.
            poll();

        }
        catch (
            const winrt::hresult_error &e
        ) {

            qDebug()
                << "Aura: WINRT INITIALIZATION ERROR:";


            qDebug()
                << QString::fromWCharArray(
                    e.message().c_str()
                );


            qDebug()
                << "Aura: HRESULT:"
                << Qt::hex
                << static_cast<unsigned long>(
                    e.code().value
                );


            m_connected = false;

            emit updated();

        }
        catch (...) {

            qDebug()
                << "Aura: UNKNOWN INITIALIZATION ERROR.";


            m_connected = false;

            emit updated();
        }
    }


    // ========================================================
    // POLL WINDOWS MEDIA SESSIONS
    // ========================================================

    void poll()
    {
        try {

            if (!m_manager) {

                qDebug()
                    << "Aura: No media session manager.";

                m_connected = false;

                emit updated();

                return;
            }


            auto sessions =
                m_manager.GetSessions();


            const uint32_t count =
                sessions.Size();


            qDebug()
                << "Aura: Windows media sessions:"
                << count;


            winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSession
                spotifySession{ nullptr };


            winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSession
                firstSession{ nullptr };


            // ------------------------------------------------
            // Examine every Windows media session.
            // ------------------------------------------------

            for (
                uint32_t i = 0;
                i < count;
                ++i
            ) {

                auto session =
                    sessions.GetAt(i);


                if (!firstSession) {
                    firstSession = session;
                }


                QString sourceName;


                try {

                    auto source =
                        session.SourceAppUserModelId();


                    sourceName =
                        QString::fromStdWString(
                            std::wstring(
                                source.c_str()
                            )
                        );

                }
                catch (...) {

                    sourceName =
                        QStringLiteral(
                            "<unable to read source>"
                        );
                }


                qDebug()
                    << "Aura: Session"
                    << i
                    << "Source:"
                    << sourceName;


                // Spotify normally contains "Spotify" in
                // its AppUserModelId.
                if (
                    sourceName.contains(
                        QStringLiteral("Spotify"),
                        Qt::CaseInsensitive
                    )
                ) {

                    qDebug()
                        << "Aura: *** SPOTIFY SESSION FOUND ***";


                    spotifySession =
                        session;


                    break;
                }
            }


            // ------------------------------------------------
            // Choose Spotify session.
            // ------------------------------------------------

            if (spotifySession) {

                m_session =
                    spotifySession;


                qDebug()
                    << "Aura: Using Spotify session.";

            }
            else if (firstSession) {

                // Fallback to the first Windows media session.
                // This helps diagnose cases where Spotify's
                // AppUserModelId is unusual.
                m_session =
                    firstSession;


                qDebug()
                    << "Aura: Spotify not found."
                    << "Using first available session.";

            }
            else {

                m_session = nullptr;


                qDebug()
                    << "Aura: NO MEDIA SESSIONS FOUND.";
            }


            // ------------------------------------------------
            // No session
            // ------------------------------------------------

            if (!m_session) {

                m_connected = false;

                m_playing = false;

                m_title.clear();
                m_artist.clear();
                m_artUrl.clear();
                m_trackId.clear();

                m_position = 0;
                m_length = 0;


                emit updated();

                return;
            }


            // ------------------------------------------------
            // Media properties
            // ------------------------------------------------

            auto properties =
                m_session
                    .TryGetMediaPropertiesAsync()
                    .get();


            if (properties) {

                m_title =
                    QString::fromStdWString(
                        std::wstring(
                            properties
                                .Title()
                                .c_str()
                        )
                    );


                m_artist =
                    QString::fromStdWString(
                        std::wstring(
                            properties
                                .Artist()
                                .c_str()
                        )
                    );


                qDebug()
                    << "Aura: Track:"
                    << m_title
                    << "-"
                    << m_artist;

            }
            else {

                qDebug()
                    << "Aura: Could not get media properties.";

                m_title.clear();
                m_artist.clear();
            }


            // ------------------------------------------------
            // Playback state
            // ------------------------------------------------

            auto playback =
                m_session.GetPlaybackInfo();


            if (playback) {

                m_playing =
                    playback.PlaybackStatus() ==
                    winrt::Windows::Media::Control::
                    GlobalSystemMediaTransportControlsSessionPlaybackStatus::
                    Playing;


                qDebug()
                    << "Aura: Playing:"
                    << m_playing;

            }
            else {

                m_playing = false;
            }


            // ------------------------------------------------
            // Track ID
            // ------------------------------------------------

            m_trackId =
                m_title +
                QStringLiteral("|") +
                m_artist;


            // ------------------------------------------------
            // Timeline
            // ------------------------------------------------

            auto timeline =
                m_session.GetTimelineProperties();


            m_position =
                timeline.Position().count()
                / 10000;


            m_length =
                timeline.EndTime().count()
                / 10000;


            // Windows media sessions don't provide a normal
            // Spotify artwork URL through this API.
            m_artUrl.clear();


            m_connected = true;

        }
        catch (
            const winrt::hresult_error &e
        ) {

            qDebug()
                << "Aura: WINRT POLL ERROR:";


            qDebug()
                << QString::fromWCharArray(
                    e.message().c_str()
                );


            qDebug()
                << "Aura: HRESULT:"
                << Qt::hex
                << static_cast<unsigned long>(
                    e.code().value
                );


            m_connected = false;

        }
        catch (...) {

            qDebug()
                << "Aura: UNKNOWN POLLING ERROR.";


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


    bool m_initialized = false;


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
        double decay
        READ decay
        WRITE setDecay
        NOTIFY settingsChanged
    )


public:

    explicit Viz(QObject *parent = nullptr)
        : QObject(parent)
    {

        for (int i = 0; i < 48; ++i) {
            m_bars.append(0.0);
        }


        connect(
            &m_timer,
            &QTimer::timeout,
            this,
            &Viz::update
        );


        m_timer.start(33);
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
        if (
            qFuzzyCompare(
                m_gain,
                value
            )
        ) {
            return;
        }


        m_gain = value;

        emit settingsChanged();
    }


    double decay() const
    {
        return m_decay;
    }


    void setDecay(double value)
    {
        if (
            qFuzzyCompare(
                m_decay,
                value
            )
        ) {
            return;
        }


        m_decay = value;

        emit settingsChanged();
    }


signals:

    void barsChanged();

    void settingsChanged();


private:

    void update()
    {
        m_phase += 0.12;


        for (
            int i = 0;
            i < m_bars.size();
            ++i
        ) {

            double wave =
                (
                    std::sin(
                        m_phase +
                        static_cast<double>(i) * 0.42
                    )
                    + 1.0
                )
                / 2.0;


            double target =
                wave *
                0.8 *
                m_gain;


            double current =
                m_bars[i].toDouble();


            double smoothing =
                std::clamp(
                    m_decay,
                    0.0,
                    0.99
                );


            double value =
                current *
                    smoothing
                +
                target *
                    (1.0 - smoothing);


            value =
                std::clamp(
                    value,
                    0.0,
                    1.0
                );


            m_bars[i] = value;
        }


        emit barsChanged();
    }


private:

    QTimer m_timer;

    QVariantList m_bars;

    double m_phase = 0.0;

    double m_gain = 1.6;

    double m_decay = 0.85;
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
