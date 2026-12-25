import QtQuick
import Quoin 1.0

Item {
    id: root
    property string title: ""
    property string description: ""
    /// A read-only value — a version, a path — right-aligned and **elided**: a path that runs to the
    /// panel edge pushes the row's own layout out with it, which is what a wide window hid and a
    /// narrow one showed.
    property string value: ""
    default property alias control: controls.data

    width: parent ? parent.width : 0

    /// What the value column may take: at most half the row, and never so much that the label has
    /// nothing left. `controls` keeps its intrinsic width, because a switch is a fixed thing.
    // The value and the control sit in one right-hand group: a row that both says what is chosen
    // and offers the way to change it is one row, not two.
    readonly property real valueRoom: root.value !== ""
        ? Math.max(90, Math.min(root.width * 0.42, root.width - 280))
        : 0
    readonly property real labelRoom: Math.max(160, root.width - rightSide.width - 24)

    implicitHeight: Math.max(label.implicitHeight, rightSide.implicitHeight) + 22

    Column {
        id: label
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: root.labelRoom
        spacing: 2

        Text {
            width: parent.width
            text: root.title
            color: Theme.text
            font.pixelSize: 13
            font.weight: Font.Medium
            font.family: Theme.sans
            elide: Text.ElideRight
        }

        Text {
            width: parent.width
            text: root.description
            color: Theme.mute
            font.pixelSize: 11
            font.family: Theme.sans
            wrapMode: Text.WordWrap
            lineHeight: 1.45
            visible: root.description !== ""
        }
    }

    Row {
        id: rightSide
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: 14

        Text {
            id: valueText
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(root.valueRoom, implicitWidth)
            horizontalAlignment: Text.AlignRight
            text: root.value
            color: Theme.dim
            font.pixelSize: 12
            font.family: Theme.mono
            elide: Text.ElideMiddle
            visible: root.value !== ""
        }

        Row {
            id: controls
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6
        }
    }

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 1
        color: Theme.rowLine
    }
}
