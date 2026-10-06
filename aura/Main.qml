```qml
import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtCore

ApplicationWindow {
    id: win
    width: 1000
    height: 680
    visible: !miniMode
    title: "Aura"
    color: "#0b1a1f"

    flags: Qt.Window | (cfg.onTop ? Qt.WindowStaysOnTopHint : 0)

    palette.windowText: "white"
    palette.text: "white"
    palette.buttonText: "white"
    palette.button: "#2b3b40"
    palette.base: "#16252a"
    palette.window: "#16252a"

    property bool lib: false
    property bool panel: false
    property bool miniMode: false

    Settings {
        id: cfg
        category: "ui"

        property bool viz: true
        property int vizStyle: 0
        property real gain: 1.6
        property real smooth: 0.85

        property string accent: "#7fe3d0"

        property bool bgOn: true
        property real blur: 1.0
        property real dim: 0.45

        property bool lyricsOn: true
        property int lyricSize: 26
        property int lyricOffset: 0

        property bool onTop: false
        property bool pulse: true
        property real miniOpacity: 0.95
    }

    // Connect QML settings to the C++ visualizer
    Binding {
        target: viz
        property: "gain"
        value: cfg.gain
    }

    Binding {
        target: viz
        property: "decay"
        value: cfg.smooth
    }

    property real basePos: 0
    property real baseStamp: 0
    property real posMs: 0

    property var lines: []
    property int cur: -1
    property string lyricsId: ""

    property var playlists: []
    property var tracks: []
    property string plName: ""

    Connections {
        target: player

        function onUpdated() {
            win.basePos = player.position
            win.baseStamp = Date.now()

            if (player.trackId !== win.lyricsId)
                win.loadLyrics()
        }
    }

    Timer {
        interval: 100
        running: true
        repeat: true

        onTriggered: {
            posMs = player.playing
                ? basePos + (Date.now() - baseStamp)
                : basePos

            var c = -1

            for (
                var i = 0;
                i < lines.length && lines[i].t <= posMs + cfg.lyricOffset;
                i++
            )
                c = i

            if (c !== cur)
                cur = c
        }
    }

    // ------------------------------------------------------------
    // LYRICS
    // ------------------------------------------------------------

    function loadLyrics() {
        lyricsId = player.trackId
        lines = []
        cur = -1

        if (!player.title)
            return

        var id = lyricsId
        var x = new XMLHttpRequest()

        x.onreadystatechange = function () {
            if (
                x.readyState !== 4 ||
                lyricsId !== id ||
                x.status !== 200
            )
                return

            var d = JSON.parse(x.responseText)
            var out = []

            ;(d.syncedLyrics || "").split("\n").forEach(
                function (l) {
                    var m =
                        /^\[(\d+):(\d+(?:\.\d+)?)\]\s*(.*)$/.exec(l)

                    if (m) {
                        out.push({
                            t: (+m[1] * 60 + +m[2]) * 1000,
                            text: m[3]
                        })
                    }
                }
            )

            lines = out
        }

        x.open(
            "GET",
            "https://lrclib.net/api/get?track_name=" +
            encodeURIComponent(player.title) +
            "&artist_name=" +
            encodeURIComponent(
                player.artist.split(", ")[0]
            ) +
            (
                player.length > 0
                    ? "&duration=" +
                      Math.round(player.length / 1000)
                    : ""
            )
        )

        x.send()
    }

    // ------------------------------------------------------------
    // SPOTIFY WEB API
    // ------------------------------------------------------------

    function api(path, cb) {
        var x = new XMLHttpRequest()

        x.onreadystatechange = function () {
            if (x.readyState !== 4)
                return

            var j = null

            try {
                j = JSON.parse(x.responseText)
            } catch (e) {}

            cb(x.status, j)
        }

        x.open(
            "GET",
            "https://api.spotify.com/v1" + path
        )

        x.setRequestHeader(
            "Authorization",
            "Bearer " + auth.token
        )

        x.send()
    }

    function loadPlaylists() {
        api(
            "/me/playlists?limit=50",
            function (s, j) {
                if (s === 200)
                    playlists =
                        j.items.filter(function (p) {
                            return p
                        })
            }
        )
    }

    function openPlaylist(p) {
        plName = p.name
        tracks = []

        function got(s, j) {
            if (s === 200) {
                tracks =
                    j.items
                    .map(function (i) {
                        return i.item || i.track
                    })
                    .filter(function (t) {
                        return t && t.uri
                    })
            }
            else if (
                s === 404 &&
                !got.retried
            ) {
                got.retried = true
                api(
                    "/playlists/" +
                    p.id +
                    "/tracks?limit=100",
                    got
                )
            }
        }

        api(
            "/playlists/" +
            p.id +
            "/items?limit=100",
            got
        )
    }

    Connections {
        target: auth

        function onTokenChanged() {
            if (auth.token !== "")
                win.loadPlaylists()
        }
    }

    // ------------------------------------------------------------
    // BACKGROUND
    // ------------------------------------------------------------

    Image {
        id: bg
        anchors.fill: parent
        source: player.artUrl
        fillMode: Image.PreserveAspectCrop
        visible: false
    }

    MultiEffect {
        anchors.fill: parent
        source: bg
        visible: cfg.bgOn
        blurEnabled: cfg.blur > 0
        blur: cfg.blur
        blurMax: 64
        brightness: -cfg.dim
        saturation: 0.3
    }

    // ------------------------------------------------------------
    // VISUALIZER
    // ------------------------------------------------------------

    Row {
        anchors {
            left: parent.left
            right: parent.right
            bottom: parent.bottom
            margins: 24
        }

        height: 130
        spacing: 4

        visible:
            !win.lib &&
            cfg.viz &&
            viz.bars.length > 0

        Repeater {
            model: viz.bars

            delegate: Item {
                width:
                    (parent.width - 47 * 4) / 48

                height: parent.height

                Rectangle {
                    width: parent.width
                    radius: 3

                    height:
                        Math.max(
                            3,
                            modelData *
                            parent.height
                        )

                    y:
                        cfg.vizStyle === 1
                        ? (parent.height - height) / 2
                        : parent.height - height

                    color: cfg.accent
                    opacity: 0.75
                }
            }
        }
    }

    // ------------------------------------------------------------
    // NOW PLAYING
    // ------------------------------------------------------------

    Row {
        id: np

        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
            margins: 40
        }

        height: parent.height - 200
        spacing: 40

        visible:
            !win.lib &&
            player.connected &&
            player.title !== ""

        Column {
            width: parent.width * 0.42
            anchors.verticalCenter: parent.verticalCenter
            spacing: 12

            Image {
                id: art

                width: 260
                height: 260

                source: player.artUrl

                visible: false
            }

            Rectangle {
                id: mask

                width: 260
                height: 260
                radius: 24

                layer.enabled: true
                visible: false
            }

            MultiEffect {
                width: 260
                height: 260

                source: art
                maskEnabled: true
                maskSource: mask

                anchors.horizontalCenter:
                    parent.horizontalCenter
            }

            Text {
                width: parent.width

                horizontalAlignment:
                    Text.AlignHCenter

                elide:
                    Text.ElideRight

                text: player.title

                color: "white"
                font.pixelSize: 22
                font.bold: true
            }

            Text {
                width: parent.width

                horizontalAlignment:
                    Text.AlignHCenter

                elide:
                    Text.ElideRight

                text: player.artist

                color: "#b8c7cc"
                font.pixelSize: 15
            }

            Slider {
                width: parent.width

                from: 0
                to: Math.max(1, player.length)
                value: win.posMs

                onMoved: {
                    player.seek(value)
                    win.basePos = value
                    win.baseStamp = Date.now()
                }
            }

            Row {
                anchors.horizontalCenter:
                    parent.horizontalCenter

                spacing: 28

                Text {
                    text: "⏮"
                    color: "white"
                    font.pixelSize: 30

                    MouseArea {
                        anchors.fill: parent
                        onClicked:
                            player.previous()
                    }
                }

                Text {
                    text:
                        player.playing
                        ? "⏸"
                        : "▶"

                    color: "white"
                    font.pixelSize: 30

                    MouseArea {
                        anchors.fill: parent
                        onClicked:
                            player.playPause()
                    }
                }

                Text {
                    text: "⏭"
                    color: "white"
                    font.pixelSize: 30

                    MouseArea {
                        anchors.fill: parent
                        onClicked:
                            player.next()
                    }
                }
            }
        }

        ListView {
            id: lyr

            width:
                parent.width * 0.58 - 40

            height: parent.height

            model: win.lines

            currentIndex: win.cur

            clip: true

            visible: cfg.lyricsOn

            highlightRangeMode:
                ListView.StrictlyEnforceRange

            preferredHighlightBegin:
                height / 2 - 30

            preferredHighlightEnd:
                height / 2 + 30

            highlightMoveDuration: 350

            delegate: Text {
                width: lyr.width

                wrapMode:
                    Text.WordWrap

                padding: 8

                text:
                    modelData.text || "♪"

                color:
                    index === win.cur
                    ? cfg.accent
                    : "white"

                font.pixelSize:
                    cfg.lyricSize

                font.bold:
                    index === win.cur

                opacity:
                    index === win.cur
                    ? 1
                    : Math.max(
                        0.15,
                        0.6 -
                        Math.abs(index - win.cur) * 0.12
                    )

                Behavior on opacity {
                    NumberAnimation {
                        duration: 250
                    }
                }

                MouseArea {
                    anchors.fill: parent

                    onClicked: {
                        player.seek(modelData.t)
                        win.basePos = modelData.t
                        win.baseStamp = Date.now()
                    }
                }
            }

            Text {
                anchors.centerIn: parent

                visible:
                    win.lines.length === 0 &&
                    cfg.lyricsOn

                text: "No synced lyrics"

                color: "#8aa0a6"
                font.pixelSize: 16
            }
        }
    }

    // ------------------------------------------------------------
    // NO SONG MESSAGE
    // ------------------------------------------------------------

    Text {
        anchors.centerIn: parent

        visible:
            !win.lib &&
            (
                !player.connected ||
                player.title === ""
            )

        horizontalAlignment:
            Text.AlignHCenter

        color: "#b8c7cc"
        font.pixelSize: 18

        text:
            "Open Spotify and play something.\n" +
            "Aura picks it up automatically."
    }

    // ------------------------------------------------------------
    // PLAYLIST BROWSER
    // ------------------------------------------------------------

    Item {
        anchors {
            fill: parent
            margins: 40
            topMargin: 70
        }

        visible: win.lib

        Column {
            anchors.centerIn: parent

            spacing: 10
            width: 420

            visible:
                auth.token === ""

            Text {
                width: parent.width

                wrapMode:
                    Text.WordWrap

                color: "#b8c7cc"
                font.pixelSize: 14

                text:
                    "Playlist browsing is disabled in the portable Windows build. " +
                    "Now playing, controls, lyrics and the Aura interface " +
                    "work directly with Spotify."
            }

            TextField {
                id: cid

                width: parent.width

                placeholderText: "Client ID"

                text:
                    auth.savedClientId
            }

            Button {
                text: "Connect"

                enabled:
                    cid.text.trim() !== ""

                onClicked:
                    auth.login(cid.text)
            }
        }

        Row {
            anchors.fill: parent

            spacing: 24

            visible:
                auth.token !== ""

            ListView {
                width: 300
                height: parent.height

                clip: true

                model:
                    win.playlists

                delegate: Rectangle {
                    width:
                        ListView.view.width

                    height: 44

                    radius: 8

                    color:
                        ma.containsMouse
                        ? "#22ffffff"
                        : "transparent"

                    Text {
                        anchors {
                            fill: parent
                            leftMargin: 10
                        }

                        verticalAlignment:
                            Text.AlignVCenter

                        elide:
                            Text.ElideRight

                        text:
                            modelData.name

                        color: "white"
                        font.pixelSize: 15
                    }

                    MouseArea {
                        id: ma

                        anchors.fill: parent

                        hoverEnabled: true

                        onClicked:
                            win.openPlaylist(
                                modelData
                            )

                        onDoubleClicked:
                            player.openUri(
                                modelData.uri
                            )
                    }
                }
            }

            Column {
                width:
                    parent.width - 324

                height: parent.height

                spacing: 8

                Text {
                    text:
                        win.plName
                        ? win.plName +
                          "  (tap a song to play, double-tap a playlist to play it all)"
                        : "Select a playlist"

                    color: "#b8c7cc"
                    font.pixelSize: 14
                }

                ListView {
                    width: parent.width
                    height: parent.height - 30

                    clip: true

                    model:
                        win.tracks

                    delegate: Rectangle {
                        width:
                            ListView.view.width

                        height: 44

                        radius: 8

                        color:
                            tma.containsMouse
                            ? "#22ffffff"
                            : "transparent"

                        Text {
                            anchors {
                                fill: parent
                                leftMargin: 10
                            }

                            verticalAlignment:
                                Text.AlignVCenter

                            elide:
                                Text.ElideRight

                            text:
                                modelData.name +
                                "  —  " +
                                modelData.artists
                                .map(
                                    function(a) {
                                        return a.name
                                    }
                                )
                                .join(", ")

                            color: "white"
                            font.pixelSize: 15
                        }

                        MouseArea {
                            id: tma

                            anchors.fill: parent

                            hoverEnabled: true

                            onClicked: {
                                player.openUri(
                                    modelData.uri
                                )

                                win.lib = false
                            }
                        }
                    }
                }
            }
        }
    }

    // ------------------------------------------------------------
    // VIEW SWITCH
    // ------------------------------------------------------------

    Text {
        anchors {
            top: parent.top
            right: parent.right
            margins: 20
        }

        text:
            win.lib
            ? "✕ Close"
            : "☰ Playlists"

        color: "white"
        font.pixelSize: 16

        MouseArea {
            anchors.fill: parent
            anchors.margins: -8

            onClicked: {
                win.lib = !win.lib

                if (
                    win.lib &&
                    auth.token !== "" &&
                    win.playlists.length === 0
                )
                    win.loadPlaylists()
            }
        }
    }

    // ------------------------------------------------------------
    // SETTINGS
    // ------------------------------------------------------------

    component Head: Text {
        color: "white"
        font.bold: true
        font.pixelSize: 15
        topPadding: 12
    }

    component OptSlider: Column {
        id: r

        property string label
        property real from
        property real to
        property real value
        property int decimals: 2

        signal moved(real v)

        width: 280
        spacing: 0

        Text {
            text:
                r.label +
                ": " +
                r.value.toFixed(
                    r.decimals
                )

            color: "#b8c7cc"
            font.pixelSize: 13
        }

        Slider {
            width: r.width

            from: r.from
            to: r.to
            value: r.value

            onMoved:
                r.moved(value)
        }
    }

    function resetCfg() {
        cfg.viz = true
        cfg.vizStyle = 0
        cfg.gain = 1.6
        cfg.smooth = 0.85
        cfg.accent = "#7fe3d0"

        cfg.bgOn = true
        cfg.blur = 1.0
        cfg.dim = 0.45

        cfg.lyricsOn = true
        cfg.lyricSize = 26
        cfg.lyricOffset = 0

        cfg.onTop = false
        cfg.pulse = true
        cfg.miniOpacity = 0.95
    }

    Text {
        anchors {
            top: parent.top
            right: parent.right
            topMargin: 20
            rightMargin: 270
        }

        text: "⧉ Mini"

        color: "white"
        font.pixelSize: 16

        MouseArea {
            anchors.fill: parent
            anchors.margins: -8

            onClicked:
                win.miniMode = true
        }
    }

    Text {
        anchors {
            top: parent.top
            right: parent.right
            topMargin: 20
            rightMargin: 140
        }

        text: "⚙ Settings"

        color: "white"
        font.pixelSize: 16

        MouseArea {
            anchors.fill: parent
            anchors.margins: -8

            onClicked:
                win.panel = !win.panel
        }
    }

    Rectangle {
        id: sp

        z: 10

        width: 320
        height: parent.height

        color: "#ee0f1b20"

        x:
            win.panel
            ? win.width - width
            : win.width

        visible:
            x < win.width

        Behavior on x {
            NumberAnimation {
                duration: 200
                easing.type:
                    Easing.OutCubic
            }
        }

        Text {
            x: 20
            y: 16

            text: "Settings"

            color: "white"
            font.pixelSize: 20
            font.bold: true
        }

        Text {
            anchors {
                top: parent.top
                right: parent.right
                margins: 20
            }

            text: "✕"

            color: "white"
            font.pixelSize: 18

            MouseArea {
                anchors.fill: parent
                anchors.margins: -8

                onClicked:
                    win.panel = false
            }
        }

        ScrollView {
            anchors {
                fill: parent
                topMargin: 56
                leftMargin: 20
                rightMargin: 20
                bottomMargin: 12
            }

            contentWidth: 280
            clip: true

            Column {
                width: 280
                spacing: 6

                Head {
                    text: "Visualizer"
                }

                Switch {
                    text: "Show visualizer"

                    checked:
                        cfg.viz

                    onToggled:
                        cfg.viz = checked
                }

                ComboBox {
                    width: 280

                    model:
                        ["Bars", "Mirrored"]

                    currentIndex:
                        cfg.vizStyle

                    onActivated:
                        cfg.vizStyle =
                            currentIndex
                }

                OptSlider {
                    label: "Sensitivity"
                    from: 0.5
                    to: 4
                    value: cfg.gain

                    onMoved:
                        v => cfg.gain = v
                }

                OptSlider {
                    label: "Smoothness"
                    from: 0.5
                    to: 0.95
                    value: cfg.smooth

                    onMoved:
                        v => cfg.smooth = v
                }

                Text {
                    text: "Accent color"

                    color: "#b8c7cc"
                    font.pixelSize: 13
                }

                Row {
                    spacing: 8

                    Repeater {
                        model: [
                            "#7fe3d0",
                            "#1db954",
                            "#8ab4ff",
                            "#ff7eb6",
                            "#ffb454",
                            "#ffffff"
                        ]

                        delegate: Rectangle {
                            width: 30
                            height: 30

                            radius: 15

                            color: modelData

                            border.width:
                                cfg.accent === modelData
                                ? 3
                                : 0

                            border.color:
                                "white"

                            MouseArea {
                                anchors.fill: parent

                                onClicked:
                                    cfg.accent =
                                        modelData
                            }
                        }
                    }
                }

                Head {
                    text: "Background"
                }

                Switch {
                    text:
                        "Blurred cover background"

                    checked:
                        cfg.bgOn

                    onToggled:
                        cfg.bgOn = checked
                }

                OptSlider {
                    label: "Blur"
                    from: 0
                    to: 1
                    value: cfg.blur

                    onMoved:
                        v => cfg.blur = v
                }

                OptSlider {
                    label: "Dim"
                    from: 0
                    to: 0.8
                    value: cfg.dim

                    onMoved:
                        v => cfg.dim = v
                }

                Head {
                    text: "Lyrics"
                }

                Switch {
                    text: "Show lyrics"

                    checked:
                        cfg.lyricsOn

                    onToggled:
                        cfg.lyricsOn = checked
                }

                OptSlider {
                    label: "Text size"
                    from: 16
                    to: 44
                    decimals: 0
                    value: cfg.lyricSize

                    onMoved:
                        v => cfg.lyricSize =
                            Math.round(v)
                }

                OptSlider {
                    label:
                        "Sync offset (ms, + = earlier)"

                    from: -2000
                    to: 2000
                    decimals: 0
                    value: cfg.lyricOffset

                    onMoved:
                        v => cfg.lyricOffset =
                            Math.round(v / 50) * 50
                }

                Head {
                    text: "Mini player"
                }

                Button {
                    text:
                        "Pop out mini player"

                    onClicked: {
                        win.panel = false
                        win.miniMode = true
                    }
                }

                Switch {
                    text:
                        "Pulse cover to the beat"

                    checked:
                        cfg.pulse

                    onToggled:
                        cfg.pulse = checked
                }

                OptSlider {
                    label: "Mini opacity"
                    from: 0.4
                    to: 1
                    value: cfg.miniOpacity

                    onMoved:
                        v => cfg.miniOpacity = v
                }

                Head {
                    text: "Window"
                }

                Switch {
                    text:
                        "Always on top (X11)"

                    checked:
                        cfg.onTop

                    onToggled:
                        cfg.onTop = checked
                }

                Head {
                    text: "Account"
                }

                Button {
                    text:
                        "Disconnect playlists"

                    visible:
                        auth.token !== ""

                    onClicked: {
                        auth.logout()
                        win.playlists = []
                        win.tracks = []
                        win.plName = ""
                    }
                }

                Button {
                    text:
                        "Reset all settings"

                    onClicked:
                        win.resetCfg()
                }
            }
        }
    }

    // ------------------------------------------------------------
    // MINI PLAYER
    // ------------------------------------------------------------

    component RoundImg: Item {
        property alias source: ri.source

        property real radius: 12
        property real blur: 0
        property real dim: 0

        Image {
            id: ri

            anchors.fill: parent

            fillMode:
                Image.PreserveAspectCrop

            visible: false
        }

        Rectangle {
            id: rm

            anchors.fill: parent

            radius:
                parent.radius

            layer.enabled: true
            visible: false
        }

        MultiEffect {
            anchors.fill: parent

            source: ri

            maskEnabled: true
            maskSource: rm

            blurEnabled:
                parent.blur > 0

            blur:
                parent.blur

            blurMax: 48

            brightness:
                -parent.dim
        }
    }

    readonly property real bass:
        viz.bars.length > 3
        ? (
            viz.bars[0] +
            viz.bars[1] +
            viz.bars[2] +
            viz.bars[3]
          ) / 4
        : 0

    Window {
        id: mini

        visible:
            win.miniMode

        width: 400
        height: 124

        opacity:
            cfg.miniOpacity

        flags:
            Qt.Window |
            Qt.FramelessWindowHint |
            Qt.WindowStaysOnTopHint

        color: "transparent"

        title: "Aura mini"

        onClosing:
            win.miniMode = false

        Rectangle {
            anchors.fill: parent

            radius: 18

            color: "#0b1a1f"
        }

        RoundImg {
            anchors.fill: parent

            radius: 18

            source:
                player.artUrl

            blur:
                cfg.bgOn ? 1 : 0

            dim:
                0.5 -
                (
                    cfg.pulse
                    ? win.bass * 0.25
                    : 0
                )
        }

        Row {
            anchors {
                left: parent.left
                right: parent.right
                bottom: parent.bottom
                margins: 12
            }

            height: 44
            spacing: 3

            visible:
                cfg.viz &&
                viz.bars.length > 0

            Repeater {
                model:
                    viz.bars

                delegate: Item {
                    width:
                        (parent.width - 47 * 3) / 48

                    height:
                        parent.height

                    Rectangle {
                        width:
                            parent.width

                        radius: 2

                        height:
                            Math.max(
                                2,
                                modelData *
                                parent.height
                            )

                        y:
                            parent.height - height

                        color:
                            cfg.accent

                        opacity: 0.45
                    }
                }
            }
        }

        MouseArea {
            anchors.fill: parent

            onPressed:
                mini.startSystemMove()
        }

        Row {
            anchors {
                fill: parent
                margins: 16
            }

            spacing: 14

            RoundImg {
                width: 92
                height: 92

                radius: 14

                anchors.verticalCenter:
                    parent.verticalCenter

                source:
                    player.artUrl

                scale:
                    cfg.pulse
                    ? 1 + win.bass * 0.08
                    : 1
            }

            Column {
                width:
                    parent.width - 106

                anchors.verticalCenter:
                    parent.verticalCenter

                spacing: 4

                Text {
                    width: parent.width

                    elide:
                        Text.ElideRight

                    text:
                        player.title ||
                        "Nothing playing"

                    color: "white"

                    font.pixelSize: 17
                    font.bold: true
                }

                Text {
                    width: parent.width

                    elide:
                        Text.ElideRight

                    text:
                        player.artist

                    color: "#cfd8dc"

                    font.pixelSize: 13
                }

                Rectangle {
                    width: parent.width
                    height: 4

                    radius: 2

                    color: "#44ffffff"

                    Rectangle {
                        height: parent.height

                        radius: 2

                        color:
                            cfg.accent

                        width:
                            parent.width *
                            Math.min(
                                1,
                                win.posMs /
                                Math.max(
                                    1,
                                    player.length
                                )
                            )
                    }
                }

                Row {
                    spacing: 24

                    Text {
                        text: "⏮"

                        color: "white"
                        font.pixelSize: 20

                        MouseArea {
                            anchors.fill: parent

                            onClicked:
                                player.previous()
                        }
                    }

                    Text {
                        text:
                            player.playing
                            ? "⏸"
                            : "▶"

                        color: "white"
                        font.pixelSize: 20

                        MouseArea {
                            anchors.fill: parent

                            onClicked:
                                player.playPause()
                        }
                    }

                    Text {
                        text: "⏭"

                        color: "white"
                        font.pixelSize: 20

                        MouseArea {
                            anchors.fill: parent

                            onClicked:
                                player.next()
                        }
                    }
                }
            }
        }

        Text {
            anchors {
                top: parent.top
                right: parent.right
                margins: 10
            }

            text: "⤢"

            color: "white"
            font.pixelSize: 18

            MouseArea {
                anchors.fill: parent
                anchors.margins: -6

                onClicked:
                    win.miniMode = false
            }
        }
    }
}
```
