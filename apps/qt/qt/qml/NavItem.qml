import QtQuick
import Quoin 1.0

Rectangle {
    id: root
    property string glyph: "•"
    property string label: ""
    property string badge: ""
    property bool active: false
    signal clicked()

    width: parent ? parent.width : 0
    height: 38
    radius: 3
    color: active ? Theme.brandSoft : (hover.containsMouse ? Theme.cardHi : "transparent")
    Behavior on color { ColorAnimation { duration: 150 } }

    Text {
        id: icon
        anchors.left: parent.left
        anchors.leftMargin: 11
        anchors.verticalCenter: parent.verticalCenter
        width: 16
        text: root.glyph
        color: root.active ? Theme.brandHi : Theme.dim
        font.pixelSize: 11
        font.family: Theme.mono
        horizontalAlignment: Text.AlignHCenter
    }

    Text {
        anchors.left: icon.right
        anchors.leftMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        text: root.label
        color: root.active ? Theme.text : Theme.dim
        font.pixelSize: 13
        font.family: Theme.sans
    }

    Rectangle {
        visible: root.badge !== ""
        anchors.right: parent.right
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        width: badgeText.implicitWidth + 10
        height: 17
        radius: 4
        color: root.active ? Theme.brandSoft : Theme.rowLine
        border.color: root.active ? Theme.line2 : Theme.line
        Text {
            id: badgeText
            anchors.centerIn: parent
            text: root.badge
            color: root.active ? Theme.brandHi : Theme.mute
            font.family: Theme.mono
            font.pixelSize: 9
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
