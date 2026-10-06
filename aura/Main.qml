import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Effects

ApplicationWindow {
    id: root

    visible: true

    width: 1120
    height: 720

    minimumWidth: 900
    minimumHeight: 600

    title: "Aura"
    color: "#07080c"

    property color accent: "#a875ff"
    property color accent2: "#55dfff"

    property real backgroundOpacity: 0.38
    property real backgroundBlur: 0.72
    property real backgroundDim: 0.48
    property real backgroundZoom: 1.08

    property real glowStrength: 0.16
    property real glowSize: 1.0
    property real vignette: 0.55

    property real visualizerHeight: 1.0
    property real visualizerOpacity: 1.0

    property real lyricSize: 20
    property real lyricActiveSize: 28
    property real lyricOpacity: 0.35
    property real lyricSpacing: 13

    property bool showVisualizer: true
    property bool showLyrics: true
    property bool animatedBackground: true

    property string albumArt: ""
    property string lastTrack: ""

    property var lyricLines: []
    property string plainLyrics: ""

    property bool lyricsLoading: false
    property int currentLyric: -1

    property bool draggingProgress: false
    property real displayedProgress: 0

    property real audioPulse:
        viz.energy

    Timer {
        id: animationTimer

        interval: 16
        repeat: true
        running: root.visible

        onTriggered: {
            if (
                root.animatedBackground
            ) {
                backgroundPulse += 0.025
            }
        }
    }

    property real backgroundPulse: 0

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

            if (
                !root.draggingProgress
            ) {

                root.displayedProgress =
                    player.position
            }
        }
    }

    Timer {
        interval: 40
        repeat: true
        running: root.visible

        onTriggered: {

            if (
                !root.draggingProgress
            ) {

                root.displayedProgress =
                    player.position
            }
        }
    }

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
                ) {
                    return
                }

                if (
                    xhr.status !== 200
                ) {
                    return
                }

                try {

                    var data =
                        JSON.parse(
                            xhr.responseText
                        )

                    if (
                        data.results &&
                        data.results.length > 0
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
                catch (e) {}
            }

        xhr.send()
    }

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
                ) {
                    return
                }

                root.lyricsLoading = false

                if (
                    xhr.status !== 200
                ) {
                    return
                }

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

        root.lyricLines = result
    }

    function updateLyrics()
    {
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

        root.currentLyric = current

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
        repeat: true
        running: root.visible

        onTriggered:
            root.updateLyrics()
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
                ? root.audioPulse * 0.10 +
                  Math.sin(
                      root.backgroundPulse
                  ) * 0.012
                : 0
            )
    }

    MultiEffect {
        source: background

        anchors.fill: parent

        blurEnabled: true

        blur:
            root.backgroundBlur

        blurMax: 64

        brightness: -0.28

        saturation: 0.18
    }

    Rectangle {
        anchors.fill: parent

        color: "#05060a"

        opacity:
            root.backgroundDim
    }

    Rectangle {
        id: glow

        width:
            parent.width *
            0.75 *
            root.glowSize

        height: width

        radius:
            width / 2

        anchors.centerIn: parent

        color:
            root.accent

        opacity:
            root.glowStrength +
            root.audioPulse *
            0.25

        scale:
            0.85 +
            root.audioPulse *
            0.65

        Behavior on scale {
            NumberAnimation {
                duration: 80
                easing.type:
                    Easing.OutQuad
            }
        }
    }

    Rectangle {
        anchors.fill: parent

        gradient: Gradient {

            GradientStop {
                position: 0
                color: "#000000aa"
            }

            GradientStop {
                position: 0.45
                color: "#00000022"
            }

            GradientStop {
                position: 1
                color: "#000000dd"
            }
        }
    }


    // ========================================================
    // MAIN UI
    // ========================================================

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 24

        spacing: 16


        // HEADER

        RowLayout {
            Layout.fillWidth: true

            height: 38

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
                    : "#666976"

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
                    : "#858895"

                font.pixelSize: 10
                font.bold: true

                font.letterSpacing: 1
            }

            Item {
                Layout.fillWidth: true
            }

            ToolButton {
                id: settingsButton

                width: 40
                height: 40

                text: "⚙"

                onClicked:
                    settingsPopup.open()

                contentItem: Text {
                    text:
                        parent.text

                    color:
                        parent.hovered
                        ? "white"
                        : "#aeb0bd"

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
                        parent.pressed
                        ? "#ffffff1c"
                        : parent.hovered
                        ? "#ffffff12"
                        : "#ffffff08"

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

            spacing: 26


            // ALBUM

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                Layout.preferredWidth: 0.8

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
                        1.0 +
                        root.audioPulse * 0.025

                    layer.enabled: true

                    Rectangle {
                        anchors.fill: parent

                        radius: 24

                        color: "transparent"

                        border.width: 1

                        border.color:
                            "#ffffff20"
                    }
                }

                Rectangle {
                    anchors.fill: artwork

                    radius: 24

                    visible:
                        root.albumArt === ""

                    gradient: Gradient {

                        GradientStop {
                            position: 0
                            color: "#24173c"
                        }

                        GradientStop {
                            position: 0.5
                            color: "#10192d"
                        }

                        GradientStop {
                            position: 1
                            color: "#080910"
                        }
                    }

                    Label {
                        anchors.centerIn: parent

                        text: "♫"

                        color: "#ffffff25"

                        font.pixelSize: 110
                    }
                }
            }


            // RIGHT SIDE

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true

                Layout.preferredWidth: 1.2

                spacing: 12


                // TITLE

                ColumnLayout {
                    Layout.fillWidth: true

                    spacing: 3

                    Label {
                        Layout.fillWidth: true

                        text:
                            player.connected
                            ? player.title
                            : "Play something in Spotify"

                        color: "white"

                        font.pixelSize: 27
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

                        color: "#aeb1bd"

                        font.pixelSize: 15

                        elide:
                            Text.ElideRight
                    }
                }


                // LYRICS

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    radius: 20

                    color: "#07080d9e"

                    border.width: 1

                    border.color:
                        "#ffffff12"

                    clip: true

                    ListView {
                        id: lyricsView

                        anchors.fill: parent

                        anchors.margins: 22

                        visible:
                            root.showLyrics

                        model:
                            root.lyricLines

                        spacing:
                            root.lyricSpacing

                        clip: true

                        delegate: Item {

                            required property var modelData
                            required property int index

                            width:
                                lyricsView.width

                            height:
                                lineText.implicitHeight

                            Text {
                                id: lineText

                                width:
                                    parent.width

                                text:
                                    modelData.text === ""
                                    ? "♪"
                                    : modelData.text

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

                                scale:
                                    index ===
                                    root.currentLyric
                                    ? 1.02
                                    : 1

                                Behavior on opacity {
                                    NumberAnimation {
                                        duration: 180
                                    }
                                }

                                Behavior on scale {
                                    NumberAnimation {
                                        duration: 180
                                    }
                                }

                                Behavior on font.pixelSize {
                                    NumberAnimation {
                                        duration: 180
                                    }
                                }
                            }
                        }
                    }

                    Label {
                        anchors.centerIn: parent

                        text:
                            root.lyricsLoading
                            ? "Finding lyrics..."
                            : "Lyrics unavailable"

                        color:
                            "#ffffff50"

                        font.pixelSize: 17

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


        // VISUALIZER

        Item {
            Layout.fillWidth: true

            height:
                root.showVisualizer
                ? 62
                : 0

            visible:
                root.showVisualizer

            Row {
                anchors.fill: parent

                anchors.leftMargin: 12
                anchors.rightMargin: 12

                spacing: 5

                Repeater {
                    model: 48

                    delegate: Rectangle {

                        required property int index

                        width:
                            (
                                parent.width -
                                47 * 5
                            ) / 48

                        height:
                            Math.max(
                                4,
                                (
                                    viz.bars.length >
                                    index
                                    ? viz.bars[index]
                                    : 0
                                )
                                *
                                58 *
                                root.visualizerHeight
                            )

                        anchors.verticalCenter:
                            parent.verticalCenter

                        radius:
                            width / 2

                        opacity:
                            root.visualizerOpacity

                        gradient:
                            Gradient {

                            GradientStop {
                                position: 0
                                color:
                                    root.accent2
                            }

                            GradientStop {
                                position: 0.55
                                color:
                                    root.accent
                            }

                            GradientStop {
                                position: 1
                                color:
                                    "#ff63d8"
                            }
                        }
                    }
                }
            }
        }


        // PLAYER

        ColumnLayout {
            Layout.fillWidth: true

            spacing: 6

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
                    root.draggingProgress
                    ? value
                    : Math.min(
                          root.displayedProgress,
                          player.length > 0
                          ? player.length
                          : 1
                      )

                onPressedChanged: {

                    if (pressed) {

                        root.draggingProgress =
                            true

                    }
                    else {

                        root.draggingProgress =
                            false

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

                    height: 5

                    radius: 3

                    color:
                        "#ffffff18"

                    Rectangle {
                        width:
                            progressSlider.visualPosition *
                            parent.width

                        height:
                            parent.height

                        radius: 3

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

                    width: 13
                    height: 13

                    radius: 7

                    color: "white"

                    scale:
                        progressSlider.pressed
                        ? 1.25
                        : 1
                }
            }


            RowLayout {
                Layout.fillWidth: true

                Label {
                    text:
                        root.formatTime(
                            root.displayedProgress
                        )

                    color:
                        "#777b88"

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
                        "#777b88"

                    font.pixelSize: 10
                }
            }


            RowLayout {
                Layout.fillWidth: true

                spacing: 15

                Item {
                    Layout.fillWidth: true
                }


                // PREVIOUS

                ToolButton {
                    width: 50
                    height: 46

                    text: "⏮"

                    onClicked:
                        player.previous()

                    contentItem: Text {
                        text:
                            parent.text

                        color:
                            parent.hovered
                            ? "white"
                            : "#bfc1ca"

                        font.pixelSize: 21

                        horizontalAlignment:
                            Text.AlignHCenter

                        verticalAlignment:
                            Text.AlignVCenter
                    }

                    background:
                        Rectangle {

                        radius: 15

                        color:
                            parent.pressed
                            ? "#ffffff20"
                            : parent.hovered
                            ? "#ffffff13"
                            : "#ffffff09"

                        border.width: 1

                        border.color:
                            "#ffffff12"
                    }
                }


                // PLAY

                ToolButton {
                    width: 62
                    height: 54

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
                            "#08090d"

                        font.pixelSize:
                            player.playing
                            ? 19
                            : 23

                        font.bold: true

                        horizontalAlignment:
                            Text.AlignHCenter

                        verticalAlignment:
                            Text.AlignVCenter
                    }

                    background:
                        Rectangle {

                        radius: 18

                        color:
                            parent.pressed
                            ? "#d7d7d9"
                            : parent.hovered
                            ? "white"
                            : "#eeeeef"

                        scale:
                            parent.pressed
                            ? 0.94
                            : parent.hovered
                            ? 1.04
                            : 1

                        Behavior on scale {
                            NumberAnimation {
                                duration: 100
                            }
                        }
                    }
                }


                // NEXT

                ToolButton {
                    width: 50
                    height: 46

                    text: "⏭"

                    onClicked:
                        player.next()

                    contentItem: Text {
                        text:
                            parent.text

                        color:
                            parent.hovered
                            ? "white"
                            : "#bfc1ca"

                        font.pixelSize: 21

                        horizontalAlignment:
                            Text.AlignHCenter

                        verticalAlignment:
                            Text.AlignVCenter
                    }

                    background:
                        Rectangle {

                        radius: 15

                        color:
                            parent.pressed
                            ? "#ffffff20"
                            : parent.hovered
                            ? "#ffffff13"
                            : "#ffffff09"

                        border.width: 1

                        border.color:
                            "#ffffff12"
                    }
                }

                Item {
                    Layout.fillWidth: true
                }
            }
        }
    }


    // ========================================================
    // SETTINGS
    // ========================================================

    Popup {
        id: settingsPopup

        width: 390
        height: 600

        anchors.centerIn:
            Overlay.overlay

        modal: true

        padding: 0

        background:
            Rectangle {

            radius: 22

            color:
                "#111219f8"

            border.width: 1

            border.color:
                "#ffffff16"
        }

        ColumnLayout {

            anchors.fill: parent

            anchors.margins: 22

            spacing: 12


            RowLayout {

                Layout.fillWidth: true

                Label {
                    text: "Settings"

                    color: "white"

                    font.pixelSize: 22

                    font.bold: true
                }

                Item {
                    Layout.fillWidth: true
                }

                ToolButton {
                    text: "×"

                    width: 34
                    height: 34

                    onClicked:
                        settingsPopup.close()

                    contentItem: Text {
                        text:
                            parent.text

                        color: "#aaa"

                        font.pixelSize: 23

                        horizontalAlignment:
                            Text.AlignHCenter

                        verticalAlignment:
                            Text.AlignVCenter
                    }
                }
            }


            ScrollView {

                Layout.fillWidth: true
                Layout.fillHeight: true

                clip: true

                ColumnLayout {

                    width:
                        settingsPopup.width - 44

                    spacing: 16


                    SectionTitle {
                        text: "BACKGROUND"
                    }

                    SettingSlider {
                        label: "Artwork opacity"
                        targetValue:
                            root.backgroundOpacity
                        from: 0
                        to: 1

                        onValueChanged:
                            root.backgroundOpacity =
                                value
                    }

                    SettingSlider {
                        label: "Blur"
                        targetValue:
                            root.backgroundBlur
                        from: 0
                        to: 1

                        onValueChanged:
                            root.backgroundBlur =
                                value
                    }

                    SettingSlider {
                        label: "Darkness"
                        targetValue:
                            root.backgroundDim
                        from: 0
                        to: 0.9

                        onValueChanged:
                            root.backgroundDim =
                                value
                    }

                    SettingSlider {
                        label: "Zoom"
                        targetValue:
                            root.backgroundZoom
                        from: 1
                        to: 1.3

                        onValueChanged:
                            root.backgroundZoom =
                                value
                    }

                    SettingSlider {
                        label: "Glow"
                        targetValue:
                            root.glowStrength
                        from: 0
                        to: 0.5

                        onValueChanged:
                            root.glowStrength =
                                value
                    }

                    SettingSlider {
                        label: "Glow size"
                        targetValue:
                            root.glowSize
                        from: 0.5
                        to: 1.5

                        onValueChanged:
                            root.glowSize =
                                value
                    }

                    SettingSlider {
                        label: "Vignette"
                        targetValue:
                            root.vignette
                        from: 0
                        to: 1

                        onValueChanged:
                            root.vignette =
                                value
                    }

                    SettingCheck {
                        label: "Animated background"
                        checkedValue:
                            root.animatedBackground

                        onValueChanged:
                            root.animatedBackground =
                                checked
                    }


                    SectionTitle {
                        text: "VISUALIZER"
                    }

                    SettingSlider {
                        label: "Height"
                        targetValue:
                            root.visualizerHeight
                        from: 0.2
                        to: 2

                        onValueChanged:
                            root.visualizerHeight =
                                value
                    }

                    SettingSlider {
                        label: "Opacity"
                        targetValue:
                            root.visualizerOpacity
                        from: 0.1
                        to: 1

                        onValueChanged:
                            root.visualizerOpacity =
                                value
                    }

                    SettingSlider {
                        label: "Sensitivity"
                        targetValue:
                            viz.sensitivity
                        from: 0.1
                        to: 5

                        onValueChanged:
                            viz.sensitivity =
                                value
                    }

                    SettingSlider {
                        label: "Gain"
                        targetValue:
                            viz.gain
                        from: 0.1
                        to: 5

                        onValueChanged:
                            viz.gain =
                                value
                    }

                    SettingSlider {
                        label: "Bass boost"
                        targetValue:
                            viz.bassBoost
                        from: 0
                        to: 4

                        onValueChanged:
                            viz.bassBoost =
                                value
                    }

                    SettingSlider {
                        label: "Smoothing"
                        targetValue:
                            viz.smoothing
                        from: 0
                        to: 0.95

                        onValueChanged:
                            viz.smoothing =
                                value
                    }

                    SettingCheck {
                        label: "Show visualizer"
                        checkedValue:
                            root.showVisualizer

                        onValueChanged:
                            root.showVisualizer =
                                checked
                    }


                    SectionTitle {
                        text: "LYRICS"
                    }

                    SettingSlider {
                        label: "Text size"
                        targetValue:
                            root.lyricSize
                        from: 14
                        to: 32

                        onValueChanged:
                            root.lyricSize =
                                value
                    }

                    SettingSlider {
                        label: "Active line"
                        targetValue:
                            root.lyricActiveSize
                        from: 18
                        to: 42

                        onValueChanged:
                            root.lyricActiveSize =
                                value
                    }

                    SettingSlider {
                        label: "Inactive opacity"
                        targetValue:
                            root.lyricOpacity
                        from: 0.1
                        to: 0.9

                        onValueChanged:
                            root.lyricOpacity =
                                value
                    }

                    SettingSlider {
                        label: "Line spacing"
                        targetValue:
                            root.lyricSpacing
                        from: 4
                        to: 30

                        onValueChanged:
                            root.lyricSpacing =
                                value
                    }

                    SettingCheck {
                        label: "Show lyrics"
                        checkedValue:
                            root.showLyrics

                        onValueChanged:
                            root.showLyrics =
                                checked
                    }
                }
            }
        }
    }


    // ========================================================
    // COMPONENTS
    // ========================================================

    component SectionTitle: Label {

        color:
            root.accent2

        font.pixelSize: 10

        font.bold: true

        font.letterSpacing: 1.5

        Layout.topMargin: 6
    }


    component SettingSlider: ColumnLayout {

        property string label: ""

        property real targetValue: 0

        property real from: 0

        property real to: 1

        signal valueChanged(real value)

        Layout.fillWidth: true

        spacing: 4

        RowLayout {

            Layout.fillWidth: true

            Label {
                text:
                    parent.parent.label

                color:
                    "#d7d8df"

                font.pixelSize: 12
            }

            Item {
                Layout.fillWidth: true
            }

            Label {
                text:
                    parent.parent.targetValue
                    .toFixed(2)

                color:
                    "#707480"

                font.pixelSize: 10
            }
        }

        Slider {

            id: slider

            Layout.fillWidth: true

            from:
                parent.parent.from

            to:
                parent.parent.to

            value:
                parent.parent.targetValue

            onMoved:
                parent.parent.valueChanged(
                    value
                )
        }
    }


    component SettingCheck: RowLayout {

        property string label: ""

        property bool checkedValue: false

        signal valueChanged(bool checked)

        Layout.fillWidth: true

        Label {

            text:
                parent.label

            color:
                "#d7d8df"

            font.pixelSize: 12

            Layout.fillWidth: true
        }

        Switch {

            checked:
                parent.checkedValue

            onToggled:
                parent.valueChanged(
                    checked
                )
        }
    }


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
