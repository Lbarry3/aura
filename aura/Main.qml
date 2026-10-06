import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Effects
import QtCore

ApplicationWindow {
    id: root

    visible: true
    width: 1200
    height: 760
    minimumWidth: 900
    minimumHeight: 600

    title: "Aura"

    color: "#08090d"

    property string accent: "#a970ff"
    property string accent2: "#55d6ff"

    property real backgroundDim: 0.42

    property string albumArt: ""
    property string lastTrack: ""

    property string lyricsText: ""
    property var lyricLines: []
    property bool lyricsLoading: false
    property int currentLyric: -1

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
    // TRACK CHANGE
    // ========================================================

    Connections {
        target: player

        function onUpdated() {

            if (
                player.title !== "" &&
                player.artist !== ""
            ) {

                var current =
                    player.title +
                    "|" +
                    player.artist

                if (current !== root.lastTrack) {

                    root.lastTrack = current

                    root.loadAlbumArt()

                    root.loadLyrics()
                }
            }
        }
    }


    // ========================================================
    // ALBUM ART
    // ========================================================

    function loadAlbumArt() {

        if (
            player.title === "" ||
            player.artist === ""
        ) {
            return
        }


        var xhr = new XMLHttpRequest()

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
                        data.results.length > 0
                    ) {

                        var art =
                            data.results[0]
                                .artworkUrl100


                        if (art) {

                            root.albumArt =
                                art.replace(
                                    "100x100",
                                    "1000x1000"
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

    function loadLyrics() {

        root.lyricsLoading = true

        root.lyricLines = []
        root.lyricsText = ""


        if (
            player.title === "" ||
            player.artist === ""
        ) {
            root.lyricsLoading = false
            return
        }


        var xhr = new XMLHttpRequest()


        var artist =
            encodeURIComponent(
                player.artist
            )


        var title =
            encodeURIComponent(
                player.title
            )


        xhr.open(
            "GET",
            "https://lrclib.net/api/get?artist_name=" +
            artist +
            "&track_name=" +
            title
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


                if (xhr.status !== 200) {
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

                        root.lyricsText =
                            data.plainLyrics
                    }

                }
                catch (e) {
                }
            }


        xhr.send()
    }


    function parseLyrics(text) {

        var lines =
            text.split("\n")


        var result = []


        for (
            var i = 0;
            i < lines.length;
            ++i
        ) {

            var line =
                lines[i]


            var match =
                line.match(
                    /^\[(\d+):(\d+)(?:\.(\d+))?\](.*)$/
                )


            if (!match)
                continue


            var minutes =
                parseInt(
                    match[1]
                )


            var seconds =
                parseInt(
                    match[2]
                )


            var fraction =
                match[3]
                    ? parseInt(match[3])
                    : 0


            var milliseconds =
                minutes * 60000 +
                seconds * 1000


            if (match[3]) {

                if (match[3].length === 1)
                    milliseconds += fraction * 100

                else if (match[3].length === 2)
                    milliseconds += fraction * 10

                else
                    milliseconds += fraction
            }


            result.push({
                time: milliseconds,
                text: match[4].trim()
            })
        }


        root.lyricLines = result
    }


    // ========================================================
    // CURRENT LYRIC
    // ========================================================

    function updateCurrentLyric() {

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


        root.currentLyric = current
    }


    Timer {
        interval: 100
        running: root.visible
        repeat: true

        onTriggered: {
            root.updateCurrentLyric()
        }
    }


    // ========================================================
    // BACKGROUND ART
    // ========================================================

    Image {
        id: backgroundArt

        anchors.fill: parent

        source: root.albumArt

        fillMode: Image.PreserveAspectCrop

        asynchronous: true

        opacity:
            player.connected &&
            root.albumArt !== ""
            ? 0.48
            : 0


        scale:
            player.playing
            ? 1.10
            : 1.04


        Behavior on opacity {
            NumberAnimation {
                duration: 1000
                easing.type: Easing.OutCubic
            }
        }


        Behavior on scale {
            NumberAnimation {
                duration: 1600
                easing.type: Easing.InOutSine
            }
        }
    }


    // ========================================================
    // BACKGROUND BLUR
    // ========================================================

    MultiEffect {
        source: backgroundArt

        anchors.fill: backgroundArt

        blurEnabled: true

        blur: 1.0

        blurMax: 64

        saturation: 0.15

        brightness: -0.35

        opacity: 0.9
    }


    // ========================================================
    // DARK OVERLAY
    // ========================================================

    Rectangle {
        anchors.fill: parent

        color: "#08090d"

        opacity: root.backgroundDim
    }


    // ========================================================
    // REACTIVE GLOW
    // ========================================================

    Rectangle {
        id: glow

        width: parent.width * 0.75
        height: parent.width * 0.75

        radius: width / 2

        anchors.centerIn: parent

        color: root.accent

        opacity:
            player.playing
            ? 0.035
            : 0.015


        scale:
            player.playing
            ? 1.0 +
              viz.bars.length > 0
              ? viz.bars[20] * 0.15
              : 0
            : 0.94


        Behavior on opacity {
            NumberAnimation {
                duration: 500
            }
        }
    }


    // ========================================================
    // MAIN CONTENT
    // ========================================================

    ColumnLayout {

        anchors.fill: parent

        anchors.margins: 28

        spacing: 20


        // ====================================================
        // TOP BAR
        // ====================================================

        RowLayout {

            Layout.fillWidth: true

            height: 46


            Label {

                text: "AURA"

                font.pixelSize: 22

                font.bold: true

                font.letterSpacing: 4

                color: "white"
            }


            Label {

                text:
                    player.connected
                    ? "CONNECTED"
                    : "WAITING FOR SPOTIFY"

                color:
                    player.connected
                    ? "#7dffb2"
                    : "#8b8e9b"

                font.pixelSize: 11

                font.bold: true

                font.letterSpacing: 1.5

                Layout.leftMargin: 14
            }


            Item {
                Layout.fillWidth: true
            }


            Button {

                text: "Spotify"

                visible:
                    player.connected

                flat: true

                contentItem: Text {

                    text: parent.text

                    color: "#d8d8df"

                    font.pixelSize: 12

                    horizontalAlignment:
                        Text.AlignHCenter

                    verticalAlignment:
                        Text.AlignVCenter
                }


                background: Rectangle {

                    radius: 9

                    color: "#ffffff10"

                    border.color: "#ffffff12"
                }


                onClicked: {
                    player.openUri(
                        "spotify:"
                    )
                }
            }
        }


        // ====================================================
        // BODY
        // ====================================================

        RowLayout {

            Layout.fillWidth: true

            Layout.fillHeight: true

            spacing: 28


            // ================================================
            // LEFT: ARTWORK
            // ================================================

            Item {

                Layout.fillWidth: true

                Layout.fillHeight: true

                Layout.preferredWidth: 1.15


                Item {

                    width:
                        Math.min(
                            parent.width * 0.86,
                            parent.height * 0.78
                        )

                    height: width

                    anchors.centerIn: parent


                    // Shadow

                    Rectangle {

                        anchors.fill: artwork

                        anchors.margins: -10

                        radius: 24

                        color: "black"

                        opacity: 0.45

                        scale:
                            player.playing
                            ? 1.015
                            : 1.0
                    }


                    // Album artwork

                    Image {

                        id: artwork

                        anchors.fill: parent

                        source:
                            root.albumArt

                        fillMode:
                            Image.PreserveAspectCrop

                        asynchronous: true

                        cache: true


                        layer.enabled: true


                        Rectangle {

                            anchors.fill: parent

                            radius: 20

                            color: "transparent"

                            border.width: 1

                            border.color: "#ffffff18"
                        }
                    }


                    // Fallback

                    Rectangle {

                        anchors.fill: parent

                        radius: 20

                        visible:
                            root.albumArt === ""

                        gradient: Gradient {

                            GradientStop {
                                position: 0.0
                                color: "#20182d"
                            }

                            GradientStop {
                                position: 0.5
                                color: "#121a2c"
                            }

                            GradientStop {
                                position: 1.0
                                color: "#090b12"
                            }
                        }


                        Label {

                            anchors.centerIn: parent

                            text: "♫"

                            color: "#ffffff30"

                            font.pixelSize: 110
                        }
                    }
                }
            }


            // ================================================
            // RIGHT: INFO + LYRICS
            // ================================================

            ColumnLayout {

                Layout.fillWidth: true

                Layout.fillHeight: true

                Layout.preferredWidth: 1

                spacing: 16


                // --------------------------------------------
                // TITLE
                // --------------------------------------------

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
                            : "Aura will automatically detect it"


                        color: "#b7b8c4"

                        font.pixelSize: 16

                        elide:
                            Text.ElideRight
                    }
                }


                // --------------------------------------------
                // LYRICS
                // --------------------------------------------

                Rectangle {

                    Layout.fillWidth: true

                    Layout.fillHeight: true

                    radius: 20

                    color: "#090a0f88"

                    border.width: 1

                    border.color: "#ffffff0c"

                    clip: true


                    Flickable {

                        id: lyricsFlick

                        anchors.fill: parent

                        anchors.margins: 22

                        contentWidth: width

                        contentHeight:
                            lyricsColumn.height

                        clip: true


                        Column {

                            id: lyricsColumn

                            width:
                                lyricsFlick.width

                            spacing: 15


                            Label {

                                visible:
                                    root.lyricLines.length === 0

                                width: parent.width

                                text:
                                    root.lyricsLoading
                                    ? "Finding lyrics…"
                                    : "Lyrics"


                                color: "#ffffff35"

                                font.pixelSize: 24

                                font.bold: true
                            }


                            Repeater {

                                model:
                                    root.lyricLines


                                delegate: Text {

                                    required property var modelData

                                    required property int index


                                    width:
                                        lyricsColumn.width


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
                                        : "#ffffff38"


                                    font.pixelSize:
                                        index ===
                                        root.currentLyric
                                        ? 25
                                        : 18


                                    font.bold:
                                        index ===
                                        root.currentLyric


                                    opacity:
                                        index <
                                        root.currentLyric - 3
                                        ? 0.28
                                        : 1.0


                                    scale:
                                        index ===
                                        root.currentLyric
                                        ? 1.02
                                        : 1.0


                                    Behavior on color {
                                        ColorAnimation {
                                            duration: 250
                                        }
                                    }


                                    Behavior on opacity {
                                        NumberAnimation {
                                            duration: 300
                                        }
                                    }


                                    Behavior on scale {
                                        NumberAnimation {
                                            duration: 300
                                        }
                                    }
                                }
                            }


                            Text {

                                visible:
                                    root.lyricLines.length === 0 &&
                                    !root.lyricsLoading &&
                                    root.lyricsText !== ""


                                width:
                                    lyricsColumn.width

                                text:
                                    root.lyricsText

                                color: "#ffffff80"

                                font.pixelSize: 18

                                wrapMode:
                                    Text.WordWrap
                            }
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

            height: 72


            Row {

                anchors.fill: parent

                anchors.leftMargin: 10

                anchors.rightMargin: 10

                spacing: 5


                Repeater {

                    model: 64


                    delegate: Rectangle {

                        required property int index


                        width:
                            (
                                parent.width -
                                63 * 5
                            ) / 64


                        height:
                            Math.max(
                                3,
                                7 +
                                (
                                    viz.bars.length > index
                                    ? viz.bars[index] * 60
                                    : 0
                                )
                            )


                        anchors.verticalCenter:
                            parent.verticalCenter


                        radius: width / 2


                        opacity:
                            player.playing
                            ? 0.95
                            : 0.25


                        gradient: Gradient {

                            GradientStop {
                                position: 0
                                color: root.accent2
                            }

                            GradientStop {
                                position: 0.5
                                color: root.accent
                            }

                            GradientStop {
                                position: 1
                                color: "#ff6bd6"
                            }
                        }


                        Behavior on height {

                            NumberAnimation {

                                duration: 80

                                easing.type:
                                    Easing.OutCubic
                            }
                        }
                    }
                }
            }
        }


        // ====================================================
        // CONTROLS
        // ====================================================

        ColumnLayout {

            Layout.fillWidth: true

            spacing: 8


            // Progress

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

                        player.seek(
                            value
                        )
                    }
                }


                background: Rectangle {

                    x: progressSlider.leftPadding

                    y:
                        progressSlider.topPadding +
                        progressSlider.availableHeight / 2 -
                        height / 2

                    width:
                        progressSlider.availableWidth

                    height: 4

                    radius: 2

                    color: "#ffffff18"


                    Rectangle {

                        width:
                            progressSlider.visualPosition *
                            parent.width

                        height: parent.height

                        radius: 2

                        color: root.accent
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

                    width: 12

                    height: 12

                    radius: 6

                    color: "white"

                    visible:
                        player.connected
                }
            }


            // Times

            RowLayout {

                Layout.fillWidth: true


                Label {

                    text:
                        root.formatTime(
                            player.position
                        )

                    color: "#777987"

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

                    color: "#777987"

                    font.pixelSize: 11
                }
            }


            // Buttons

            RowLayout {

                Layout.fillWidth: true

                spacing: 14


                Item {
                    Layout.fillWidth: true
                }


                Button {

                    width: 46
                    height: 46

                    text: "↶"

                    flat: true


                    contentItem: Text {

                        text: parent.text

                        color: "#ffffffb0"

                        font.pixelSize: 24

                        horizontalAlignment:
                            Text.AlignHCenter

                        verticalAlignment:
                            Text.AlignVCenter
                    }


                    background: Rectangle {

                        radius: 23

                        color: "#ffffff08"
                    }


                    onClicked:
                        player.previous()
                }


                Button {

                    width: 58
                    height: 58

                    text:
                        player.playing
                        ? "Ⅱ"
                        : "▶"


                    contentItem: Text {

                        text: parent.text

                        color: "#09090d"

                        font.pixelSize:
                            player.playing
                            ? 20
                            : 23

                        font.bold: true

                        horizontalAlignment:
                            Text.AlignHCenter

                        verticalAlignment:
                            Text.AlignVCenter
                    }


                    background: Rectangle {

                        radius: 29

                        color: "white"


                        scale:
                            parent.down
                            ? 0.94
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


                Button {

                    width: 46
                    height: 46

                    text: "↷"

                    flat: true


                    contentItem: Text {

                        text: parent.text

                        color: "#ffffffb0"

                        font.pixelSize: 24

                        horizontalAlignment:
                            Text.AlignHCenter

                        verticalAlignment:
                            Text.AlignVCenter
                    }


                    background: Rectangle {

                        radius: 23

                        color: "#ffffff08"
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
    // TIME FORMAT
    // ========================================================

    function formatTime(ms) {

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
