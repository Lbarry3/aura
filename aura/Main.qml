import QtCore
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes

Window {
    id: root
    visible: true
    width: 1220
    height: 780
    minimumWidth: mini ? 380 : 980
    minimumHeight: mini ? 130 : 640
    title: "Aura"
    color: "#0b0d0f"

    // ---------------- settings (persisted) ----------------
    property bool liveBackground: true
    property real bgBlur: 5                 // 0..10
    property real bgReact: 0.7              // 0..3
    property real backgroundDim: 0.34
    property bool showVisualizer: true
    property int vizMode: 1                 // 0 normal, 1 circular
    property int vizShape: 0                // 0 bars, 1 wave
    property int vizSource: 0               // 0 Spotify, 1 system
    property real vizSens: 120
    property real vizBass: 1.0
    property real vizSmoothing: 0.6
    property real lyricSize: 25
    property real lyricOffset: 150          // ms
    property int themeIndex: 0              // 0 follows the album art
    property bool wavySeek: true
    property string pinnedJson: "[]"

    Settings {
        category: "AuraV5"
        property alias liveBackground: root.liveBackground
        property alias bgBlur: root.bgBlur
        property alias bgReact: root.bgReact
        property alias backgroundDim: root.backgroundDim
        property alias showVisualizer: root.showVisualizer
        property alias vizMode: root.vizMode
        property alias vizShape: root.vizShape
        property alias vizSource: root.vizSource
        property alias vizSens: root.vizSens
        property alias vizBass: root.vizBass
        property alias vizSmoothing: root.vizSmoothing
        property alias lyricSize: root.lyricSize
        property alias lyricOffset: root.lyricOffset
        property alias themeIndex: root.themeIndex
        property alias wavySeek: root.wavySeek
        property alias pinnedJson: root.pinnedJson
    }

    property bool raceMode: false
    property bool vinyl: false
    property bool particles: true
    readonly property color accent2: madMode ? Qt.hsva((madHue + 0.42) % 1, 0.9, 1, 1) : raceMode ? "#ffd400" : Qt.hsva((accent.hsvHue + 0.11) % 1, accent.hsvSaturation * 0.85, 1, 1)
    property bool onTop: false

    Settings {
        category: "AuraExtras"
        property alias raceMode: root.raceMode
        property alias onTop: root.onTop
        property alias vinyl: root.vinyl
        property alias particles: root.particles
    }

    // ---------------- mini player, sleep timer ----------------
    property bool mini: false
    property size fullSize: Qt.size(1220, 780)
    property int sleepChoice: 0              // index into sleepMinutes
    readonly property var sleepMinutes: [0, 15, 30, 60]
    flags: onTop || mini ? Qt.Window | Qt.WindowStaysOnTopHint : Qt.Window
    function toggleMini() {
        settingsOpen = false
        if (!mini) {
            if (visibility === Window.FullScreen || visibility === Window.Maximized) showNormal()
            fullSize = Qt.size(width, height)
            mini = true
            width = 420; height = 140
        } else {
            mini = false
            width = fullSize.width; height = fullSize.height
        }
    }
    function toggleFullScreen() {
        if (mini) return
        if (visibility === Window.FullScreen) showNormal(); else showFullScreen()
    }
    Timer {
        interval: Math.max(1, root.sleepMinutes[root.sleepChoice] * 60000)
        running: root.sleepChoice > 0
        onTriggered: { if (player.playing) player.playPause(); root.sleepChoice = 0 }
    }
    Shortcut { sequence: "F11"; onActivated: root.toggleFullScreen() }
    Shortcut { sequence: "M"; enabled: !root.typing; onActivated: root.toggleMini() }
    Shortcut { sequence: "R"; enabled: !root.typing; onActivated: root.raceMode = !root.raceMode }

    // ---------------- racing theme ----------------
    property real rev: 0                     // 0..1, follows the music
    FrameAnimation {
        running: root.raceMode
        onTriggered: {
            var target = player.playing ? Math.min(1, Math.max(viz.bass, viz.energy) * 1.05 + viz.beat * 0.2) : 0
            root.rev += (target - root.rev) * Math.min(1, frameTime * (target > root.rev ? 18 : 5))
        }
    }
    function clock(ms) {
        if (!raceMode) return formatTime(ms)
        return formatTime(ms) + "." + Math.floor(Math.max(0, ms) % 1000 / 100)
    }

    // ---------------- mad mode ----------------
    property bool madMode: false             // never starts on by itself
    property bool madFlash: true
    property bool madShake: true
    property real madPower: 1.0              // 0.4..1.6
    property real punch: 0                   // jumps to 1 on every beat, then falls away
    property real flash: 0
    property real madHue: 0.98
    property real shakeX: 0
    property real shakeY: 0
    property real lastBeat: 0
    property real sinceFlash: 1
    property int hits: 0
    signal hit()

    Settings {
        category: "AuraMad"
        property alias madFlash: root.madFlash
        property alias madShake: root.madShake
        property alias madPower: root.madPower
    }
    FrameAnimation {
        running: root.madMode && !root.mini && !root.libraryOpen
        onTriggered: {
            var b = player.playing ? viz.beat : 0
            root.sinceFlash += frameTime
            if (b > 0.8 && root.lastBeat <= 0.8) {
                root.hits++
                root.punch = 1
                root.madHue = (root.madHue + 0.137) % 1
                // at most 2.5 flashes a second, to stay under the photosensitivity limit
                if (root.madFlash && root.sinceFlash > 0.4) { root.flash = 1; root.sinceFlash = 0 }
                root.hit()
            }
            root.lastBeat = b
            root.punch *= Math.exp(-frameTime / 0.17)
            root.flash *= Math.exp(-frameTime / 0.12)
            var shake = root.madShake ? root.punch * root.punch * 11 * root.madPower : 0
            root.shakeX = (Math.random() - 0.5) * 2 * shake
            root.shakeY = (Math.random() - 0.5) * 2 * shake
        }
        onRunningChanged: if (!running) { root.punch = 0; root.flash = 0; root.shakeX = 0; root.shakeY = 0; root.lastBeat = 0 }
    }
    Shortcut { sequence: "X"; enabled: !root.typing; onActivated: root.madMode = !root.madMode }

    // ---------------- picture-in-picture lyrics ----------------
    property bool pipOpen: false
    property bool pipLocked: false           // clicks pass straight through; never starts locked
    property real pipText: 28
    property real pipBack: 0.55              // background strength, 0 = just the words
    property bool pipContext: true           // also show the lines before and after
    property real pipX: -100000              // -100000 = not placed yet
    property real pipY: -100000
    property real pipW: 640
    property int beforePip: Window.Windowed

    Settings {
        category: "AuraPip"
        property alias pipText: root.pipText
        property alias pipBack: root.pipBack
        property alias pipContext: root.pipContext
        property alias pipX: root.pipX
        property alias pipY: root.pipY
        property alias pipW: root.pipW
    }
    function openPip() {
        if (pipOpen) return
        settingsOpen = false
        beforePip = visibility
        var onScreen = pipX > Screen.virtualX - pipW + 80 && pipX < Screen.virtualX + Screen.desktopAvailableWidth - 80
                    && pipY > Screen.virtualY - 20 && pipY < Screen.virtualY + Screen.desktopAvailableHeight - 60
        pip.x = onScreen ? pipX : Screen.virtualX + (Screen.width - pipW) / 2
        pip.y = onScreen ? pipY : Screen.virtualY + Screen.height - 280
        pipOpen = true
        showMinimized()
    }
    function closePip() {
        if (!pipOpen) return
        pipOpen = false
        pipLocked = false
        if (beforePip === Window.Maximized) showMaximized()
        else if (beforePip === Window.FullScreen) showFullScreen()
        else showNormal()
        raise(); requestActivate()
    }
    onClosing: Qt.quit()
    // keeps the lyrics moving while the main window is minimised
    Timer { interval: 60; repeat: true; running: root.pipOpen && player.playing; onTriggered: root.pos = player.position }
    Shortcut { sequence: "L"; enabled: !root.typing; onActivated: root.pipOpen ? root.closePip() : root.openPip() }

    Window {
        id: pip
        transientParent: null                // stays up when the main window is minimised
        title: "Aura lyrics"
        visible: root.pipOpen
        color: "transparent"
        flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
               | (root.pipLocked ? Qt.WindowTransparentForInput : 0)
        width: root.pipW
        height: Math.round(root.pipText * (root.pipContext ? 6.4 : 3.8)) + 44
        onXChanged: if (visible) root.pipX = x
        onYChanged: if (visible) root.pipY = y
        onClosing: root.closePip()

        readonly property bool hot: !root.pipLocked && over.hovered
        readonly property int at: root.currentLyric
        function lineAt(i) { return i >= 0 && i < root.lyricLines.length ? (root.lyricLines[i].text || "♪") : "" }
        readonly property string line: !player.connected ? "Play something in Spotify"
            : root.lyricLines.length > 0 ? (at < 0 ? "♪" : lineAt(at))
            : root.lyricsLoading ? "Finding lyrics…" : root.instrumental ? "♪ Instrumental ♪"
            : "No synced lyrics for this song"
        onLineChanged: slide.restart()

        Shortcut { sequences: ["Escape", "L"]; onActivated: root.closePip() }
        Shortcut { sequence: "Space"; onActivated: player.playPause() }

        Rectangle {
            id: card
            anchors.fill: parent; radius: root.raceMode ? 6 : 24
            color: Qt.rgba(0.03, 0.03, 0.04, Math.max(pip.hot ? 0.6 : 0.004, root.pipBack))
            border.width: root.madMode ? 2 + root.punch * 4 : pip.hot || root.raceMode ? 1.5 : 0
            border.color: root.madMode || root.raceMode ? root.accent : "#44ffffff"

            HoverHandler { id: over }
            MouseArea {
                anchors.fill: parent; cursorShape: Qt.SizeAllCursor
                onPressed: pip.startSystemMove()
            }

            Column {
                id: pipWords
                x: 22; width: parent.width - 44
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2
                transform: Translate { id: lift }
                ParallelAnimation {
                    id: slide
                    NumberAnimation { target: lift; property: "y"; from: root.pipText * 0.6; to: 0; duration: 260; easing.type: Easing.OutCubic }
                    NumberAnimation { target: main1; property: "opacity"; from: 0.2; to: 1; duration: 260 }
                }
                Label {
                    visible: root.pipContext
                    width: parent.width; horizontalAlignment: Text.AlignHCenter
                    text: pip.at > 0 ? pip.lineAt(pip.at - 1) : " "
                    font.pixelSize: root.pipText * 0.6; font.weight: Font.DemiBold
                    opacity: 0.45; style: Text.Outline; styleColor: "#99000000"
                }
                Label {
                    id: main1
                    width: parent.width; height: root.pipText * 2.5
                    horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                    text: pip.line
                    font.pixelSize: root.pipText; font.weight: Font.Bold
                    fontSizeMode: Text.Fit; minimumPixelSize: 12
                    wrapMode: Text.WordWrap; elide: Text.ElideRight; maximumLineCount: 2
                    style: Text.Outline; styleColor: "#cc000000"
                    scale: root.madMode ? 1 + root.punch * 0.08 : 1
                }
                Label {
                    visible: root.pipContext
                    width: parent.width; horizontalAlignment: Text.AlignHCenter
                    text: root.lyricLines.length > 0 ? pip.lineAt(pip.at + 1) || " " : " "
                    font.pixelSize: root.pipText * 0.6; font.weight: Font.DemiBold
                    opacity: 0.6; style: Text.Outline; styleColor: "#99000000"
                }
            }

            Rectangle {             // song progress
                x: card.radius; width: (parent.width - x * 2) * (player.length > 0 ? Math.min(1, root.pos / player.length) : 0)
                height: 3; radius: 1.5; anchors.bottom: parent.bottom; anchors.bottomMargin: 4
                color: root.raceMode ? "#ff2a1f" : root.accent; opacity: 0.9
            }

            Rectangle {             // controls, only while the mouse is over the overlay
                anchors.horizontalCenter: parent.horizontalCenter; y: 6
                width: pipTools.width + 8; height: 30; radius: 15; color: "#e6111214"
                opacity: pip.hot ? 1 : 0; visible: opacity > 0
                Behavior on opacity { NumberAnimation { duration: 150 } }
                Row {
                    id: pipTools; anchors.centerIn: parent
                    Btn { width: 28; height: 26; iconSize: 14; icon: "prev"; onClicked: player.previous() }
                    Btn { width: 28; height: 26; iconSize: 14; icon: player.playing ? "pause" : "play"; onClicked: player.playPause() }
                    Btn { width: 28; height: 26; iconSize: 14; icon: "next"; onClicked: player.next() }
                    Btn { width: 28; height: 26; iconSize: 14; icon: "lock"; onClicked: root.pipLocked = true }
                    Btn { width: 28; height: 26; iconSize: 14; icon: "close"; onClicked: root.closePip() }
                }
            }
            Item {                  // drag to make wider or narrower
                width: 24; height: 24; anchors.right: parent.right; anchors.bottom: parent.bottom
                visible: pip.hot
                Icon { anchors.centerIn: parent; name: "grip"; size: 14; opacity: 0.6 }
                MouseArea {
                    anchors.fill: parent; cursorShape: Qt.SizeHorCursor; preventStealing: true
                    property real grab: 0
                    onPressed: (m) => grab = m.x
                    onPositionChanged: (m) => root.pipW = Math.max(320, Math.min(1400, root.pipW + m.x - grab))
                }
            }
        }
    }

    // ---------------- ui state ----------------
    property bool libraryOpen: false
    property int layoutMode: 1              // 0 artwork only, 1 artwork + lyrics
    property bool nightMode: false
    property bool settingsOpen: false
    property int settingsPage: 0
    property var selectedPlaylist: null
    property string trackFilter: ""
    readonly property var pinned: JSON.parse(pinnedJson || "[]")
    readonly property var shownTracks: {
        var f = trackFilter.toLowerCase()
        return f === "" ? spotify.tracks : spotify.tracks.filter(function(t) {
            return (t.name + " " + t.artist).toLowerCase().indexOf(f) >= 0 })
    }
    function togglePin(id) {
        var p = pinned.slice(), i = p.indexOf(id)
        if (i < 0) p.push(id); else p.splice(i, 1)
        pinnedJson = JSON.stringify(p)
    }
    function openPlaylist(p) {
        selectedPlaylist = p
        trackFilter = ""
        spotify.loadTracks(p.id)
    }

    // ---------------- theme ----------------
    readonly property var themes: ["#1ed760", "#a875ff", "#ff5d8f", "#ffb347", "#55c8ff"]
    readonly property color baseColor: themeIndex === 0 ? player.artColor : themes[themeIndex - 1]
    property color accent: madMode ? Qt.hsva(madHue, 0.88, 1, 1) : raceMode ? "#ff2a1f" : Qt.hsva(Math.max(0, baseColor.hsvHue), Math.min(0.75, baseColor.hsvSaturation), 0.95, 1)
    Behavior on accent { ColorAnimation { duration: root.madMode ? 90 : 700 } }
    readonly property color green: raceMode ? "#ff2a1f" : "#1ed760"
    readonly property color onGreen: raceMode ? "white" : "#06210f"
    readonly property string face: Qt.platform.os !== "windows" ? "DejaVu Sans" : raceMode ? "Bahnschrift" : "Segoe UI Variable Display"

    function syncViz() {
        viz.gain = vizSens / 100
        viz.bassBoost = vizBass
        viz.smoothing = vizSmoothing
        viz.sourceMode = vizSource
    }
    onVizSensChanged: syncViz()
    onVizBassChanged: syncViz()
    onVizSmoothingChanged: syncViz()
    onVizSourceChanged: syncViz()
    Component.onCompleted: syncViz()

    // ---------------- playback + lyrics state ----------------
    property real pos: 0
    property var lyricLines: []
    property string plainLyrics: ""
    property bool lyricsLoading: false
    property bool instrumental: false
    property int currentLyric: -1
    property string trackKey: ""
    property bool lyricsResetting: false
    property var lyricCache: ({})

    onPosChanged: syncLyric()
    onLyricOffsetChanged: syncLyric()

    FrameAnimation { running: player.playing; onTriggered: root.pos = player.position }
    function startTrack() {
        trackKey = player.title + "|" + player.artist + "|" + player.album
        resetLyrics()
        lyricsLoading = true
        loadTimer.restart()
        artTimer.restart()
    }
    Connections {
        target: player
        function onTrackChanged() { root.startTrack() }
        function onPositionChanged() { root.pos = player.position }
        function onUpdated() {
            root.pos = player.position
            if (!player.connected && (root.lyricLines.length > 0 || root.plainLyrics !== "")) {
                root.resetLyrics()
                root.lyricsLoading = false
            }
        }
    }
    Timer { id: loadTimer; interval: 120; onTriggered: root.loadLyrics() }
    Timer { id: artTimer; interval: 2200; onTriggered: if (!player.hasArt && player.connected) root.loadItunesArt() }
    Timer { id: resetTimer; interval: 90; onTriggered: root.lyricsResetting = false }

    readonly property bool typing: activeFocusItem !== null && activeFocusItem.hasOwnProperty("cursorPosition")
    Shortcut { sequence: "Space"; enabled: !root.typing; onActivated: player.playPause() }
    Shortcut { sequence: "Left"; enabled: !root.typing; onActivated: player.seek(root.pos - 5000) }
    Shortcut { sequence: "Right"; enabled: !root.typing; onActivated: player.seek(root.pos + 5000) }
    Shortcut { sequence: "Escape"; onActivated: {
        if (root.settingsOpen) root.settingsOpen = false
        else root.libraryOpen = !root.libraryOpen
    } }

    function openLibrary() {
        libraryOpen = true
        if (spotify.loggedIn && spotify.playlists.length === 0 && !spotify.busy)
            spotify.loadPlaylists()
    }

    // ========================================================
    // LOGIC
    // ========================================================

    function request(url, callback) {
        var xhr = new XMLHttpRequest()
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return
            if (xhr.status === 200) {
                try {
                    callback(true, JSON.parse(xhr.responseText))
                } catch (e) {
                    callback(false, null)
                }
            } else {
                callback(false, null)
            }
        }
        xhr.open("GET", url)
        xhr.send()
    }

    function cleanTitle(t) {
        return t
            .replace(/\s*[-–]\s*(remaster(ed)?|\d{4}|live|mono|stereo|single|radio|deluxe|bonus).*$/i, "")
            .replace(/\s*[\(\[](feat|ft|with|remaster|live|deluxe|bonus)[^\)\]]*[\)\]]/ig, "")
            .trim()
    }

    function loadItunesArt() {
        var key = trackKey
        request("https://itunes.apple.com/search?entity=song&limit=1&term="
                + encodeURIComponent(player.title + " " + player.artist),
                function(ok, data) {
            if (key !== root.trackKey || !ok)
                return
            if (data.results && data.results.length && data.results[0].artworkUrl100)
                player.fetchFallbackArt(data.results[0].artworkUrl100.replace("100x100", "600x600"))
        })
    }

    function parseLyrics(text) {
        var out = []
        var lines = text.split(/\r?\n/)
        var tag = /\[(\d+):(\d+)(?:[.:](\d+))?\]/g

        for (var i = 0; i < lines.length; ++i) {
            var line = lines[i]
            var times = []
            var lastEnd = 0
            var m
            tag.lastIndex = 0

            while ((m = tag.exec(line)) !== null) {
                var ms = parseInt(m[1]) * 60000 + parseInt(m[2]) * 1000
                if (m[3])
                    ms += parseInt((m[3] + "00").substring(0, 3))
                times.push(ms)
                lastEnd = tag.lastIndex
            }

            if (times.length === 0)
                continue

            var txt = line.substring(lastEnd).trim()
            for (var t = 0; t < times.length; ++t)
                out.push({ time: times[t], text: txt })
        }

        out.sort(function(a, b) { return a.time - b.time })
        return out
    }

    function resetLyrics() {
        lyricsResetting = true
        lyricLines = []
        plainLyrics = ""
        instrumental = false
        currentLyric = -1
        resetTimer.restart()
    }

    function applyLyrics(data) {
        if (!data)
            return false

        if (data.syncedLyrics) {
            var parsed = parseLyrics(data.syncedLyrics)
            if (parsed.length > 0) {
                lyricsResetting = true
                lyricLines = parsed
                plainLyrics = ""
                instrumental = false
                currentLyric = -1
                resetTimer.restart()
                syncLyric()
                return true
            }
        }

        if (data.plainLyrics) {
            plainLyrics = data.plainLyrics
            return true
        }

        if (data.instrumental) {
            instrumental = true
            return true
        }
        return false
    }

    function pickLyrics(list, dur) {
        if (!list || !list.length)
            return null

        var best = null
        var bestDiff = 1e9
        for (var i = 0; i < list.length; ++i) {
            var it = list[i]
            if (!it.syncedLyrics)
                continue
            var diff = (dur > 0 && it.duration) ? Math.abs(it.duration - dur) : 5
            if (diff < bestDiff) {
                best = it
                bestDiff = diff
            }
        }
        if (best && (dur <= 0 || bestDiff <= 10))
            return best

        for (var j = 0; j < list.length; ++j)
            if (list[j].plainLyrics)
                return list[j]
        return null
    }

    function loadLyrics() {
        if (!player.connected) {
            lyricsLoading = false
            return
        }

        var key = trackKey
        if (lyricCache[key]) {
            applyLyrics(lyricCache[key])
            lyricsLoading = false
            return
        }

        var title = player.title
        var artist = player.artist
        var dur = Math.round(player.length / 1000)

        lyricsLoading = true

        var qs = "track_name=" + encodeURIComponent(title) + "&artist_name=" + encodeURIComponent(artist)
        if (player.album !== "")
            qs += "&album_name=" + encodeURIComponent(player.album)
        if (dur > 0)
            qs += "&duration=" + dur

        var sq = "track_name=" + encodeURIComponent(cleanTitle(title)) + "&artist_name=" + encodeURIComponent(artist)

        var base = "https://lrclib.net/api/"
        var done = false
        var pending = 2
        var plain = null

        function accept(data) {
            if (done || key !== root.trackKey)
                return
            done = true
            root.lyricCache[key] = data
            root.applyLyrics(data)
            root.lyricsLoading = false
        }

        function settle() {
            if (done || key !== root.trackKey)
                return
            if (--pending > 0)
                return

            if (plain) {
                accept(plain)
                return
            }

            root.request(base + "get?" + qs, function(ok, d) {
                if (done || key !== root.trackKey)
                    return
                if (ok && d && (d.syncedLyrics || d.plainLyrics || d.instrumental)) {
                    accept(d)
                } else {
                    done = true
                    root.lyricsLoading = false
                }
            })
        }

        function handle(ok, d) {
            if (done || key !== root.trackKey)
                return
            if (ok && d && (d.syncedLyrics || d.instrumental)) {
                accept(d)
                return
            }
            if (ok && d && d.plainLyrics && !plain)
                plain = d
            settle()
        }

        root.request(base + "get-cached?" + qs, handle)
        root.request(base + "search?" + sq, function(ok, list) {
            var pick = ok ? root.pickLyrics(list, dur) : null
            handle(pick !== null, pick)
        })
    }

    function lyricIndexAt(p) {
        var lines = lyricLines
        var lo = 0
        var hi = lines.length - 1
        var res = -1
        while (lo <= hi) {
            var mid = (lo + hi) >> 1
            if (lines[mid].time <= p) {
                res = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return res
    }

    function syncLyric() {
        if (lyricLines.length === 0) {
            if (currentLyric !== -1)
                currentLyric = -1
            return
        }
        var idx = lyricIndexAt(pos + lyricOffset)
        if (idx !== currentLyric)
            currentLyric = idx
    }

    function formatTime(ms) {
        if (!ms || ms < 0)
            return "0:00"
        var total = Math.floor(ms / 1000)
        var minutes = Math.floor(total / 60)
        var seconds = total % 60
        return minutes + ":" + (seconds < 10 ? "0" : "") + seconds
    }

    function mix(c1, c2, t) {
        return Qt.rgba(c1.r + (c2.r - c1.r) * t,
                       c1.g + (c2.g - c1.g) * t,
                       c1.b + (c2.b - c1.b) * t, 1)
    }
    // ================= building blocks =================
    component Label: Text {
        color: "white"
        font.family: root.face
        font.italic: root.raceMode
        font.pixelSize: 13
        elide: Text.ElideRight
        textFormat: Text.PlainText
    }

    component Icon: Item {
        id: ic
        property string name: "play"
        property color color: "white"
        property real size: 20
        readonly property var filled: ({
            play: "M8 5 L19 12 L8 19 Z",
            pause: "M6 5 H10 V19 H6 Z M14 5 H18 V19 H14 Z",
            next: "M6 6 L15 12 L6 18 Z M16 6 H18.5 V18 H16 Z",
            prev: "M18 6 L9 12 L18 18 Z M5.5 6 H8 V18 H5.5 Z",
            volume: "M3 9 H7 L12 5 V19 L7 15 H3 Z",
            lock: "M7 10 V8 A5 5 0 0 1 17 8 V10 H19 V21 H5 V10 Z M9 10 H15 V8 A3 3 0 0 0 9 8 Z",
            bolt: "M13 2 L4 14 H10 L9 22 L20 9 H13.5 Z",
            flag: "M5 3 H7 V21 H5 Z M8 4 H12 V8 H8 Z M16 4 H20 V8 H16 Z M12 8 H16 V12 H12 Z M8 12 H12 V14 H8 Z M16 12 H20 V14 H16 Z",
            moon: "M20 14.5 A8.5 8.5 0 1 1 9.5 4 A7 7 0 0 0 20 14.5 Z",
            square: "M5 5 H19 V19 H5 Z",
            pin: "M8 3 H16 L15 10 L18 14 H13 V21 L11 21 V14 H6 L9 10 Z"
        })
        readonly property var stroked: ({
            shuffle: "M3 7 H7 L15 17 H20 M3 17 H7 L15 7 H20 M17.5 4.5 L20.5 7 L17.5 9.5 M17.5 14.5 L20.5 17 L17.5 19.5",
            repeat: "M4 12 V10 Q4 7 7 7 H19 M16.5 4.5 L19.5 7 L16.5 9.5 M20 12 V14 Q20 17 17 17 H5 M7.5 14.5 L4.5 17 L7.5 19.5",
            volume: "M15 9 Q17 12 15 15 M17.5 6.5 Q21.5 12 17.5 17.5",
            lyrics: "M4 6 H20 M4 12 H14 M4 18 H17",
            list: "M4 6 H20 M4 11 H20 M4 16 H12 M16 14 V20 L21 17 Z",
            sliders: "M4 7 H20 M4 17 H20 M9 4.5 V9.5 M15 14.5 V19.5",
            close: "M7 7 L17 17 M17 7 L7 17",
            mini: "M4 5 H20 V19 H4 Z M12 12 H17.5 V16 H12 Z",
            grip: "M20 9 L9 20 M20 15 L15 20",
            pip: "M3 5 H21 V19 H3 Z M7 15.5 H17",
            back: "M19 12 H5 M11 6 L5 12 L11 18",
            home: "M4 11 L12 4 L20 11 V20 H4 Z",
            search: "M10.5 4 A6.5 6.5 0 1 1 10.4 4 Z M15.5 15.5 L20 20",
            info: "M12 3 A9 9 0 1 1 11.9 3 Z M12 11 V17 M12 7.5 V7.6",
            image: "M4 5 H20 V19 H4 Z M5 17 L10 11 L14 15 L16 13 L19 17",
            viz: "M4 10 V14 M8 6 V18 M12 3 V21 M16 7 V17 M20 10 V14"
        })
        width: size; height: size
        Shape {
            width: 24; height: 24
            anchors.centerIn: parent
            scale: ic.size / 24
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                fillColor: ic.filled[ic.name] ? ic.color : "transparent"
                strokeColor: "transparent"; strokeWidth: -1
                PathSvg { path: ic.filled[ic.name] || "" }
            }
            ShapePath {
                fillColor: "transparent"
                strokeColor: ic.stroked[ic.name] ? ic.color : "transparent"
                strokeWidth: 2; capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                PathSvg { path: ic.stroked[ic.name] || "" }
            }
        }
    }

    component Btn: Rectangle {
        id: b
        property alias icon: bi.name
        property real iconSize: 18
        property bool active: false
        property color tint: "white"
        signal clicked()
        width: 34; height: 34; radius: height / 2
        color: bm.containsMouse ? "#22ffffff" : "transparent"
        scale: bm.pressed ? 0.9 : 1
        Behavior on scale { NumberAnimation { duration: 90 } }
        Icon { id: bi; anchors.centerIn: parent; size: b.iconSize; color: b.active ? root.green : b.tint }
        MouseArea { id: bm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: b.clicked() }
    }

    // points of a wavy circle (the scalloped "cookie" shape)
    function cookie(cx, cy, r, lobes, depth, phase) {
        var p = []
        for (var i = 0; i <= 180; ++i) {
            var a = i / 180 * Math.PI * 2
            var k = r * (1 + depth * Math.cos(a * lobes + phase))
            p.push(Qt.point(cx + Math.cos(a) * k, cy + Math.sin(a) * k))
        }
        return p
    }

    component Cookie: Shape {
        id: ck
        property color color: "white"
        property int lobes: 14
        property real depth: 0.035
        property real phase: 0
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            fillColor: ck.color; strokeColor: "transparent"; strokeWidth: -1
            PathPolyline { path: root.cookie(ck.width / 2, ck.height / 2, Math.min(ck.width, ck.height) / 2 / (1 + ck.depth), ck.lobes, ck.depth, ck.phase) }
        }
    }

    component Cover: Item {
        id: cv
        property url source
        property real radius: 8
        property bool flip: false            // which of the two images is in front
        readonly property Image front: flip ? imgB : imgA
        function load() {
            if (front.source == source) return
            var back = flip ? imgA : imgB
            // a new source flips from the image's status handler once it has loaded
            if (source == "" || (back.source == source && back.status === Image.Ready)) {
                back.source = source
                flip = !flip
            } else {
                back.source = source
            }
        }
        onSourceChanged: load()
        Component.onCompleted: load()
        Rectangle { anchors.fill: parent; radius: cv.radius; color: "#22ffffff" }
        Item {
            id: pics
            anchors.fill: parent; visible: false; layer.enabled: true
            Image {
                id: imgA
                anchors.fill: parent; asynchronous: true; fillMode: Image.PreserveAspectCrop; sourceSize: Qt.size(600, 600)
                opacity: cv.flip ? 0 : 1
                Behavior on opacity { NumberAnimation { duration: 500 } }
                onStatusChanged: if (status === Image.Ready && cv.flip && source == cv.source) cv.flip = false
            }
            Image {
                id: imgB
                anchors.fill: parent; asynchronous: true; fillMode: Image.PreserveAspectCrop; sourceSize: Qt.size(600, 600)
                opacity: cv.flip ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 500 } }
                onStatusChanged: if (status === Image.Ready && !cv.flip && source == cv.source) cv.flip = true
            }
        }
        Rectangle { id: cvMask; anchors.fill: parent; radius: cv.radius; visible: false; layer.enabled: true }
        MultiEffect { anchors.fill: parent; source: pics; maskEnabled: true; maskSource: cvMask; visible: cv.front.status === Image.Ready }
    }

    component Slide: Item {
        id: sl
        property real value: 0
        property real from: 0
        property real to: 1
        property color fill: "white"
        readonly property bool pressed: sm.pressed
        readonly property real frac: Math.max(0, Math.min(1, (value - from) / (to - from)))
        signal moved(real v)
        height: 20
        Rectangle { y: 7.5; width: parent.width; height: 5; radius: 2.5; color: "#38ffffff" }
        Rectangle { y: 7.5; width: parent.width * sl.frac; height: 5; radius: 2.5; color: sl.fill }
        Rectangle { x: parent.width * sl.frac - 2; y: 2; width: 4; height: 16; radius: 2; color: "white" }
        MouseArea {
            id: sm
            anchors.fill: parent; cursorShape: Qt.PointingHandCursor; preventStealing: true
            function put(x) { sl.moved(sl.from + Math.max(0, Math.min(1, x / width)) * (sl.to - sl.from)) }
            onPressed: (m) => put(m.x)
            onPositionChanged: (m) => put(m.x)
        }
    }

    component Seek: Item {
        id: sk
        property real preview: -1
        property color fill: "white"
        property real phase: 0
        readonly property real value: preview >= 0 ? preview : root.pos
        readonly property real frac: player.length > 0 ? Math.max(0, Math.min(1, value / player.length)) : 0
        height: 18
        NumberAnimation on phase { from: 0; to: Math.PI * 2; duration: 1100; loops: Animation.Infinite; running: player.playing && root.wavySeek && !root.raceMode && sk.visible }
        function wave(w, ph) {
            var p = [], amp = root.wavySeek && !root.raceMode && player.playing ? 2.6 : 0
            for (var x = 0; x < w; x += 2) p.push(Qt.point(x, 9 + Math.sin(x / 4.5 - ph) * amp))
            p.push(Qt.point(Math.max(0, w), 9 + Math.sin(w / 4.5 - ph) * amp))
            return p
        }
        Rectangle { x: parent.width * sk.frac; y: 8; width: parent.width - x; height: 3; radius: 1.5; color: "#38ffffff" }
        Shape {
            anchors.fill: parent; preferredRendererType: Shape.CurveRenderer; visible: sk.frac > 0.004
            ShapePath {
                strokeColor: sk.fill; strokeWidth: 3; fillColor: "transparent"; capStyle: ShapePath.RoundCap
                PathPolyline { path: sk.wave(sk.width * sk.frac, sk.phase) }
            }
        }
        Row {                       // chequered finish line
            visible: root.raceMode
            anchors.right: parent.right; y: 3
            Repeater {
                model: 3
                Column {
                    id: chq
                    required property int index
                    Repeater { model: 3; Rectangle { required property int index; width: 4; height: 4; color: (index + chq.index) % 2 ? "#111" : "white" } }
                }
            }
        }
        Rectangle {                 // the car
            visible: root.raceMode
            x: parent.width * sk.frac - 8; y: 5; width: 16; height: 8; radius: 3; color: "#ffd400"
            Rectangle { x: 2; y: -2; width: 4; height: 12; radius: 1; color: "#111" }
            Rectangle { x: 10; y: -1; width: 3; height: 10; radius: 1; color: "#111" }
        }
        MouseArea {
            anchors.fill: parent; enabled: player.length > 0; cursorShape: Qt.PointingHandCursor; preventStealing: true
            function at(x) { return Math.max(0, Math.min(1, x / width)) * player.length }
            onPressed: (m) => sk.preview = at(m.x)
            onPositionChanged: (m) => sk.preview = at(m.x)
            onReleased: { player.seek(sk.preview); sk.preview = -1 }
            onCanceled: sk.preview = -1
        }
    }

    component PlayButton: Item {
        id: pb
        property color color: "white"
        property color ink: "#111"
        width: 52; height: 52
        scale: pm.pressed ? 0.92 : 1
        Rectangle { anchors.centerIn: parent; width: parent.width * 1.3; height: width; radius: width / 2; color: pb.color; opacity: ph.hovered ? 0.2 : 0; Behavior on opacity { NumberAnimation { duration: 160 } } }
        HoverHandler { id: ph }
        Cookie { anchors.fill: parent; color: pb.color; lobes: 9; depth: 0.05; rotation: ph.hovered ? 40 : 0; Behavior on rotation { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } } }
        Icon { anchors.centerIn: parent; name: player.playing ? "pause" : "play"; color: pb.ink; size: pb.width * 0.46 }
        MouseArea { id: pm; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: player.playPause() }
    }

    component Lyrics: Item {
        id: ly
        property real textSize: root.lyricSize
        ListView {
            id: lv
            anchors.fill: parent
            clip: true
            layer.enabled: true
            layer.effect: MultiEffect { maskEnabled: true; maskSource: fade; maskThresholdMin: 0.01; maskSpreadAtMin: 1 }
            spacing: ly.textSize * 0.55
            boundsBehavior: Flickable.StopAtBounds
            model: root.lyricLines
            opacity: root.lyricsResetting ? 0 : 1
            Behavior on opacity { NumberAnimation { duration: 180 } }
            currentIndex: root.currentLyric
            preferredHighlightBegin: height * 0.34
            preferredHighlightEnd: height * 0.34
            highlightRangeMode: ListView.ApplyRange
            highlightMoveDuration: 450
            highlightMoveVelocity: -1
            header: Item { height: lv.height * 0.3 }
            footer: Item { height: lv.height * 0.6 }
            delegate: Item {
                id: ln
                required property var modelData
                required property int index
                readonly property bool now: index === root.currentLyric
                width: lv.width
                height: tx.implicitHeight + ly.textSize * 0.7
                Rectangle {
                    width: Math.min(parent.width, tx.paintedWidth + 28); height: parent.height
                    color: ln.now ? "#14ffffff" : (lm.containsMouse ? "#0dffffff" : "transparent")
                    radius: root.raceMode ? 2 : 14
                    Rectangle { visible: root.raceMode && ln.now; width: 5; height: parent.height; color: "#ff2a1f" }
                }
                Label {
                    id: tx
                    x: 14; width: parent.width - 28
                    anchors.verticalCenter: parent.verticalCenter
                    text: ln.modelData.text === "" ? "♪" : ln.modelData.text
                    font.pixelSize: ly.textSize; font.weight: Font.Bold
                    wrapMode: Text.Wrap; elide: Text.ElideNone
                    readonly property int away: root.currentLyric < 0 ? 1 : Math.abs(ln.index - root.currentLyric)
                    opacity: ln.now ? 1 : Math.max(0.16, 0.48 - away * 0.07)
                    Behavior on opacity { NumberAnimation { duration: 250 } }
                    transformOrigin: Item.Left
                    scale: ln.now ? 1 : 0.94
                    Behavior on scale { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }
                    layer.enabled: ln.now
                    layer.effect: MultiEffect { shadowEnabled: true; shadowColor: "white"; shadowBlur: 0.9; shadowOpacity: 0.75; shadowHorizontalOffset: 0; shadowVerticalOffset: 0; autoPaddingEnabled: true }
                }
                MouseArea {
                    id: lm
                    anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: player.seek(Math.max(0, ln.modelData.time - root.lyricOffset))
                }
            }
        }
        Rectangle {             // fades the lyric list out at both ends
            id: fade
            anchors.fill: parent; visible: false; layer.enabled: true
            gradient: Gradient {
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 0.14; color: "white" }
                GradientStop { position: 0.8; color: "white" }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }
        Flickable {
            anchors.fill: parent; clip: true
            visible: root.lyricLines.length === 0 && root.plainLyrics !== ""
            contentHeight: plain.implicitHeight + 80
            Label {
                id: plain; y: 40; x: 14; width: parent.width - 28
                text: root.plainLyrics; wrapMode: Text.Wrap; elide: Text.ElideNone
                font.pixelSize: ly.textSize * 0.72; font.weight: Font.DemiBold; opacity: 0.75; lineHeight: 1.4
            }
        }
        Label {
            anchors.centerIn: parent; width: parent.width - 40; horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap; opacity: 0.55; font.pixelSize: 16
            visible: root.lyricLines.length === 0 && root.plainLyrics === ""
            text: !player.connected ? "Lyrics show up here when a song plays"
                : root.lyricsLoading ? "Finding lyrics…" : root.instrumental ? "Instrumental" : "No lyrics found for this song"
        }
    }

    // ================= background =================
    Item {
        id: bg
        anchors.fill: parent
        clip: true
        scale: 1 + root.punch * 0.05 * root.madPower
        transform: Translate { x: -root.shakeX; y: -root.shakeY }
        property real t: 0
        property real bass: 0
        FrameAnimation {
            running: root.liveBackground && !root.libraryOpen && !root.mini
            onTriggered: {
                bg.t += frameTime * (player.playing ? 1 : 0.25)
                bg.bass += (viz.bass * root.bgReact - bg.bass) * Math.min(1, frameTime * 5)
            }
        }
        Rectangle { anchors.fill: parent; color: Qt.darker(root.accent, 3.2) }
        Image {
            id: artBackdrop
            anchors.centerIn: parent
            width: Math.hypot(parent.width, parent.height) * 1.05; height: width
            source: root.bgBlur > 6 ? player.backdropUrl.replace("/bg/", "/bgsoft/") : player.backdropUrl
            visible: player.hasArt && !root.raceMode; opacity: 0.55
            rotation: bg.t * 2.5
            scale: 1 + bg.bass * 0.05
        }
        // drifting soft blobs
        Item {
            id: blobs
            anchors.fill: parent
            visible: false
            layer.enabled: true
            Repeater {
                model: 6
                Cookie {
                    required property int index
                    width: bg.width * (0.28 + (index % 3) * 0.09); height: width
                    x: bg.width * (0.5 + 0.46 * Math.sin(bg.t * (0.07 + index * 0.012) + index * 1.9)) - width / 2
                    y: bg.height * (0.5 + 0.46 * Math.cos(bg.t * (0.09 + index * 0.009) + index * 2.7)) - height / 2
                    scale: 1 + bg.bass * 0.18
                    rotation: bg.t * (index % 2 ? 6 : -5)
                    lobes: 5 + index % 4; depth: 0.14
                    color: index % 2 ? Qt.lighter(root.accent, 1.15) : Qt.darker(root.accent, 1.9)
                }
            }
        }
        MultiEffect {
            anchors.fill: blobs; source: blobs
            visible: !root.raceMode
            blurEnabled: true; blur: 0.4 + root.bgBlur * 0.06; blurMax: 64; blurMultiplier: 1.5
            opacity: 0.6
        }
        Rectangle { anchors.fill: parent; color: "black"; opacity: root.backgroundDim; visible: !root.raceMode }

        // floating dust that drifts up and brightens with the bass
        Repeater {
            model: root.particles && !root.raceMode ? 34 : 0
            Rectangle {
                required property int index
                readonly property real life: (bg.t * (0.012 + (index % 7) * 0.004) + index * 0.381) % 1
                width: 2 + index % 4; height: width; radius: width / 2
                x: bg.width * ((index * 0.618) % 1) + Math.sin(bg.t * 0.4 + index) * 18
                y: bg.height * (1 - life)
                color: index % 3 ? "white" : Qt.lighter(root.accent2, 1.2)
                opacity: Math.sin(life * Math.PI) * (0.18 + bg.bass * 0.5)
            }
        }
        // darken the edges so the content stands out
        Shape {
            anchors.fill: parent
            ShapePath {
                strokeColor: "transparent"; strokeWidth: -1
                fillGradient: RadialGradient {
                    centerX: bg.width / 2; centerY: bg.height * 0.45; focalX: centerX; focalY: centerY
                    centerRadius: Math.max(bg.width, bg.height) * 0.72
                    GradientStop { position: 0.35; color: "transparent" }
                    GradientStop { position: 1.0; color: "#a6000000" }
                }
                PathSvg { path: "M0 0 H" + bg.width + " V" + bg.height + " H0 Z" }
            }
        }

        // racing: carbon fibre, speed streaks and a red/white kerb
        Item {
            anchors.fill: parent
            visible: root.raceMode
            Canvas {
                anchors.fill: parent
                onPaint: {
                    var c = getContext("2d")
                    c.fillStyle = "#0b0c0e"; c.fillRect(0, 0, width, height)
                    for (var y = 0; y < height; y += 8)
                        for (var x = 0; x < width; x += 8) {
                            c.fillStyle = ((x + y) / 8) % 2 ? "#15171a" : "#101114"
                            c.fillRect(x, y, 7, 7)
                        }
                }
            }
            Repeater {
                model: root.raceMode ? 26 : 0
                Rectangle {
                    required property int index
                    readonly property real speed: 0.10 + (index * 37 % 17) / 60
                    width: 60 + (index * 53 % 190); height: index % 5 === 0 ? 3 : 1.5
                    x: bg.width - ((bg.t * speed * (1 + bg.bass) + index * 0.137) % 1) * (bg.width + width)
                    y: bg.height * ((index * 0.618) % 1)
                    color: index % 4 === 0 ? "#ff2a1f" : "white"
                    opacity: 0.07 + bg.bass * 0.18
                }
            }
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.6; color: "transparent" }
                    GradientStop { position: 1.0; color: "#66ff2a1f" }
                }
            }
            Row {
                anchors.bottom: parent.bottom
                Repeater { model: Math.ceil(bg.width / 34); Rectangle { required property int index; width: 34; height: 7; color: index % 2 ? "#f2f2f2" : "#d5140c" } }
            }
        }
    }

    // ================= visualizers =================
    component LinearViz: Item {
        id: lz
        readonly property int n: 48
        // mirrored: bass peaks sit towards both sides
        function level(i) {
            viz.frame
            var half = (n - 1) / 2
            var d = Math.abs(i - half) / half               // 0 centre .. 1 edge
            var f = Math.abs(d - 0.62) / 0.62
            return viz.bar(Math.round(Math.min(1, f) * (viz.barCount - 1)))
        }
        Repeater {
            model: root.vizShape === 0 && lz.visible ? lz.n : 0
            Rectangle {
                required property int index
                readonly property real gap: 4
                width: (lz.width - gap * (lz.n - 1)) / lz.n
                height: Math.max(width, lz.level(index) * lz.height)
                x: index * (width + gap); y: lz.height - height
                radius: width / 2
                color: !root.raceMode ? Qt.rgba(root.accent.r + (root.accent2.r - root.accent.r) * index / lz.n,
                                              root.accent.g + (root.accent2.g - root.accent.g) * index / lz.n,
                                              root.accent.b + (root.accent2.b - root.accent.b) * index / lz.n, 1) : height > lz.height * 0.7 ? "#ff2a1f" : height > lz.height * 0.4 ? "#ffd400" : "#2fe06a"
                opacity: root.raceMode ? 0.9 : 0.75
                Rectangle { y: 2; width: parent.width; height: Math.max(3, parent.height * 0.18); radius: parent.radius; color: "white"; opacity: 0.18 }
            }
        }
        Shape {
            anchors.fill: parent; visible: root.vizShape === 1; preferredRendererType: Shape.CurveRenderer
            ShapePath {
                fillColor: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.55); strokeColor: "transparent"; strokeWidth: -1
                PathPolyline {
                    path: {
                        if (root.vizShape !== 1 || !lz.visible) return []
                        var p = [Qt.point(0, lz.height)]
                        for (var i = 0; i < lz.n - 1; ++i) {
                            var a = lz.level(i), b = lz.level(i + 1)
                            for (var s = 0; s < 4; ++s) {
                                var k = (1 - Math.cos(s / 4 * Math.PI)) / 2
                                p.push(Qt.point((i + s / 4) / (lz.n - 1) * lz.width, lz.height - 6 - (a + (b - a) * k) * (lz.height - 6)))
                            }
                        }
                        p.push(Qt.point(lz.width, lz.height - 6), Qt.point(lz.width, lz.height), Qt.point(0, lz.height))
                        return p
                    }
                }
            }
        }
    }

    component ArtStage: Item {
        id: st
        readonly property bool ring: !root.raceMode && root.showVisualizer && root.vizMode === 1
        readonly property real disc: width * (ring ? 0.72 : 1)
        property real spin: 0
        readonly property bool record: root.vinyl && !root.raceMode
        NumberAnimation on spin { from: 0; to: 360; duration: 40000; loops: Animation.Infinite; running: player.playing && st.ring }
        property real kick: 0
        FrameAnimation {
            running: st.visible && !root.mini && !root.libraryOpen
            onTriggered: st.kick += ((player.playing ? viz.bass : 0) - st.kick) * Math.min(1, frameTime * 12)
        }
        function blend(a, b, t) { return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, 1) }
        Shape {                              // coloured halo
            anchors.centerIn: parent; width: st.width * 1.7; height: width
            opacity: 0.35 + st.kick * 0.5
            scale: 0.95 + st.kick * 0.1
            ShapePath {
                strokeColor: "transparent"; strokeWidth: -1
                fillGradient: RadialGradient {
                    centerX: st.width * 0.85; centerY: centerX; focalX: centerX; focalY: centerY; centerRadius: centerX
                    GradientStop { position: 0.0; color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.75) }
                    GradientStop { position: 0.55; color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.28) }
                    GradientStop { position: 1.0; color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0) }
                }
                PathSvg { path: "M0 0 H" + st.width * 1.7 + " V" + st.width * 1.7 + " H0 Z" }
            }
        }
        function level(t) {                 // t 0..1 round the circle, mirrored
            viz.frame
            var f = t < 0.5 ? t * 2 : (1 - t) * 2
            return viz.bar(Math.round(f * (viz.barCount - 1) * 0.8))
        }
        // circular bars
        Repeater {
            model: st.ring && root.vizShape === 0 ? 80 : 0
            Item {
                required property int index
                x: st.width / 2; y: st.height / 2
                rotation: index / 80 * 360
                Rectangle {
                    x: -1.75; width: 3.5; radius: 1.75
                    height: 4 + st.level(index / 80) * st.width * 0.13
                    y: -st.disc / 2 - 5 - height
                    color: st.blend(Qt.lighter(root.accent, 1.35), root.accent2, 1 - Math.abs(1 - index / 40)); opacity: 0.9
                }
            }
        }
        // circular wave
        Shape {
            anchors.fill: parent; visible: st.ring && root.vizShape === 1; preferredRendererType: Shape.CurveRenderer
            ShapePath {
                fillColor: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.6); strokeColor: "transparent"; strokeWidth: -1
                PathPolyline {
                    path: {
                        if (!st.ring || root.vizShape !== 1) return []
                        var p = [], n = 24, v = []
                        for (var i = 0; i < n; ++i) v.push(st.level(i / n))
                        for (var j = 0; j <= n * 6; ++j) {
                            var at = j / 6, i0 = Math.floor(at) % n, k = (1 - Math.cos((at % 1) * Math.PI)) / 2
                            var lvl = v[i0] + (v[(i0 + 1) % n] - v[i0]) * k
                            var r = st.disc / 2 + 8 + lvl * st.width * 0.13, a = j / (n * 6) * Math.PI * 2 - Math.PI / 2
                            p.push(Qt.point(st.width / 2 + Math.cos(a) * r, st.height / 2 + Math.sin(a) * r))
                        }
                        return p
                    }
                }
            }
        }
        Cookie {
            visible: st.ring && !st.record
            anchors.centerIn: parent; width: st.disc; height: width
            scale: 1 + st.kick * 0.035
            color: Qt.lighter(root.accent, 1.3); lobes: 18; depth: 0.028
            rotation: st.spin
        }
        // rev counter
        Repeater {
            model: root.raceMode ? 46 : 0
            Item {
                id: tick
                required property int index
                readonly property bool lit: index / 46 <= root.rev
                readonly property bool red: index > 36
                x: st.width / 2; y: st.height / 2
                rotation: -135 + index * 6
                Rectangle {
                    x: -width / 2; y: -st.width / 2
                    width: st.width * 0.018; height: st.width * (tick.index % 5 === 0 ? 0.095 : 0.065)
                    color: tick.lit ? (tick.red ? "#ff2a1f" : "#ffd400") : (tick.red ? "#55ff2a1f" : "#30ffffff")
                }
            }
        }
        Cover {
            visible: root.raceMode
            anchors.centerIn: parent; width: st.width * 0.66; height: width; radius: width / 2
            source: player.coverUrl
        }
        Rectangle {             // gear indicator
            visible: root.raceMode
            anchors.horizontalCenter: parent.horizontalCenter; anchors.bottom: parent.bottom
            width: st.width * 0.2; height: width * 0.86; radius: 8; color: "#e60b0c0e"; border.width: 2; border.color: "#ff2a1f"
            Label { anchors.centerIn: parent; font.pixelSize: parent.height * 0.7; font.bold: true; text: player.playing ? 1 + Math.min(7, Math.floor(root.rev * 8)) : "N" }
        }
        Repeater {              // soft shadow behind the square artwork
            model: st.ring || st.record || root.raceMode ? 0 : 6
            Rectangle {
                required property int index
                anchors.centerIn: art; anchors.verticalCenterOffset: 8
                width: art.width + index * 6; height: width; radius: art.radius + index * 3
                color: "#10000000"
            }
        }
        Cover {
            id: art
            visible: !root.raceMode && !st.record
            anchors.centerIn: parent
            width: st.ring ? st.disc * 0.68 : st.width; height: width
            radius: st.ring ? width * 0.1 : 16
            scale: 1 + st.kick * (st.ring ? 0.045 : 0.02)
            source: player.coverUrl
        }
        Item {                               // vinyl record
            id: disc
            visible: st.record
            anchors.centerIn: parent; width: st.disc; height: width
            scale: 1 + st.kick * 0.025
            Rectangle { anchors.fill: parent; radius: width / 2; color: "#0c0c0e"; border.width: 2; border.color: "#33ffffff" }
            Repeater {
                model: 9
                Rectangle {
                    required property int index
                    anchors.centerIn: parent; width: disc.width * (0.95 - index * 0.04); height: width; radius: width / 2
                    color: "transparent"; border.width: 1; border.color: index % 3 === 0 ? "#2affffff" : "#14ffffff"
                }
            }
            Cover {
                anchors.centerIn: parent; width: parent.width * 0.56; height: width; radius: width / 2
                source: player.coverUrl
                NumberAnimation on rotation { from: 0; to: 360; duration: 8000; loops: Animation.Infinite; running: st.record; paused: running && !player.playing }
            }
            Shape {                          // light catching the grooves
                anchors.fill: parent; preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeColor: "transparent"; strokeWidth: -1
                    fillGradient: ConicalGradient {
                        centerX: disc.width / 2; centerY: centerX; angle: 25
                        GradientStop { position: 0.0; color: "#00ffffff" }
                        GradientStop { position: 0.08; color: "#30ffffff" }
                        GradientStop { position: 0.16; color: "#00ffffff" }
                        GradientStop { position: 0.5; color: "#00ffffff" }
                        GradientStop { position: 0.58; color: "#30ffffff" }
                        GradientStop { position: 0.66; color: "#00ffffff" }
                        GradientStop { position: 1.0; color: "#00ffffff" }
                    }
                    PathAngleArc { centerX: disc.width / 2; centerY: centerX; radiusX: centerX - 2; radiusY: radiusX; startAngle: 0; sweepAngle: 360 }
                }
            }
            Rectangle { anchors.centerIn: parent; width: 12; height: 12; radius: 6; color: "#0c0c0e"; border.color: "#88ffffff" }
        }
    }

    component Transport: Row {
        property real big: 52
        spacing: 16
        Btn { anchors.verticalCenter: parent.verticalCenter; icon: "shuffle"; active: player.shuffle; onClicked: player.toggleShuffle() }
        Btn { anchors.verticalCenter: parent.verticalCenter; icon: "prev"; onClicked: player.previous() }
        PlayButton { width: parent.big; height: parent.big }
        Btn { anchors.verticalCenter: parent.verticalCenter; icon: "next"; onClicked: player.next() }
        Btn {
            anchors.verticalCenter: parent.verticalCenter; icon: "repeat"; active: player.repeatMode > 0; onClicked: player.cycleRepeat()
            Label { visible: player.repeatMode === 1; text: "1"; color: root.green; font.pixelSize: 9; font.bold: true; anchors.centerIn: parent }
        }
    }

    // ================= mad effects =================
    Item {
        id: mad
        anchors.fill: parent
        visible: root.madMode && !root.libraryOpen
        readonly property real cx: leftCol.width / 2
        readonly property real cy: stack.y + stage.height / 2
        readonly property real reach: Math.hypot(width, height)
        property real t: 0
        FrameAnimation { running: mad.visible && !root.mini; onTriggered: mad.t += frameTime * (player.playing ? 1 + root.punch * 2.5 : 0.15) }

        Rectangle { anchors.fill: parent; color: "black"; opacity: 0.55 }

        // warp-speed lines flying out from the artwork
        Repeater {
            model: root.madMode ? 90 : 0
            Item {
                id: ray
                required property int index
                readonly property real life: (mad.t * (0.35 + (index % 9) * 0.06) + index * 0.618) % 1
                x: mad.cx; y: mad.cy
                rotation: index * 137.508
                Rectangle {
                    x: 90 + ray.life * ray.life * mad.reach * 0.8; y: -height / 2
                    width: 12 + ray.life * 150 * root.madPower * (1 + root.punch)
                    height: 1 + ray.life * 3.5; radius: height / 2
                    color: ray.index % 3 === 0 ? "white" : ray.index % 3 === 1 ? root.accent : root.accent2
                    opacity: ray.life * 0.8
                }
            }
        }
        // shockwaves
        Repeater {
            model: root.madMode ? 5 : 0
            Rectangle {
                id: ring
                required property int index
                property real grow: 1
                x: mad.cx - width / 2; y: mad.cy - height / 2
                width: 160 + grow * mad.reach * 0.9; height: width; radius: width / 2
                color: "transparent"
                border.width: 1 + (1 - grow) * 16 * root.madPower
                border.color: index % 2 ? root.accent2 : root.accent
                opacity: (1 - grow) * 0.85
                visible: grow < 1
                NumberAnimation { id: boom; target: ring; property: "grow"; from: 0; to: 1; duration: 750; easing.type: Easing.OutCubic }
                Connections { target: root; function onHit() { if (root.hits % 5 === ring.index) boom.restart() } }
            }
        }
        // sparks bursting on the beat
        Item {
            id: burst
            property real go: 1
            property int seed: 0
            NumberAnimation { id: fly; target: burst; property: "go"; from: 0; to: 1; duration: 650; easing.type: Easing.OutQuad }
            Connections { target: root; function onHit() { burst.seed = root.hits; fly.restart() } }
            Repeater {
                model: root.madMode ? 46 : 0
                Rectangle {
                    required property int index
                    readonly property real angle: index * 2.39996 + burst.seed
                    readonly property real far: 150 + (index * 71 % 260) * root.madPower
                    x: mad.cx + Math.cos(angle) * (110 + far * burst.go)
                    y: mad.cy + Math.sin(angle) * (110 + far * burst.go) + burst.go * burst.go * 90
                    width: 3 + index % 5; height: width; radius: index % 3 ? width / 2 : 0
                    rotation: burst.go * 360
                    color: index % 4 === 0 ? "white" : index % 2 ? root.accent : root.accent2
                    opacity: 1 - burst.go
                }
            }
        }
    }

    // ================= now playing =================
    Item {
        id: now
        anchors.fill: parent
        transform: Translate { x: root.shakeX; y: root.shakeY }
        visible: opacity > 0
        opacity: root.libraryOpen ? 0 : 1
        Behavior on opacity { NumberAnimation { duration: 200 } }
        readonly property bool split: root.layoutMode === 1
        readonly property real vizH: root.showVisualizer && root.vizMode === 0 ? Math.min(130, height * 0.17) : 0

        Item {
            id: leftCol
            width: now.split ? parent.width * 0.44 : parent.width
            height: parent.height - now.vizH
            Behavior on width { NumberAnimation { duration: 350; easing.type: Easing.OutCubic } }
            Column {
                id: stack
                anchors.centerIn: parent
                anchors.verticalCenterOffset: 8
                width: Math.min(360, parent.width - 60)
                spacing: 8
                ArtStage {
                    id: stage
                    scale: 1 + root.punch * 0.11 * root.madPower
                    rotation: root.madMode ? root.punch * (root.hits % 2 ? 3 : -3) * root.madPower : 0
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.max(150, Math.min(stack.width, leftCol.height - 270))
                    height: width
                }
                Item { width: 1; height: 8 }
                Label {
                    id: songTitle
                    width: parent.width; horizontalAlignment: Text.AlignHCenter; font.pixelSize: 25; font.weight: Font.Bold
                    text: player.connected ? player.title : "Nothing playing"
                    transform: Translate { id: rise }
                    Repeater {
                        model: root.madMode ? 2 : 0
                        Label {
                            required property int index
                            z: -1
                            x: (index ? 1 : -1) * (2 + root.punch * 9 * root.madPower)
                            width: songTitle.width; horizontalAlignment: Text.AlignHCenter
                            font: songTitle.font; text: songTitle.text
                            color: index ? "#00e5ff" : "#ff1f5a"; opacity: 0.75
                        }
                    }
                    onTextChanged: arrive.restart()
                    ParallelAnimation {
                        id: arrive
                        NumberAnimation { target: songTitle; property: "opacity"; from: 0; to: 1; duration: 450 }
                        NumberAnimation { target: rise; property: "y"; from: 12; to: 0; duration: 450; easing.type: Easing.OutCubic }
                    }
                }
                Label { width: parent.width; horizontalAlignment: Text.AlignHCenter; font.pixelSize: 14; opacity: 0.7; text: player.connected ? player.artist : "Play something in Spotify" }
                Label { width: parent.width; horizontalAlignment: Text.AlignHCenter; font.pixelSize: 11; opacity: 0.4; text: player.album }
                Item {
                    width: parent.width; height: 20
                    Label { anchors.verticalCenter: parent.verticalCenter; font.pixelSize: 11; opacity: 0.6; text: root.clock(mainSeek.value) }
                    Seek { id: mainSeek; x: 48; width: parent.width - 104; fill: root.raceMode ? "#ff2a1f" : "white"; anchors.verticalCenter: parent.verticalCenter }
                    Label { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; font.pixelSize: 11; opacity: 0.6; text: "-" + root.clock(Math.max(0, player.length - mainSeek.value)) }
                }
                Transport { anchors.horizontalCenter: parent.horizontalCenter }
                Row {
                    width: parent.width; spacing: 10
                    Icon { name: "volume"; size: 18; opacity: 0.75 }
                    Slide { width: parent.width - 28; anchors.verticalCenter: parent.verticalCenter; value: player.volume; onMoved: (v) => player.volume = v }
                }
            }
        }
        Lyrics {
            x: leftCol.width; y: 60
            width: parent.width - x - 36
            height: parent.height - 60 - now.vizH
            visible: opacity > 0
            opacity: now.split && !slam.visible ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 250 } }
        }
        Item {                  // mad mode: one huge line at a time
            id: slam
            x: leftCol.width; y: 60
            width: parent.width - x - 36
            height: parent.height - 60 - now.vizH
            visible: root.madMode && now.split && root.lyricLines.length > 0
            function lineAt(i) { return i >= 0 && i < root.lyricLines.length ? (root.lyricLines[i].text || "♪") : "" }
            readonly property string line: root.currentLyric < 0 ? "♪" : lineAt(root.currentLyric)
            property real tilt: 0
            onLineChanged: { tilt = root.currentLyric % 2 ? 2.5 : -2.5; drop.restart() }
            Item {
                id: words
                width: parent.width; height: parent.height - 90
                rotation: slam.tilt
                Repeater {
                    model: 3
                    Label {
                        required property int index
                        readonly property real off: index === 2 ? 0 : (index ? 1 : -1) * (3 + root.punch * 14 * root.madPower)
                        x: off; y: -off * 0.3
                        width: words.width; height: words.height
                        horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                        text: slam.line.toUpperCase()
                        font.pixelSize: 92; font.weight: Font.Black
                        fontSizeMode: Text.Fit; minimumPixelSize: 24
                        wrapMode: Text.WordWrap; elide: Text.ElideNone; lineHeight: 0.92
                        color: index === 0 ? "#ff1f5a" : index === 1 ? "#00e5ff" : "white"
                        opacity: index === 2 ? 1 : 0.7
                    }
                }
                NumberAnimation { id: drop; target: words; property: "scale"; from: 1.7; to: 1; duration: 230; easing.type: Easing.OutBack }
            }
            Label {
                anchors.bottom: parent.bottom; anchors.bottomMargin: 30
                width: parent.width; horizontalAlignment: Text.AlignHCenter
                text: slam.lineAt(root.currentLyric + 1); font.pixelSize: 19; font.weight: Font.DemiBold; opacity: 0.45
            }
        }
        LinearViz {
            x: 24; width: parent.width - 48; height: now.vizH
            anchors.bottom: parent.bottom; anchors.bottomMargin: 12
            visible: now.vizH > 0
        }

        Row {                   // shift lights
            visible: root.raceMode
            x: (leftCol.width - width) / 2; y: 24; spacing: 9
            Repeater {
                model: 15
                Rectangle {
                    required property int index
                    readonly property color lamp: index < 5 ? "#2fe06a" : index < 10 ? "#ff2a1f" : "#3d7bff"
                    width: 15; height: 15; radius: 7.5
                    color: root.rev * 17 > index + 1 ? lamp : "#22ffffff"
                    border.width: 2; border.color: "#000000"
                }
            }
        }
        Pill {
            visible: root.pipOpen && root.pipLocked
            anchors.horizontalCenter: parent.horizontalCenter; y: 14
            label: "Unlock lyrics overlay"; onClicked: root.pipLocked = false
        }
        Btn { x: 16; y: 14; icon: "close"; iconSize: 15; color: "#26ffffff"; width: 30; height: 30; onClicked: root.openLibrary() }
        Rectangle {
            anchors.right: parent.right; anchors.rightMargin: 16; y: 12
            width: modes.width + 8; height: 38; radius: 19; color: "#40000000"; border.color: "#24ffffff"
            Row {
                id: modes; anchors.centerIn: parent; spacing: 2
                Repeater {
                    model: ["square", "lyrics", "list", "moon", "flag", "bolt", "pip", "mini", "sliders"]
                    Rectangle {
                        id: md
                        required property string modelData
                        required property int index
                        readonly property bool on: (index === 0 && root.layoutMode === 0) || (index === 1 && root.layoutMode === 1) || (index === 3 && root.nightMode) || (index === 4 && root.raceMode) || (index === 5 && root.madMode)
                        width: 36; height: 30; radius: 15
                        color: on ? "white" : (mm.containsMouse ? "#22ffffff" : "transparent")
                        Icon { anchors.centerIn: parent; size: 16; name: md.modelData; color: md.on ? "#111" : "white" }
                        MouseArea {
                            id: mm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (md.index < 2) root.layoutMode = md.index
                                else if (md.index === 2) root.openLibrary()
                                else if (md.index === 3) root.nightMode = !root.nightMode
                                else if (md.index === 4) root.raceMode = !root.raceMode
                                else if (md.index === 5) root.madMode = !root.madMode
                                else if (md.index === 6) root.openPip()
                                else if (md.index === 7) root.toggleMini()
                                else root.settingsOpen = true
                            }
                        }
                    }
                }
            }
        }
    }
    Item {
        anchors.fill: parent
        visible: root.madMode && !root.libraryOpen
        Rectangle { anchors.fill: parent; color: Qt.lighter(root.accent, 1.5); opacity: root.flash * 0.22 }
        Rectangle { anchors.fill: parent; color: "transparent"; border.width: 4 + root.punch * 10; border.color: root.accent; opacity: root.punch * 0.8 }
    }
    Rectangle { anchors.fill: parent; color: "black"; opacity: root.nightMode && !root.libraryOpen ? 0.5 : 0; Behavior on opacity { NumberAnimation { duration: 300 } } }

    // ================= library =================
    component Field: Rectangle {
        id: fl
        property alias text: ti.text
        property string hint: ""
        signal edited(string t)
        height: 36; radius: 18; color: "#14ffffff"
        border.width: ti.activeFocus ? 1 : 0; border.color: "#55ffffff"
        Label { x: 14; anchors.verticalCenter: parent.verticalCenter; text: fl.hint; opacity: 0.45; visible: ti.text === "" }
        TextInput {
            id: ti
            anchors.fill: parent; anchors.leftMargin: 14; anchors.rightMargin: 14
            verticalAlignment: TextInput.AlignVCenter; clip: true; selectByMouse: true
            color: "white"; selectionColor: root.green; font.family: root.face; font.pixelSize: 13
            onTextEdited: fl.edited(text)
        }
    }

    component Pill: Rectangle {
        id: pl
        property string label
        property bool primary: true
        signal clicked()
        width: pt.implicitWidth + 36; height: 36; radius: 18
        color: primary ? root.green : "#1cffffff"
        opacity: pa.pressed ? 0.75 : 1
        Label { id: pt; anchors.centerIn: parent; text: pl.label; color: pl.primary ? root.onGreen : "white"; font.weight: Font.DemiBold }
        MouseArea { id: pa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: pl.clicked() }
    }

    component Connect: Column {
        spacing: 10
        Label {
            width: parent.width; wrapMode: Text.Wrap; elide: Text.ElideNone; opacity: 0.65; lineHeight: 1.3
            text: "To show playlists, create an app at developer.spotify.com/dashboard, add the redirect URI below, then paste its Client ID here."
        }
        TextEdit { text: spotify.redirectUri; readOnly: true; selectByMouse: true; color: root.green; font.pixelSize: 13 }
        Field { width: parent.width; hint: "Client ID"; text: spotify.clientId; onEdited: (t) => spotify.clientId = t }
        Row {
            spacing: 8
            Pill { label: spotify.busy ? "Waiting for browser…" : spotify.loggedIn ? "Reconnect" : "Connect"; onClicked: spotify.login() }
            Pill { label: "Disconnect"; primary: false; visible: spotify.loggedIn; onClicked: spotify.logout() }
        }
        Label { width: parent.width; wrapMode: Text.Wrap; elide: Text.ElideNone; text: spotify.message; color: "#ffcf9e"; visible: text !== "" }
        TextEdit {
            width: parent.width; wrapMode: TextEdit.WrapAnywhere; readOnly: true; selectByMouse: true
            visible: spotify.authUrl !== "" && !spotify.loggedIn
            text: "If no browser opened, visit:\n" + spotify.authUrl; color: "#a3a6b2"; font.pixelSize: 11
        }
    }

    component NavRow: Rectangle {
        id: nr
        property string label
        property string icon: ""
        property url image
        property bool selected: false
        property bool pinned: false
        property bool pinnable: false
        signal clicked()
        signal pin()
        width: parent ? parent.width : 0; height: 38; radius: 19
        color: selected ? "#22ffffff" : (na.containsMouse ? "#10ffffff" : "transparent")
        MouseArea { id: na; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: nr.clicked() }
        Icon { x: 14; anchors.verticalCenter: parent.verticalCenter; size: 17; name: nr.icon; visible: nr.icon !== "" }
        Cover { x: 12; anchors.verticalCenter: parent.verticalCenter; width: 22; height: 22; radius: 5; source: nr.image; visible: nr.icon === "" }
        Label { x: 44; width: parent.width - 74; anchors.verticalCenter: parent.verticalCenter; text: nr.label; font.weight: Font.DemiBold }
        Btn {
            anchors.right: parent.right; anchors.rightMargin: 4; anchors.verticalCenter: parent.verticalCenter
            width: 28; height: 28; icon: "pin"; iconSize: 12; active: nr.pinned
            visible: nr.pinnable && (nr.pinned || na.containsMouse || hovered.hovered)
            onClicked: nr.pin()
            HoverHandler { id: hovered }
        }
    }

    Rectangle {
        id: lib
        anchors.fill: parent
        color: "#050606"
        visible: opacity > 0
        opacity: root.libraryOpen ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 200 } }
        MouseArea { anchors.fill: parent }
        readonly property bool showLyricsPane: width > 1080

        Item {
            id: side
            width: 228; height: parent.height
            Column {
                id: nav
                x: 12; y: 14; width: parent.width - 24; spacing: 2
                NavRow { label: "Now playing"; icon: "square"; onClicked: root.libraryOpen = false }
                NavRow { label: "Home"; icon: "home"; selected: root.selectedPlaylist === null; onClicked: root.selectedPlaylist = null }
                NavRow { label: "Settings"; icon: "sliders"; onClicked: root.settingsOpen = true }
                Label { x: 12; topPadding: 16; bottomPadding: 6; text: "Playlists"; opacity: 0.45; font.pixelSize: 11 }
            }
            ListView {
                x: 12; width: parent.width - 24
                anchors.top: nav.bottom; anchors.bottom: who.top
                clip: true; spacing: 2; boundsBehavior: Flickable.StopAtBounds
                model: spotify.playlists.filter(function(p) { return root.pinned.indexOf(p.id) >= 0 })
                       .concat(spotify.playlists.filter(function(p) { return root.pinned.indexOf(p.id) < 0 }))
                delegate: NavRow {
                    required property var modelData
                    width: ListView.view.width
                    label: modelData.name; image: modelData.image
                    selected: root.selectedPlaylist !== null && root.selectedPlaylist.id === modelData.id
                    pinnable: true; pinned: root.pinned.indexOf(modelData.id) >= 0
                    onClicked: root.openPlaylist(modelData)
                    onPin: root.togglePin(modelData.id)
                }
            }
            Label {
                id: who
                x: 24; anchors.bottom: parent.bottom; anchors.bottomMargin: 18; width: parent.width - 36; opacity: 0.6
                text: spotify.loggedIn ? spotify.userName : "Not connected"
            }
        }

        Rectangle {
            id: main
            anchors.left: side.right; anchors.top: parent.top; anchors.bottom: parent.bottom
            anchors.right: pane.visible ? pane.left : parent.right
            anchors.margins: 8
            radius: 18; color: "#0f1112"; clip: true

            Connect {
                visible: !spotify.loggedIn
                anchors.centerIn: parent; width: Math.min(420, parent.width - 60)
            }

            // home: playlist grid
            GridView {
                id: grid
                visible: spotify.loggedIn && root.selectedPlaylist === null
                anchors.fill: parent; anchors.margins: 20; anchors.bottomMargin: 80
                clip: true; boundsBehavior: Flickable.StopAtBounds
                cellWidth: width / Math.max(2, Math.floor(width / 180)); cellHeight: cellWidth + 46
                model: spotify.playlists
                header: Label { height: 48; text: "Your playlists"; font.pixelSize: 24; font.weight: Font.Bold }
                delegate: Item {
                    id: tile
                    required property var modelData
                    width: grid.cellWidth; height: grid.cellHeight
                    Cover { x: 8; y: 8; width: parent.width - 16; height: width; radius: 14; source: tile.modelData.image; scale: ta.containsMouse ? 1.03 : 1; Behavior on scale { NumberAnimation { duration: 120 } } }
                    Label { x: 8; y: parent.width; width: parent.width - 16; text: tile.modelData.name; font.weight: Font.DemiBold }
                    Label { x: 8; y: parent.width + 19; width: parent.width - 16; text: tile.modelData.owner; opacity: 0.5; font.pixelSize: 11 }
                    Rectangle {
                        x: parent.width - 62; y: parent.width - 62 + (ta.containsMouse ? 0 : 10); width: 44; height: 44; radius: 22; color: root.green
                        opacity: ta.containsMouse ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 160 } }
                        Behavior on y { NumberAnimation { duration: 160 } }
                        Icon { anchors.centerIn: parent; name: "play"; color: root.onGreen; size: 20 }
                    }
                    MouseArea { id: ta; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openPlaylist(tile.modelData) }
                }
            }

            // one playlist
            ListView {
                id: tracks
                visible: spotify.loggedIn && root.selectedPlaylist !== null
                anchors.fill: parent; anchors.margins: 16; anchors.bottomMargin: 80
                clip: true; boundsBehavior: Flickable.StopAtBounds
                model: root.shownTracks
                header: Item {
                    width: tracks.width; height: 250
                    Rectangle {
                        x: -16; y: -16; width: parent.width + 32; height: parent.height + 16
                        gradient: Gradient {
                            GradientStop { position: 0; color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.34) }
                            GradientStop { position: 1; color: "transparent" }
                        }
                    }
                    Btn { icon: "back"; onClicked: root.selectedPlaylist = null }
                    Field { anchors.right: parent.right; width: 220; hint: "Find in playlist"; text: root.trackFilter; onEdited: (t) => root.trackFilter = t }
                    Cover { id: hc; y: 56; width: 170; height: 170; radius: 18; source: root.selectedPlaylist ? root.selectedPlaylist.image : "" }
                    Column {
                        anchors.left: hc.right; anchors.leftMargin: 22; anchors.right: parent.right; anchors.bottom: hc.bottom
                        spacing: 8
                        Label { width: parent.width; font.pixelSize: 30; font.weight: Font.Bold; text: root.selectedPlaylist ? root.selectedPlaylist.name : "" }
                        Label { opacity: 0.55; text: root.selectedPlaylist ? root.selectedPlaylist.owner + "  ·  " + root.selectedPlaylist.count + " songs" : "" }
                        Pill { label: "▶  Play"; onClicked: spotify.playContext(root.selectedPlaylist.uri) }
                    }
                }
                delegate: Rectangle {
                    id: tr
                    required property var modelData
                    required property int index
                    readonly property bool current: player.connected && player.title === modelData.name
                    width: tracks.width; height: 50; radius: 12
                    color: rm.containsMouse ? "#14ffffff" : "transparent"
                    Label { x: 8; width: 28; anchors.verticalCenter: parent.verticalCenter; text: tr.index + 1; opacity: 0.4; font.pixelSize: 11; visible: !tr.current }
                    Row {
                        x: 8; y: 17; height: 16; spacing: 2; visible: tr.current
                        Repeater {
                            model: 4
                            Rectangle {
                                required property int index
                                width: 3; radius: 1.5; color: root.green; anchors.bottom: parent.bottom
                                height: { viz.frame; return player.playing && tr.current ? 3 + viz.bar(index * 7) * 13 : 3 }
                            }
                        }
                    }
                    Cover { x: 38; anchors.verticalCenter: parent.verticalCenter; width: 36; height: 36; radius: 7; source: tr.modelData.image }
                    Label { x: 86; y: 8; width: parent.width - 150; text: tr.modelData.name; color: tr.current ? root.green : "white"; font.weight: Font.DemiBold }
                    Label { x: 86; y: 27; width: parent.width - 150; text: tr.modelData.artist + " — " + tr.modelData.album; opacity: 0.5; font.pixelSize: 11 }
                    Label { anchors.right: parent.right; anchors.rightMargin: 12; anchors.verticalCenter: parent.verticalCenter; text: root.formatTime(tr.modelData.duration); opacity: 0.5; font.pixelSize: 11 }
                    MouseArea { id: rm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: spotify.playContext(root.selectedPlaylist.uri, tr.modelData.uri) }
                }
                footer: Label {
                    width: tracks.width; topPadding: 16; wrapMode: Text.Wrap; elide: Text.ElideNone; opacity: 0.6
                    text: spotify.loadingTracks ? "Loading songs…" : spotify.tracksMessage
                }
            }
            Label {
                anchors.bottom: bar.top; anchors.bottomMargin: 6; anchors.horizontalCenter: parent.horizontalCenter
                visible: spotify.loggedIn && text !== ""; text: spotify.message; color: "#ffcf9e"
            }

            // floating player bar
            Rectangle {
                id: bar
                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom; anchors.margins: 10
                height: 62; radius: 31; color: "#f2181b1d"; border.color: "#18ffffff"
                Row {
                    id: ctl; x: 12; anchors.verticalCenter: parent.verticalCenter; spacing: 2
                    Btn { anchors.verticalCenter: parent.verticalCenter; icon: "shuffle"; active: player.shuffle; onClicked: player.toggleShuffle() }
                    Btn { anchors.verticalCenter: parent.verticalCenter; icon: "prev"; onClicked: player.previous() }
                    PlayButton { width: 40; height: 40; color: root.green }
                    Btn { anchors.verticalCenter: parent.verticalCenter; icon: "next"; onClicked: player.next() }
                    Btn { anchors.verticalCenter: parent.verticalCenter; icon: "repeat"; active: player.repeatMode > 0; onClicked: player.cycleRepeat() }
                }
                Cover { id: bc; anchors.left: ctl.right; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; width: 40; height: 40; radius: 9; source: player.coverUrl
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.libraryOpen = false } }
                Column {
                    anchors.left: bc.right; anchors.leftMargin: 10; anchors.right: parent.right; anchors.rightMargin: 24
                    anchors.verticalCenter: parent.verticalCenter
                    Label { width: parent.width; text: player.connected ? player.title + "  ·  " + player.artist : "Nothing playing"; font.weight: Font.DemiBold; font.pixelSize: 12 }
                    Seek { width: parent.width; fill: root.green }
                }
            }
        }

        Rectangle {
            id: pane
            visible: lib.showLyricsPane
            anchors.right: parent.right; anchors.top: parent.top; anchors.bottom: parent.bottom; anchors.margins: 8
            width: 270; radius: 18; color: "#0f1112"
            Lyrics { anchors.fill: parent; anchors.margins: 6; textSize: 17 }
        }
    }

    // ================= settings =================
    component Toggle: Item {
        id: tg
        property string label
        property bool checked
        signal toggled(bool v)
        width: parent.width; height: 32
        Label { anchors.verticalCenter: parent.verticalCenter; text: tg.label }
        Rectangle {
            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
            width: 46; height: 26; radius: 13; color: tg.checked ? root.green : "#33ffffff"
            Rectangle { x: tg.checked ? 23 : 3; y: 3; width: 20; height: 20; radius: 10; color: "white"; Behavior on x { NumberAnimation { duration: 120 } } }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: tg.toggled(!tg.checked) }
        }
    }
    component Choice: Item {
        id: ch
        property string label
        property var options
        property int current
        signal picked(int i)
        width: parent.width; height: 34
        Label { anchors.verticalCenter: parent.verticalCenter; text: ch.label }
        Rectangle {
            anchors.right: parent.right; width: opts.width + 6; height: 34; radius: 17; color: "#12ffffff"
            Row {
                id: opts; anchors.centerIn: parent; spacing: 2
                Repeater {
                    model: ch.options
                    Rectangle {
                        id: op
                        required property string modelData
                        required property int index
                        width: ol.implicitWidth + 24; height: 28; radius: 14
                        color: ch.current === index ? "#30ffffff" : "transparent"
                        Label { id: ol; anchors.centerIn: parent; text: op.modelData; font.pixelSize: 12 }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: ch.picked(op.index) }
                    }
                }
            }
        }
    }
    component Amount: Column {
        id: am
        property string label
        property real value
        property real from: 0
        property real to: 1
        property string shown
        signal moved(real v)
        width: parent.width; spacing: 4
        Item {
            width: parent.width; height: 16
            Label { text: am.label }
            Label { anchors.right: parent.right; text: am.shown; opacity: 0.55; font.pixelSize: 11 }
        }
        Slide { width: parent.width; from: am.from; to: am.to; value: am.value; fill: root.green; onMoved: (v) => am.moved(v) }
    }
    component Note: Label { width: parent.width; wrapMode: Text.Wrap; elide: Text.ElideNone; opacity: 0.45; font.pixelSize: 11; lineHeight: 1.3 }

    Rectangle {
        anchors.fill: parent; color: "#66000000"; visible: root.settingsOpen
        MouseArea { anchors.fill: parent; onClicked: root.settingsOpen = false; onWheel: {} }
        Rectangle {
            anchors.centerIn: parent
            width: 660; height: 500; radius: 22; color: "#0a0b0c"; border.color: "#1cffffff"
            MouseArea { anchors.fill: parent }
            Column {
                x: 10; y: 16; width: 110; spacing: 6
                Repeater {
                    model: [["Visualizer", "viz"], ["Background", "image"], ["Playback", "play"], ["Appearance", "moon"], ["Mad mode", "bolt"], ["Overlay", "pip"], ["About", "info"]]
                    Rectangle {
                        id: tab
                        required property var modelData
                        required property int index
                        width: parent.width; height: 58; radius: 14
                        color: root.settingsPage === index ? "#1cffffff" : "transparent"
                        Icon { anchors.horizontalCenter: parent.horizontalCenter; y: 10; size: 19; name: tab.modelData[1] }
                        Label { anchors.horizontalCenter: parent.horizontalCenter; y: 35; text: tab.modelData[0]; font.pixelSize: 11 }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.settingsPage = tab.index }
                    }
                }
            }
            Rectangle {
                x: 128; y: 8; width: parent.width - 136; height: parent.height - 16; radius: 18; color: "#141617"
                Btn { anchors.right: parent.right; anchors.margins: 10; y: 10; icon: "close"; iconSize: 14; onClicked: root.settingsOpen = false }
                Label { x: 24; y: 18; font.pixelSize: 18; font.weight: Font.Bold; text: ["Visualizer", "Background", "Playback", "Appearance", "Mad mode", "Overlay", "About"][root.settingsPage] }
                Item {
                    x: 24; y: 62; width: parent.width - 48; height: parent.height - 78
                    Column {
                        visible: root.settingsPage === 0; width: parent.width; spacing: 16
                        Toggle { label: "Show audio visualizers"; checked: root.showVisualizer; onToggled: (v) => root.showVisualizer = v }
                        Choice { label: "Style"; options: ["Normal", "Circular"]; current: root.vizMode; onPicked: (i) => root.vizMode = i }
                        Choice { label: "Shape"; options: ["Bars", "Wave"]; current: root.vizShape; onPicked: (i) => root.vizShape = i }
                        Choice { label: "Listen to"; options: ["Spotify", "All audio"]; current: root.vizSource; onPicked: (i) => root.vizSource = i }
                        Amount { label: "Sensitivity"; from: 40; to: 250; value: root.vizSens; shown: Math.round(root.vizSens) + "%"; onMoved: (v) => root.vizSens = v }
                        Amount { label: "Bass boost"; from: 0; to: 3; value: root.vizBass; shown: root.vizBass.toFixed(1); onMoved: (v) => root.vizBass = v }
                        Amount { label: "Smoothing"; from: 0; to: 0.95; value: root.vizSmoothing; shown: Math.round(root.vizSmoothing * 100) + "%"; onMoved: (v) => root.vizSmoothing = v }
                        Note { text: "Visual only. It never changes your audio. Status: " + viz.status }
                    }
                    Column {
                        visible: root.settingsPage === 1; width: parent.width; spacing: 18
                        Toggle { label: "Live background"; checked: root.liveBackground; onToggled: (v) => root.liveBackground = v }
                        Amount { label: "Blur"; from: 0; to: 10; value: root.bgBlur; shown: Math.round(root.bgBlur); onMoved: (v) => root.bgBlur = v }
                        Amount { label: "Reactivity"; from: 0; to: 3; value: root.bgReact; shown: root.bgReact.toFixed(1); onMoved: (v) => root.bgReact = v }
                        Amount { label: "Dim"; from: 0; to: 0.8; value: root.backgroundDim; shown: Math.round(root.backgroundDim * 100) + "%"; onMoved: (v) => root.backgroundDim = v }
                        Note { text: "Turning the live background off saves CPU and battery." }
                    }
                    Column {
                        visible: root.settingsPage === 2; width: parent.width; spacing: 16
                        Amount { label: "Lyric timing"; from: -1500; to: 1500; value: root.lyricOffset; shown: Math.round(root.lyricOffset) + " ms"; onMoved: (v) => root.lyricOffset = Math.round(v / 50) * 50 }
                        Note { text: "Raise this if lyrics arrive late." }
                        Choice { label: "Sleep timer"; options: ["Off", "15 min", "30 min", "60 min"]; current: root.sleepChoice; onPicked: (i) => root.sleepChoice = i }
                        Connect { width: parent.width }
                    }
                    Column {
                        visible: root.settingsPage === 3; width: parent.width; spacing: 18
                        Choice { label: "Theme"; options: ["Aura", "Racing"]; current: root.raceMode ? 1 : 0; onPicked: (i) => root.raceMode = i === 1 }
                        Choice { label: "Artwork"; options: ["Classic", "Vinyl"]; current: root.vinyl ? 1 : 0; onPicked: (i) => root.vinyl = i === 1 }
                        Toggle { label: "Floating particles"; checked: root.particles; onToggled: (v) => root.particles = v }
                        Toggle { label: "Keep window on top"; checked: root.onTop; onToggled: (v) => root.onTop = v }
                        Choice { label: "Accent"; options: ["Album art", "Green", "Purple", "Pink", "Amber", "Blue"]; current: root.themeIndex; onPicked: (i) => root.themeIndex = i }
                        Amount { label: "Lyric size"; from: 18; to: 36; value: root.lyricSize; shown: Math.round(root.lyricSize) + " px"; onMoved: (v) => root.lyricSize = Math.round(v) }
                        Toggle { label: "Wavy progress bar"; checked: root.wavySeek; onToggled: (v) => root.wavySeek = v }
                    }
                    Column {
                        visible: root.settingsPage === 4; width: parent.width; spacing: 18
                        Toggle { label: "Mad mode"; checked: root.madMode; onToggled: (v) => root.madMode = v }
                        Amount { label: "Power"; from: 0.4; to: 1.6; value: root.madPower; shown: Math.round(root.madPower * 100) + "%"; onMoved: (v) => root.madPower = v }
                        Toggle { label: "Screen shake"; checked: root.madShake; onToggled: (v) => root.madShake = v }
                        Toggle { label: "Flashes"; checked: root.madFlash; onToggled: (v) => root.madFlash = v }
                        Note { text: "Contains flashing colours and fast movement. Leave it off if you, or anyone watching, is sensitive to that. Press X to switch it on or off." }
                    }
                    Column {
                        visible: root.settingsPage === 5; width: parent.width; spacing: 18
                        Pill { label: root.pipOpen ? "Close lyrics overlay" : "Open lyrics overlay"; onClicked: root.pipOpen ? root.closePip() : root.openPip() }
                        Amount { label: "Text size"; from: 18; to: 54; value: root.pipText; shown: Math.round(root.pipText) + " px"; onMoved: (v) => root.pipText = Math.round(v) }
                        Amount { label: "Background"; from: 0; to: 1; value: root.pipBack; shown: Math.round(root.pipBack * 100) + "%"; onMoved: (v) => root.pipBack = v }
                        Toggle { label: "Show previous and next line"; checked: root.pipContext; onToggled: (v) => root.pipContext = v }
                        Toggle { label: "Click-through (locked)"; checked: root.pipLocked; onToggled: (v) => root.pipLocked = v }
                        Note { text: "Drag the overlay to move it, or drag its corner to resize. When it is locked, clicks go to whatever is behind it; unlock it from this window. For games, use borderless or windowed mode." }
                    }
                    Column {
                        visible: root.settingsPage === 6; width: parent.width; spacing: 10
                        Label { text: "Aura"; font.pixelSize: 28; font.weight: Font.Bold }
                        Note { font.pixelSize: 13; opacity: 0.65; text: "A native Qt companion for Spotify on Windows. Lyrics from LRCLIB.\n\nSpace: play or pause\nLeft and Right: skip 5 seconds\nEsc: switch between now playing and library\nR: racing theme    X: mad mode    L: lyrics overlay    M: mini player    F11: full screen" }
                    }
                }
            }
        }
    }

    // ================= mini player =================
    Rectangle {
        anchors.fill: parent
        visible: root.mini
        color: root.raceMode ? "#0d0e10" : Qt.darker(root.accent, 3.6)
        MouseArea { anchors.fill: parent }
        Cover { id: mc; x: 12; anchors.verticalCenter: parent.verticalCenter; width: parent.height - 24; height: width; radius: 12; source: player.coverUrl }
        Column {
            anchors.left: mc.right; anchors.leftMargin: 12; anchors.right: parent.right; anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter; spacing: 4
            Item {
                width: parent.width; height: 34
                Label { width: parent.width - 36; font.bold: true; text: player.connected ? player.title : "Nothing playing" }
                Label { y: 18; width: parent.width - 36; font.pixelSize: 11; opacity: 0.65; text: player.artist }
                Btn { anchors.right: parent.right; width: 30; height: 30; icon: "mini"; iconSize: 16; onClicked: root.toggleMini() }
            }
            Seek { width: parent.width; fill: root.raceMode ? "#ff2a1f" : "white" }
            Transport { anchors.horizontalCenter: parent.horizontalCenter; big: 38; spacing: 10 }
        }
    }
}
