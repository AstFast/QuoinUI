import QtQuick
import Quoin 1.0

Item {
    id: root
    property string title: ""
    property string sub: ""
    // The picture the pack carries for itself, as the scan wrote it out, and its pixel size: the plate
    // is what shrinks, the picture keeps its own aspect and its own scale.
    property string iconUrl: ""
    property int iconWidth: 0
    property int iconHeight: 0
    // The manifest declares no applet: the pack is the shape of a library. Marked, not hidden — a
    // shim that declares nothing can still start what it names, and hiding it would also hide that.
    property bool library: false
    property bool big: false
    signal clicked()

    // Only the plate the picture sits on is sized here. The card was a 16:9 banner before, which made
    // a 46-pixel icon into wallpaper; a short plate reads as a shelf of cartridges instead.
    readonly property int coverHeight: root.big ? 132 : 104

    scale: hover.containsMouse ? 1.012 : 1.0
    Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

    Rectangle {
        anchors.fill: parent
        radius: 3
        color: Theme.card
        border.color: hover.containsMouse ? Theme.line2 : Theme.line
        Behavior on border.color { ColorAnimation { duration: 180 } }

        Column {
            anchors.fill: parent

            Rectangle {
                id: cover
                width: parent.width
                height: root.coverHeight
                radius: 3
                color: "#0b0d11"
                clip: true

                // Whole-number scaling: a 46-pixel icon doubled stays square, where a fractional fit
                // smears one column of its pixels wider than the next. A picture larger than the plate
                // is the one case that has to be resampled, and it is smoothed there.
                Image {
                    id: art
                    anchors.centerIn: parent
                    visible: root.iconUrl !== "" && status === Image.Ready
                    source: root.iconUrl
                    readonly property real fitScale: Math.min((cover.width - 28) / Math.max(1, root.iconWidth),
                                                              (cover.height - 20) / Math.max(1, root.iconHeight))
                    readonly property real scaleFactor: fitScale >= 1 ? Math.floor(fitScale) : fitScale
                    width: Math.max(1, Math.round(root.iconWidth * scaleFactor))
                    height: Math.max(1, Math.round(root.iconHeight * scaleFactor))
                    fillMode: Image.PreserveAspectFit
                    smooth: fitScale < 1
                    mipmap: false
                }

                // A pack whose art this host cannot decode is a blank space, not a picture made up for
                // it: the letter is the pack's own initial, and nothing pretends to be its cover.
                Text {
                    anchors.centerIn: parent
                    visible: !art.visible
                    text: String(root.title || "").slice(0, 1).toUpperCase()
                    color: "#2c3546"
                    font.pixelSize: root.big ? 40 : 30
                    font.weight: Font.Bold
                    font.family: Theme.sans
                }

                Rectangle {
                    anchors.fill: parent
                    color: "#080a0e"
                    opacity: hover.containsMouse ? 0.42 : 0
                    Behavior on opacity { NumberAnimation { duration: 180 } }
                }

                Rectangle {
                    anchors.centerIn: parent
                    width: 42
                    height: 42
                    radius: 21
                    color: Theme.brand
                    opacity: hover.containsMouse ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 180 } }
                    Text {
                        anchors.centerIn: parent
                        text: "▶"
                        color: "white"
                        font.pixelSize: 14
                    }
                }

                // Over the plate's own dimming, so the mark stays readable while the card is hovered.
                Rectangle {
                    visible: root.library
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.margins: 8
                    width: mark.implicitWidth + 12
                    height: 16
                    radius: 3
                    color: "#151a23"
                    border.color: Theme.line

                    Text {
                        id: mark
                        anchors.centerIn: parent
                        text: qsTr("Library")
                        color: "#7f8ba0"
                        font.pixelSize: 8
                        font.family: Theme.mono
                    }
                }
            }

            Item {
                width: parent.width
                height: root.big ? 58 : 54

                Text {
                    x: 12
                    y: 10
                    width: parent.width - 24
                    text: root.title
                    color: "#e2e8f2"
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    font.family: Theme.sans
                    elide: Text.ElideRight
                }

                Text {
                    x: 12
                    y: 32
                    width: parent.width - 24
                    text: root.sub
                    color: "#5f697c"
                    font.pixelSize: 10
                    font.family: Theme.mono
                    elide: Text.ElideRight
                }
            }
        }
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
