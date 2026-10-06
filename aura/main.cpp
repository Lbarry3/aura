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

#ifdef _WIN32
#include <windows.h>
#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.Control.h>
#pragma comment(lib, "windowsapp.lib")
#endif

#ifdef _WIN32

class Player : public QObject {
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
    explicit Player(QObject *p = nullptr)
        : QObject(p)
    {
        winrt::init_apartment(winrt::apartment_type::multi_threaded);

        try {
            m_mgr =
                winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSessionManager::
                RequestAsync().get();
        }
        catch (...) {
            m_mgr = nullptr;
        }

        connect(&timer, &QTimer::timeout, this, &Player::poll);
        timer.start(500);

        poll();
    }

    ~Player()
    {
        winrt::uninit_apartment();
    }

    Q_INVOKABLE void playPause()
    {
        if (m_session) {
            m_session.TryTogglePlayPauseAsync();
        }
    }

    Q_INVOKABLE void next()
    {
        if (m_session) {
            m_session.TrySkipNextAsync();
        }
    }

    Q_INVOKABLE void previous()
    {
        if (m_session) {
            m_session.TrySkipPreviousAsync();
        }
    }

    Q_INVOKABLE void seek(qint64 ms)
    {
        if (m_session) {
            // WinRT expects 100-nanosecond ticks.
            // 1 millisecond = 10,000 ticks.
            m_session.TryChangePlaybackPositionAsync(ms * 10000);
        }
    }

    Q_INVOKABLE void openUri(const QString &uri)
    {
        QDesktopServices::openUrl(QUrl(uri));
    }

    void poll()
    {
        try {
            if (!m_mgr) {
                m_conn = false;
                emit updated();
                return;
            }

            auto sessions = m_mgr.GetSessions();

            winrt::Windows::Media::Control::
                GlobalSystemMediaTransportControlsSession found{ nullptr };

            // Look specifically for Spotify.
            for (uint32_t i = 0; i < sessions.Size(); ++i) {
                auto session = sessions.GetAt(i);

                auto id = session.SourceAppUserModelId();

                if (id.find(L"Spotify") != winrt::hstring::npos) {
                    found = session;
                    break;
                }
            }

            // If Spotify isn't found, use the first available session.
            if (!found && sessions.Size() > 0) {
                found = sessions.GetAt(0);
            }

            m_session = found;
            m_conn = static_cast<bool>(m_session);

            if (m_session) {

                // Correct C++/WinRT API name.
                auto props =
                    m_session.TryGetMediaPropertiesAsync().get();

                auto info =
                    m_session.GetPlaybackInfo();

                auto timeline =
                    m_session.GetTimelineProperties();

                if (info) {
                    m_play =
                        info.PlaybackStatus() ==
                        winrt::Windows::Media::Control::
                        GlobalSystemMediaTransportControlsSessionPlaybackStatus::
                        Playing;
                }
                else {
                    m_play = false;
                }

                if (props) {
                    m_title =
                        QString::fromWCharArray(
                            props.Title().c_str());

                    m_artist =
                        QString::fromWCharArray(
                            props.Artist().c_str());
                }
                else {
                    m_title.clear();
                    m_artist.clear();
                }

                m_tid = m_title + "|" + m_artist;

                // WinRT TimeSpan is expressed in 100-nanosecond ticks.
                m_pos =
                    timeline.Position().count() / 10000;

                m_len =
                    timeline.EndTime().count() / 10000;

                // Artwork is still handled by the QML side.
                m_art.clear();
            }
            else {
                m_title.clear();
                m_artist.clear();
                m_tid.clear();
                m_pos = 0;
                m_len = 0;
                m_play = false;
            }
        }
        catch (...) {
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
        GlobalSystemMediaTransportControlsSessionManager m_mgr{ nullptr };

    winrt::Windows::Media::Control::
        GlobalSystemMediaTransportControlsSession m_session{ nullptr };
};

#else

// Non-Windows fallback.
// Aura is packaged as a Windows application.

class Player : public QObject {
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
    explicit Player(QObject *p = nullptr)
        : QObject(p)
    {
    }

    Q_INVOKABLE void playPause() {}
    Q_INVOKABLE void next() {}
    Q_INVOKABLE void previous() {}
    Q_INVOKABLE void seek(qint64) {}

    Q_INVOKABLE void openUri(const QString &u)
    {
        QDesktopServices::openUrl(QUrl(u));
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


// ---------------------------------------------------------
// Lightweight visualizer
// ---------------------------------------------------------

class Viz : public QObject {
    Q_OBJECT

    Q_PROPERTY(QVariantList bars MEMBER m_bars NOTIFY barsChanged)
    Q_PROPERTY(qreal gain MEMBER m_gain)
    Q_PROPERTY(qreal decay MEMBER m_decay)

public:
    static constexpr int B = 48;

    explicit Viz(QObject *p = nullptr)
        : QObject(p), phase(0)
    {
        m_bars = QVariantList(B, 0.0);

        connect(
            &t,
            &QTimer::timeout,
            this,
            &Viz::tick
        );

        t.start(33);
    }

    Q_INVOKABLE void reset()
    {
        m_bars = QVariantList(B, 0.0);
        emit barsChanged();
    }

signals:
    void barsChanged();

private:
    void tick()
    {
        phase += 0.12;

        for (int i = 0; i < B; ++i) {

            double wave =
                (std::sin(phase + i * 0.42) + 1.0) / 2.0;

            double v =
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
                    v,
                    old * m_decay
                );
        }

        emit barsChanged();
    }

    QTimer t;

    QVariantList m_bars;

    qreal m_gain = 1.6;
    qreal m_decay = 0.85;

    double phase;
};


// ---------------------------------------------------------
// Spotify authentication/settings
// ---------------------------------------------------------

class Auth : public QObject {
    Q_OBJECT

    Q_PROPERTY(QString token READ token NOTIFY tokenChanged)
    Q_PROPERTY(QString savedClientId READ savedClientId CONSTANT)

public:
    explicit Auth(QObject *p = nullptr)
        : QObject(p)
    {
    }

    QString token() const
    {
        return {};
    }

    QString savedClientId() const
    {
        return QSettings()
            .value("clientId")
            .toString();
    }

    Q_INVOKABLE void login(const QString &id)
    {
        QSettings().setValue(
            "clientId",
            id.trimmed()
        );

        emit tokenChanged();
    }

    Q_INVOKABLE void logout()
    {
        QSettings s;

        s.remove("clientId");

        emit tokenChanged();
    }

signals:
    void tokenChanged();
};


// ---------------------------------------------------------
// Main
// ---------------------------------------------------------

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);

    app.setOrganizationName("Aura");
    app.setApplicationName("Aura");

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

    engine.loadFromModule("Aura", "Main");

    if (engine.rootObjects().isEmpty()) {
        return 1;
    }

    return app.exec();
}

#include "main.moc"
