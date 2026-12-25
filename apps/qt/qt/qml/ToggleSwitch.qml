import QtQuick
import Quoin 1.0

Item {
    id: root
    property bool checked: false
    signal toggled(bool on)

    implicitWidth: 40
    implicitHeight: 22

    Rectangle {
        anchors.fill: parent
        radius: 3
        color: root.checked ? Theme.brandSoft : Theme.side
        border.color: root.checked ? Theme.brand : Theme.line2
        Behavior on color { ColorAnimation { duration: 180 } }
        Behavior on border.color { ColorAnimation { duration: 180 } }
    }

    Rectangle {
        width: 16
        height: 16
        radius: 3
        y: 2
        x: root.checked ? 20 : 2
        color: root.checked ? Theme.brandHi : Theme.mute
        Behavior on x { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        Behavior on color { ColorAnimation { duration: 180 } }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            root.checked = !root.checked
            root.toggled(root.checked)
        }
    }
}
