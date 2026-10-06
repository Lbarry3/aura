#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QDesktopServices>
#include <QSettings>
#include <QTimer>
#include <QVariantList>
#include <QUrl>

#include <algorithm>
#include <cmath>
#include <string>

#ifdef _WIN32
#include <windows.h>
#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.Control.h>

#pragma comment(lib, "windowsapp.lib")
#endif


#ifdef _WIN32

class Player : public QObject
{
    Q_OBJECT

    Q_PROPERTY(bool connected MEMBER m_conn NOTIFY updated)
    Q_PROPERTY(bool playing MEMBER m_play NOTIFY updated)
    Q_PROPERTY(QString title MEMBER m_title NOTIFY updated)
    Q_PROPERTY(QString artist MEMBER m_artist NOTIFY updated)
    Q_PROPERTY(QString artUrl MEMBER m_art NOTIFY updated)
    Q_PROPERTY(QString trackId MEMBER m_tid NOTIFY updated)
    Q_PROPERTY(qint64 length MEMBER m_len NOTIFY updated)
    Q_PROPERTY(qint64 position MEMBER m_pos NOTIFY updated)

public:

    explicit Player(QObject *parent = nullptr)
        : QObject(parent)
    {
        winrt::init_apartment(
            winrt::apartment_type::multi_threaded
        );

        try
        {
            m_mgr =
                winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSessionManager::
                RequestAsync().get();
        }
        catch (...)
        {
            m_mgr = nullptr;
        }

        connect(
            &timer,
            &QTimer::timeout,
            this,
            &Player::poll
        );

        timer.start(500);

        poll();
    }

    ~Player()
    {
        winrt::uninit_apartment();
    }


    // -----------------------------------------------------
    // Playback controls
    // -----------------------------------------------------

    Q_INVOKABLE void playPause()
    {
        try
        {
            if (m_session)
                m_session.TryTogglePlayPauseAsync();
        }
        catch (...)
        {
        }
    }


    Q_INVOKABLE void next()
    {
        try
        {
            if (m_session)
                m_session.TrySkipNextAsync();
        }
        catch (...)
        {
        }
    }


    Q_INVOKABLE void previous()
    {
        try
        {
            if (m_session)
                m_session.TrySkipPreviousAsync();
        }
        catch (...)
        {
        }
    }


    Q_INVOKABLE void seek(qint64 milliseconds)
    {
        try
        {
            if (m_session)
            {
                // Windows Runtime uses 100-nanosecond ticks.
                // 1 millisecond = 10,000 ticks.

                const int64_t ticks =
                    static_cast<int64_t>(milliseconds) * 10000;

                m_session.TryChangePlaybackPositionAsync(ticks);
            }
        }
        catch (...)
        {
        }
    }


    Q_INVOKABLE void openUri(const QString &uri)
    {
        QDesktopServices::openUrl(QUrl(uri));
    }


    // -----------------------------------------------------
    // Spotify / media session polling
    // -----------------------------------------------------

    void poll()
    {
        try
        {
            if (!m_mgr)
            {
                m_conn = false;
                emit updated();
                return;
            }


            auto sessions = m_mgr.GetSessions();

            const uint32_t count = sessions.Size();


            winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSession
                found{ nullptr };


            // -------------------------------------------------
            // Find Spotify.
            //
            // We deliberately use Size()/GetAt() rather than
            // range-for because this is more reliable with the
            // Windows SDK C++/WinRT headers on GitHub Actions.
            // -------------------------------------------------

            for (uint32_t i = 0; i < count; ++i)
            {
                auto session = sessions.GetAt(i);

                auto sourceId =
                    session.SourceAppUserModelId();

                std::wstring source =
                    sourceId.c_str();

                QString sourceName =
                    QString::fromStdWString(source);

                if (sourceName.contains(
                        QStringLiteral("Spotify"),
                        Qt::CaseInsensitive))
                {
                    found = session;
                    break;
                }
            }


            // -------------------------------------------------
            // If Spotify isn't available, use the first
            // media session.
            // -------------------------------------------------

            if (!found && count > 0)
            {
                found = sessions.GetAt(0);
            }


            m_session = found;

            m_conn =
                static_cast<bool>(m_session);


            // -------------------------------------------------
            // Read current media information
            // -------------------------------------------------

            if (m_session)
            {
                auto props =
                    m_session
                    .TryGetMediaPropertiesAsync()
                    .get();


                auto playbackInfo =
                    m_session.GetPlaybackInfo();


                auto timeline =
                    m_session.GetTimelineProperties();


                // -------------------------------------------------
                // Playing state
                // -------------------------------------------------

                if (playbackInfo)
                {
                    m_play =
                        playbackInfo.PlaybackStatus() ==
                        winrt::Windows::Media::Control::
                        GlobalSystemMediaTransportControlsSessionPlaybackStatus::
                        Playing;
                }
                else
                {
                    m_play = false;
                }


                // -------------------------------------------------
                // Track title / artist
                // -------------------------------------------------

                if (props)
                {
                    std::wstring title =
                        props.Title().c_str();

                    std::wstring artist =
                        props.Artist().c_str();


                    m_title =
                        QString::fromStdWString(title);

                    m_artist =
                        QString::fromStdWString(artist);
                }
                else
                {
                    m_title.clear();
                    m_artist.clear();
                }


                // -------------------------------------------------
                // Track ID used by QML to detect track changes
                // -------------------------------------------------

                m_tid =
                    m_title +
                    QStringLiteral("|") +
                    m_artist;


                // -------------------------------------------------
                // Position / duration
                //
                // TimeSpan is in 100-nanosecond units.
                // -------------------------------------------------

                m_pos =
                    timeline.Position().count() / 10000;

                m_len =
                    timeline.EndTime().count() / 10000;


                // Artwork is handled separately by QML.
                m_art.clear();
            }
            else
            {
                m_title.clear();
                m_artist.clear();
                m_tid.clear();

                m_pos = 0;
                m_len = 0;

                m_play = false;
            }
        }
        catch (...)
        {
            m_conn = false;
        }


        emit updated();
    }


signals:

    void updated();


private:

    QTimer timer;


    bool m_conn = false;
    bool m_play = false;


    QString m_title;
    QString m_artist;
    QString m_art;
    QString m_tid;


    qint64 m_len = 0;
    qint64 m_pos = 0;


    winrt::Windows::Media::Control::
        GlobalSystemMediaTransportControlsSessionManager
        m_mgr{ nullptr };


    winrt::Windows::Media::Control::
        GlobalSystemMediaTransportControlsSession
        m_session{ nullptr };
};


#else


// =========================================================
// Non-Windows fallback
// =========================================================

class Player : public QObject
{
    Q_OBJECT

    Q_PROPERTY(bool connected MEMBER m_conn NOTIFY updated)
    Q_PROPERTY(bool playing MEMBER m_play NOTIFY updated)
    Q_PROPERTY(QString title MEMBER m_title NOTIFY updated)
    Q_PROPERTY(QString artist MEMBER m_artist NOTIFY updated)
    Q_PROPERTY(QString artUrl MEMBER m_art NOTIFY updated)
    Q_PROPERTY(QString trackId MEMBER m_tid NOTIFY updated)
    Q_PROPERTY(qint64 length MEMBER m_len NOTIFY updated)
    Q_PROPERTY(qint64 position MEMBER m_pos NOTIFY updated)

public:

    explicit Player(QObject *parent = nullptr)
        : QObject(parent)
    {
    }


    Q_INVOKABLE void playPause()
    {
    }


    Q_INVOKABLE void next()
    {
    }


    Q_INVOKABLE void previous()
    {
    }


    Q_INVOKABLE void seek(qint64)
    {
    }


    Q_INVOKABLE void openUri(const QString &uri)
    {
        QDesktopServices::openUrl(QUrl(uri));
    }


signals:

    void updated();


private:

    bool m_conn = false;
    bool m_play = false;

    QString m_title;
    QString m_artist;
    QString m_art;
    QString m_tid;

    qint64 m_len = 0;
    qint64 m_pos = 0;
};

#endif



// =========================================================
// Visualizer
// =========================================================

class Viz : public QObject
{
    Q_OBJECT

    Q_PROPERTY(
        QVariantList bars
        MEMBER m_bars
        NOTIFY barsChanged
    )

    Q_PROPERTY(
        qreal gain
        MEMBER m_gain
    )

    Q_PROPERTY(
        qreal decay
        MEMBER m_decay
    )


public:

    static constexpr int B = 48;


    explicit Viz(QObject *parent = nullptr)
        : QObject(parent),
          phase(0.0)
    {
        m_bars =
            QVariantList(B, 0.0);


        connect(
            &timer,
            &QTimer::timeout,
            this,
            &Viz::tick
        );


        timer.start(33);
    }


    Q_INVOKABLE void reset()
    {
        m_bars =
            QVariantList(B, 0.0);

        emit barsChanged();
    }


signals:

    void barsChanged();


private:

    void tick()
    {
        phase += 0.12;


        for (int i = 0; i < B; ++i)
        {
            double wave =
                (
                    std::sin(
                        phase +
                        static_cast<double>(i) * 0.42
                    )
                    + 1.0
                ) / 2.0;


            double value =
                std::max(
                    0.0,
                    std::min(
                        1.0,
                        wave * 0.65 * m_gain
                    )
                );


            double old =
                m_bars[i].toDouble();


            m_bars[i] =
                std::max(
                    value,
                    old * m_decay
                );
        }


        emit barsChanged();
    }


    QTimer timer;

    QVariantList m_bars;

    qreal m_gain = 1.6;
    qreal m_decay = 0.85;

    double phase;
};



// =========================================================
// Authentication / settings
// =========================================================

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
        return QSettings()
            .value(QStringLiteral("clientId"))
            .toString();
    }


    Q_INVOKABLE void login(const QString &id)
    {
        QSettings settings;

        settings.setValue(
            QStringLiteral("clientId"),
            id.trimmed()
        );

        emit tokenChanged();
    }


    Q_INVOKABLE void logout()
    {
        QSettings settings;

        settings.remove(
            QStringLiteral("clientId")
        );

        emit tokenChanged();
    }


signals:

    void tokenChanged();
};



// =========================================================
// Main
// =========================================================

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);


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


    if (engine.rootObjects().isEmpty())
    {
        return 1;
    }


    return app.exec();
}


#include "main.moc"
