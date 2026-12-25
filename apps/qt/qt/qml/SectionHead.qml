import QtQuick
import Quoin 1.0

Item {
    id: root
    property string title: ""
    property string countText: ""
    property string actionText: ""
    property string extraText: ""
    /// A third action, left of `extraText`; the library uses it for "new window" beside "folder".
    property string secondText: ""
    signal action()
    signal extra()
    signal second()

    width: parent ? parent.width : 0
    height: 24

    Text {
        id: titleText
        text: root.title
        color: "#d7dee9"
        font.pixelSize: 14
        font.weight: Font.DemiBold
        font.family: Theme.sans
    }

    Text {
        id: countText
        visible: root.countText !== ""
        anchors.left: titleText.right
        anchors.leftMargin: 9
        anchors.baseline: titleText.baseline
        text: root.countText
        color: Theme.mute
        font.pixelSize: 10
        font.family: Theme.mono
    }

    Text {
        id: extraLabel
        visible: root.extraText !== ""
        anchors.right: actionLabel.visible ? actionLabel.left : (secondLabel.visible ? secondLabel.left : parent.right)
        anchors.rightMargin: actionLabel.visible || secondLabel.visible ? 14 : 0
        anchors.baseline: titleText.baseline
        text: root.extraText
        color: extraArea.containsMouse ? Theme.brandHi : Theme.dim
        font.pixelSize: 12
        font.family: Theme.sans

        MouseArea {
            id: extraArea
            anchors.fill: parent
            anchors.margins: -4
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.extra()
        }
    }

    Text {
        id: secondLabel
        visible: root.secondText !== ""
        anchors.right: extraLabel.visible ? extraLabel.left : (actionLabel.visible ? actionLabel.left : parent.right)
        anchors.rightMargin: extraLabel.visible || actionLabel.visible ? 14 : 0
        anchors.baseline: titleText.baseline
        text: root.secondText
        color: secondArea.containsMouse ? Theme.brandHi : Theme.dim
        font.pixelSize: 12
        font.family: Theme.sans

        MouseArea {
            id: secondArea
            anchors.fill: parent
            anchors.margins: -4
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.second()
        }
    }

    Text {
        id: actionLabel
        visible: root.actionText !== ""
        anchors.right: parent.right
        anchors.baseline: titleText.baseline
        text: root.actionText
        color: actionArea.containsMouse ? Theme.brandHi : Theme.dim
        font.pixelSize: 12
        font.family: Theme.sans

        MouseArea {
            id: actionArea
            anchors.fill: parent
            anchors.margins: -4
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.action()
        }
    }
}