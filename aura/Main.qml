import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ApplicationWindow {
    id: root

    visible: true

    width: 1100
    height: 700

    minimumWidth: 850
    minimumHeight: 580

    title: "Aura"

    color: "#08090d"

    property color accent: "#a875ff"
    property color accent2: "#55dfff"

    property real backgroundOpacity: 0.22
    property real backgroundDim: 0.62
    property real backgroundZoom: 1.04

    property real glowStrength: 0.10
    property real glowSize: 0.35

    property real visualizerHeight: 0.85
    property real visualizerOpacity: 0.95

    property real lyricSize: 19
    property real lyricActiveSize: 27
    property real lyricOpacity: 0.32
    property real lyricSpacing: 11

    property bool showVisualizer: true
    property bool showLyrics: true
    property bool animatedBackground: true

    property string albumArt: ""
    property string lastTrack: ""

    property var lyricLines: []
    property string plainLyrics: ""

    property bool lyricsLoading: false
    property int currentLyric: -1

    property real progressValue: player.position

    property real backgroundPhase: 0


    // ========================================================
    // LIGHTWEIGHT ANIMATION
    // ========================================================

    Timer {
        interval: 50
        repeat: true
        running: root.visible &&
                 root.animatedBackground

        onTriggered: {
            root.backgroundPhase += 0.025
        }
    }


    // ========================================================
    // PLAYER CONNECTION
    // ========================================================

    Connections {
        target: player

        function onUpdated() {

            if (
                player.title === "" ||
                player.artist === ""
            )
                return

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

            if (
                !progressSlider.pressed
            ) {

                root.progressValue =
                    player.position
            }
        }
    }


    Timer {
        interval: 100
        repeat: true
        running: root.visible

        onTriggered: {

            if (
                !progressSlider.pressed
            ) {

                root.progressValue =
                    player.position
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

        xhr.open(
            "GET",
            "https://itunes.apple.com/search?term=" +
            encodeURIComponent(
                player.title +
                " " +
                player.artist
            ) +
            "&entity=song&limit=1"
        )

        xhr.onreadystatechange =
            function() {

                if (
                    xhr.readyState !==
                    XMLHttpRequest.DONE
                )
                    return

                if (
                    xhr.status !== 200
                )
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
                                    "600x600"
                                )
                        }
                    }

                }
                catch (e) {}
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
            encodeURIComponent(
                player.artist
            ) +
            "&track_name=" +
            encodeURIComponent(
                player.title
            )
        )

        xhr.onreadystatechange =
            function() {

                if (
                    xhr.readyState !==
                    XMLHttpRequest.DONE
                )
                    return

                root.lyricsLoading = false

                if (
                    xhr.status !== 200
                )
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
                catch (e) {}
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

            var time =
                parseInt(match[1]) *
                60000 +
                parseInt(match[2]) *
                1000

            if (match[3]) {

                var fraction =
                    parseInt(match[3])

                if (
                    match[3].length === 1
                )
                    time +=
                        fraction * 100

                else if (
                    match[3].length === 2
                )
                    time +=
                        fraction * 10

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


    Timer {
        interval: 100
        repeat: true
        running: root.visible

        onTriggered: {

            var current = -1

            for (
                var i = 0;
                i < root.lyricLines.length;
                ++i
            ) {

                if (
                    player.position >=
                    root.lyricLines[i].time
                )
                    current = i
                else
                    break
            }

            if (
                current !==
                root.currentLyric
            ) {

                root.currentLyric =
                    current

                if (
                    current >= 0
                ) {

                    lyricsView.positionViewAtIndex(
                        current,
                        ListView.Center
                    )
                }
            }
        }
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
            root.backgroundZoom +
            (
                root.animatedBackground
                ? viz.energy * 0.025
                : 0
            )
    }


    // Small subtle ambient light.
    Rectangle {
        id: ambient

        width:
            root.width *
            root.glowSize

        height:
            width

        radius:
            width / 2

        x:
            root.width * 0.62 +
            Math.sin(
                root.backgroundPhase
            ) *
            20

        y:
            root.height * 0.18 +
            Math.cos(
                root.backgroundPhase * 0.8
            ) *
            15

        color:
            root.accent

        opacity:
            root.glowStrength +
            viz.energy * 0.08
    }


    Rectangle {
        anchors.fill: parent

        color: "#08090d"

        opacity:
            root.backgroundDim
    }


    // ========================================================
    // MAIN
    // ========================================================

    ColumnLayout {

        anchors.fill: parent

        anchors.margins: 24

        spacing: 14


        // HEADER

        RowLayout {

            Layout.fillWidth: true

            height: 36

            Label {
                text: "AURA"

                color: "white"

                font.pixelSize: 20
                font.bold: true

                font.letterSpacing: 4
            }

            Rectangle {

                width: 7
                height: 7

                radius: 4

                color:
                    player.connected
                    ? "#65ffa1"
                    : "#656874"

                Layout.leftMargin: 10
            }

            Label {

                text:
                    player.connected
                    ? "CONNECTED"
                    : "WAITING FOR SPOTIFY"

                color:
                    player.connected
                    ? "#9dffc5"
                    : "#777985"

                font.pixelSize: 10
                font.bold: true

                font.letterSpacing: 1
            }

            Item {
                Layout.fillWidth: true
            }

            ToolButton {

                width: 40
                height: 40

                text: "⚙"

                onClicked:
                    settings.open()

                contentItem: Text {

                    text:
                        parent.text

                    color:
                        parent.hovered
                        ? "white"
                        : "#999ba6"

                    font.pixelSize: 19

                    horizontalAlignment:
                        Text.AlignHCenter

                    verticalAlignment:
                        Text.AlignVCenter
                }

                background:
                    Rectangle {

                    radius: 12

                    color:
                        parent.hovered
                        ? "#ffffff12"
                        : "#ffffff07"

                    border.width: 1

                    border.color:
                        "#ffffff12"
                }
            }
        }


        // CONTENT

        RowLayout {

            Layout.fillWidth: true
            Layout.fillHeight: true

            spacing: 24


            // ARTWORK

            Item {

                Layout.fillWidth: true
                Layout.fillHeight: true

                Layout.preferredWidth: 0.85

                Image {

                    id: artwork

                    width:
                        Math.min(
                            parent.width * 0.84,
                            parent.height * 0.84
                        )

                    height: width

                    anchors.centerIn: parent

                    source:
                        root.albumArt

                    fillMode:
                        Image.PreserveAspectCrop

                    asynchronous: true

                    visible:
                        root.albumArt !== ""

                    scale:
                        1 +
                        viz.energy *
                        0.015
                }

                Rectangle {

                    anchors.fill:
                        artwork

                    radius: 22

                    visible:
                        root.albumArt === ""

                    color: "#121421"

                    Label {

                        anchors.centerIn:
                            parent

                        text: "♫"

                        color:
                            "#ffffff20"

                        font.pixelSize: 100
                    }
                }
            }


            // LYRICS

            ColumnLayout {

                Layout.fillWidth: true
                Layout.fillHeight: true

                Layout.preferredWidth: 1.2

                spacing: 10


                Label {

                    Layout.fillWidth: true

                    text:
                        player.connected
                        ? player.title
                        : "Play something in Spotify"

                    color: "white"

                    font.pixelSize: 26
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

                    color: "#9699a5"

                    font.pixelSize: 14

                    elide:
                        Text.ElideRight
                }


                Rectangle {

                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    radius: 18

                    color:
                        "#07080db5"

                    border.width: 1

                    border.color:
                        "#ffffff10"

                    clip: true


                    ListView {

                        id: lyricsView

                        anchors.fill: parent

                        anchors.margins: 20

                        model:
                            root.lyricLines

                        visible:
                            root.showLyrics

                        spacing:
                            root.lyricSpacing

                        clip: true


                        delegate: Text {

                            required property var modelData
                            required property int index

                            width:
                                lyricsView.width

                            text:
                                modelData.text

                            wrapMode:
                                Text.WordWrap

                            color:
                                index ===
                                root.currentLyric
                                ? "white"
                                : "#ffffff"

                            opacity:
                                index ===
                                root.currentLyric
                                ? 1
                                : root.lyricOpacity

                            font.pixelSize:
                                index ===
                                root.currentLyric
                                ? root.lyricActiveSize
                                : root.lyricSize

                            font.bold:
                                index ===
                                root.currentLyric

                            Behavior on opacity {
                                NumberAnimation {
                                    duration: 150
                                }
                            }

                            Behavior on font.pixelSize {
                                NumberAnimation {
                                    duration: 150
                                }
                            }
                        }
                    }


                    Label {

                        anchors.centerIn:
                            parent

                        text:
                            root.lyricsLoading
                            ? "Finding lyrics..."
                            : "Lyrics unavailable"

                        color:
                            "#ffffff45"

                        font.pixelSize: 16

                        visible:
                            root.lyricsLoading ||
                            (
                                root.lyricLines.length === 0 &&
                                root.plainLyrics === ""
                            )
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
                ? 50
                : 0

            visible:
                root.showVisualizer

            Row {

                anchors.fill: parent

                anchors.leftMargin: 20
                anchors.rightMargin: 20

                spacing: 5


                Repeater {

                    model: 24


                    delegate: Rectangle {

                        required property int index

                        width:
                            (
                                parent.width -
                                23 * 5
                            ) / 24

                        height:
                            Math.max(
                                3,
                                (
                                    viz.bars.length >
                                    index
                                    ? viz.bars[index]
                                    : 0
                                ) *
                                46 *
                                root.visualizerHeight
                            )

                        anchors.verticalCenter:
                            parent.verticalCenter

                        radius:
                            width / 2

                        opacity:
                            root.visualizerOpacity

                        color:
                            index < 8
                            ? root.accent2
                            : root.accent
                    }
                }
            }
        }


        // ====================================================
        // PROGRESS
        // ====================================================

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
                root.progressValue

            onMoved: {

                root.progressValue =
                    value
            }

            onPressedChanged: {

                if (!pressed) {

                    if (
                        player.length > 0
                    ) {

                        player.seek(
                            value
                        )
                    }
                }
            }

            background:
                Rectangle {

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

                color:
                    "#ffffff18"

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

            handle:
                Rectangle {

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

                radius: 6

                color: "white"
            }
        }


        // TIME

        RowLayout {

            Layout.fillWidth: true

            Label {

                text:
                    root.formatTime(
                        root.progressValue
                    )

                color:
                    "#686b77"

                font.pixelSize: 10
            }

            Item {
                Layout.fillWidth: true
            }

            Label {

                text:
                    root.formatTime(
                        player.length
                    )

                color:
                    "#686b77"

                font.pixelSize: 10
            }
        }


        // ====================================================
        // CONTROLS
        // ====================================================

        RowLayout {

            Layout.fillWidth: true

            spacing: 12


            Item {
                Layout.fillWidth: true
            }


            ToolButton {

                width: 50
                height: 44

                text: "⏮"

                onClicked:
                    player.previous()

                contentItem: Text {

                    text:
                        parent.text

                    color:
                        parent.hovered
                        ? "white"
                        : "#a7a9b4"

                    font.pixelSize: 20

                    horizontalAlignment:
                        Text.AlignHCenter

                    verticalAlignment:
                        Text.AlignVCenter
                }

                background:
                    Rectangle {

                    radius: 14

                    color:
                        parent.hovered
                        ? "#ffffff12"
                        : "#ffffff07"

                    border.width: 1

                    border.color:
                        "#ffffff10"
                }
            }


            ToolButton {

                width: 62
                height: 52

                text:
                    player.playing
                    ? "Ⅱ"
                    : "▶"

                onClicked:
                    player.playPause()

                contentItem: Text {

                    text:
                        parent.text

                    color:
                        "#090a0e"

                    font.pixelSize:
                        player.playing
                        ? 18
                        : 22

                    font.bold: true

                    horizontalAlignment:
                        Text.AlignHCenter

                    verticalAlignment:
                        Text.AlignVCenter
                }

                background:
                    Rectangle {

                    radius: 17

                    color:
                        parent.hovered
                        ? "white"
                        : "#eeeeef"

                    scale:
                        parent.pressed
                        ? 0.94
                        : parent.hovered
                        ? 1.03
                        : 1
                }
            }


            ToolButton {

                width: 50
                height: 44

                text: "⏭"

                onClicked:
                    player.next()

                contentItem: Text {

                    text:
                        parent.text

                    color:
                        parent.hovered
                        ? "white"
                        : "#a7a9b4"

                    font.pixelSize: 20

                    horizontalAlignment:
                        Text.AlignHCenter

                    verticalAlignment:
                        Text.AlignVCenter
                }

                background:
                    Rectangle {

                    radius: 14

                    color:
                        parent.hovered
                        ? "#ffffff12"
                        : "#ffffff07"

                    border.width: 1

                    border.color:
                        "#ffffff10"
                }
            }


            Item {
                Layout.fillWidth: true
            }
        }
    }


    // ========================================================
    // SETTINGS
    // ========================================================

    Popup {

        id: settings

        width: 360
        height: 560

        anchors.centerIn:
            Overlay.overlay

        modal: true

        padding: 20

        background:
            Rectangle {

            radius: 20

            color:
                "#111219"

            border.width: 1

            border.color:
                "#ffffff16"
        }


        ColumnLayout {

            anchors.fill: parent

            spacing: 12


            RowLayout {

                Layout.fillWidth: true

                Label {

                    text: "Settings"

                    color: "white"

                    font.pixelSize: 21

                    font.bold: true
                }

                Item {
                    Layout.fillWidth: true
                }

                ToolButton {

                    text: "×"

                    onClicked:
                        settings.close()
                }
            }


            ScrollView {

                Layout.fillWidth: true
                Layout.fillHeight: true

                clip: true


                ColumnLayout {

                    width:
                        settings.width -
                        40

                    spacing: 14


                    Label {
                        text: "BACKGROUND"

                        color:
                            root.accent2

                        font.pixelSize: 10

                        font.bold: true
                    }


                    SettingSlider {
                        label: "Artwork"
                        value: root.backgroundOpacity
                        from: 0
                        to: 0.5

                        onChanged:
                            root.backgroundOpacity =
                                value
                    }


                    SettingSlider {
                        label: "Darkness"
                        value: root.backgroundDim
                        from: 0.3
                        to: 0.9

                        onChanged:
                            root.backgroundDim =
                                value
                    }


                    SettingSlider {
                        label: "Zoom"
                        value: root.backgroundZoom
                        from: 1
                        to: 1.12

                        onChanged:
                            root.backgroundZoom =
                                value
                    }


                    SettingSlider {
                        label: "Ambient glow"
                        value: root.glowStrength
                        from: 0
                        to: 0.25

                        onChanged:
                            root.glowStrength =
                                value
                    }


                    SettingSlider {
                        label: "Glow size"
                        value: root.glowSize
                        from: 0.15
                        to: 0.6

                        onChanged:
                            root.glowSize =
                                value
                    }


                    SettingCheck {
                        label: "Animated background"
                        checkedValue:
                            root.animatedBackground

                        onChanged:
                            root.animatedBackground =
                                checked
                    }


                    Label {
                        text: "VISUALIZER"

                        color:
                            root.accent2

                        font.pixelSize: 10

                        font.bold: true

                        Layout.topMargin: 6
                    }


                    SettingSlider {
                        label: "Height"
                        value: root.visualizerHeight
                        from: 0.3
                        to: 1.5

                        onChanged:
                            root.visualizerHeight =
                                value
                    }


                    SettingSlider {
                        label: "Sensitivity"
                        value: viz.sensitivity
                        from: 0.2
                        to: 4

                        onChanged:
                            viz.sensitivity =
                                value
                    }


                    SettingSlider {
                        label: "Gain"
                        value: viz.gain
                        from: 0.2
                        to: 4

                        onChanged:
                            viz.gain =
                                value
                    }


                    SettingSlider {
                        label: "Bass"
                        value: viz.bassBoost
                        from: 0
                        to: 3

                        onChanged:
                            viz.bassBoost =
                                value
                    }


                    SettingSlider {
                        label: "Smoothing"
                        value: viz.smoothing
                        from: 0
                        to: 0.9

                        onChanged:
                            viz.smoothing =
                                value
                    }


                    SettingCheck {
                        label: "Show visualizer"
                        checkedValue:
                            root.showVisualizer

                        onChanged:
                            root.showVisualizer =
                                checked
                    }


                    Label {
                        text: "LYRICS"

                        color:
                            root.accent2

                        font.pixelSize: 10

                        font.bold: true

                        Layout.topMargin: 6
                    }


                    SettingSlider {
                        label: "Text size"
                        value: root.lyricSize
                        from: 14
                        to: 30

                        onChanged:
                            root.lyricSize =
                                value
                    }


                    SettingSlider {
                        label: "Active size"
                        value: root.lyricActiveSize
                        from: 18
                        to: 38

                        onChanged:
                            root.lyricActiveSize =
                                value
                    }


                    SettingSlider {
                        label: "Inactive opacity"
                        value: root.lyricOpacity
                        from: 0.1
                        to: 0.8

                        onChanged:
                            root.lyricOpacity =
                                value
                    }


                    SettingCheck {
                        label: "Show lyrics"
                        checkedValue:
                            root.showLyrics

                        onChanged:
                            root.showLyrics =
                                checked
                    }
                }
            }
        }
    }


    // ========================================================
    // SETTING COMPONENTS
    // ========================================================

    component SettingSlider: ColumnLayout {

        property string label: ""
        property real value: 0
        property real from: 0
        property real to: 1

        signal changed(real value)

        spacing: 3

        Layout.fillWidth: true

        RowLayout {

            Layout.fillWidth: true

            Label {

                text:
                    parent.parent.label

                color:
                    "#d1d2d9"

                font.pixelSize: 11
            }

            Item {
                Layout.fillWidth: true
            }

            Label {

                text:
                    parent.parent.value.toFixed(2)

                color:
                    "#686b77"

                font.pixelSize: 9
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
                parent.parent.changed(
                    value
                )
        }
    }


    component SettingCheck: RowLayout {

        property string label: ""
        property bool checkedValue: false

        signal changed(bool checked)

        Layout.fillWidth: true

        Label {

            text:
                parent.label

            color:
                "#d1d2d9"

            font.pixelSize: 11

            Layout.fillWidth: true
        }

        Switch {

            checked:
                parent.checkedValue

            onToggled:
                parent.changed(
                    checked
                )
        }
    }


    function formatTime(ms)
    {
        if (
            !ms ||
            ms < 0
        )
            return "0:00"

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
