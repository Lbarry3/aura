import QtCore
import QtQuick
import QtQuick.Shapes

Window {
    id: root

    visible: true
    width: 1220
    height: 780
    minimumWidth: 980
    minimumHeight: 640
    title: "Aura"
    color: "#07080c"

    // ========================================================
    // SETTINGS (persisted)
    // ========================================================

    property int themeIndex: 0                 // 0 = follow the album art

    // background
    property bool liveBackground: true
    property real bgBlur: 5                    // 0..10
    property real bgReact: 0.7                 // 0..3
    property real backgroundArt: 0.9
    property real backgroundDim: 0.42
    property real glow: 0.5

    // visualizer
    property bool showVisualizer: true
    property int vizMode: 0                    // 0 normal, 1 circular
    property int vizShape: 0                   // 0 bars, 1 wave
    property int vizSource: 0                  // 0 Spotify only, 1 whole system
    property real vizSens: 120                 // percent
    property real vizBass: 1.0
    property real vizSmoothing: 0.6
    property real vizHeight: 1.0

    // lyrics
    property bool showLyrics: true
    property real lyricSize: 26
    property real lyricOpacity: 0.42
    property real lyricOffset: 150             // ms, positive = lyrics appear earlier

    // ui state
    property bool settingsOpen: false
    property int settingsPage: 0
    property bool libraryOpen: false
    property var selectedPlaylist: null
    property string plFilter: ""

    readonly property var filteredPlaylists: {
        var all = spotify.playlists
        var f = plFilter.toLowerCase()
        if (f === "")
            return all
        return all.filter(function(p) { return p.name.toLowerCase().indexOf(f) >= 0 })
    }

    readonly property color ui: "#1ed760"

    Settings {
        category: "AuraV4"
        property alias themeIndex: root.themeIndex
        property alias liveBackground: root.liveBackground
        property alias bgBlur: root.bgBlur
        property alias bgReact: root.bgReact
        property alias backgroundArt: root.backgroundArt
        property alias backgroundDim: root.backgroundDim
        property alias glow: root.glow
        property alias showVisualizer: root.showVisualizer
        property alias vizMode: root.vizMode
        property alias vizShape: root.vizShape
        property alias vizSource: root.vizSource
        property alias vizSens: root.vizSens
        property alias vizBass: root.vizBass
        property alias vizSmoothing: root.vizSmoothing
        property alias vizHeight: root.vizHeight
        property alias showLyrics: root.showLyrics
        property alias lyricSize: root.lyricSize
        property alias lyricOpacity: root.lyricOpacity
        property alias lyricOffset: root.lyricOffset
    }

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

    function resetDefaults() {
        themeIndex = 0
        liveBackground = true
        bgBlur = 5
        bgReact = 0.7
        backgroundArt = 0.9
        backgroundDim = 0.42
        glow = 0.5
        showVisualizer = true
        vizMode = 0
        vizShape = 0
        vizSource = 0
        vizSens = 120
        vizBass = 1.0
        vizSmoothing = 0.6
        vizHeight = 1.0
        showLyrics = true
        lyricSize = 26
        lyricOpacity = 0.42
        lyricOffset = 150
    }

    // ========================================================
    // THEME
    // ========================================================

    readonly property var themes: [
        { a: "#a875ff", b: "#55dfff" },
        { a: "#ff5d8f", b: "#ffb36b" },
        { a: "#3ddc97", b: "#4cc9f0" },
        { a: "#ffb347", b: "#ff5f6d" },
        { a: "#6ea8ff", b: "#d58cff" }
    ]

    readonly property color autoA: player.artColor
    readonly property color autoB: Qt.hsva((Math.max(0, autoA.hsvHue) + 0.09) % 1.0,
                                           Math.min(1, autoA.hsvSaturation * 0.75), 1.0, 1.0)

    readonly property color targetA: themeIndex === 0 ? autoA : themes[themeIndex - 1].a
    readonly property color targetB: themeIndex === 0 ? autoB : themes[themeIndex - 1].b

    property color accent: targetA
    property color accent2: targetB

    Behavior on accent { ColorAnimation { duration: 700 } }
    Behavior on accent2 { ColorAnimation { duration: 700 } }

    // ========================================================
    // STATE
    // ========================================================

    property real pos: 0
    property real seekPreview: 0

    property var lyricLines: []
    property string plainLyrics: ""
    property bool lyricsLoading: false
    property bool instrumental: false
    property int currentLyric: -1
    property string trackKey: ""
    property bool lyricsResetting: false
    property var lyricCache: ({})

    readonly property bool ringMode: showVisualizer && vizMode === 1

    onPosChanged: syncLyric()
    onLyricOffsetChanged: syncLyric()

    FrameAnimation {
        running: player.playing
        onTriggered: root.pos = player.position
    }

    Connections {
        target: player

        function onTrackChanged() {
            root.trackKey = player.title + "|" + player.artist + "|" + player.album
            root.resetLyrics()
            root.lyricsLoading = true
            loadTimer.restart()
            artTimer.restart()
        }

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

    Timer {
        id: artTimer
        interval: 2200
        onTriggered: {
            if (!player.hasArt && player.connected)
                root.loadItunesArt()
        }
    }

    Timer { id: resetTimer; interval: 90; onTriggered: root.lyricsResetting = false }

    Shortcut { sequence: "Space"; onActivated: player.playPause() }
    Shortcut { sequence: "Left"; onActivated: player.seek(root.pos - 5000) }
    Shortcut { sequence: "Right"; onActivated: player.seek(root.pos + 5000) }
    Shortcut {
        sequence: "Escape"
        enabled: root.settingsOpen || root.libraryOpen
        onActivated: {
            if (root.settingsOpen)
                root.settingsOpen = false
            else
                root.libraryOpen = false
        }
    }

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

    // ========================================================
    // REUSABLE PIECES
    // ========================================================

    component RadialGlow: Shape {
        id: rg

        property color tint: "white"
        property real strength: 0.5
        property real focusX: 0.5
        property real focusY: 0.5
        property real radiusScale: 0.5

        ShapePath {
            strokeColor: "transparent"
            fillGradient: RadialGradient {
                centerX: rg.width * rg.focusX
                centerY: rg.height * rg.focusY
                centerRadius: Math.max(1, Math.max(rg.width, rg.height) * rg.radiusScale)
                focalX: centerX
                focalY: centerY
                GradientStop { position: 0.0; color: Qt.rgba(rg.tint.r, rg.tint.g, rg.tint.b, rg.strength) }
                GradientStop { position: 0.5; color: Qt.rgba(rg.tint.r, rg.tint.g, rg.tint.b, rg.strength * 0.25) }
                GradientStop { position: 1.0; color: Qt.rgba(rg.tint.r, rg.tint.g, rg.tint.b, 0.0) }
            }
            startX: 0; startY: 0
            PathLine { x: rg.width; y: 0 }
            PathLine { x: rg.width; y: rg.height }
            PathLine { x: 0; y: rg.height }
            PathLine { x: 0; y: 0 }
        }
    }

    component Glyph: Item {
        id: g

        property string kind: "play"
        property color color: "white"

        width: 24
        height: 24

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: g.kind === "play"
            ShapePath {
                fillColor: g.color; strokeColor: g.color; strokeWidth: 2; joinStyle: ShapePath.RoundJoin
                startX: 8; startY: 6
                PathLine { x: 18; y: 12 }
                PathLine { x: 8; y: 18 }
                PathLine { x: 8; y: 6 }
            }
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: g.kind === "pause"
            ShapePath {
                fillColor: g.color; strokeColor: g.color; strokeWidth: 2; joinStyle: ShapePath.RoundJoin
                startX: 7.5; startY: 6
                PathLine { x: 10; y: 6 }
                PathLine { x: 10; y: 18 }
                PathLine { x: 7.5; y: 18 }
                PathLine { x: 7.5; y: 6 }
                PathMove { x: 14; y: 6 }
                PathLine { x: 16.5; y: 6 }
                PathLine { x: 16.5; y: 18 }
                PathLine { x: 14; y: 18 }
                PathLine { x: 14; y: 6 }
            }
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: g.kind === "prev"
            ShapePath {
                fillColor: g.color; strokeColor: g.color; strokeWidth: 2; joinStyle: ShapePath.RoundJoin
                startX: 6.5; startY: 6.5
                PathLine { x: 8; y: 6.5 }
                PathLine { x: 8; y: 17.5 }
                PathLine { x: 6.5; y: 17.5 }
                PathLine { x: 6.5; y: 6.5 }
                PathMove { x: 17.5; y: 7 }
                PathLine { x: 10.5; y: 12 }
                PathLine { x: 17.5; y: 17 }
                PathLine { x: 17.5; y: 7 }
            }
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: g.kind === "next"
            ShapePath {
                fillColor: g.color; strokeColor: g.color; strokeWidth: 2; joinStyle: ShapePath.RoundJoin
                startX: 16; startY: 6.5
                PathLine { x: 17.5; y: 6.5 }
                PathLine { x: 17.5; y: 17.5 }
                PathLine { x: 16; y: 17.5 }
                PathLine { x: 16; y: 6.5 }
                PathMove { x: 6.5; y: 7 }
                PathLine { x: 13.5; y: 12 }
                PathLine { x: 6.5; y: 17 }
                PathLine { x: 6.5; y: 7 }
            }
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: g.kind === "shuffle"
            ShapePath {
                fillColor: "transparent"; strokeColor: g.color; strokeWidth: 1.8
                capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                startX: 4; startY: 7
                PathLine { x: 8; y: 7 }
                PathLine { x: 15; y: 17 }
                PathLine { x: 19; y: 17 }
                PathMove { x: 4; y: 17 }
                PathLine { x: 8; y: 17 }
                PathLine { x: 15; y: 7 }
                PathLine { x: 19; y: 7 }
                PathMove { x: 16.5; y: 4.5 }
                PathLine { x: 19.5; y: 7 }
                PathLine { x: 16.5; y: 9.5 }
                PathMove { x: 16.5; y: 14.5 }
                PathLine { x: 19.5; y: 17 }
                PathLine { x: 16.5; y: 19.5 }
            }
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: g.kind === "repeat"
            ShapePath {
                fillColor: "transparent"; strokeColor: g.color; strokeWidth: 1.8
                capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                startX: 4.5; startY: 12
                PathLine { x: 4.5; y: 10 }
                PathQuad { x: 6.5; y: 8; controlX: 4.5; controlY: 8 }
                PathLine { x: 18; y: 8 }
                PathMove { x: 15.5; y: 5.5 }
                PathLine { x: 18.5; y: 8 }
                PathLine { x: 15.5; y: 10.5 }
                PathMove { x: 19.5; y: 12 }
                PathLine { x: 19.5; y: 14 }
                PathQuad { x: 17.5; y: 16; controlX: 19.5; controlY: 16 }
                PathLine { x: 6; y: 16 }
                PathMove { x: 8.5; y: 13.5 }
                PathLine { x: 5.5; y: 16 }
                PathLine { x: 8.5; y: 18.5 }
            }
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: g.kind === "volume"
            ShapePath {
                fillColor: g.color; strokeColor: g.color; strokeWidth: 1.4; joinStyle: ShapePath.RoundJoin
                startX: 4; startY: 10
                PathLine { x: 8; y: 10 }
                PathLine { x: 13; y: 6 }
                PathLine { x: 13; y: 18 }
                PathLine { x: 8; y: 14 }
                PathLine { x: 4; y: 14 }
                PathLine { x: 4; y: 10 }
            }
            ShapePath {
                fillColor: "transparent"; strokeColor: g.color; strokeWidth: 1.6; capStyle: ShapePath.RoundCap
                startX: 16.54; startY: 8.46
                PathAngleArc { centerX: 13; centerY: 12; radiusX: 5; radiusY: 5; startAngle: -45; sweepAngle: 90 }
            }
            ShapePath {
                fillColor: "transparent"; strokeColor: g.color; strokeWidth: 1.6; capStyle: ShapePath.RoundCap
                startX: 18.66; startY: 6.34
                PathAngleArc { centerX: 13; centerY: 12; radiusX: 8; radiusY: 8; startAngle: -45; sweepAngle: 90 }
            }
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: g.kind === "lyrics"
            ShapePath {
                fillColor: "transparent"; strokeColor: g.color; strokeWidth: 2; capStyle: ShapePath.RoundCap
                startX: 4; startY: 7
                PathLine { x: 20; y: 7 }
                PathMove { x: 4; y: 12 }
                PathLine { x: 14; y: 12 }
                PathMove { x: 4; y: 17 }
                PathLine { x: 18; y: 17 }
            }
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: g.kind === "eq"
            ShapePath {
                fillColor: "transparent"; strokeColor: g.color; strokeWidth: 2.4; capStyle: ShapePath.RoundCap
                startX: 6; startY: 19
                PathLine { x: 6; y: 12 }
                PathMove { x: 12; y: 19 }
                PathLine { x: 12; y: 5 }
                PathMove { x: 18; y: 19 }
                PathLine { x: 18; y: 9 }
            }
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: g.kind === "list"
            ShapePath {
                fillColor: "transparent"; strokeColor: g.color; strokeWidth: 2; capStyle: ShapePath.RoundCap
                startX: 9; startY: 7
                PathLine { x: 20; y: 7 }
                PathMove { x: 9; y: 12 }
                PathLine { x: 20; y: 12 }
                PathMove { x: 9; y: 17 }
                PathLine { x: 20; y: 17 }
                PathMove { x: 4.5; y: 7 }
                PathLine { x: 4.6; y: 7 }
                PathMove { x: 4.5; y: 12 }
                PathLine { x: 4.6; y: 12 }
                PathMove { x: 4.5; y: 17 }
                PathLine { x: 4.6; y: 17 }
            }
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: g.kind === "tune"
            ShapePath {
                fillColor: "transparent"; strokeColor: g.color; strokeWidth: 2; capStyle: ShapePath.RoundCap
                startX: 4; startY: 7
                PathLine { x: 20; y: 7 }
                PathMove { x: 4; y: 12 }
                PathLine { x: 20; y: 12 }
                PathMove { x: 4; y: 17 }
                PathLine { x: 20; y: 17 }
            }
            ShapePath {
                fillColor: g.color; strokeColor: g.color; strokeWidth: 1
                startX: 11.6; startY: 7
                PathAngleArc { centerX: 9; centerY: 7; radiusX: 2.6; radiusY: 2.6; startAngle: 0; sweepAngle: 360 }
            }
            ShapePath {
                fillColor: g.color; strokeColor: g.color; strokeWidth: 1
                startX: 17.6; startY: 12
                PathAngleArc { centerX: 15; centerY: 12; radiusX: 2.6; radiusY: 2.6; startAngle: 0; sweepAngle: 360 }
            }
            ShapePath {
                fillColor: g.color; strokeColor: g.color; strokeWidth: 1
                startX: 10.6; startY: 17
                PathAngleArc { centerX: 8; centerY: 17; radiusX: 2.6; radiusY: 2.6; startAngle: 0; sweepAngle: 360 }
            }
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: g.kind === "close"
            ShapePath {
                fillColor: "transparent"; strokeColor: g.color; strokeWidth: 2; capStyle: ShapePath.RoundCap
                startX: 6; startY: 6
                PathLine { x: 18; y: 18 }
                PathMove { x: 18; y: 6 }
                PathLine { x: 6; y: 18 }
            }
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: g.kind === "refresh"
            ShapePath {
                fillColor: "transparent"; strokeColor: g.color; strokeWidth: 2; capStyle: ShapePath.RoundCap
                startX: 19; startY: 12
                PathAngleArc { centerX: 12; centerY: 12; radiusX: 7; radiusY: 7; startAngle: 0; sweepAngle: 290 }
            }
            ShapePath {
                fillColor: "transparent"; strokeColor: g.color; strokeWidth: 2
                capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                startX: 14.5; startY: 3.5
                PathLine { x: 18.5; y: 6.5 }
                PathLine { x: 14.5; y: 9.5 }
            }
        }
    }

    component IconButton: Item {
        id: btn

        property string kind: "play"
        property real size: 48
        property bool primary: false
        property bool active: false
        property color glyphColor: "white"
        property color primaryColor: "#f2f2f5"

        signal clicked()

        width: size
        height: size

        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: btn.primary
                   ? (area.containsMouse ? Qt.lighter(btn.primaryColor, 1.12) : btn.primaryColor)
                   : (area.containsMouse ? "#26ffffff" : "transparent")
            scale: area.pressed ? 0.92 : 1.0

            Behavior on scale { NumberAnimation { duration: 90 } }
            Behavior on color { ColorAnimation { duration: 120 } }
        }

        Glyph {
            anchors.centerIn: parent
            kind: btn.kind
            color: btn.primary ? "#0a0b10" : (btn.active ? root.ui : btn.glyphColor)
            scale: (btn.size * (btn.primary ? 0.5 : 0.62)) / 24
        }

        Rectangle {
            visible: btn.active && !btn.primary
            width: 4
            height: 4
            radius: 2
            color: root.ui
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 2
        }

        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: btn.clicked()
        }
    }

    // Small toolbar toggle (top-right pill)
    component ToolButton: Item {
        id: tb

        property string kind: "lyrics"
        property bool active: false

        signal clicked()

        width: 42
        height: 32

        Rectangle {
            anchors.fill: parent
            radius: 16
            color: tb.active ? "white" : (tbArea.containsMouse ? "#2effffff" : "transparent")

            Behavior on color { ColorAnimation { duration: 120 } }
        }

        Glyph {
            anchors.centerIn: parent
            kind: tb.kind
            color: tb.active ? "#101114" : "white"
            scale: 0.78
        }

        MouseArea {
            id: tbArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: tb.clicked()
        }
    }

    component AuraSlider: Item {
        id: s

        property real from: 0
        property real to: 1
        property real value: 0
        property real stepSize: 0
        property bool alwaysKnob: true
        property color tint: root.accent

        readonly property bool pressed: ma.pressed
        readonly property bool hovered: ma.containsMouse
        readonly property real ratio: to > from ? Math.max(0, Math.min(1, (value - from) / (to - from))) : 0

        signal moved(real v)

        implicitHeight: 24
        height: 24
        opacity: enabled ? 1.0 : 0.45

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: (s.hovered || s.pressed) ? 6 : 4
            radius: height / 2
            color: "#2effffff"

            Behavior on height { NumberAnimation { duration: 100 } }

            Rectangle {
                width: s.ratio * parent.width
                height: parent.height
                radius: parent.radius
                color: s.tint
            }
        }

        Rectangle {
            width: 14
            height: 14
            radius: 7
            color: "white"
            anchors.verticalCenter: parent.verticalCenter
            x: s.ratio * s.width - width / 2
            scale: (s.alwaysKnob || s.hovered || s.pressed) ? (s.pressed ? 1.25 : 1.0) : 0.0

            Behavior on scale { NumberAnimation { duration: 110 } }
        }

        MouseArea {
            id: ma
            anchors.fill: parent
            anchors.topMargin: -6
            anchors.bottomMargin: -6
            hoverEnabled: true
            preventStealing: true
            cursorShape: Qt.PointingHandCursor

            function setFrom(mx) {
                var t = Math.max(0, Math.min(1, mx / s.width))
                var v = s.from + t * (s.to - s.from)
                if (s.stepSize > 0)
                    v = Math.round((v - s.from) / s.stepSize) * s.stepSize + s.from
                s.moved(Math.max(s.from, Math.min(s.to, v)))
            }

            onPressed: (m) => setFrom(m.x)
            onPositionChanged: (m) => { if (pressed) setFrom(m.x) }
        }
    }

    component Scrollbar: Rectangle {
        property Flickable view

        visible: view && view.visibleArea.heightRatio < 1
        anchors.right: view ? view.right : undefined
        anchors.rightMargin: 2
        y: view ? view.y + view.visibleArea.yPosition * view.height : 0
        width: 4
        radius: 2
        height: view ? Math.max(24, view.visibleArea.heightRatio * view.height) : 0
        color: "#55ffffff"
    }

    component PageTitle: Text {
        color: "white"
        font.pixelSize: 20
        font.weight: Font.DemiBold
    }

    component Hint: Text {
        color: "#7d808d"
        font.pixelSize: 11
        wrapMode: Text.WordWrap
        lineHeight: 1.25
    }

    component SettingSlider: Item {
        id: ctl

        property string label: ""
        property real value: 0
        property real from: 0
        property real to: 1
        property real stepSize: 0
        property int decimals: 2
        property string suffix: ""

        signal edited(real v)

        width: parent ? parent.width : 0
        height: 46

        Text {
            anchors.left: parent.left
            anchors.top: parent.top
            text: ctl.label
            color: "#d8d9e0"
            font.pixelSize: 13
        }

        Text {
            anchors.right: parent.right
            anchors.top: parent.top
            text: ctl.value.toFixed(ctl.decimals) + ctl.suffix
            color: "#8a8d9b"
            font.pixelSize: 12
        }

        AuraSlider {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            tint: root.ui
            from: ctl.from
            to: ctl.to
            stepSize: ctl.stepSize
            value: ctl.value
            onMoved: (v) => ctl.edited(v)
        }
    }

    component SettingSwitch: Item {
        id: sw

        property string label: ""
        property bool checked: false

        signal toggled(bool v)

        width: parent ? parent.width : 0
        height: 34

        Text {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: sw.label
            color: "#e6e7ec"
            font.pixelSize: 13
        }

        Rectangle {
            width: 44
            height: 24
            radius: 12
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            color: sw.checked ? root.ui : "#3a3a40"

            Behavior on color { ColorAnimation { duration: 150 } }

            Rectangle {
                width: 18
                height: 18
                radius: 9
                y: 3
                x: sw.checked ? 23 : 3
                color: sw.checked ? "#07130b" : "#d0d0d6"

                Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: sw.toggled(!sw.checked)
        }
    }

    component Segmented: Item {
        id: seg

        property string label: ""
        property var options: []
        property int current: 0

        signal picked(int i)

        width: parent ? parent.width : 0
        height: 36

        Text {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: seg.label
            color: "#e6e7ec"
            font.pixelSize: 13
        }

        Rectangle {
            id: box
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            height: 32
            width: seg.options.length * 118 + 8
            radius: 16
            color: "#18ffffff"

            Row {
                anchors.fill: parent
                anchors.margins: 4
                spacing: 0

                Repeater {
                    model: seg.options

                    delegate: Rectangle {
                        required property int index
                        required property string modelData

                        width: (box.width - 8) / seg.options.length
                        height: parent.height
                        radius: 12
                        color: index === seg.current ? "#3d3d44" : "transparent"

                        Behavior on color { ColorAnimation { duration: 140 } }

                        Text {
                            anchors.centerIn: parent
                            text: parent.modelData
                            color: parent.index === seg.current ? "white" : "#9a9da9"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: seg.picked(parent.index)
                        }
                    }
                }
            }
        }
    }

    component AuraField: Rectangle {
        id: f

        property alias text: input.text
        property string placeholder: ""
        property bool readOnly: false

        function copyAll() {
            input.selectAll()
            input.copy()
        }

        signal edited(string t)

        height: 38
        radius: 10
        color: "#1affffff"
        border.width: input.activeFocus ? 1 : 0
        border.color: root.ui

        TextInput {
            id: input
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            verticalAlignment: TextInput.AlignVCenter
            color: "white"
            font.pixelSize: 13
            clip: true
            selectByMouse: true
            selectionColor: root.ui
            readOnly: f.readOnly
            onTextEdited: f.edited(text)
        }

        Text {
            visible: input.text.length === 0
            anchors.left: parent.left
            anchors.leftMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            text: f.placeholder
            color: "#6d707c"
            font.pixelSize: 13
        }
    }

    // Shown under every Connect button: proves the Client ID arrived and gives a manual link.
    component LoginHelp: Column {
        width: parent ? parent.width : 0
        spacing: 8

        Text {
            width: parent.width
            wrapMode: Text.WordWrap
            text: spotify.clientId.length === 0 ? "No Client ID entered yet."
                  : "Client ID entered: " + spotify.clientId.length + " characters (should be 32)"
            color: spotify.clientId.length === 32 ? "#7ee2a8" : "#ffcf9e"
            font.pixelSize: 11
        }

        Text {
            visible: spotify.authUrl !== "" && !spotify.loggedIn
            text: "If your browser didn't open, copy this link into it:"
            color: "#a3a6b2"
            font.pixelSize: 11
        }

        Row {
            visible: spotify.authUrl !== "" && !spotify.loggedIn
            width: parent.width
            spacing: 8

            AuraField {
                id: urlField
                width: parent.width - 80
                text: spotify.authUrl
                readOnly: true
                color: "#10ffffff"
            }

            PillButton {
                label: "Copy"
                width: 72
                onClicked: urlField.copyAll()
            }
        }
    }

    component PillButton: Rectangle {
        id: pb

        property string label: ""
        property bool accentFill: false

        signal clicked()

        height: 38
        width: pbText.implicitWidth + 36
        radius: 19
        color: accentFill ? (pbArea.containsMouse ? "#3ee476" : root.ui)
                          : (pbArea.containsMouse ? "#33ffffff" : "#1fffffff")

        Behavior on color { ColorAnimation { duration: 120 } }

        Text {
            id: pbText
            anchors.centerIn: parent
            text: pb.label
            color: pb.accentFill ? "#07130b" : "white"
            font.pixelSize: 13
            font.weight: Font.DemiBold
        }

        MouseArea {
            id: pbArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: pb.clicked()
        }
    }

    // ========================================================
    // LIVE BACKGROUND
    // ========================================================

    Item {
        id: bg
        anchors.fill: parent
        clip: true

        // Everything the music drives is low-pass filtered, so motion is smooth, never twitchy.
        property real phase: 0
        property real sBass: 0
        property real sBeat: 0
        property real sEnergy: 0

        readonly property real react: root.liveBackground ? root.bgReact : 0
        readonly property real soft: Math.min(1, root.bgBlur / 10)   // 0 = sharper, 1 = very soft

        FrameAnimation {
            running: root.visible
            onTriggered: {
                bg.sBass += (viz.bass - bg.sBass) * Math.min(1, frameTime * 5)
                bg.sBeat += (viz.beat - bg.sBeat) * Math.min(1, frameTime * 4)
                bg.sEnergy += (viz.energy - bg.sEnergy) * Math.min(1, frameTime * 3)
                if (root.liveBackground)
                    bg.phase += frameTime * (0.05 + root.bgReact * bg.sEnergy * 0.30)
            }
        }

        Repeater {
            model: 3

            delegate: Item {
                id: layer

                required property int index

                readonly property real k: index + 1
                readonly property bool ready: softImg.status === Image.Ready

                width: bg.width * 1.8
                height: bg.height * 1.8
                x: (bg.width - width) / 2 + Math.cos(bg.phase * (0.7 + 0.35 * k) + k * 2.1) * bg.width * 0.09
                y: (bg.height - height) / 2 + Math.sin(bg.phase * (0.55 + 0.30 * k) + k * 1.3) * bg.height * 0.09
                rotation: Math.sin(bg.phase * (0.40 + 0.20 * k) + k) * 9 + index * 24
                scale: 1.0 + bg.react * (bg.sBass * 0.035 + bg.sBeat * 0.02) + index * 0.05

                opacity: (ready ? 1 : 0) * root.backgroundArt * (index === 0 ? 1.0 : 0.58 - index * 0.12)

                Behavior on opacity { NumberAnimation { duration: 800 } }

                // soft copy underneath, sharper copy on top: the Blur setting fades between them
                Image {
                    id: softImg
                    anchors.fill: parent
                    source: player.backdropUrl.replace("/bg/", "/bgsoft/")
                    sourceSize: Qt.size(128, 128)
                    fillMode: Image.PreserveAspectCrop
                    smooth: true
                    asynchronous: true
                    cache: true
                }

                Image {
                    anchors.fill: parent
                    source: player.backdropUrl
                    sourceSize: Qt.size(128, 128)
                    fillMode: Image.PreserveAspectCrop
                    smooth: true
                    asynchronous: true
                    cache: true
                    opacity: 1.0 - bg.soft
                }
            }
        }

        Rectangle {
            anchors.fill: parent
            color: "#07080c"
            opacity: root.backgroundDim
        }

        RadialGlow {
            width: bg.width
            height: bg.height
            x: Math.cos(bg.phase * 0.6) * bg.width * 0.06
            y: Math.sin(bg.phase * 0.5) * bg.height * 0.06
            tint: root.accent
            strength: 0.26 + bg.react * bg.sBeat * 0.08
            focusX: 0.1
            focusY: 0.05
            radiusScale: 0.80 + bg.react * bg.sBass * 0.10
        }

        RadialGlow {
            width: bg.width
            height: bg.height
            x: Math.sin(bg.phase * 0.55) * bg.width * 0.06
            y: Math.cos(bg.phase * 0.45) * bg.height * 0.06
            tint: root.accent2
            strength: 0.18 + bg.react * bg.sBeat * 0.07
            focusX: 0.95
            focusY: 0.98
            radiusScale: 0.70 + bg.react * bg.sBass * 0.10
        }

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: parent.height * 0.5
            opacity: Math.min(1, root.glow * (0.12 + bg.sEnergy * 0.9))

            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0) }
                GradientStop { position: 1.0; color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.5) }
            }
        }
    }

    // ========================================================
    // TOP BAR
    // ========================================================

    Item {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: 20
        anchors.leftMargin: 32
        anchors.rightMargin: 32
        height: 40

        Row {
            anchors.verticalCenter: parent.verticalCenter
            spacing: 12

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Aura"
                color: "white"
                font.pixelSize: 22
                font.weight: Font.DemiBold
                font.letterSpacing: 0.6
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                height: 24
                width: pill.width + 22
                radius: height / 2
                color: "#1cffffff"

                Row {
                    id: pill
                    anchors.centerIn: parent
                    spacing: 7

                    Rectangle {
                        width: 7
                        height: 7
                        radius: 3.5
                        anchors.verticalCenter: parent.verticalCenter
                        color: player.connected ? (player.playing ? "#4ade80" : "#fbbf24") : "#6b6e7b"
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: player.connected ? (player.playing ? "Playing" : "Paused") : "Waiting for Spotify"
                        color: "#c9cbd5"
                        font.pixelSize: 11
                    }
                }
            }
        }

        Rectangle {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: toolRow.width + 12
            height: 40
            radius: 20
            color: "#4d000000"
            border.width: 1
            border.color: "#1affffff"

            Row {
                id: toolRow
                anchors.centerIn: parent
                spacing: 2

                ToolButton { kind: "lyrics"; active: root.showLyrics; onClicked: root.showLyrics = !root.showLyrics }
                ToolButton { kind: "eq"; active: root.showVisualizer; onClicked: root.showVisualizer = !root.showVisualizer }
                ToolButton { kind: "list"; active: root.libraryOpen; onClicked: { if (root.libraryOpen) root.libraryOpen = false; else root.openLibrary() } }
                ToolButton { kind: "tune"; active: root.settingsOpen; onClicked: root.settingsOpen = true }
            }
        }
    }

    // ========================================================
    // VISUALIZER (normal mode: full width along the bottom)
    // ========================================================

    Item {
        id: vizArea
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: (root.showVisualizer && root.vizMode === 0) ? 100 * root.vizHeight + 16 : 0
        visible: height > 1

        Behavior on height { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }

        readonly property real gap: 5
        readonly property real sidePad: 26
        readonly property real barW: Math.max(2, (width - 2 * sidePad - (viz.barCount - 1) * gap) / viz.barCount)
        readonly property real maxH: Math.max(0, height - 12)

        // ---- bars: pills that rest as dots ----
        Repeater {
            model: root.vizShape === 0 ? viz.barCount : 0

            delegate: Rectangle {
                id: bar

                required property int index

                readonly property real v: { viz.frame; return viz.bar(index) }

                x: vizArea.sidePad + index * (vizArea.barW + vizArea.gap)
                width: vizArea.barW
                height: Math.max(vizArea.barW, v * vizArea.maxH)
                y: vizArea.height - 8 - height
                radius: width / 2
                color: root.mix(Qt.rgba(1, 1, 1, 1), root.mix(root.accent2, root.accent, index / (viz.barCount - 1)), 0.45)
                opacity: 0.45 + Math.min(0.5, v)
            }
        }

        // ---- wave: smooth filled area ----
        Shape {
            id: wave
            anchors.fill: parent
            visible: root.vizShape === 1
            layer.enabled: visible
            layer.samples: 4

            ShapePath {
                strokeColor: "transparent"
                fillGradient: LinearGradient {
                    x1: 0; y1: 0; x2: 0; y2: vizArea.height
                    GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.62) }
                    GradientStop { position: 1.0; color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.22) }
                }
                PathPolyline { id: waveFill; path: [] }
            }

            ShapePath {
                fillColor: "transparent"
                strokeColor: Qt.rgba(1, 1, 1, 0.9)
                strokeWidth: 2
                joinStyle: ShapePath.RoundJoin
                PathPolyline { id: waveLine; path: [] }
            }
        }

        function rebuildWave() {
            var W = width
            var H = height
            var n = 110
            var pts = []
            for (var i = 0; i <= n; ++i) {
                var f = i / n * (viz.barCount - 1)
                var i0 = Math.floor(f)
                var fr = f - i0
                var a = viz.bar(i0)
                var b = viz.bar(Math.min(i0 + 1, viz.barCount - 1))
                var v = a + (b - a) * fr
                pts.push(Qt.point(W * i / n, H - 4 - v * maxH))
            }
            waveLine.path = pts
            waveFill.path = [Qt.point(0, H)].concat(pts, [Qt.point(W, H)])
        }

        Connections {
            target: viz
            function onFrameChanged() {
                if (wave.visible)
                    vizArea.rebuildWave()
            }
        }
    }

    // ========================================================
    // PLAYER (left) + LYRICS (right)
    // ========================================================

    Item {
        id: content
        anchors.top: header.bottom
        anchors.topMargin: 6
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: vizArea.top
        anchors.leftMargin: 32
        anchors.rightMargin: 32
        anchors.bottomMargin: 10

        // ---------------- left column ----------------
        Item {
            id: leftCol
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: root.showLyrics ? Math.min(430, content.width * 0.46) : content.width

            Column {
                id: playerCol
                anchors.centerIn: parent
                width: Math.min(360, leftCol.width)
                spacing: 18

                // cover + circular visualizer
                Item {
                    id: coverArea
                    width: parent.width
                    height: root.ringMode ? 330 : 250

                    Behavior on height { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }

                    property real coverSize: root.ringMode ? 176 : 214
                    readonly property real ringR: coverSize / 2 + 12
                    readonly property real ringLen: 62

                    Behavior on coverSize { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }

                    Item {
                        id: coverBox
                        anchors.centerIn: parent
                        width: coverArea.coverSize
                        height: width
                        scale: 1.0 + bg.sBass * 0.03

                        RadialGlow {
                            width: parent.width * 2.0
                            height: width
                            x: (parent.width - width) / 2
                            y: (parent.height - height) / 2
                            tint: root.accent
                            strength: 0.55
                            radiusScale: 0.5
                            opacity: Math.min(1, root.glow * (0.8 + bg.sBass * 1.0))
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: width * 0.075
                            color: "#14151d"
                            border.width: 1
                            border.color: "#1affffff"

                            gradient: Gradient {
                                GradientStop { position: 0.0; color: Qt.rgba(root.accent2.r, root.accent2.g, root.accent2.b, 0.28) }
                                GradientStop { position: 1.0; color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.18) }
                            }

                            Text {
                                anchors.centerIn: parent
                                text: "♪"
                                font.pixelSize: parent.width * 0.3
                                color: "#40ffffff"
                            }
                        }

                        Image {
                            anchors.fill: parent
                            source: player.coverUrl
                            sourceSize: Qt.size(640, 640)
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            mipmap: true
                            cache: false
                            asynchronous: true
                            opacity: status === Image.Ready ? 1 : 0

                            Behavior on opacity { NumberAnimation { duration: 300 } }
                        }
                    }

                    // circular bars
                    Item {
                        id: ringBars
                        x: coverArea.width / 2
                        y: coverArea.height / 2
                        width: 0
                        height: 0
                        visible: root.ringMode && root.vizShape === 0

                        Repeater {
                            model: ringBars.visible ? 64 : 0

                            delegate: Item {
                                required property int index

                                readonly property int src: index < 32 ? index : 63 - index
                                readonly property real v: { viz.frame; return (viz.bar(src * 2) + viz.bar(src * 2 + 1)) * 0.5 }

                                width: 0
                                height: 0
                                rotation: index * 360 / 64

                                Rectangle {
                                    width: 5
                                    height: 5 + parent.v * coverArea.ringLen
                                    x: -width / 2
                                    y: -(coverArea.ringR + height)
                                    radius: 2.5
                                    color: root.mix(Qt.rgba(1, 1, 1, 1), root.mix(root.accent2, root.accent, parent.src / 31), 0.5)
                                    opacity: 0.5 + Math.min(0.5, parent.v)
                                }
                            }
                        }
                    }

                    // circular wave
                    Shape {
                        id: ringWave
                        anchors.fill: parent
                        visible: root.ringMode && root.vizShape === 1
                        layer.enabled: visible
                        layer.samples: 4

                        ShapePath {
                            fillColor: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.30)
                            strokeColor: Qt.rgba(1, 1, 1, 0.9)
                            strokeWidth: 2
                            joinStyle: ShapePath.RoundJoin
                            PathPolyline { id: ringPoly; path: [] }
                        }
                    }

                    Connections {
                        target: viz
                        function onFrameChanged() {
                            if (!ringWave.visible)
                                return
                            var n = 120
                            var cx = coverArea.width / 2
                            var cy = coverArea.height / 2
                            var pts = []
                            for (var j = 0; j <= n; ++j) {
                                var t = j / n
                                var f = (t < 0.5 ? t * 2 : (1 - t) * 2) * (viz.barCount - 1)
                                var i0 = Math.floor(f)
                                var fr = f - i0
                                var a = viz.bar(i0)
                                var b = viz.bar(Math.min(i0 + 1, viz.barCount - 1))
                                var v = a + (b - a) * fr
                                var r = coverArea.ringR + 3 + v * coverArea.ringLen
                                var ang = t * 2 * Math.PI - Math.PI / 2
                                pts.push(Qt.point(cx + r * Math.cos(ang), cy + r * Math.sin(ang)))
                            }
                            ringPoly.path = pts
                        }
                    }
                }

                // title block
                Column {
                    width: parent.width
                    spacing: 5

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: player.connected ? player.title : "Nothing playing"
                        color: "white"
                        font.pixelSize: 24
                        font.weight: Font.Bold
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: player.connected ? player.artist : "Play something in Spotify"
                        color: "#c3c6d2"
                        font.pixelSize: 15
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        visible: player.connected && player.album !== ""
                        text: player.album
                        color: "#858896"
                        font.pixelSize: 12
                        elide: Text.ElideRight
                    }
                }

                // timeline
                Item {
                    width: parent.width
                    height: 24

                    Text {
                        id: tCur
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: 40
                        text: root.formatTime(seekBar.pressed ? root.seekPreview : root.pos)
                        color: "#aeb1be"
                        font.pixelSize: 11
                    }

                    Text {
                        id: tRem
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 44
                        horizontalAlignment: Text.AlignRight
                        text: "-" + root.formatTime(Math.max(0, player.length - (seekBar.pressed ? root.seekPreview : root.pos)))
                        color: "#aeb1be"
                        font.pixelSize: 11
                    }

                    AuraSlider {
                        id: seekBar
                        anchors.left: tCur.right
                        anchors.right: tRem.left
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        tint: "white"
                        alwaysKnob: false
                        from: 0
                        to: Math.max(1, player.length)
                        enabled: player.connected && player.length > 0
                        value: pressed ? root.seekPreview : root.pos

                        onMoved: (v) => root.seekPreview = v
                        onPressedChanged: {
                            if (!pressed && player.length > 0)
                                player.seek(root.seekPreview)
                        }
                    }
                }

                // transport
                Item {
                    width: parent.width
                    height: 64

                    Row {
                        anchors.centerIn: parent
                        spacing: 12

                        IconButton {
                            anchors.verticalCenter: parent.verticalCenter
                            kind: "shuffle"
                            size: 38
                            active: player.shuffle
                            onClicked: player.toggleShuffle()
                        }

                        IconButton {
                            anchors.verticalCenter: parent.verticalCenter
                            kind: "prev"
                            size: 46
                            onClicked: player.previous()
                        }

                        IconButton {
                            anchors.verticalCenter: parent.verticalCenter
                            kind: player.playing ? "pause" : "play"
                            size: 62
                            primary: true
                            onClicked: player.playPause()
                        }

                        IconButton {
                            anchors.verticalCenter: parent.verticalCenter
                            kind: "next"
                            size: 46
                            onClicked: player.next()
                        }

                        Item {
                            width: 38
                            height: 38
                            anchors.verticalCenter: parent.verticalCenter

                            IconButton {
                                anchors.fill: parent
                                kind: "repeat"
                                size: 38
                                active: player.repeatMode > 0
                                onClicked: player.cycleRepeat()
                            }

                            Text {
                                visible: player.repeatMode === 1
                                anchors.right: parent.right
                                anchors.rightMargin: 3
                                anchors.top: parent.top
                                anchors.topMargin: 2
                                text: "1"
                                color: root.ui
                                font.pixelSize: 10
                                font.weight: Font.Bold
                            }
                        }
                    }
                }

                // volume
                Item {
                    width: parent.width
                    height: 26

                    Row {
                        anchors.centerIn: parent
                        spacing: 10

                        Glyph {
                            anchors.verticalCenter: parent.verticalCenter
                            kind: "volume"
                            color: "#c3c6d2"
                            scale: 0.8
                        }

                        AuraSlider {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 190
                            tint: "white"
                            alwaysKnob: false
                            from: 0
                            to: 1
                            value: player.volume
                            onMoved: (v) => player.volume = v
                        }
                    }
                }
            }
        }

        // ---------------- lyrics ----------------
        Item {
            id: lyricsPane
            anchors.left: leftCol.right
            anchors.leftMargin: 40
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            clip: true
            visible: root.showLyrics

            // soft pill behind the current line, sliding between lines
            Item {
                id: scroller
                width: lyricsPane.width

                readonly property Item act: (rep.count > 0 && root.currentLyric >= 0) ? rep.itemAt(root.currentLyric) : null
                readonly property real targetY: {
                    var n = rep.count
                    var it = n > 0 ? rep.itemAt(Math.max(0, root.currentLyric)) : null
                    return it ? lyricsPane.height * 0.36 - it.y : 0
                }

                y: targetY

                Behavior on y {
                    enabled: !root.lyricsResetting
                    NumberAnimation { duration: 500; easing.type: Easing.OutCubic }
                }

                Rectangle {
                    id: pillBg
                    x: 0
                    width: col.width
                    y: scroller.act ? scroller.act.y : 0
                    height: scroller.act ? scroller.act.height : 0
                    radius: 18
                    color: "#26ffffff"
                    opacity: scroller.act ? 1 : 0

                    Behavior on y { enabled: !root.lyricsResetting; NumberAnimation { duration: 380; easing.type: Easing.OutCubic } }
                    Behavior on height { enabled: !root.lyricsResetting; NumberAnimation { duration: 380; easing.type: Easing.OutCubic } }
                    Behavior on opacity { NumberAnimation { duration: 250 } }
                }

                Column {
                    id: col
                    width: lyricsPane.width - 14
                    visible: root.lyricLines.length > 0

                    Repeater {
                        id: rep
                        model: root.showLyrics ? root.lyricLines.length : 0

                        delegate: Item {
                            id: ln

                            required property int index

                            readonly property var entry: root.lyricLines[index]
                            readonly property bool active: index === root.currentLyric
                            readonly property int dist: Math.abs(index - Math.max(0, root.currentLyric))

                            property real bo: active ? 1.0
                                             : (lineArea.containsMouse ? 0.85
                                                : Math.max(0.12, root.lyricOpacity - Math.max(0, dist - 1) * 0.05))

                            Behavior on bo { NumberAnimation { duration: 300 } }

                            readonly property real vy: y + scroller.y
                            readonly property real fade:
                                Math.max(0, Math.min(1, (vy + 40) / 120))
                                * Math.max(0, Math.min(1, (lyricsPane.height - vy) / 140))

                            width: col.width
                            height: txt.implicitHeight + 30
                            opacity: bo * fade

                            Text {
                                id: txt
                                x: 18
                                y: 15
                                width: ln.width - 36
                                text: (ln.entry && ln.entry.text.length > 0) ? ln.entry.text : "♪"
                                wrapMode: Text.WordWrap
                                color: "white"
                                font.pixelSize: root.lyricSize
                                font.weight: Font.Bold
                                lineHeight: 1.1
                            }

                            MouseArea {
                                id: lineArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (ln.entry)
                                        player.seek(Math.max(0, ln.entry.time - root.lyricOffset))
                                }
                            }
                        }
                    }
                }
            }

            Flickable {
                id: plainFlick
                anchors.fill: parent
                visible: root.lyricLines.length === 0 && root.plainLyrics !== ""
                contentWidth: width
                contentHeight: plainText.implicitHeight + 60
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                Text {
                    id: plainText
                    width: plainFlick.width - 24
                    topPadding: 6
                    text: root.plainLyrics
                    wrapMode: Text.WordWrap
                    color: "#eceef4"
                    font.pixelSize: 19
                    lineHeight: 1.4
                }
            }

            Scrollbar { view: plainFlick }

            Text {
                anchors.centerIn: parent
                width: parent.width - 40
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                visible: root.lyricLines.length === 0 && root.plainLyrics === ""
                text: !player.connected ? "Lyrics show up here when a song plays"
                      : root.lyricsLoading ? "Finding lyrics…"
                      : root.instrumental ? "Instrumental"
                      : "No lyrics found for this song"
                color: "#70ffffff"
                font.pixelSize: 17
            }
        }
    }

    // ========================================================
    // SPOTIFY LIBRARY (playlists)
    // ========================================================

    Rectangle {
        id: library
        anchors.fill: parent
        anchors.margins: 26
        anchors.topMargin: 72
        radius: 22
        color: "#f2090a0e"
        border.width: 1
        border.color: "#1affffff"
        opacity: root.libraryOpen ? 1 : 0
        visible: opacity > 0.01
        scale: root.libraryOpen ? 1.0 : 0.97

        Behavior on opacity { NumberAnimation { duration: 180 } }
        Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

        MouseArea { anchors.fill: parent }

        // ---------------- not connected ----------------
        Item {
            anchors.fill: parent
            visible: !spotify.loggedIn

            IconButton {
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 14
                kind: "close"
                size: 36
                onClicked: root.libraryOpen = false
            }

            Column {
                anchors.centerIn: parent
                width: Math.min(480, parent.width - 60)
                spacing: 14

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: "Connect Spotify"
                    color: "white"
                    font.pixelSize: 26
                    font.weight: Font.Bold
                }

                Hint {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    font.pixelSize: 12
                    text: "Browse your playlists and start them in the Spotify app. One-time setup: create a free app at "
                          + "developer.spotify.com/dashboard, add the redirect URI below, then paste its Client ID here."
                }

                AuraField {
                    width: parent.width
                    placeholder: "Spotify Client ID"
                    text: spotify.clientId
                    onEdited: (t) => spotify.clientId = t
                }

                Text {
                    text: "Add this exact redirect URI in your Spotify app settings (then press Save):"
                    color: "#a3a6b2"
                    font.pixelSize: 12
                }

                Row {
                    width: parent.width
                    spacing: 8

                    AuraField {
                        id: redirectField1
                        width: parent.width - 80
                        text: spotify.redirectUri
                        readOnly: true
                        color: "#10ffffff"
                    }

                    PillButton {
                        label: "Copy"
                        width: 72
                        onClicked: redirectField1.copyAll()
                    }
                }

                Item {
                    width: parent.width
                    height: 40

                    PillButton {
                        anchors.horizontalCenter: parent.horizontalCenter
                        label: spotify.busy ? "Waiting for browser…" : "Connect"
                        accentFill: true
                        onClicked: spotify.login()
                    }
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    visible: spotify.message !== ""
                    text: spotify.message
                    color: "#ffb4a8"
                    font.pixelSize: 12
                }

                LoginHelp { }
            }
        }

        // ---------------- connected ----------------
        Item {
            anchors.fill: parent
            visible: spotify.loggedIn

            // ---- sidebar ----
            Rectangle {
                id: libSide
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: 316
                radius: 22
                color: "#8c000000"

                Item {
                    id: libHead
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.leftMargin: 22
                    anchors.rightMargin: 14
                    anchors.topMargin: 20
                    height: 38

                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Your playlists"
                        color: "white"
                        font.pixelSize: 20
                        font.weight: Font.Bold
                    }

                    IconButton {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        kind: "refresh"
                        size: 34
                        onClicked: spotify.loadPlaylists()
                    }
                }

                AuraField {
                    id: plSearch
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: libHead.bottom
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    anchors.topMargin: 10
                    height: 36
                    radius: 18
                    placeholder: "Filter playlists"
                    onEdited: (t) => root.plFilter = t
                }

                ListView {
                    id: playlistView
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: plSearch.bottom
                    anchors.bottom: libUser.top
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    anchors.topMargin: 10
                    anchors.bottomMargin: 6
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.filteredPlaylists
                    spacing: 2

                    delegate: Rectangle {
                        id: plRow

                        required property var modelData

                        readonly property bool selected: root.selectedPlaylist && root.selectedPlaylist.id === modelData.id

                        width: playlistView.width
                        height: 62
                        radius: 14
                        color: selected ? "#2effffff" : ((plArea.containsMouse || coverPlay.containsMouse) ? "#17ffffff" : "transparent")

                        Behavior on color { ColorAnimation { duration: 110 } }

                        Rectangle {
                            visible: plRow.selected
                            width: 3
                            height: 26
                            radius: 1.5
                            color: root.ui
                            anchors.left: parent.left
                            anchors.leftMargin: 2
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        Rectangle {
                            id: plCover
                            x: 12
                            anchors.verticalCenter: parent.verticalCenter
                            width: 46
                            height: 46
                            radius: 10
                            color: "#23252d"
                            clip: false

                            Glyph {
                                anchors.centerIn: parent
                                kind: "list"
                                color: "#55ffffff"
                                visible: plImg.status !== Image.Ready
                            }

                            Image {
                                id: plImg
                                anchors.fill: parent
                                source: plRow.modelData.image
                                sourceSize: Qt.size(120, 120)
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                opacity: status === Image.Ready ? 1 : 0

                                Behavior on opacity { NumberAnimation { duration: 200 } }
                            }

                            // hover: tap the cover to play the whole playlist
                            Rectangle {
                                anchors.fill: parent
                                radius: parent.radius
                                color: "#99000000"
                                opacity: plArea.containsMouse || coverPlay.containsMouse ? 1 : 0

                                Behavior on opacity { NumberAnimation { duration: 120 } }

                                Glyph {
                                    anchors.centerIn: parent
                                    kind: "play"
                                    color: "white"
                                    scale: coverPlay.containsMouse ? 1.15 : 1.0

                                    Behavior on scale { NumberAnimation { duration: 100 } }
                                }

                                MouseArea {
                                    id: coverPlay
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: spotify.playContext(plRow.modelData.uri)
                                }
                            }
                        }

                        Column {
                            anchors.left: plCover.right
                            anchors.leftMargin: 14
                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 3

                            Text {
                                width: parent.width
                                text: plRow.modelData.name
                                color: plRow.selected ? "white" : "#e4e5ea"
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }

                            Text {
                                width: parent.width
                                text: plRow.modelData.count + " songs · " + plRow.modelData.owner
                                color: "#858896"
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }
                        }

                        MouseArea {
                            id: plArea
                            anchors.fill: parent
                            z: -1
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.selectedPlaylist = plRow.modelData
                                spotify.loadTracks(plRow.modelData.id)
                            }
                        }
                    }
                }

                Scrollbar { view: playlistView }

                Text {
                    anchors.centerIn: playlistView
                    visible: playlistView.count === 0
                    text: spotify.busy ? "Loading playlists…" : "No playlists match"
                    color: "#6d707c"
                    font.pixelSize: 13
                }

                Item {
                    id: libUser
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: 20
                    anchors.rightMargin: 16
                    anchors.bottomMargin: 14
                    height: 44

                    Rectangle {
                        id: avatar
                        width: 30
                        height: 30
                        radius: 15
                        anchors.verticalCenter: parent.verticalCenter
                        color: root.ui

                        Text {
                            anchors.centerIn: parent
                            text: spotify.userName.length > 0 ? spotify.userName.charAt(0).toUpperCase() : "?"
                            color: "#07130b"
                            font.pixelSize: 14
                            font.weight: Font.Bold
                        }
                    }

                    Text {
                        anchors.left: avatar.right
                        anchors.leftMargin: 10
                        anchors.right: logoutBtn.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: spotify.userName
                        color: "#c9cbd5"
                        font.pixelSize: 12
                        elide: Text.ElideRight
                    }

                    PillButton {
                        id: logoutBtn
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        height: 30
                        label: "Log out"
                        onClicked: {
                            root.selectedPlaylist = null
                            spotify.logout()
                        }
                    }
                }
            }

            // ---- main pane ----
            Item {
                id: libMain
                anchors.left: libSide.right
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                clip: true

                // colour wash behind the header, tinted by the theme
                Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    height: 260
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.34) }
                        GradientStop { position: 1.0; color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.0) }
                    }
                }

                IconButton {
                    id: libClose
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    kind: "close"
                    size: 36
                    onClicked: root.libraryOpen = false
                }

                // empty state
                Column {
                    anchors.centerIn: parent
                    spacing: 12
                    visible: !root.selectedPlaylist

                    Glyph {
                        anchors.horizontalCenter: parent.horizontalCenter
                        kind: "list"
                        color: "#40ffffff"
                        scale: 2.4
                    }

                    Item { width: 1; height: 14 }

                    Text {
                        width: libMain.width - 120
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: spotify.busy ? "Loading…" : (spotify.message !== "" ? spotify.message : "Pick a playlist on the left")
                        color: "#80ffffff"
                        font.pixelSize: 16
                    }
                }

                Item {
                    anchors.fill: parent
                    visible: !!root.selectedPlaylist

                    // header
                    Item {
                        id: plHeader
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.leftMargin: 32
                        anchors.rightMargin: 60
                        anchors.topMargin: 30
                        height: 170

                        Item {
                            id: bigCoverBox
                            width: 160
                            height: 160

                            RadialGlow {
                                width: parent.width * 1.8
                                height: width
                                x: (parent.width - width) / 2
                                y: (parent.height - height) / 2
                                tint: root.accent
                                strength: 0.45
                                radiusScale: 0.5
                            }

                            Rectangle {
                                anchors.fill: parent
                                radius: 16
                                color: "#23252d"
                                border.width: 1
                                border.color: "#1affffff"

                                Glyph {
                                    anchors.centerIn: parent
                                    kind: "list"
                                    color: "#55ffffff"
                                    scale: 1.6
                                    visible: bigImg.status !== Image.Ready
                                }
                            }

                            Image {
                                id: bigImg
                                anchors.fill: parent
                                source: root.selectedPlaylist ? root.selectedPlaylist.image : ""
                                sourceSize: Qt.size(320, 320)
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                opacity: status === Image.Ready ? 1 : 0

                                Behavior on opacity { NumberAnimation { duration: 250 } }
                            }
                        }

                        Column {
                            anchors.left: bigCoverBox.right
                            anchors.leftMargin: 26
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 4
                            spacing: 6

                            Text {
                                text: "Playlist"
                                color: "#b8bbc7"
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }

                            Text {
                                width: parent.width
                                text: root.selectedPlaylist ? root.selectedPlaylist.name : ""
                                color: "white"
                                font.pixelSize: 34
                                font.weight: Font.Bold
                                elide: Text.ElideRight
                            }

                            Text {
                                width: parent.width
                                text: root.selectedPlaylist
                                      ? (root.selectedPlaylist.owner + " · " + root.selectedPlaylist.count + " songs")
                                      : ""
                                color: "#aeb1be"
                                font.pixelSize: 13
                                elide: Text.ElideRight
                            }

                            Item { width: 1; height: 8 }

                            Row {
                                spacing: 14

                                IconButton {
                                    kind: "play"
                                    size: 54
                                    primary: true
                                    primaryColor: root.ui
                                    onClicked: spotify.playContext(root.selectedPlaylist.uri)
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Play playlist"
                                    color: "#d8d9e0"
                                    font.pixelSize: 13
                                }
                            }
                        }
                    }

                    // column header
                    Item {
                        id: trHead
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: plHeader.bottom
                        anchors.leftMargin: 24
                        anchors.rightMargin: 24
                        anchors.topMargin: 18
                        height: 28

                        Text { x: 10; width: 28; horizontalAlignment: Text.AlignHCenter; anchors.verticalCenter: parent.verticalCenter; text: "#"; color: "#7d808d"; font.pixelSize: 12 }
                        Text { x: 90; anchors.verticalCenter: parent.verticalCenter; text: "Title"; color: "#7d808d"; font.pixelSize: 12 }
                        Text {
                            visible: libMain.width > 760
                            x: parent.width - 330
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Album"
                            color: "#7d808d"
                            font.pixelSize: 12
                        }
                        Text { anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter; text: "Time"; color: "#7d808d"; font.pixelSize: 12 }

                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: 1
                            color: "#1fffffff"
                        }
                    }

                    ListView {
                        id: trackView
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: trHead.bottom
                        anchors.bottom: libStatus.top
                        anchors.leftMargin: 24
                        anchors.rightMargin: 24
                        anchors.topMargin: 4
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        model: spotify.tracks

                        delegate: Rectangle {
                            id: trRow

                            required property var modelData
                            required property int index

                            readonly property bool nowPlaying: player.connected && player.title === modelData.name

                            width: trackView.width
                            height: 56
                            radius: 10
                            color: trArea.containsMouse ? "#1affffff" : "transparent"

                            Behavior on color { ColorAnimation { duration: 100 } }

                            // number / play on hover / equaliser when it is the current song
                            Item {
                                id: trNum
                                x: 10
                                anchors.verticalCenter: parent.verticalCenter
                                width: 28
                                height: 24

                                Text {
                                    anchors.centerIn: parent
                                    visible: !trArea.containsMouse && !trRow.nowPlaying
                                    text: trRow.index + 1
                                    color: "#7d808d"
                                    font.pixelSize: 12
                                }

                                Glyph {
                                    anchors.centerIn: parent
                                    visible: trArea.containsMouse
                                    kind: "play"
                                    color: "white"
                                    scale: 0.8
                                }

                                Glyph {
                                    anchors.centerIn: parent
                                    visible: trRow.nowPlaying && !trArea.containsMouse
                                    kind: "eq"
                                    color: root.ui
                                    scale: 0.8
                                }
                            }

                            Rectangle {
                                id: trCover
                                x: 50
                                anchors.verticalCenter: parent.verticalCenter
                                width: 40
                                height: 40
                                radius: 7
                                color: "#23252d"

                                Image {
                                    anchors.fill: parent
                                    source: trRow.modelData.image
                                    sourceSize: Qt.size(96, 96)
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    opacity: status === Image.Ready ? 1 : 0

                                    Behavior on opacity { NumberAnimation { duration: 200 } }
                                }
                            }

                            Column {
                                x: 90
                                anchors.right: trAlbum.visible ? trAlbum.left : trTime.left
                                anchors.rightMargin: 16
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 3

                                Text {
                                    width: parent.width
                                    text: trRow.modelData.name
                                    color: trRow.nowPlaying ? root.ui : "white"
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }

                                Text {
                                    width: parent.width
                                    text: trRow.modelData.artist
                                    color: "#8a8d9b"
                                    font.pixelSize: 11
                                    elide: Text.ElideRight
                                }
                            }

                            Text {
                                id: trAlbum
                                visible: libMain.width > 760
                                x: parent.width - 330
                                width: 220
                                anchors.verticalCenter: parent.verticalCenter
                                text: trRow.modelData.album
                                color: "#8a8d9b"
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }

                            Text {
                                id: trTime
                                anchors.right: parent.right
                                anchors.rightMargin: 14
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.formatTime(trRow.modelData.duration)
                                color: "#7d808d"
                                font.pixelSize: 12
                            }

                            MouseArea {
                                id: trArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: spotify.playContext(root.selectedPlaylist.uri, trRow.modelData.uri)
                            }
                        }
                    }

                    Scrollbar { view: trackView }

                    Text {
                        anchors.centerIn: trackView
                        width: trackView.width - 60
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        visible: spotify.loadingTracks || (spotify.tracks.length === 0 && spotify.tracksMessage !== "")
                        text: spotify.loadingTracks ? "Loading songs…" : spotify.tracksMessage
                        color: "#80ffffff"
                        font.pixelSize: 14
                    }

                    Text {
                        id: libStatus
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.leftMargin: 28
                        anchors.rightMargin: 28
                        anchors.bottomMargin: 12
                        height: visible ? implicitHeight : 0
                        visible: spotify.message !== ""
                        wrapMode: Text.WordWrap
                        text: spotify.message
                        color: "#ffcf9e"
                        font.pixelSize: 12
                    }
                }
            }
        }
    }

    // ========================================================
    // SETTINGS DIALOG
    // ========================================================

    Rectangle {
        anchors.fill: parent
        color: "#a6000000"
        opacity: root.settingsOpen ? 1 : 0
        visible: opacity > 0.01

        Behavior on opacity { NumberAnimation { duration: 180 } }

        MouseArea {
            anchors.fill: parent
            onClicked: root.settingsOpen = false
        }
    }

    Rectangle {
        id: dialog
        anchors.centerIn: parent
        width: Math.min(800, root.width - 70)
        height: Math.min(560, root.height - 70)
        radius: 18
        color: "#0e0e11"
        border.width: 1
        border.color: "#22ffffff"
        opacity: root.settingsOpen ? 1 : 0
        visible: opacity > 0.01
        scale: root.settingsOpen ? 1.0 : 0.96

        Behavior on opacity { NumberAnimation { duration: 180 } }
        Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

        MouseArea { anchors.fill: parent }

        // sidebar
        Rectangle {
            id: dSide
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 190
            radius: 18
            color: "#060608"

            Column {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 14
                anchors.topMargin: 22
                spacing: 4

                Text {
                    text: "Settings"
                    color: "white"
                    font.pixelSize: 18
                    font.weight: Font.Bold
                    leftPadding: 6
                    bottomPadding: 10
                }

                Repeater {
                    model: ["Visualizer", "Background", "Lyrics", "Appearance", "Spotify", "About"]

                    delegate: Rectangle {
                        required property int index
                        required property string modelData

                        width: parent.width
                        height: 40
                        radius: 12
                        color: index === root.settingsPage ? "#2a2a2f" : (navArea.containsMouse ? "#17171b" : "transparent")

                        Behavior on color { ColorAnimation { duration: 100 } }

                        Rectangle {
                            visible: parent.index === root.settingsPage
                            width: 3
                            height: 18
                            radius: 1.5
                            color: root.ui
                            anchors.left: parent.left
                            anchors.leftMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 22
                            anchors.verticalCenter: parent.verticalCenter
                            text: parent.modelData
                            color: parent.index === root.settingsPage ? "white" : "#a3a6b2"
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            id: navArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.settingsPage = parent.index
                        }
                    }
                }
            }
        }

        IconButton {
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 12
            kind: "close"
            size: 34
            onClicked: root.settingsOpen = false
        }

        // pages
        Item {
            id: pages
            anchors.left: dSide.right
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.leftMargin: 28
            anchors.rightMargin: 28
            anchors.topMargin: 22
            anchors.bottomMargin: 18

            // ---------- Visualizer ----------
            Flickable {
                anchors.fill: parent
                visible: root.settingsPage === 0
                contentWidth: width
                contentHeight: vizCol.height + 20
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                Column {
                    id: vizCol
                    width: parent.width - 8
                    spacing: 12

                    PageTitle { text: "Visualizer" }

                    SettingSwitch {
                        label: "Show audio visualizer"
                        checked: root.showVisualizer
                        onToggled: (v) => root.showVisualizer = v
                    }

                    Segmented {
                        label: "Style"
                        options: ["Normal", "Circular"]
                        current: root.vizMode
                        onPicked: (i) => root.vizMode = i
                    }

                    Segmented {
                        label: "Shape"
                        options: ["Bars", "Wave"]
                        current: root.vizShape
                        onPicked: (i) => root.vizShape = i
                    }

                    Segmented {
                        label: "Reacts to"
                        options: ["Spotify only", "All system audio"]
                        current: root.vizSource
                        onPicked: (i) => root.vizSource = i
                    }

                    SettingSlider {
                        label: "Sensitivity"
                        value: root.vizSens
                        from: 25; to: 400
                        stepSize: 5
                        decimals: 0
                        suffix: "%"
                        onEdited: (v) => root.vizSens = v
                    }

                    SettingSlider {
                        label: "Bass boost"
                        value: root.vizBass
                        from: 0; to: 4
                        onEdited: (v) => root.vizBass = v
                    }

                    SettingSlider {
                        label: "Smoothing"
                        value: root.vizSmoothing
                        from: 0; to: 0.95
                        onEdited: (v) => root.vizSmoothing = v
                    }

                    SettingSlider {
                        label: "Height (normal style)"
                        value: root.vizHeight
                        from: 0.4; to: 1.6
                        onEdited: (v) => root.vizHeight = v
                    }

                    Hint {
                        width: parent.width
                        text: "Status: " + viz.status + ". The visualizer is decoration only: it listens to a copy of Spotify's "
                              + "audio and never changes playback or sound quality. It runs about 60 times a second while music plays."
                    }
                }
            }

            // ---------- Background ----------
            Flickable {
                anchors.fill: parent
                visible: root.settingsPage === 1
                contentWidth: width
                contentHeight: bgCol.height + 20
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                Column {
                    id: bgCol
                    width: parent.width - 8
                    spacing: 12

                    PageTitle { text: "Background" }

                    SettingSwitch {
                        label: "Live background"
                        checked: root.liveBackground
                        onToggled: (v) => root.liveBackground = v
                    }

                    SettingSlider {
                        label: "Blur"
                        value: root.bgBlur
                        from: 0; to: 10
                        stepSize: 1
                        decimals: 0
                        onEdited: (v) => root.bgBlur = v
                    }

                    SettingSlider {
                        label: "Reactivity"
                        value: root.bgReact * 100
                        from: 0; to: 300
                        stepSize: 5
                        decimals: 0
                        suffix: "%"
                        onEdited: (v) => root.bgReact = v / 100
                    }

                    SettingSlider {
                        label: "Artwork strength"
                        value: root.backgroundArt
                        from: 0; to: 1
                        onEdited: (v) => root.backgroundArt = v
                    }

                    SettingSlider {
                        label: "Darkness"
                        value: root.backgroundDim
                        from: 0; to: 0.9
                        onEdited: (v) => root.backgroundDim = v
                    }

                    SettingSlider {
                        label: "Glow"
                        value: root.glow
                        from: 0; to: 1
                        onEdited: (v) => root.glow = v
                    }

                    Hint {
                        width: parent.width
                        text: "The live background drifts and pulses with the music. Turn it off for a still blurred cover. "
                              + "Reactivity controls how strongly bass and beats move it."
                    }
                }
            }

            // ---------- Lyrics ----------
            Flickable {
                anchors.fill: parent
                visible: root.settingsPage === 2
                contentWidth: width
                contentHeight: lyCol.height + 20
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                Column {
                    id: lyCol
                    width: parent.width - 8
                    spacing: 12

                    PageTitle { text: "Lyrics" }

                    SettingSwitch {
                        label: "Show lyrics"
                        checked: root.showLyrics
                        onToggled: (v) => root.showLyrics = v
                    }

                    SettingSlider {
                        label: "Text size"
                        value: root.lyricSize
                        from: 18; to: 44
                        decimals: 0
                        onEdited: (v) => root.lyricSize = v
                    }

                    SettingSlider {
                        label: "Other lines brightness"
                        value: root.lyricOpacity
                        from: 0.1; to: 0.8
                        onEdited: (v) => root.lyricOpacity = v
                    }

                    SettingSlider {
                        label: "Sync offset"
                        value: root.lyricOffset
                        from: -3000; to: 3000
                        stepSize: 50
                        decimals: 0
                        suffix: " ms"
                        onEdited: (v) => root.lyricOffset = v
                    }

                    Hint {
                        width: parent.width
                        text: "Raise the offset if lyrics arrive late, lower it if they come early. "
                              + "Click any lyric line to jump to it."
                    }
                }
            }

            // ---------- Appearance ----------
            Flickable {
                anchors.fill: parent
                visible: root.settingsPage === 3
                contentWidth: width
                contentHeight: apCol.height + 20
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                Column {
                    id: apCol
                    width: parent.width - 8
                    spacing: 14

                    PageTitle { text: "Appearance" }

                    Text {
                        text: "Colour theme"
                        color: "#e6e7ec"
                        font.pixelSize: 13
                    }

                    Row {
                        spacing: 12

                        Repeater {
                            model: root.themes.length + 1

                            delegate: Rectangle {
                                id: swatch

                                required property int index

                                readonly property color ca: index === 0 ? root.autoA : root.themes[index - 1].a
                                readonly property color cb: index === 0 ? root.autoB : root.themes[index - 1].b

                                width: 40
                                height: 40
                                radius: 20
                                border.width: index === root.themeIndex ? 2 : 0
                                border.color: "white"

                                gradient: Gradient {
                                    orientation: Gradient.Horizontal
                                    GradientStop { position: 0.0; color: swatch.cb }
                                    GradientStop { position: 1.0; color: swatch.ca }
                                }

                                Text {
                                    visible: swatch.index === 0
                                    anchors.centerIn: parent
                                    text: "A"
                                    color: "#0a0b10"
                                    font.pixelSize: 14
                                    font.weight: Font.Bold
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.themeIndex = swatch.index
                                }
                            }
                        }
                    }

                    Hint {
                        width: parent.width
                        text: "\"A\" follows the colours of the current album cover. The theme colours the visualizer, glow and background light."
                    }

                    PillButton {
                        label: "Reset all settings"
                        onClicked: root.resetDefaults()
                    }
                }
            }

            // ---------- Spotify ----------
            Flickable {
                anchors.fill: parent
                visible: root.settingsPage === 4
                contentWidth: width
                contentHeight: spCol.height + 20
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                Column {
                    id: spCol
                    width: parent.width - 8
                    spacing: 12

                    PageTitle { text: "Spotify" }

                    Text {
                        text: spotify.loggedIn ? ("Connected as " + spotify.userName) : "Not connected"
                        color: spotify.loggedIn ? root.ui : "#a3a6b2"
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                    }

                    Text { text: "Client ID"; color: "#e6e7ec"; font.pixelSize: 13 }

                    AuraField {
                        width: parent.width
                        placeholder: "Spotify Client ID"
                        text: spotify.clientId
                        onEdited: (t) => spotify.clientId = t
                    }

                    Text { text: "Redirect URI to add in your Spotify app"; color: "#e6e7ec"; font.pixelSize: 13 }

                    Row {
                        width: parent.width
                        spacing: 8

                        AuraField {
                            id: redirectField2
                            width: parent.width - 80
                            text: spotify.redirectUri
                            readOnly: true
                            color: "#10ffffff"
                        }

                        PillButton {
                            label: "Copy"
                            width: 72
                            onClicked: redirectField2.copyAll()
                        }
                    }

                    Row {
                        spacing: 10

                        PillButton {
                            label: spotify.loggedIn ? "Reconnect" : "Connect"
                            accentFill: true
                            onClicked: spotify.login()
                        }

                        PillButton {
                            visible: spotify.loggedIn
                            label: "Log out"
                            onClicked: spotify.logout()
                        }
                    }

                    Text {
                        width: parent.width
                        visible: spotify.message !== ""
                        wrapMode: Text.WordWrap
                        text: spotify.message
                        color: "#ffcf9e"
                        font.pixelSize: 12
                    }

                    LoginHelp { }

                    Hint {
                        width: parent.width
                        text: "Aura controls the Spotify app you already have open: playing a playlist here starts it there, "
                              + "which needs Spotify Premium. Spotify only shares the songs of playlists you own or collaborate on, "
                              + "but you can still play any playlist. Your login token is kept on this PC only."
                    }
                }
            }

            // ---------- About ----------
            Flickable {
                anchors.fill: parent
                visible: root.settingsPage === 5
                contentWidth: width
                contentHeight: abCol.height + 20
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                Column {
                    id: abCol
                    width: parent.width - 8
                    spacing: 12

                    PageTitle { text: "About" }

                    Text {
                        text: "Aura 1.2"
                        color: "#e6e7ec"
                        font.pixelSize: 14
                    }

                    Hint {
                        width: parent.width
                        text: "A lyrics and visualizer companion for Spotify on Windows. Track info comes from the Windows media "
                              + "session, lyrics from LRCLIB. If something looks wrong, the log file is in "
                              + "%LOCALAPPDATA%\\Aura\\aura.log."
                    }
                }
            }
        }
    }
}
