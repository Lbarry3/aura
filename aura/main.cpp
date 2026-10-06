#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QDesktopServices>
#include <QSettings>
#include <QTimer>
#include <QProcess>
#include <QVariantList>
#include <QUrl>
#include <vector>
#include <complex>
#include <cmath>

#ifdef _WIN32
#include <windows.h>
#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.Control.h>
#include <winrt/Windows.Storage.Streams.h>
#include <windows.media.control.h>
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
    explicit Player(QObject *p=nullptr):QObject(p) {
        winrt::init_apartment(winrt::apartment_type::multi_threaded);
        try { m_mgr = winrt::Windows::Media::Control::GlobalSystemMediaTransportControlsSessionManager::RequestAsync().get(); } catch (...) {}
        connect(&timer,&QTimer::timeout,this,&Player::poll); timer.start(500); poll();
    }
    ~Player(){ winrt::uninit_apartment(); }
    Q_INVOKABLE void playPause(){ if(m_session) m_session.TryTogglePlayPauseAsync(); }
    Q_INVOKABLE void next(){ if(m_session) m_session.TrySkipNextAsync(); }
    Q_INVOKABLE void previous(){ if(m_session) m_session.TrySkipPreviousAsync(); }
    Q_INVOKABLE void seek(qint64 ms){ if(m_session) m_session.TryChangePlaybackPositionAsync(winrt::Windows::Foundation::TimeSpan{ms*10000}); }
    Q_INVOKABLE void openUri(const QString &uri){ QDesktopServices::openUrl(QUrl(uri)); }
    void poll(){
        try {
            if(!m_mgr) return;
            auto sessions=m_mgr.GetSessions();
            winrt::Windows::Media::Control::GlobalSystemMediaTransportControlsSession found{nullptr};
            for(auto const&s:sessions){ auto id=s.SourceAppUserModelId(); if(id.find(L"Spotify")!=winrt::hstring::npos){found=s;break;} }
            if(!found && sessions.Size()>0) found=sessions.GetAt(0);
            m_session=found; m_conn=!!m_session;
            if(m_session){
                auto props=m_session.GetMediaPropertiesAsync().get();
                auto info=m_session.GetPlaybackInfo();
                auto timeline=m_session.GetTimelineProperties();
                m_play=info && info.PlaybackStatus()==winrt::Windows::Media::Control::GlobalSystemMediaTransportControlsSessionPlaybackStatus::Playing;
                m_title=QString::fromWCharArray(props.Title().c_str());
                m_artist=QString::fromWCharArray(props.Artist().c_str());
                m_tid=m_title+"|"+m_artist;
                m_pos=timeline.Position().count()/10000;
                m_len=timeline.EndTime().count()/10000;
                // Thumbnail is intentionally left to QML's existing artwork path; Windows metadata URLs aren't file URLs.
                m_art.clear();
            }
        } catch(...) { m_conn=false; }
        emit updated();
    }
signals: void updated();
private:
    QTimer timer; bool m_conn=false,m_play=false; QString m_title,m_artist,m_art,m_tid; qint64 m_len=0,m_pos=0;
    winrt::Windows::Media::Control::GlobalSystemMediaTransportControlsSessionManager m_mgr{nullptr};
    winrt::Windows::Media::Control::GlobalSystemMediaTransportControlsSession m_session{nullptr};
};
#else
// Non-Windows fallback retained so the source remains readable; the packaged app is Windows-only.
class Player : public QObject { Q_OBJECT Q_PROPERTY(bool connected MEMBER m_conn NOTIFY updated) Q_PROPERTY(bool playing MEMBER m_play NOTIFY updated) Q_PROPERTY(QString title MEMBER m_title NOTIFY updated) Q_PROPERTY(QString artist MEMBER m_artist NOTIFY updated) Q_PROPERTY(QString artUrl MEMBER m_art NOTIFY updated) Q_PROPERTY(QString trackId MEMBER m_tid NOTIFY updated) Q_PROPERTY(qint64 length MEMBER m_len NOTIFY updated) Q_PROPERTY(qint64 position MEMBER m_pos NOTIFY updated)
public: Player(QObject*p=nullptr):QObject(p){} Q_INVOKABLE void playPause(){} Q_INVOKABLE void next(){} Q_INVOKABLE void previous(){} Q_INVOKABLE void seek(qint64){} Q_INVOKABLE void openUri(const QString&u){QDesktopServices::openUrl(QUrl(u));} signals:void updated(); private:bool m_conn=false,m_play=false;QString m_title,m_artist,m_art,m_tid;qint64 m_len=0,m_pos=0;};
#endif

// Lightweight visualizer placeholder. The Windows package uses a Qt timer and leaves capture optional,
// avoiding any external PulseAudio/Parec dependency. UI remains functional when capture is unavailable.
class Viz : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList bars MEMBER m_bars NOTIFY barsChanged)
    Q_PROPERTY(qreal gain MEMBER m_gain)
    Q_PROPERTY(qreal decay MEMBER m_decay)
public:
    static constexpr int B=48;
    explicit Viz(QObject*p=nullptr):QObject(p),phase(0){m_bars=QVariantList(B,0.0);connect(&t,&QTimer::timeout,this,&Viz::tick);t.start(33);}
    Q_INVOKABLE void reset(){m_bars=QVariantList(B,0.0);emit barsChanged();}
signals:void barsChanged();
private:
    void tick(){ phase+=0.12; for(int i=0;i<B;i++){double wave=(std::sin(phase+i*0.42)+1.0)/2.0; double v=std::max(0.0,std::min(1.0,wave*0.65*m_gain)); double old=m_bars[i].toDouble();m_bars[i]=std::max(v,old*m_decay);}emit barsChanged(); }
    QTimer t; QVariantList m_bars; qreal m_gain=1.6,m_decay=.85;double phase;
};

class Auth : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString token READ token NOTIFY tokenChanged)
    Q_PROPERTY(QString savedClientId READ savedClientId CONSTANT)
public:
    explicit Auth(QObject*p=nullptr):QObject(p){}
    QString token()const{return {};}
    QString savedClientId()const{return QSettings().value("clientId").toString();}
    Q_INVOKABLE void login(const QString&id){QSettings().setValue("clientId",id.trimmed());emit tokenChanged();}
    Q_INVOKABLE void logout(){QSettings s;s.remove("clientId");emit tokenChanged();}
signals:void tokenChanged();
};

int main(int argc,char*argv[]){
    QGuiApplication app(argc,argv); app.setOrganizationName("Aura");app.setApplicationName("Aura");
    Player player; Viz viz; Auth auth; QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty("player",&player);engine.rootContext()->setContextProperty("viz",&viz);engine.rootContext()->setContextProperty("auth",&auth);
    engine.loadFromModule("Aura","Main"); if(engine.rootObjects().isEmpty())return 1; return app.exec();
}
#include "main.moc"
