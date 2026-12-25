import QtQuick
import Quoin 1.0

Rectangle {
    id: root
    property string title: ""
    property string hint: ""
    property string actionText: ""
    signal action()
    default property alias content: body.data

    width: parent ? parent.width : 0
    implicitHeight: header.height + body.implicitHeight + 21
    radius: 3
    color: Theme.card
    border.color: Theme.line

    Column {
        width: parent.width

        Item {
            id: header
            width: parent.width
            height: 44

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 15
                anchors.verticalCenter: parent.verticalCenter
                text: root.title
                color: Theme.text
                font.pixelSize: 13
                font.weight: Font.DemiBold
                font.family: Theme.sans
            }

            Text {
                id: hintLabel
                anchors.right: parent.right
                anchors.rightMargin: 15
                anchors.verticalCenter: parent.verticalCenter
                text: root.hint
                color: Theme.mute
                font.pixelSize: 10
                font.family: Theme.mono
            }

            Text {
                visible: root.actionText !== ""
                anchors.right: hintLabel.left
                anchors.rightMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                text: root.actionText
                color: actionArea.containsMouse ? Theme.brandHi : Theme.dim
                font.pixelSize: 11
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

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 1
                color: Theme.line
            }
        }

        Item {
            width: parent.width
            implicitHeight: body.implicitHeight + 21

            Column {
                id: body
                x: 15
                y: 6
                width: parent.width - 30
                spacing: 0
            }
        }
    }
}