import QtCore
import QtQuick
import QtQuick.Shapes

Window {
    id: root

    visible: true
    width: 1240
    height: 780
    minimumWidth: 940
    minimumHeight: 620
    title: "Aura"
    color: "#07080c"

    // ========================================================
    // SETTINGS (persisted between launches)
    // ========================================================

    property int themeIndex: 0              // 0 = follow the album art
    property real backgroundArt: 0.75
    property real backgroundDim: 0.45
    property real glow: 0.5

    property bool showVisualizer: true
    property int vizStyle: 0                // 0 = bars, 1 = mirrored
    property real vizHeight: 1.0
    property real vizGain: 1.0
    property real vizBass: 1.0
    property real vizSmoothing: 0.6

    property bool showLyrics: true
    property real lyricSize: 38
    property real lyricOpacity: 0.38
    property real lyricOffset: 150          // ms, positive = lyrics appear earlier

    property bool settingsOpen: false

    Settings {
        category: "AuraV2"
        property alias themeIndex: root.themeIndex
        property alias backgroundArt: root.backgroundArt
        property alias backgroundDim: root.backgroundDim
        property alias glow: root.glow
        property alias showVisualizer: root.showVisualizer
        property alias vizStyle: root.vizStyle
        property alias vizHeight: root.vizHeight
        property alias vizGain: root.vizGain
        property alias vizBass: root.vizBass
        property alias vizSmoothing: root.vizSmoothing
        property alias showLyrics: root.showLyrics
        property alias lyricSize: root.lyricSize
        property alias lyricOpacity: root.lyricOpacity
        property alias lyricOffset: root.lyricOffset
    }

    // Visualizer engine settings: pushed explicitly, so a change always lands.
    function syncViz() {
        viz.gain = vizGain
        viz.bassBoost = vizBass
        viz.smoothing = vizSmoothing
    }
    onVizGainChanged: syncViz()
    onVizBassChanged: syncViz()
    onVizSmoothingChanged: syncViz()
    Component.onCompleted: syncViz()

    function resetDefaults() {
        themeIndex = 0
        backgroundArt = 0.75
        backgroundDim = 0.45
        glow = 0.5
        showVisualizer = true
        vizStyle = 0
        vizHeight = 1.0
        vizGain = 1.0
        vizBass = 1.0
        vizSmoothing = 0.6
        showLyrics = true
        lyricSize = 38
        lyricOpacity = 0.38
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

    // "Auto" derives both colours from the current cover.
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

    property real pos: 0                    // playback position, refreshed every frame
    property real seekPreview: 0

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

        function onPositionChanged() {
            root.pos = player.position
        }

        function onUpdated() {
            root.pos = player.position
            if (!player.connected && (root.lyricLines.length > 0 || root.plainLyrics !== "")) {
                root.resetLyrics()
                root.lyricsLoading = false
            }
        }
    }

    // Short debounce so rapid skipping does not hammer the lyrics service.
    Timer {
        id: loadTimer
        interval: 120
        onTriggered: root.loadLyrics()
    }

    // Only used when the player provides no artwork of its own.
    Timer {
        id: artTimer
        interval: 2200
        onTriggered: {
            if (!player.hasArt && player.connected)
                root.loadItunesArt()
        }
    }

    Timer {
        id: resetTimer
        interval: 90
        onTriggered: root.lyricsResetting = false
    }

    Shortcut { sequence: "Space"; onActivated: player.playPause() }
    Shortcut { sequence: "Left"; onActivated: player.seek(root.pos - 5000) }
    Shortcut { sequence: "Right"; onActivated: player.seek(root.pos + 5000) }
    Shortcut { sequence: "Escape"; enabled: root.settingsOpen; onActivated: root.settingsOpen = false }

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
                lyricsResetting = true          // jump (don't glide) to the current line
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

    // Best synced match by duration, else the first plain-text result.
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

    // Two requests race in parallel: the exact cached lookup (fast) and a fuzzy
    // search (handles "- Remastered" style titles). First synced result wins.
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

            // Last resort: the full lookup (can query external sources, so slower).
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

    // Binary search: last line whose timestamp is <= p.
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
    }

    component IconButton: Item {
        id: btn

        property string kind: "play"
        property real size: 48
        property bool primary: false

        signal clicked()

        implicitWidth: size
        implicitHeight: size
        width: size
        height: size

        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: btn.primary
                   ? (area.containsMouse ? "white" : "#f2f2f5")
                   : (area.containsMouse ? "#26ffffff" : "transparent")
            scale: area.pressed ? 0.92 : 1.0

            Behavior on scale { NumberAnimation { duration: 90 } }
            Behavior on color { ColorAnimation { duration: 120 } }
        }

        Glyph {
            anchors.centerIn: parent
            kind: btn.kind
            color: btn.primary ? "#0a0b10" : "white"
            scale: (btn.size * 0.5) / 24
        }

        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: btn.clicked()
        }
    }

    // A slider built from a MouseArea: no style plugin, no focus quirks,
    // and it keeps the drag even when the pointer leaves the track.
    component AuraSlider: Item {
        id: s

        property real from: 0
        property real to: 1
        property real value: 0
        property real stepSize: 0
        property bool alwaysKnob: true

        readonly property bool pressed: ma.pressed
        readonly property bool hovered: ma.containsMouse
        readonly property real ratio: to > from ? Math.max(0, Math.min(1, (value - from) / (to - from))) : 0

        signal moved(real v)

        implicitHeight: 24
        height: 24
        opacity: enabled ? 1.0 : 0.45

        Rectangle {
            id: track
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
                color: root.accent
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

    component SectionLabel: Text {
        color: root.accent2
        font.pixelSize: 14
        font.weight: Font.DemiBold
        topPadding: 8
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
        height: 48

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
        height: 32

        Text {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: sw.label
            color: "#d8d9e0"
            font.pixelSize: 13
        }

        Rectangle {
            width: 42
            height: 24
            radius: 12
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            color: sw.checked ? root.accent : "#33ffffff"

            Behavior on color { ColorAnimation { duration: 150 } }

            Rectangle {
                width: 18
                height: 18
                radius: 9
                y: 3
                x: sw.checked ? 21 : 3
                color: sw.checked ? "#0a0b10" : "white"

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

        property var options: []
        property int current: 0

        signal picked(int i)

        width: parent ? parent.width : 0
        height: 34

        Rectangle {
            anchors.fill: parent
            radius: 10
            color: "#14ffffff"
        }

        Row {
            anchors.fill: parent
            anchors.margins: 3
            spacing: 3

            Repeater {
                model: seg.options

                delegate: Rectangle {
                    required property int index
                    required property string modelData

                    width: (parent.width - (seg.options.length - 1) * 3) / seg.options.length
                    height: parent.height
                    radius: 8
                    color: index === seg.current ? root.accent : "transparent"

                    Behavior on color { ColorAnimation { duration: 140 } }

                    Text {
                        anchors.centerIn: parent
                        text: parent.modelData
                        color: parent.index === seg.current ? "#0a0b10" : "#c4c6d0"
                        font.pixelSize: 13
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

    // ========================================================
    // BACKGROUND
    // ========================================================

    Item {
        id: bg
        anchors.fill: parent

        // Pre-blurred cover (done in C++), stretched to fill the window.
        Image {
            anchors.fill: parent
            source: player.backdropUrl
            fillMode: Image.PreserveAspectCrop
            smooth: true
            cache: false
            asynchronous: true
            opacity: status === Image.Ready ? root.backgroundArt : 0

            Behavior on opacity { NumberAnimation { duration: 600 } }
        }

        Rectangle {
            anchors.fill: parent
            color: "#07080c"
            opacity: root.backgroundDim
        }

        // Theme colour wash: always visible, so theme changes are obvious.
        RadialGlow {
            anchors.fill: parent
            tint: root.accent
            strength: 0.30
            focusX: 0.08
            focusY: 0.04
            radiusScale: 0.85
        }

        RadialGlow {
            anchors.fill: parent
            tint: root.accent2
            strength: 0.22
            focusX: 0.95
            focusY: 0.98
            radiusScale: 0.7
        }

        // Rises from the bottom with the music.
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: parent.height * 0.5
            opacity: Math.min(1, root.glow * (0.15 + viz.energy * 1.6))

            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0) }
                GradientStop { position: 1.0; color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.6) }
            }
        }
    }

    // ========================================================
    // HEADER
    // ========================================================

    Item {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: 22
        anchors.leftMargin: 40
        anchors.rightMargin: 40
        height: 44

        Row {
            anchors.verticalCenter: parent.verticalCenter
            spacing: 14

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Aura"
                color: "white"
                font.pixelSize: 24
                font.weight: Font.DemiBold
                font.letterSpacing: 0.6
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                height: 26
                width: pill.width + 24
                radius: height / 2
                color: "#16ffffff"

                Row {
                    id: pill
                    anchors.centerIn: parent
                    spacing: 8

                    Rectangle {
                        width: 8
                        height: 8
                        radius: 4
                        anchors.verticalCenter: parent.verticalCenter
                        color: player.connected ? (player.playing ? "#4ade80" : "#fbbf24") : "#6b6e7b"
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: player.connected
                              ? (player.playing ? "Playing" : "Paused")
                              : "Waiting for Spotify"
                        color: "#c9cbd5"
                        font.pixelSize: 12
                    }
                }
            }
        }

        IconButton {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            kind: "tune"
            size: 42
            onClicked: root.settingsOpen = true
        }
    }

    // ========================================================
    // BOTTOM DOCK  (progress + controls)
    // ========================================================

    Item {
        id: dock
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: 40
        anchors.rightMargin: 40
        anchors.bottomMargin: 22
        height: 112

        Text {
            id: tCur
            anchors.left: parent.left
            anchors.verticalCenter: seekBar.verticalCenter
            width: 48
            text: root.formatTime(seekBar.pressed ? root.seekPreview : root.pos)
            color: "#a2a5b3"
            font.pixelSize: 12
        }

        Text {
            id: tTot
            anchors.right: parent.right
            anchors.verticalCenter: seekBar.verticalCenter
            width: 48
            horizontalAlignment: Text.AlignRight
            text: root.formatTime(player.length)
            color: "#a2a5b3"
            font.pixelSize: 12
        }

        AuraSlider {
            id: seekBar
            anchors.left: tCur.right
            anchors.right: tTot.left
            anchors.leftMargin: 8
            anchors.rightMargin: 8
            anchors.top: parent.top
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

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            spacing: 18

            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                kind: "prev"
                size: 50
                onClicked: player.previous()
            }

            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                kind: player.playing ? "pause" : "play"
                size: 68
                primary: true
                onClicked: player.playPause()
            }

            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                kind: "next"
                size: 50
                onClicked: player.next()
            }
        }
    }

    // ========================================================
    // VISUALIZER  (full width, sits on top of the dock)
    // ========================================================

    Item {
        id: vizArea
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: dock.top
        anchors.bottomMargin: 4
        height: root.showVisualizer ? 100 * root.vizHeight + 10 : 0
        visible: height > 1

        Behavior on height { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

        readonly property real gap: 3
        readonly property real sidePad: 40
        readonly property real barW: Math.max(1, (width - 2 * sidePad - (viz.barCount - 1) * gap) / viz.barCount)
        readonly property real maxH: Math.max(0, height - 10)

        Repeater {
            model: viz.barCount

            delegate: Item {
                id: bar

                required property int index

                readonly property real t: index / (viz.barCount - 1)
                readonly property color c: root.mix(root.accent2, root.accent, t)
                readonly property real v: { viz.frame; return viz.bar(index) }
                readonly property real pk: { viz.frame; return viz.peak(index) }
                readonly property real h: Math.max(3, v * vizArea.maxH)

                x: vizArea.sidePad + index * (vizArea.barW + vizArea.gap)
                width: vizArea.barW
                height: vizArea.height

                Rectangle {
                    width: parent.width
                    height: bar.h
                    y: root.vizStyle === 0 ? parent.height - height : (parent.height - height) / 2
                    radius: Math.min(width / 2, 4)

                    gradient: Gradient {
                        GradientStop { position: 0.0; color: bar.c }
                        GradientStop { position: 1.0; color: Qt.rgba(bar.c.r, bar.c.g, bar.c.b, 0.35) }
                    }
                }

                // peak cap
                Rectangle {
                    visible: root.vizStyle === 0 && bar.pk > 0.04
                    width: parent.width
                    height: 3
                    radius: 1.5
                    y: parent.height - Math.max(3, bar.pk * vizArea.maxH) - 6
                    color: "white"
                    opacity: 0.8
                }
            }
        }
    }

    // ========================================================
    // CONTENT  (cover + lyrics)
    // ========================================================

    Item {
        id: content
        anchors.top: header.bottom
        anchors.topMargin: 8
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: vizArea.top
        anchors.leftMargin: 40
        anchors.rightMargin: 40
        anchors.bottomMargin: 8

        // ---------------- artwork + track info ----------------
        Item {
            id: leftCol
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: Math.min(420, content.width * 0.40)

            readonly property real artSize: Math.max(180, Math.min(width, height - 120))

            Column {
                anchors.centerIn: parent
                width: leftCol.artSize
                spacing: 24

                Item {
                    id: coverBox
                    width: leftCol.artSize
                    height: width
                    scale: 1.0 + viz.bass * 0.025

                    RadialGlow {
                        width: parent.width * 1.9
                        height: width
                        x: (parent.width - width) / 2
                        y: (parent.height - height) / 2
                        tint: root.accent
                        strength: 0.55
                        radiusScale: 0.5
                        opacity: Math.min(1, root.glow * (0.8 + viz.bass * 1.4))
                    }

                    // shown while there is no artwork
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

                    // corners are already rounded in the bitmap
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

                Column {
                    width: parent.width
                    spacing: 4

                    Text {
                        width: parent.width
                        text: player.connected ? player.title : "Nothing playing"
                        color: "white"
                        font.pixelSize: 26
                        font.weight: Font.Bold
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        text: player.connected ? player.artist : "Play something in Spotify"
                        color: "#b4b7c4"
                        font.pixelSize: 16
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        visible: player.connected && player.album !== ""
                        text: player.album
                        color: "#7f8290"
                        font.pixelSize: 13
                        elide: Text.ElideRight
                    }
                }
            }
        }

        // ---------------- lyrics ----------------
        Item {
            id: lyricsPane
            anchors.left: leftCol.right
            anchors.leftMargin: 56
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            clip: true

            // Synced lyrics. Each line is laid out once; only scale/opacity animate,
            // so nothing re-wraps while the view glides to the next line.
            Column {
                id: col
                width: lyricsPane.width - 12
                visible: root.showLyrics && root.lyricLines.length > 0

                readonly property real targetY: {
                    var n = rep.count
                    var it = n > 0 ? rep.itemAt(Math.max(0, root.currentLyric)) : null
                    return it ? lyricsPane.height * 0.34 - it.y : 0
                }

                y: targetY

                Behavior on y {
                    enabled: !root.lyricsResetting
                    NumberAnimation { duration: 520; easing.type: Easing.OutCubic }
                }

                Repeater {
                    id: rep
                    model: root.showLyrics ? root.lyricLines.length : 0

                    delegate: Item {
                        id: ln

                        required property int index

                        readonly property var entry: root.lyricLines[index]
                        readonly property bool active: index === root.currentLyric
                        readonly property int dist: Math.abs(index - Math.max(0, root.currentLyric))

                        property real sc: active ? 1.0 : 0.7
                        property real bo: active ? 1.0
                                         : (lineArea.containsMouse ? 0.85
                                            : Math.max(0.12, root.lyricOpacity - Math.max(0, dist - 1) * 0.06))

                        Behavior on sc { NumberAnimation { duration: 340; easing.type: Easing.OutCubic } }
                        Behavior on bo { NumberAnimation { duration: 300 } }

                        // fade lines out toward the top and bottom edge of the pane
                        readonly property real vy: y + col.y
                        readonly property real fade:
                            Math.max(0, Math.min(1, (vy + 40) / 120))
                            * Math.max(0, Math.min(1, (lyricsPane.height - vy) / 140))

                        width: col.width
                        height: txt.implicitHeight * sc + 8 + 14 * sc
                        opacity: bo * fade

                        Text {
                            id: txt
                            width: ln.width
                            text: (ln.entry && ln.entry.text.length > 0) ? ln.entry.text : "♪"
                            wrapMode: Text.WordWrap
                            color: "white"
                            font.pixelSize: root.lyricSize
                            font.weight: Font.Bold
                            lineHeight: 1.08
                            transformOrigin: Item.TopLeft
                            scale: ln.sc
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

            // Unsynced lyrics fallback
            Flickable {
                id: plainFlick
                anchors.fill: parent
                visible: root.showLyrics && root.lyricLines.length === 0 && root.plainLyrics !== ""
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
                    font.pixelSize: 20
                    lineHeight: 1.4
                }

                Rectangle {
                    visible: plainFlick.visibleArea.heightRatio < 1
                    x: plainFlick.width - 5
                    y: plainFlick.visibleArea.yPosition * plainFlick.height
                    width: 3
                    radius: 1.5
                    height: plainFlick.visibleArea.heightRatio * plainFlick.height
                    color: "#55ffffff"
                }
            }

            Text {
                anchors.centerIn: parent
                width: parent.width - 40
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                visible: !root.showLyrics || (root.lyricLines.length === 0 && root.plainLyrics === "")
                text: !root.showLyrics ? "Lyrics are turned off in settings"
                      : !player.connected ? "Lyrics show up here when a song plays"
                      : root.lyricsLoading ? "Finding lyrics…"
                      : root.instrumental ? "Instrumental"
                      : "No lyrics found for this song"
                color: "#70ffffff"
                font.pixelSize: 17
            }
        }
    }

    // ========================================================
    // SETTINGS PANEL
    // ========================================================

    Rectangle {
        anchors.fill: parent
        color: "#99000000"
        opacity: root.settingsOpen ? 1 : 0
        visible: opacity > 0.01

        Behavior on opacity { NumberAnimation { duration: 200 } }

        MouseArea {
            anchors.fill: parent
            onClicked: root.settingsOpen = false
        }
    }

    Rectangle {
        id: panel
        width: Math.min(360, root.width)
        height: parent.height
        x: root.settingsOpen ? parent.width - width : parent.width
        color: "#f50e0f15"
        border.width: 1
        border.color: "#1affffff"

        Behavior on x { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }

        // swallow clicks that miss a control
        MouseArea { anchors.fill: parent }

        Flickable {
            id: panelFlick
            anchors.fill: parent
            contentWidth: width
            contentHeight: panelCol.height + 56
            boundsBehavior: Flickable.StopAtBounds
            clip: true

            Column {
                id: panelCol
                x: 24
                y: 20
                width: panel.width - 48
                spacing: 14

                Item {
                    width: parent.width
                    height: 40

                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Settings"
                        color: "white"
                        font.pixelSize: 22
                        font.weight: Font.DemiBold
                    }

                    IconButton {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        kind: "close"
                        size: 36
                        onClicked: root.settingsOpen = false
                    }
                }

                SectionLabel { text: "Look" }

                Text {
                    text: "Color theme  (first swatch follows the album art)"
                    color: "#d8d9e0"
                    font.pixelSize: 13
                }

                Row {
                    spacing: 10

                    Repeater {
                        model: root.themes.length + 1

                        delegate: Rectangle {
                            id: swatch

                            required property int index

                            readonly property color ca: index === 0 ? root.autoA : root.themes[index - 1].a
                            readonly property color cb: index === 0 ? root.autoB : root.themes[index - 1].b

                            width: 34
                            height: 34
                            radius: 17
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
                                font.pixelSize: 13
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

                SettingSlider {
                    label: "Background artwork"
                    value: root.backgroundArt
                    from: 0; to: 1
                    onEdited: (v) => root.backgroundArt = v
                }

                SettingSlider {
                    label: "Background darkness"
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

                SectionLabel { text: "Visualizer" }

                SettingSwitch {
                    label: "Show visualizer"
                    checked: root.showVisualizer
                    onToggled: (v) => root.showVisualizer = v
                }

                Segmented {
                    options: ["Bars", "Mirrored"]
                    current: root.vizStyle
                    onPicked: (i) => root.vizStyle = i
                }

                SettingSlider {
                    label: "Height"
                    value: root.vizHeight
                    from: 0.4; to: 1.6
                    onEdited: (v) => root.vizHeight = v
                }

                SettingSlider {
                    label: "Sensitivity"
                    value: root.vizGain
                    from: 0.25; to: 4
                    onEdited: (v) => root.vizGain = v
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

                SectionLabel { text: "Lyrics" }

                SettingSwitch {
                    label: "Show lyrics"
                    checked: root.showLyrics
                    onToggled: (v) => root.showLyrics = v
                }

                SettingSlider {
                    label: "Text size"
                    value: root.lyricSize
                    from: 24; to: 56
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
                    label: "Sync offset (raise if lyrics come late)"
                    value: root.lyricOffset
                    from: -3000; to: 3000
                    stepSize: 50
                    decimals: 0
                    suffix: " ms"
                    onEdited: (v) => root.lyricOffset = v
                }

                Rectangle {
                    width: parent.width
                    height: 42
                    radius: 10
                    color: resetArea.containsMouse ? "#2effffff" : "#16ffffff"

                    Behavior on color { ColorAnimation { duration: 120 } }

                    Text {
                        anchors.centerIn: parent
                        text: "Reset to defaults"
                        color: "white"
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: resetArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.resetDefaults()
                    }
                }
            }
        }
    }
}
