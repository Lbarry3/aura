#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QDesktopServices>
#include <QTimer>
#include <QVariantList>
#include <QUrl>
#include <QString>

#ifdef _WIN32
#include <windows.h>
#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Media.Control.h>

#pragma comment(lib, "windowsapp.lib")
#endif


#ifdef _WIN32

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
        winrt::init_apartment(
            winrt::apartment_type::multi_threaded
        );

        try
        {
            m_manager =
                winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSessionManager::
                RequestAsync().get();
        }
        catch (...)
        {
            m_manager = nullptr;
        }

        connect(
            &m_timer,
            &QTimer::timeout,
            this,
            &Player::poll
        );

        m_timer.start(500);

        poll();
    }

    ~Player()
    {
        winrt::uninit_apartment();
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


private:

    void poll()
    {
        try
        {
            if (!m_manager)
            {
                m_connected = false;
                emit updated();
                return;
            }


            auto sessions =
                m_manager.GetSessions();


            // Don't use range-for.
            // Don't use hstring::npos.

            uint32_t count =
                sessions.Size();


            winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSession
                found{ nullptr };


            for (uint32_t i = 0; i < count; ++i)
            {
                auto session =
                    sessions.GetAt(i);


                auto source =
                    session.SourceAppUserModelId();


                QString sourceName =
                    QString::fromStdWString(
                        std::wstring(source.c_str())
                    );


                if (sourceName.contains(
                        QStringLiteral("Spotify"),
                        Qt::CaseInsensitive))
                {
                    found = session;
                    break;
                }
            }


            if (!found && count > 0)
            {
                found =
                    sessions.GetAt(0);
            }


            m_session = found;


            if (!m_session)
            {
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


            m_connected = true;


            // IMPORTANT:
            // This is TryGetMediaPropertiesAsync(),
            // NOT GetMediaPropertiesAsync().

            auto properties =
                m_session
                .TryGetMediaPropertiesAsync()
                .get();


            auto playback =
                m_session.GetPlaybackInfo();


            auto timeline =
                m_session.GetTimelineProperties();


            if (playback)
            {
                m_playing =
                    playback.PlaybackStatus() ==
                    winrt::Windows::Media::Control::
                    GlobalSystemMediaTransportControlsSessionPlaybackStatus::
                    Playing;
            }
            else
            {
                m_playing = false;
            }


            if (properties)
            {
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
            else
            {
                m_title.clear();
                m_artist.clear();
            }


            m_trackId =
                m_title +
                QStringLiteral("|") +
                m_artist;


            m_position =
                timeline.Position().count() / 10000;


            m_length =
                timeline.EndTime().count() / 10000;


            m_artUrl.clear();
        }
        catch (...)
        {
            m_connected = false;
        }


        emit updated();
    }


signals:

    void updated();


private:

    QTimer m_timer;


    bool m_connected = false;
    bool m_playing = false;


    QString m_title;
    QString m_artist;
    QString m_artUrl;
    QString m_trackId;


    qint64 m_position = 0;
    qint64 m_length = 0;


    winrt::Windows::Media::Control::
        GlobalSystemMediaTransportControlsSessionManager
        m_manager{ nullptr };


    winrt::Windows::Media::Control::
        GlobalSystemMediaTransportControlsSession
        m_session{ nullptr };
};

#else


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
    }

    bool connected() const { return false; }
    bool playing() const { return false; }
    QString title() const { return {}; }
    QString artist() const { return {}; }
    QString artUrl() const { return {}; }
    QString trackId() const { return {}; }
    qint64 length() const { return 0; }
    qint64 position() const { return 0; }

    Q_INVOKABLE void playPause() {}
    Q_INVOKABLE void next() {}
    Q_INVOKABLE void previous() {}
    Q_INVOKABLE void seek(qint64) {}

    Q_INVOKABLE void openUri(const QString &uri)
    {
        QDesktopServices::openUrl(QUrl(uri));
    }

signals:

    void updated();
};

#endif



// ============================================================
// Visualizer
// ============================================================

class Viz : public QObject
{
    Q_OBJECT

    Q_PROPERTY(
        QVariantList bars
        READ bars
        NOTIFY barsChanged
    )

public:

    explicit Viz(QObject *parent = nullptr)
        : QObject(parent)
    {
        for (int i = 0; i < 48; ++i)
            m_bars.append(0.0);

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


    Q_INVOKABLE void reset()
    {
        for (int i = 0; i < m_bars.size(); ++i)
            m_bars[i] = 0.0;

        emit barsChanged();
    }


private:

    void update()
    {
        m_phase += 0.12;

        for (int i = 0; i < m_bars.size(); ++i)
        {
            double value =
                (
                    std::sin(
                        m_phase +
                        static_cast<double>(i) * 0.42
                    )
                    + 1.0
                ) / 2.0;

            m_bars[i] =
                std::max(
                    0.0,
                    value * 0.8
                );
        }

        emit barsChanged();
    }


signals:

    void barsChanged();


private:

    QTimer m_timer;

    QVariantList m_bars;

    double m_phase = 0.0;
};



// ============================================================
// Auth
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


    Q_INVOKABLE void login(const QString &)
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
        return 1;


    return app.exec();
}


#include "main.moc"
