import QtQuick
import Quoin 1.0

Rectangle {
    id: root
    property var options: []
    property int currentIndex: 0
    /// Indexes that are shown but cannot be picked — a decoder this build does not carry is still
    /// worth naming, so the choice is visible and greyed rather than absent.
    property var disabled: []
    signal changed(int index)

    function isDisabled(index) {
        return disabled.indexOf(index) >= 0
    }

    implicitWidth: row.implicitWidth + 6
    implicitHeight: 30
    radius: 3
    color: "#10181c"
    border.color: Theme.line

    Row {
        id: row
        x: 3
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2

        Repeater {
            model: root.options
            Rectangle {
                width: label.implicitWidth + 22
                height: 24
                radius: 3
                color: index === root.currentIndex ? "#254a43"
                                                       : (hover.containsMouse && !root.isDisabled(index) ? "#1b202a"
                                                                                                        : "transparent")
                Behavior on color { ColorAnimation { duration: 150 } }

                Text {
                    id: label
                    anchors.centerIn: parent
                    text: modelData
                    // The unselected label sat at #828da0 on a #12151b pill: enough to pass a
                    // contrast check on paper and not enough to read across a desk. It is a choice
                    // a person has to be able to read *before* choosing it.
                    color: root.isDisabled(index) ? "#566074"
                           : index === root.currentIndex ? "#eaf2ff" : "#aab6c9"
                    font.pixelSize: 12
                    font.family: Theme.sans
                }

                MouseArea {
                    id: hover
                    anchors.fill: parent
                    enabled: !root.isDisabled(index)
                    hoverEnabled: true
                    cursorShape: root.isDisabled(index) ? Qt.ArrowCursor : Qt.PointingHandCursor
                    onClicked: {
                        root.currentIndex = index
                        root.changed(index)
                    }
                }
            }
        }
    }
}