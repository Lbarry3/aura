import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCore
import QtQuick.Effects

ApplicationWindow {
    id: root

    visible: true

    width: 1280
    height: 800

    minimumWidth: 950
    minimumHeight: 620

    title: "Aura"

    color: "#07080c"


    // ========================================================
    // SETTINGS
    // ========================================================

    property color accent: "#a875ff"
    property color accent2: "#59d9ff"

    property real backgroundDim: 0.42
    property real backgroundBlur: 0.85
    property real backgroundOpacity: 0.50
    property real backgroundZoom: 1.08

    property real glowStrength: 0.10
    property real glowSize: 1.0
    property real glowSpeed: 1.0

    property real vignetteStrength: 0.58

    property real visualizerHeight: 0.85
    property real visualizerOpacity: 0.92

    property real lyricSize: 22
    property real lyricActiveSize: 29
    property real lyricOpacity: 0.45
    property real lyricSpacing: 16

    property bool showVisualizer: true
    property bool showLyrics: true
    property bool animatedBackground: true

    property real progress: {
        if (player.length <= 0)
            return 0

        return Math.max(
            0,
            Math.min(
                1,
                player.position / player.length
            )
        )
    }


    // ========================================================
    // TRACK STATE
    // ========================================================

    property string albumArt: ""
    property string lastTrack: ""

    property var lyricLines: []
    property string plainLyrics: ""

    property bool lyricsLoading: false
    property int currentLyric: -1


    // ========================================================
    // TRACK UPDATES
    // ========================================================

    Connections {
        target: player

        function onUpdated() {

            if (
                player.title === "" ||
                player.artist === ""
            ) {
                return
            }


            var id =
                player.title +
                "|" +
                player.artist


            if (
                id !== root.lastTrack
            ) {

                root.lastTrack = id

                root.loadAlbumArt()

                root.loadLyrics()
            }
        }
    }


    // ========================================================
    // ALBUM ART
    // ========================================================

    function loadAlbumArt()
    {
        var xhr =
            new XMLHttpRequest()


        var query =
            encodeURIComponent(
                player.title +
                " " +
                player.artist
            )


        xhr.open(
            "GET",
            "https://itunes.apple.com/search?term=" +
            query +
            "&entity=song&limit=1"
        )


        xhr.onreadystatechange =
            function() {

                if (
                    xhr.readyState !==
                    XMLHttpRequest.DONE
                ) {
                    return
                }


                if (xhr.status !== 200)
                    return


                try {

                    var data =
                        JSON.parse(
                            xhr.responseText
                        )


                    if (
                        data.results &&
                        data.results.length
                    ) {

                        var art =
                            data.results[0]
                                .artworkUrl100


                        if (art) {

                            root.albumArt =
                                art.replace(
                                    "100x100",
                                    "1200x1200"
                                )
                        }
                    }

                }
                catch (e) {
                }
            }


        xhr.send()
    }


    // ========================================================
    // LYRICS
    // ========================================================

    function loadLyrics()
    {
        root.lyricsLoading = true

        root.lyricLines = []

        root.plainLyrics = ""


        var xhr =
            new XMLHttpRequest()


        xhr.open(
            "GET",
            "https://lrclib.net/api/get?artist_name=" +
            encodeURIComponent(player.artist) +
            "&track_name=" +
            encodeURIComponent(player.title)
        )


        xhr.onreadystatechange =
            function() {

                if (
                    xhr.readyState !==
                    XMLHttpRequest.DONE
                ) {
                    return
                }


                root.lyricsLoading = false


                if (xhr.status !== 200)
                    return


                try {

                    var data =
                        JSON.parse(
                            xhr.responseText
                        )


                    if (
                        data.syncedLyrics
                    ) {

                        root.parseLyrics(
                            data.syncedLyrics
                        )

                    }
                    else if (
                        data.plainLyrics
                    ) {

                        root.plainLyrics =
                            data.plainLyrics
                    }

                }
                catch (e) {
                }
            }


        xhr.send()
    }


    function parseLyrics(text)
    {
        var lines =
            text.split("\n")


        var result = []


        for (
            var i = 0;
            i < lines.length;
            ++i
        ) {

            var match =
                lines[i].match(
                    /^\[(\d+):(\d+)(?:\.(\d+))?\](.*)$/
                )


            if (!match)
                continue


            var minutes =
                parseInt(match[1])


            var seconds =
                parseInt(match[2])


            var fraction =
                match[3]
                ? parseInt(match[3])
                : 0


            var time =
                minutes * 60000 +
                seconds * 1000


            if (match[3]) {

                if (match[3].length === 1)
                    time += fraction * 100

                else if (match[3].length === 2)
                    time += fraction * 10

                else
                    time += fraction
            }


            result.push({
                time: time,
                text: match[4].trim()
            })
        }


        root.lyricLines =
            result
    }


    // ========================================================
    // FIND CURRENT LYRIC
    // ========================================================

    function updateCurrentLyric()
    {
        if (
            root.lyricLines.length === 0
        ) {
            root.currentLyric = -1
            return
        }


        var current = -1


        for (
            var i = 0;
            i < root.lyricLines.length;
            ++i
        ) {

            if (
                player.position >=
                root.lyricLines[i].time
            ) {
                current = i
            }
            else {
                break
            }
        }


        root.currentLyric =
            current


        if (
            current >= 0 &&
            lyricsView.count > 0
        ) {

            lyricsView.positionViewAtIndex(
                current,
                ListView.Center
            )
        }
    }


    Timer {

        interval: 80

        running: root.visible

        repeat: true

        onTriggered:
            root.updateCurrentLyric()
    }


    // ========================================================
    // BACKGROUND
    // ========================================================

    Image {

        id: background

        anchors.fill: parent

        source:
            root.albumArt

        fillMode:
            Image.PreserveAspectCrop

        asynchronous: true

        opacity:
            root.albumArt !== ""
            ? root.backgroundOpacity
            : 0


        scale:
            root.animatedBackground
            ? root.backgroundZoom +
              (
                  player.playing
                  ? viz.bars.length > 0
                    ? viz.bars[4] * 0.035
                    : 0
                  : 0
              )
            : root.backgroundZoom


        Behavior on opacity {
            NumberAnimation {
                duration: 800
                easing.type: Easing.OutCubic
            }
        }
    }


    MultiEffect {

        source: background

        anchors.fill: background

        blurEnabled: true

        blur:
            root.backgroundBlur

        blurMax: 64

        saturation: 0.15

        brightness: -0.32

        contrast: 0.02
    }


    // ========================================================
    // COLOURED AMBIENT GLOW
    // ========================================================

    Rectangle {

        id: ambientGlow

        width:
            parent.width *
            0.9 *
            root.glowSize

        height:
            width

        radius:
            width / 2

        anchors.centerIn: parent

        color:
            root.accent

        opacity:
            root.glowStrength *
            (
                player.playing
                ? 1.0 +
                  (
                      viz.bars.length > 0
                      ? viz.bars[3] * 0.8
                      : 0
                  )
                : 0.65
            )


        scale:
            root.animatedBackground
            ? 1.0 +
              Math.sin(
                  Date.now() / 1000 *
                  root.glowSpeed
              ) * 0.025
            : 1.0
    }


    Rectangle {

        anchors.fill: parent

        color: "#07080d"

        opacity:
            root.backgroundDim
    }


    // ========================================================
    // VIGNETTE
    // ========================================================

    Rectangle {

        anchors.fill: parent

        gradient: Gradient {

            GradientStop {
                position: 0
                color: Qt.rgba(
                    0,
                    0,
                    0,
                    root.vignetteStrength
                )
            }

            GradientStop {
                position: 0.45
                color: "transparent"
            }

            GradientStop {
                position: 1
                color: Qt.rgba(
                    0,
                    0,
                    0,
                    root.vignetteStrength
                )
            }
        }
    }


    // ========================================================
    // CONTENT
    // ========================================================

    ColumnLayout {

        anchors.fill: parent

        anchors.margins: 30

        spacing: 20


        // ====================================================
        // HEADER
        // ====================================================

        RowLayout {

            Layout.fillWidth: true

            height: 42


            Label {

                text: "AURA"

                color: "white"

                font.pixelSize: 21

                font.bold: true

                font.letterSpacing: 4
            }


            Rectangle {

                width: 8

                height: 8

                radius: 4

                color:
                    player.connected
                    ? "#65ffa1"
                    : "#777985"

                Layout.leftMargin: 12
            }


            Label {

                text:
                    player.connected
                    ? "SPOTIFY CONNECTED"
                    : "WAITING FOR SPOTIFY"

                color:
                    player.connected
                    ? "#b8ffd4"
                    : "#858794"

                font.pixelSize: 10

                font.bold: true

                font.letterSpacing: 1.3
            }


            Item {
                Layout.fillWidth: true
            }


            // Settings button

            Button {

                id: settingsButton

                width: 42

                height: 42

                text: "⚙"

                hoverEnabled: true


                contentItem: Text {

                    text: parent.text

                    color:
                        parent.hovered
                        ? "white"
                        : "#a9abb7"

                    font.pixelSize: 19

                    horizontalAlignment:
                        Text.AlignHCenter

                    verticalAlignment:
                        Text.AlignVCenter
                }


                background:
                    Rectangle {

                    radius: 13

                    color:
                        parent.hovered
                        ? "#ffffff12"
                        : "#ffffff08"

                    border.width: 1

                    border.color:
                        parent.hovered
                        ? "#ffffff20"
                        : "#ffffff0a"
                }


                onClicked:
                    settingsPopup.open()
            }
        }


        // ====================================================
        // MAIN AREA
        // ====================================================

        RowLayout {

            Layout.fillWidth: true

            Layout.fillHeight: true

            spacing: 32


            // =================================================
            // ARTWORK
            // =================================================

            Item {

                Layout.fillWidth: true

                Layout.fillHeight: true

                Layout.preferredWidth: 1


                Item {

                    width:
                        Math.min(
                            parent.width * 0.84,
                            parent.height * 0.78
                        )

                    height: width

                    anchors.centerIn: parent


                    Rectangle {

                        anchors.fill: artwork

                        anchors.margins: -16

                        radius: 28

                        color: "black"

                        opacity: 0.45
                    }


                    Image {

                        id: artwork

                        anchors.fill: parent

                        source:
                            root.albumArt

                        fillMode:
                            Image.PreserveAspectCrop

                        asynchronous: true

                        cache: true

                        visible:
                            root.albumArt !== ""


                        layer.enabled: true


                        Rectangle {

                            anchors.fill: parent

                            radius: 24

                            color: "transparent"

                            border.width: 1

                            border.color: "#ffffff18"
                        }
                    }


                    Rectangle {

                        anchors.fill: parent

                        radius: 24

                        visible:
                            root.albumArt === ""


                        gradient: Gradient {

                            GradientStop {
                                position: 0
                                color: "#241735"
                            }

                            GradientStop {
                                position: 0.5
                                color: "#11192c"
                            }

                            GradientStop {
                                position: 1
                                color: "#090b12"
                            }
                        }


                        Label {

                            anchors.centerIn: parent

                            text: "♫"

                            color: "#ffffff25"

                            font.pixelSize: 120
                        }
                    }
                }
            }


            // =================================================
            // LYRICS / TRACK
            // =================================================

            ColumnLayout {

                Layout.fillWidth: true

                Layout.fillHeight: true

                Layout.preferredWidth: 1

                spacing: 15


                ColumnLayout {

                    Layout.fillWidth: true

                    spacing: 4


                    Label {

                        Layout.fillWidth: true

                        text:
                            player.connected
                            ? player.title
                            : "Open Spotify and play something"

                        color: "white"

                        font.pixelSize: 30

                        font.bold: true

                        elide:
                            Text.ElideRight
                    }


                    Label {

                        Layout.fillWidth: true

                        text:
                            player.connected
                            ? player.artist
                            : "Aura will detect it automatically"

                        color: "#b4b6c2"

                        font.pixelSize: 16

                        elide:
                            Text.ElideRight
                    }
                }


                Rectangle {

                    Layout.fillWidth: true

                    Layout.fillHeight: true

                    radius: 22

                    color: "#06070b88"

                    border.width: 1

                    border.color: "#ffffff0d"

                    clip: true


                    ListView {

                        id: lyricsView

                        anchors.fill: parent

                        anchors.margins: 26

                        visible:
                            root.showLyrics

                        spacing:
                            root.lyricSpacing

                        model:
                            root.lyricLines

                        clip: true


                        delegate: Text {

                            required property var modelData

                            required property int index


                            width:
                                lyricsView.width


                            text:
                                modelData.text === ""
                                ? "♪"
                                : modelData.text


                            wrapMode:
                                Text.WordWrap


                            horizontalAlignment:
                                Text.AlignLeft


                            color:
                                index === root.currentLyric
                                ? "white"
                                : "#ffffff"


                            opacity:
                                index === root.currentLyric
                                ? 1.0
                                : root.lyricOpacity


                            font.pixelSize:
                                index === root.currentLyric
                                ? root.lyricActiveSize
                                : root.lyricSize


                            font.bold:
                                index === root.currentLyric


                            scale:
                                index === root.currentLyric
                                ? 1.015
                                : 1.0


                            Behavior on opacity {
                                NumberAnimation {
                                    duration: 250
                                }
                            }


                            Behavior on color {
                                ColorAnimation {
                                    duration: 250
                                }
                            }


                            Behavior on scale {
                                NumberAnimation {
                                    duration: 250
                                }
                            }
                        }
                    }


                    Column {

                        anchors.centerIn: parent

                        spacing: 12

                        visible:
                            root.lyricsLoading ||
                            (
                                root.lyricLines.length === 0 &&
                                root.plainLyrics === ""
                            )


                        Label {

                            anchors.horizontalCenter:
                                parent.horizontalCenter

                            text:
                                root.lyricsLoading
                                ? "Finding lyrics…"
                                : "Lyrics unavailable"

                            color: "#ffffff55"

                            font.pixelSize: 18
                        }
                    }


                    Flickable {

                        anchors.fill: parent

                        anchors.margins: 26

                        visible:
                            root.lyricLines.length === 0 &&
                            root.plainLyrics !== ""

                        contentWidth: width

                        contentHeight:
                            plainText.height


                        Text {

                            id: plainText

                            width:
                                parent.width

                            text:
                                root.plainLyrics

                            color:
                                "#ffffffaa"

                            font.pixelSize:
                                root.lyricSize

                            lineHeight:
                                1.25

                            wrapMode:
                                Text.WordWrap
                        }
                    }
                }
            }
        }


        // ====================================================
        // VISUALIZER
        // ====================================================

        Item {

            Layout.fillWidth: true

            height:
                root.showVisualizer
                ? 76
                : 0

            visible:
                root.showVisualizer


            Row {

                anchors.fill: parent

                anchors.leftMargin: 12

                anchors.rightMargin: 12

                spacing: 4


                Repeater {

                    model: 64


                    delegate: Rectangle {

                        required property int index


                        width:
                            (
                                parent.width -
                                63 * 4
                            ) / 64


                        height:
                            Math.max(
                                3,
                                (
                                    viz.bars.length > index
                                    ? viz.bars[index]
                                    : 0
                                )
                                *
                                68 *
                                root.visualizerHeight
                            )


                        anchors.verticalCenter:
                            parent.verticalCenter


                        radius:
                            width / 2


                        opacity:
                            root.visualizerOpacity


                        gradient: Gradient {

                            GradientStop {
                                position: 0
                                color: root.accent2
                            }

                            GradientStop {
                                position: 0.48
                                color: root.accent
                            }

                            GradientStop {
                                position: 1
                                color: "#ff6bd6"
                            }
                        }


                        Behavior on height {

                            NumberAnimation {

                                duration: 45

                                easing.type:
                                    Easing.OutCubic
                            }
                        }
                    }
                }
            }
        }


        // ====================================================
        // PLAYER CONTROLS
        // ====================================================

        ColumnLayout {

            Layout.fillWidth: true

            spacing: 9


            Slider {

                id: progressSlider

                Layout.fillWidth: true

                from: 0

                to:
                    Math.max(
                        1,
                        player.length
                    )

                value:
                    Math.min(
                        player.position,
                        player.length > 0
                        ? player.length
                        : 1
                    )


                onMoved: {

                    if (
                        player.length > 0
                    ) {
                        player.seek(value)
                    }
                }


                background: Rectangle {

                    x:
                        progressSlider.leftPadding

                    y:
                        progressSlider.topPadding +
                        progressSlider.availableHeight / 2 -
                        height / 2

                    width:
                        progressSlider.availableWidth

                    height: 4

                    radius: 2

                    color: "#ffffff16"


                    Rectangle {

                        width:
                            progressSlider.visualPosition *
                            parent.width

                        height:
                            parent.height

                        radius: 2

                        color:
                            root.accent
                    }
                }


                handle: Rectangle {

                    x:
                        progressSlider.leftPadding +
                        progressSlider.visualPosition *
                        (
                            progressSlider.availableWidth -
                            width
                        )

                    y:
                        progressSlider.topPadding +
                        progressSlider.availableHeight / 2 -
                        height / 2

                    width: 11

                    height: 11

                    radius: 5.5

                    color: "white"

                    visible:
                        player.connected
                }
            }


            RowLayout {

                Layout.fillWidth: true


                Label {

                    text:
                        root.formatTime(
                            player.position
                        )

                    color: "#767986"

                    font.pixelSize: 11
                }


                Item {
                    Layout.fillWidth: true
                }


                Label {

                    text:
                        root.formatTime(
                            player.length
                        )

                    color: "#767986"

                    font.pixelSize: 11
                }
            }


            RowLayout {

                Layout.fillWidth: true

                spacing: 14


                Item {
                    Layout.fillWidth: true
                }


                // PREVIOUS

                Button {

                    width: 48
                    height: 48

                    hoverEnabled: true

                    text: "‹"


                    contentItem: Text {

                        text: parent.text

                        color:
                            parent.hovered
                            ? "white"
                            : "#c0c1cb"

                        font.pixelSize: 31

                        font.bold: true

                        horizontalAlignment:
                            Text.AlignHCenter

                        verticalAlignment:
                            Text.AlignVCenter
                    }


                    background:
                        Rectangle {

                        radius: 16

                        color:
                            parent.pressed
                            ? "#ffffff1c"
                            : parent.hovered
                            ? "#ffffff12"
                            : "#ffffff08"

                        border.width: 1

                        border.color: "#ffffff10"
                    }


                    onClicked:
                        player.previous()
                }


                // PLAY

                Button {

                    width: 64
                    height: 64

                    hoverEnabled: true

                    text:
                        player.playing
                        ? "Ⅱ"
                        : "▶"


                    contentItem: Text {

                        text: parent.text

                        color: "#08090d"

                        font.pixelSize:
                            player.playing
                            ? 21
                            : 25

                        font.bold: true

                        horizontalAlignment:
                            Text.AlignHCenter

                        verticalAlignment:
                            Text.AlignVCenter
                    }


                    background:
                        Rectangle {

                        radius: 20

                        color:
                            parent.pressed
                            ? "#dddddd"
                            : parent.hovered
                            ? "#ffffff"
                            : "#eeeeee"


                        scale:
                            parent.pressed
                            ? 0.94
                            : parent.hovered
                            ? 1.03
                            : 1.0


                        Behavior on scale {
                            NumberAnimation {
                                duration: 100
                            }
                        }
                    }


                    onClicked:
                        player.playPause()
                }


                // NEXT

                Button {

                    width: 48
                    height: 48

                    hoverEnabled: true

                    text: "›"


                    contentItem: Text {

                        text: parent.text

                        color:
                            parent.hovered
                            ? "white"
                            : "#c0c1cb"

                        font.pixelSize: 31

                        font.bold: true

                        horizontalAlignment:
                            Text.AlignHCenter

                        verticalAlignment:
                            Text.AlignVCenter
                    }


                    background:
                        Rectangle {

                        radius: 16

                        color:
                            parent.pressed
                            ? "#ffffff1c"
                            : parent.hovered
                            ? "#ffffff12"
                            : "#ffffff08"

                        border.width: 1

                        border.color: "#ffffff10"
                    }


                    onClicked:
                        player.next()
                }


                Item {
                    Layout.fillWidth: true
                }
            }
        }
    }


    // ========================================================
    // SETTINGS POPUP
    // ========================================================

    Popup {

        id: settingsPopup

        width: 390

        height: 600

        anchors.centerIn: Overlay.overlay

        modal: true

        focus: true

        padding: 0


        background:
            Rectangle {

            radius: 22

            color: "#111219f5"

            border.width: 1

            border.color: "#ffffff14"
        }


        ColumnLayout {

            anchors.fill: parent

            anchors.margins: 24

            spacing: 18


            RowLayout {

                Layout.fillWidth: true


                Label {

                    text: "Appearance"

                    color: "white"

                    font.pixelSize: 21

                    font.bold: true
                }


                Item {
                    Layout.fillWidth: true
                }


                Button {

                    text: "×"

                    flat: true

                    width: 35

                    height: 35


                    contentItem: Text {

                        text: parent.text

                        color: "#aaa"

                        font.pixelSize: 23

                        horizontalAlignment:
                            Text.AlignHCenter

                        verticalAlignment:
                            Text.AlignVCenter
                    }


                    onClicked:
                        settingsPopup.close()
                }
            }


            ScrollView {

                Layout.fillWidth: true

                Layout.fillHeight: true

                clip: true


                ColumnLayout {

                    width:
                        settingsPopup.width - 48

                    spacing: 19


                    // BACKGROUND

                    Label {

                        text: "BACKGROUND"

                        color: root.accent2

                        font.pixelSize: 10

                        font.bold: true

                        font.letterSpacing: 1.5
                    }


                    SliderSetting {
                        label: "Artwork opacity"
                        value: root.backgroundOpacity
                        from: 0
                        to: 1

                        onChanged:
                            root.backgroundOpacity = value
                    }


                    SliderSetting {
                        label: "Background blur"
                        value: root.backgroundBlur
                        from: 0
                        to: 1

                        onChanged:
                            root.backgroundBlur = value
                    }


                    SliderSetting {
                        label: "Background darkness"
                        value: root.backgroundDim
                        from: 0
                        to: 0.9

                        onChanged:
                            root.backgroundDim = value
                    }


                    SliderSetting {
                        label: "Artwork zoom"
                        value: root.backgroundZoom
                        from: 1
                        to: 1.25

                        onChanged:
                            root.backgroundZoom = value
                    }


                    SliderSetting {
                        label: "Glow strength"
                        value: root.glowStrength
                        from: 0
                        to: 0.3

                        onChanged:
                            root.glowStrength = value
                    }


                    SliderSetting {
                        label: "Glow size"
                        value: root.glowSize
                        from: 0.5
                        to: 1.5

                        onChanged:
                            root.glowSize = value
                    }


                    SliderSetting {
                        label: "Vignette"
                        value: root.vignetteStrength
                        from: 0
                        to: 0.9

                        onChanged:
                            root.vignetteStrength = value
                    }


                    CheckSetting {
                        label: "Animated background"
                        checked: root.animatedBackground

                        onChanged:
                            root.animatedBackground = checked
                    }


                    // VISUALIZER

                    Label {

                        text: "VISUALIZER"

                        color: root.accent2

                        font.pixelSize: 10

                        font.bold: true

                        font.letterSpacing: 1.5

                        Layout.topMargin: 8
                    }


                    SliderSetting {
                        label: "Visualizer height"
                        value: root.visualizerHeight
                        from: 0.2
                        to: 1.5

                        onChanged:
                            root.visualizerHeight = value
                    }


                    SliderSetting {
                        label: "Visualizer opacity"
                        value: root.visualizerOpacity
                        from: 0.1
                        to: 1

                        onChanged:
                            root.visualizerOpacity = value
                    }


                    SliderSetting {
                        label: "Audio sensitivity"
                        value: viz.sensitivity
                        from: 0.2
                        to: 3

                        onChanged:
                            viz.sensitivity = value
                    }


                    SliderSetting {
                        label: "Visualizer gain"
                        value: viz.gain
                        from: 0.2
                        to: 3

                        onChanged:
                            viz.gain = value
                    }


                    SliderSetting {
                        label: "Bass response"
                        value: viz.bassBoost
                        from: 0
                        to: 2

                        onChanged:
                            viz.bassBoost = value
                    }


                    SliderSetting {
                        label: "Smoothing"
                        value: viz.decay
                        from: 0
                        to: 0.98

                        onChanged:
                            viz.decay = value
                    }


                    CheckSetting {
                        label: "Show visualizer"
                        checked: root.showVisualizer

                        onChanged:
                            root.showVisualizer = checked
                    }


                    // LYRICS

                    Label {

                        text: "LYRICS"

                        color: root.accent2

                        font.pixelSize: 10

                        font.bold: true

                        font.letterSpacing: 1.5

                        Layout.topMargin: 8
                    }


                    SliderSetting {
                        label: "Lyrics size"
                        value: root.lyricSize
                        from: 14
                        to: 32

                        onChanged:
                            root.lyricSize = value
                    }


                    SliderSetting {
                        label: "Active lyric size"
                        value: root.lyricActiveSize
                        from: 18
                        to: 42

                        onChanged:
                            root.lyricActiveSize = value
                    }


                    SliderSetting {
                        label: "Inactive lyric opacity"
                        value: root.lyricOpacity
                        from: 0.1
                        to: 0.9

                        onChanged:
                            root.lyricOpacity = value
                    }


                    SliderSetting {
                        label: "Lyric spacing"
                        value: root.lyricSpacing
                        from: 4
                        to: 35

                        onChanged:
                            root.lyricSpacing = value
                    }


                    CheckSetting {
                        label: "Show lyrics"
                        checked: root.showLyrics

                        onChanged:
                            root.showLyrics = checked
                    }
                }
            }
        }
    }


    // ========================================================
    // SETTING COMPONENTS
    // ========================================================

    component SliderSetting: ColumnLayout {

        property string label: ""

        property real value: 0

        property real from: 0

        property real to: 1


        signal changed(real value)


        spacing: 5

        Layout.fillWidth: true


        RowLayout {

            Layout.fillWidth: true


            Label {

                text: parent.parent.label

                color: "#d6d7df"

                font.pixelSize: 12
            }


            Item {
                Layout.fillWidth: true
            }


            Label {

                text:
                    parent.parent.value.toFixed(2)

                color: "#777a87"

                font.pixelSize: 10
            }
        }


        Slider {

            Layout.fillWidth: true

            from:
                parent.parent.from

            to:
                parent.parent.to

            value:
                parent.parent.value


            onMoved:
                parent.parent.changed(value)
        }
    }


    component CheckSetting: RowLayout {

        property string label: ""

        property bool checked: false


        signal changed(bool checked)


        Layout.fillWidth: true


        Label {

            text:
                parent.label

            color: "#d6d7df"

            font.pixelSize: 12

            Layout.fillWidth: true
        }


        Switch {

            checked:
                parent.checked


            onToggled:
                parent.changed(checked)
        }
    }


    // ========================================================
    // TIME
    // ========================================================

    function formatTime(ms)
    {
        if (
            !ms ||
            ms < 0
        ) {
            return "0:00"
        }


        var total =
            Math.floor(
                ms / 1000
            )


        var minutes =
            Math.floor(
                total / 60
            )


        var seconds =
            total % 60


        return (
            minutes +
            ":" +
            (
                seconds < 10
                ? "0"
                : ""
            ) +
            seconds
        )
    }
}
