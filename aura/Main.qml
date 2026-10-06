import QtCore
import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Shapes

ApplicationWindow {
    id: root

    visible: true
    width: 1180
    height: 740
    minimumWidth: 900
    minimumHeight: 620
    title: "Aura"
    color: "#07080c"

    // ========================================================
    // SETTINGS (persisted between launches)
    // ========================================================

    property int themeIndex: 0
    property real backgroundArt: 0.55
    property real backgroundDim: 0.55
    property real glow: 0.35

    property bool showVisualizer: true
    property real vizHeight: 1.0
    property real vizGain: 1.0
    property real vizBass: 1.0
    property real vizSmoothing: 0.72

    property bool showLyrics: true
    property real lyricSize: 22
    property real lyricActiveSize: 34
    property real lyricOpacity: 0.42
    property real lyricOffset: 0          // ms, positive = lyrics appear earlier

    readonly property real lyricSpacing: 14

    Settings {
        category: "Aura"
        property alias themeIndex: root.themeIndex
        property alias backgroundArt: root.backgroundArt
        property alias backgroundDim: root.backgroundDim
        property alias glow: root.glow
        property alias showVisualizer: root.showVisualizer
        property alias vizHeight: root.vizHeight
        property alias vizGain: root.vizGain
        property alias vizBass: root.vizBass
        property alias vizSmoothing: root.vizSmoothing
        property alias showLyrics: root.showLyrics
        property alias lyricSize: root.lyricSize
        property alias lyricActiveSize: root.lyricActiveSize
        property alias lyricOpacity: root.lyricOpacity
        property alias lyricOffset: root.lyricOffset
    }

    // Push visualizer settings into the audio engine.
    Binding { target: viz; property: "gain"; value: root.vizGain }
    Binding { target: viz; property: "bassBoost"; value: root.vizBass }
    Binding { target: viz; property: "smoothing"; value: root.vizSmoothing }

    readonly property var themes: [
        { a: "#a875ff", b: "#55dfff" },
        { a: "#ff5d8f", b: "#ffb36b" },
        { a: "#3ddc97", b: "#4cc9f0" },
        { a: "#ffb347", b: "#ff5f6d" },
        { a: "#6ea8ff", b: "#d58cff" }
    ]

    readonly property color accent: themes[themeIndex].a
    readonly property color accent2: themes[themeIndex].b

    function resetDefaults() {
        themeIndex = 0
        backgroundArt = 0.55
        backgroundDim = 0.55
        glow = 0.35
        showVisualizer = true
        vizHeight = 1.0
        vizGain = 1.0
        vizBass = 1.0
        vizSmoothing = 0.72
        showLyrics = true
        lyricSize = 22
        lyricActiveSize = 34
        lyricOpacity = 0.42
        lyricOffset = 0
    }

    // ========================================================
    // STATE
    // ========================================================

    property string itunesArt: ""
    readonly property string albumArt: player.artUrl !== "" ? player.artUrl : itunesArt

    property var lyricLines: []
    property string plainLyrics: ""
    property bool lyricsLoading: false
    property int currentLyric: -1
    property string trackKey: ""

    onLyricOffsetChanged: syncLyric()
    onLyricLinesChanged: {
        if (lyricsView)
            lyricsView.positionViewAtBeginning()
    }

    Connections {
        target: player

        function onTrackChanged() {
            root.trackKey = player.title + "|" + player.artist + "|" + player.album
            root.currentLyric = -1
            root.lyricLines = []
            root.plainLyrics = ""
            root.lyricsLoading = true
            root.itunesArt = ""
            loadTimer.restart()
            artTimer.restart()
        }

        function onPositionChanged() {
            root.syncLyric()
        }
    }

    // Debounced so rapid skipping doesn't hammer the lyrics service.
    Timer {
        id: loadTimer
        interval: 350
        onTriggered: root.loadLyrics()
    }

    // Only used when Windows doesn't provide artwork for the track.
    Timer {
        id: artTimer
        interval: 2500
        onTriggered: {
            if (player.artUrl === "" && player.connected)
                root.loadItunesArt()
        }
    }

    Shortcut { sequence: "Space"; onActivated: player.playPause() }
    Shortcut { sequence: "Left"; onActivated: player.seek(player.position - 5000) }
    Shortcut { sequence: "Right"; onActivated: player.seek(player.position + 5000) }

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
                root.itunesArt = data.results[0].artworkUrl100.replace("100x100", "600x600")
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

    function applyLyrics(data) {
        if (!data)
            return false

        if (data.syncedLyrics) {
            var parsed = parseLyrics(data.syncedLyrics)
            if (parsed.length > 0) {
                lyricLines = parsed
                plainLyrics = ""
                syncLyric()
                return true
            }
        }

        if (data.plainLyrics) {
            plainLyrics = data.plainLyrics
            return true
        }

        return false
    }

    function loadLyrics() {
        if (!player.connected) {
            lyricsLoading = false
            return
        }

        var key = trackKey
        var title = player.title
        var artist = player.artist
        var dur = Math.round(player.length / 1000)

        lyricsLoading = true

        var url = "https://lrclib.net/api/get?track_name=" + encodeURIComponent(title)
                + "&artist_name=" + encodeURIComponent(artist)
        if (player.album !== "")
            url += "&album_name=" + encodeURIComponent(player.album)
        if (dur > 0)
            url += "&duration=" + dur

        root.request(url, function(ok, data) {
            if (key !== root.trackKey)
                return
            if (ok && root.applyLyrics(data)) {
                root.lyricsLoading = false
                return
            }

            // Fallback: looser search (handles "- Remastered" style titles).
            var q = "https://lrclib.net/api/search?track_name=" + encodeURIComponent(root.cleanTitle(title))
                    + "&artist_name=" + encodeURIComponent(artist)

            root.request(q, function(ok2, list) {
                if (key !== root.trackKey)
                    return
                root.lyricsLoading = false
                if (!ok2 || !list || !list.length)
                    return

                var pick = null
                for (var i = 0; i < list.length; ++i) {
                    if (list[i].syncedLyrics) {
                        pick = list[i]
                        break
                    }
                }
                if (!pick)
                    pick = list[0]
                root.applyLyrics(pick)
            })
        })
    }

    // Binary search: last line whose timestamp is <= pos.
    function lyricIndexAt(pos) {
        var lines = lyricLines
        var lo = 0
        var hi = lines.length - 1
        var res = -1
        while (lo <= hi) {
            var mid = (lo + hi) >> 1
            if (lines[mid].time <= pos) {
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
        var idx = lyricIndexAt(player.position + lyricOffset)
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
    // BACKGROUND
    // ========================================================

    // Tiny source image + smooth scaling = cheap, soft blur.
    Image {
        anchors.fill: parent
        source: root.albumArt
        sourceSize: Qt.size(128, 128)
        fillMode: Image.PreserveAspectCrop
        smooth: true
        cache: false
        asynchronous: true
        opacity: status === Image.Ready ? root.backgroundArt : 0

        Behavior on opacity { NumberAnimation { duration: 500 } }
    }

    Rectangle {
        anchors.fill: parent
        color: "#07080c"
        opacity: root.backgroundDim
    }

    // Glow rising from the bottom, driven by the music.
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: parent.height * 0.5
        opacity: Math.min(1, root.glow * (0.25 + viz.energy * 1.1))

        gradient: Gradient {
            GradientStop { position: 0.0; color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0) }
            GradientStop { position: 1.0; color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.55) }
        }
    }

    // ========================================================
    // REUSABLE PIECES
    // ========================================================

    component Glyph: Shape {
        id: g

        property string kind: "play"
        property color color: "white"

        width: 24
        height: 24
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            fillColor: g.kind === "play" ? g.color : "transparent"
            strokeColor: "transparent"
            startX: 7; startY: 4.5
            PathLine { x: 19.5; y: 12 }
            PathLine { x: 7; y: 19.5 }
            PathLine { x: 7; y: 4.5 }
        }

        ShapePath {
            fillColor: g.kind === "pause" ? g.color : "transparent"
            strokeColor: "transparent"
            startX: 6.5; startY: 5
            PathLine { x: 10.5; y: 5 }
            PathLine { x: 10.5; y: 19 }
            PathLine { x: 6.5; y: 19 }
            PathLine { x: 6.5; y: 5 }
            PathMove { x: 13.5; y: 5 }
            PathLine { x: 17.5; y: 5 }
            PathLine { x: 17.5; y: 19 }
            PathLine { x: 13.5; y: 19 }
            PathLine { x: 13.5; y: 5 }
        }

        ShapePath {
            fillColor: g.kind === "prev" ? g.color : "transparent"
            strokeColor: "transparent"
            startX: 5.5; startY: 5
            PathLine { x: 8; y: 5 }
            PathLine { x: 8; y: 19 }
            PathLine { x: 5.5; y: 19 }
            PathLine { x: 5.5; y: 5 }
            PathMove { x: 19; y: 5.5 }
            PathLine { x: 9.5; y: 12 }
            PathLine { x: 19; y: 18.5 }
            PathLine { x: 19; y: 5.5 }
        }

        ShapePath {
            fillColor: g.kind === "next" ? g.color : "transparent"
            strokeColor: "transparent"
            startX: 16; startY: 5
            PathLine { x: 18.5; y: 5 }
            PathLine { x: 18.5; y: 19 }
            PathLine { x: 16; y: 19 }
            PathLine { x: 16; y: 5 }
            PathMove { x: 5; y: 5.5 }
            PathLine { x: 14.5; y: 12 }
            PathLine { x: 5; y: 18.5 }
            PathLine { x: 5; y: 5.5 }
        }

        // "tune" icon: three lines with knobs
        ShapePath {
            fillColor: "transparent"
            strokeColor: g.kind === "tune" ? g.color : "transparent"
            strokeWidth: 2
            capStyle: ShapePath.RoundCap
            startX: 4; startY: 7
            PathLine { x: 20; y: 7 }
            PathMove { x: 4; y: 12 }
            PathLine { x: 20; y: 12 }
            PathMove { x: 4; y: 17 }
            PathLine { x: 20; y: 17 }
        }

        ShapePath {
            fillColor: "transparent"
            strokeColor: g.kind === "tune" ? g.color : "transparent"
            strokeWidth: 5
            capStyle: ShapePath.RoundCap
            startX: 9; startY: 7
            PathLine { x: 9.01; y: 7 }
            PathMove { x: 15; y: 12 }
            PathLine { x: 15.01; y: 12 }
            PathMove { x: 8; y: 17 }
            PathLine { x: 8.01; y: 17 }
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

        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: btn.primary
                   ? (area.containsMouse ? "white" : "#f0f0f2")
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

    component AuraSlider: Slider {
        id: s

        implicitHeight: 22
        focusPolicy: Qt.NoFocus

        background: Rectangle {
            x: s.leftPadding
            y: s.topPadding + s.availableHeight / 2 - height / 2
            width: s.availableWidth
            height: 4
            radius: 2
            color: "#26ffffff"

            Rectangle {
                width: s.visualPosition * parent.width
                height: parent.height
                radius: 2
                color: root.accent
            }
        }

        handle: Rectangle {
            x: s.leftPadding + s.visualPosition * (s.availableWidth - width)
            y: s.topPadding + s.availableHeight / 2 - height / 2
            width: 14
            height: 14
            radius: 7
            color: "white"
            scale: s.pressed ? 1.25 : (s.hovered ? 1.1 : 1.0)

            Behavior on scale { NumberAnimation { duration: 100 } }
        }
    }

    component SectionLabel: Label {
        color: root.accent2
        font.pixelSize: 13
        font.bold: true
        Layout.topMargin: 10
    }

    component SettingSlider: ColumnLayout {
        id: ctl

        property string label: ""
        property real value: 0
        property real from: 0
        property real to: 1
        property real stepSize: 0
        property int decimals: 2
        property string suffix: ""

        signal edited(real v)

        Layout.fillWidth: true
        spacing: 2

        RowLayout {
            Layout.fillWidth: true

            Label {
                text: ctl.label
                color: "#d8d9e0"
                font.pixelSize: 12
                Layout.fillWidth: true
            }

            Label {
                text: ctl.value.toFixed(ctl.decimals) + ctl.suffix
                color: "#7c7f8c"
                font.pixelSize: 11
            }
        }

        AuraSlider {
            id: sl
            Layout.fillWidth: true
            from: ctl.from
            to: ctl.to
            stepSize: ctl.stepSize
            onMoved: ctl.edited(value)

            Binding {
                target: sl
                property: "value"
                value: ctl.value
                when: !sl.pressed
                restoreMode: Binding.RestoreNone
            }
        }
    }

    component SettingSwitch: RowLayout {
        id: sw

        property string label: ""
        property bool value: false

        signal edited(bool v)

        Layout.fillWidth: true

        Label {
            text: sw.label
            color: "#d8d9e0"
            font.pixelSize: 12
            Layout.fillWidth: true
        }

        Switch {
            id: swc
            focusPolicy: Qt.NoFocus
            onToggled: sw.edited(checked)

            Binding {
                target: swc
                property: "checked"
                value: sw.value
                restoreMode: Binding.RestoreNone
            }
        }
    }

    // ========================================================
    // MAIN LAYOUT
    // ========================================================

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 32
        anchors.rightMargin: 32
        anchors.topMargin: 20
        anchors.bottomMargin: 22
        spacing: 14

        // ---------------- header ----------------
        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            Label {
                text: "Aura"
                color: "white"
                font.pixelSize: 22
                font.bold: true
            }

            Rectangle {
                Layout.leftMargin: 8
                implicitHeight: 26
                implicitWidth: pill.implicitWidth + 22
                radius: height / 2
                color: "#14ffffff"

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

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: player.connected
                              ? (player.playing ? "Playing" : "Paused")
                              : "Waiting for Spotify"
                        color: "#c4c6d0"
                        font.pixelSize: 12
                    }
                }
            }

            Item { Layout.fillWidth: true }

            IconButton {
                kind: "tune"
                size: 40
                onClicked: settingsDrawer.open()
            }
        }

        // ---------------- artwork + lyrics ----------------
        RowLayout {
            id: contentRow
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 40

            // Artwork + track info
            Item {
                id: leftCol
                Layout.preferredWidth: Math.min(440, contentRow.width * 0.42)
                Layout.fillHeight: true

                readonly property real artSize: Math.max(160, Math.min(width, height - 100))

                Column {
                    anchors.centerIn: parent
                    spacing: 20

                    Item {
                        id: artHolder
                        width: leftCol.artSize
                        height: width
                        scale: 1.0 + viz.bass * 0.018

                        Rectangle {
                            anchors.fill: parent
                            radius: 22
                            color: "#12131c"
                            border.width: 1
                            border.color: "#14ffffff"

                            Label {
                                anchors.centerIn: parent
                                text: "♪"
                                font.pixelSize: parent.width * 0.3
                                color: "#26ffffff"
                            }
                        }

                        Image {
                            id: artSrc
                            anchors.fill: parent
                            source: root.albumArt
                            sourceSize: Qt.size(720, 720)
                            fillMode: Image.PreserveAspectCrop
                            smooth: true
                            cache: false
                            asynchronous: true
                            visible: false
                        }

                        Item {
                            id: artMask
                            anchors.fill: parent
                            layer.enabled: true
                            visible: false

                            Rectangle {
                                anchors.fill: parent
                                radius: 22
                                color: "black"
                            }
                        }

                        MultiEffect {
                            anchors.fill: parent
                            source: artSrc
                            maskEnabled: true
                            maskSource: artMask
                            opacity: artSrc.status === Image.Ready ? 1 : 0

                            Behavior on opacity { NumberAnimation { duration: 250 } }
                        }
                    }

                    Column {
                        width: artHolder.width
                        spacing: 4

                        Label {
                            width: parent.width
                            text: player.connected ? player.title : "Nothing playing"
                            color: "white"
                            font.pixelSize: 24
                            font.bold: true
                            elide: Text.ElideRight
                        }

                        Label {
                            width: parent.width
                            text: player.connected ? player.artist : "Play something in Spotify"
                            color: "#a3a6b3"
                            font.pixelSize: 15
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            // Lyrics
            Item {
                id: lyricsPane
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true

                ListView {
                    id: lyricsView
                    anchors.fill: parent
                    visible: root.showLyrics && root.lyricLines.length > 0
                    model: root.lyricLines
                    interactive: false
                    cacheBuffer: 400

                    currentIndex: Math.max(0, root.currentLyric)
                    highlightRangeMode: ListView.StrictlyEnforceRange
                    preferredHighlightBegin: height * 0.30
                    preferredHighlightEnd: height * 0.62
                    highlightMoveDuration: 450

                    delegate: Item {
                        id: line

                        required property var modelData
                        required property int index

                        readonly property bool active: index === root.currentLyric
                        readonly property real s: active ? 1.0 : root.lyricSize / root.lyricActiveSize
                        readonly property int dist: Math.abs(index - root.currentLyric)

                        width: lyricsView.width
                        height: label.implicitHeight * s + root.lyricSpacing

                        Text {
                            id: label
                            width: line.width / line.s
                            text: line.modelData.text.length > 0 ? line.modelData.text : "♪"
                            wrapMode: Text.WordWrap
                            color: "white"
                            font.pixelSize: root.lyricActiveSize
                            font.bold: true
                            transformOrigin: Item.TopLeft
                            scale: line.s
                            opacity: line.active
                                     ? 1.0
                                     : Math.max(0.1, root.lyricOpacity - Math.max(0, line.dist - 1) * 0.07)

                            // Scale (not font size) is animated: no re-layout, stays smooth.
                            Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                            Behavior on opacity { NumberAnimation { duration: 260 } }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: player.seek(Math.max(0, line.modelData.time - root.lyricOffset))
                        }
                    }
                }

                // Unsynced lyrics fallback
                Flickable {
                    anchors.fill: parent
                    visible: root.showLyrics && root.lyricLines.length === 0 && root.plainLyrics !== ""
                    contentWidth: width
                    contentHeight: plainText.implicitHeight + 40
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true

                    ScrollBar.vertical: ScrollBar { }

                    Text {
                        id: plainText
                        width: parent.width - 16
                        topPadding: 8
                        text: root.plainLyrics
                        wrapMode: Text.WordWrap
                        color: "#e6e7ec"
                        font.pixelSize: 20
                        lineHeight: 1.35
                    }
                }

                Label {
                    anchors.centerIn: parent
                    visible: root.showLyrics && root.lyricLines.length === 0 && root.plainLyrics === ""
                    text: !player.connected
                          ? "Lyrics show up here when a song plays"
                          : (root.lyricsLoading ? "Finding lyrics…" : "No lyrics found for this song")
                    color: "#66ffffff"
                    font.pixelSize: 17
                }

                Label {
                    anchors.centerIn: parent
                    visible: !root.showLyrics
                    text: "Lyrics are turned off in settings"
                    color: "#66ffffff"
                    font.pixelSize: 17
                }
            }
        }

        // ---------------- visualizer ----------------
        Item {
            id: vizArea
            Layout.fillWidth: true
            Layout.preferredHeight: root.showVisualizer ? 72 : 0
            visible: root.showVisualizer

            readonly property real gap: 4

            Repeater {
                model: viz.barCount

                delegate: Rectangle {
                    required property int index

                    readonly property real barW:
                        (vizArea.width - (viz.barCount - 1) * vizArea.gap) / viz.barCount

                    x: index * (barW + vizArea.gap)
                    width: barW
                    anchors.verticalCenter: parent.verticalCenter
                    radius: width / 2
                    color: root.mix(root.accent2, root.accent, index / (viz.barCount - 1))

                    height: {
                        viz.frame   // re-evaluate on every new audio frame
                        return Math.min(vizArea.height,
                                        Math.max(4, viz.bar(index) * vizArea.height * root.vizHeight))
                    }
                }
            }
        }

        // ---------------- progress ----------------
        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            Label {
                Layout.preferredWidth: 44
                text: root.formatTime(seek.pressed ? seek.value : player.position)
                color: "#9a9dab"
                font.pixelSize: 12
                horizontalAlignment: Text.AlignLeft
            }

            AuraSlider {
                id: seek
                Layout.fillWidth: true
                from: 0
                to: Math.max(1, player.length)
                enabled: player.connected && player.length > 0

                onPressedChanged: {
                    if (!pressed && player.length > 0)
                        player.seek(value)
                }

                Binding {
                    target: seek
                    property: "value"
                    value: player.position
                    when: !seek.pressed
                    restoreMode: Binding.RestoreNone
                }
            }

            Label {
                Layout.preferredWidth: 44
                text: root.formatTime(player.length)
                color: "#9a9dab"
                font.pixelSize: 12
                horizontalAlignment: Text.AlignRight
            }
        }

        // ---------------- controls ----------------
        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            spacing: 14

            IconButton {
                kind: "prev"
                size: 48
                onClicked: player.previous()
            }

            IconButton {
                kind: player.playing ? "pause" : "play"
                size: 64
                primary: true
                onClicked: player.playPause()
            }

            IconButton {
                kind: "next"
                size: 48
                onClicked: player.next()
            }
        }
    }

    // ========================================================
    // SETTINGS PANEL
    // ========================================================

    Drawer {
        id: settingsDrawer

        edge: Qt.RightEdge
        width: Math.min(360, root.width)
        height: root.height

        background: Rectangle {
            color: "#0f1016"
            border.width: 1
            border.color: "#1affffff"
        }

        ScrollView {
            id: sv
            anchors.fill: parent
            contentWidth: availableWidth
            clip: true

            ColumnLayout {
                x: 24
                width: sv.availableWidth - 48
                spacing: 14

                Item { Layout.preferredHeight: 6 }

                Label {
                    text: "Settings"
                    color: "white"
                    font.pixelSize: 22
                    font.bold: true
                }

                SectionLabel { text: "Look" }

                Label {
                    text: "Color theme"
                    color: "#d8d9e0"
                    font.pixelSize: 12
                }

                Row {
                    spacing: 10

                    Repeater {
                        model: root.themes

                        delegate: Rectangle {
                            required property var modelData
                            required property int index

                            width: 34
                            height: 34
                            radius: 17
                            border.width: index === root.themeIndex ? 2 : 0
                            border.color: "white"

                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0.0; color: modelData.b }
                                GradientStop { position: 1.0; color: modelData.a }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.themeIndex = index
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
                    from: 0.2; to: 0.9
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
                    value: root.showVisualizer
                    onEdited: (v) => root.showVisualizer = v
                }

                SettingSlider {
                    label: "Height"
                    value: root.vizHeight
                    from: 0.3; to: 1.5
                    onEdited: (v) => root.vizHeight = v
                }

                SettingSlider {
                    label: "Gain"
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
                    from: 0; to: 0.92
                    onEdited: (v) => root.vizSmoothing = v
                }

                SectionLabel { text: "Lyrics" }

                SettingSwitch {
                    label: "Show lyrics"
                    value: root.showLyrics
                    onEdited: (v) => root.showLyrics = v
                }

                SettingSlider {
                    label: "Text size"
                    value: root.lyricSize
                    from: 14; to: 30
                    decimals: 0
                    onEdited: (v) => root.lyricSize = v
                }

                SettingSlider {
                    label: "Current line size"
                    value: root.lyricActiveSize
                    from: 22; to: 46
                    decimals: 0
                    onEdited: (v) => root.lyricActiveSize = v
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
                    from: -2000; to: 2000
                    stepSize: 50
                    decimals: 0
                    suffix: " ms"
                    onEdited: (v) => root.lyricOffset = v
                }

                Button {
                    Layout.topMargin: 10
                    Layout.fillWidth: true
                    Layout.bottomMargin: 24
                    text: "Reset to defaults"
                    focusPolicy: Qt.NoFocus
                    onClicked: root.resetDefaults()

                    contentItem: Label {
                        text: parent.text
                        color: "white"
                        font.pixelSize: 13
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }

                    background: Rectangle {
                        implicitHeight: 40
                        radius: 10
                        color: parent.hovered ? "#26ffffff" : "#14ffffff"
                    }
                }
            }
        }
    }
}
