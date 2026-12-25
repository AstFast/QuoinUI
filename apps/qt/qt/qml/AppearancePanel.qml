import QtQuick
import QtQuick.Controls
import Quoin 1.0

QPanel {
    id: root
    property var bridge: null
    title: qsTr("Appearance")
    hint: "WORKSPACE / STYLE"
    function change(key, value) {
        if (!bridge) return
        var next = Object.assign({}, bridge.appearance)
        next[key] = value
        bridge.appearance = next
    }
    Row {
        width: parent.width
        spacing: 10
        Repeater {
            model: [ { key: "modern", name: qsTr("Modern"), detail: qsTr("Graphite · teal"), color: "#54d8cb", base: "#101619" },
                     { key: "retro", name: qsTr("Retro"), detail: qsTr("Olive · amber"), color: "#d8b56b", base: "#191c14" },
                     { key: "christmas", name: qsTr("Christmas"), detail: qsTr("Evergreen · gold"), color: "#e0b66c", base: "#101f1b" } ]
            Rectangle {
                required property var modelData
                width: (parent.width - 20) / 3
                height: 92
                radius: 6
                color: modelData.base
                border.width: Theme.themeId === modelData.key ? 2 : 1
                border.color: Theme.themeId === modelData.key ? modelData.color : Theme.line
                Rectangle { x: 12; y: 13; width: 26; height: 3; radius: 1; color: modelData.color }
                Text { x: 12; y: 28; text: modelData.name; color: "#f0eee5"; font.pixelSize: 15; font.bold: true }
                Text { x: 12; y: 56; text: modelData.detail; color: "#b6beb7"; font.pixelSize: 11 }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.change("theme", modelData.key) }
                Accessible.role: Accessible.Button
                Accessible.name: modelData.name
                activeFocusOnTab: true
                Keys.onSpacePressed: root.change("theme", modelData.key)
                Keys.onReturnPressed: root.change("theme", modelData.key)
            }
        }
    }
    QRow {
        title: qsTr("Decoration")
        description: qsTr("Workspace only; never covers the game")
        ComboBox {
            model: [qsTr("Follow theme"), qsTr("None"), qsTr("Grid"), qsTr("Snow")]
            currentIndex: Math.max(0, ["auto", "none", "grid", "snow"].indexOf(root.bridge ? root.bridge.appearance.decoration : "auto"))
            onActivated: index => root.change("decoration", ["auto", "none", "grid", "snow"][index])
        }
    }
    QRow {
        title: qsTr("Decoration strength")
        Slider { width: 175; from: 0; to: 100; value: root.bridge ? root.bridge.appearance.intensity : 35; onMoved: root.change("intensity", Math.round(value)) }
    }
    QRow {
        title: qsTr("Accent color")
        Row {
            spacing: 8
            Repeater {
                model: ["", "#54d8cb", "#d8b56b", "#df8291", "#9dacf2"]
                Rectangle {
                    required property string modelData
                    width: 25; height: 25; radius: 13
                    color: modelData || Theme.palette[9]
                    border.color: root.bridge && root.bridge.appearance.accent === modelData ? Theme.text : Theme.line
                    border.width: 2
                    Text { anchors.centerIn: parent; visible: modelData === ""; text: "A"; color: Theme.bg }
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: modelData || qsTr("Theme default")
                    Keys.onSpacePressed: root.change("accent", modelData)
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.change("accent", modelData) }
                }
            }
        }
    }
    QRow {
        title: qsTr("Animate decorations")
        description: qsTr("Off by default; stops while a game is open")
        ToggleSwitch { checked: root.bridge ? root.bridge.appearance.motion : false; onToggled: on => root.change("motion", on) }
    }
}
