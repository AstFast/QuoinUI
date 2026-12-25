import QtQuick
import Quoin 1.0

Item {
    id: root
    property bool active: true
    visible: active && Theme.decoration !== "none" && Theme.appearance.intensity > 0
    opacity: Theme.appearance.intensity / 100
    clip: true
    // A bounded number of small shapes, with no particles, guest-frame effects or input handlers.
    Repeater {
        model: root.visible ? 22 : 0
        Rectangle {
            required property int index
            x: (index * 197 + 31) % Math.max(1, root.width - 8)
            y: index % 2 === 0 ? 8 + index % 4 * 8 : root.height - 16 - index % 5 * 7
            width: Theme.decoration === "snow" ? 3 + index % 3 : 12
            height: Theme.decoration === "snow" ? width : 1
            radius: Theme.decoration === "snow" ? width / 2 : 0
            color: Theme.decoration === "snow" ? Theme.text : Theme.brand
            SequentialAnimation on opacity {
                running: root.visible && Theme.appearance.motion
                loops: Animation.Infinite
                NumberAnimation { to: 0.15; duration: 1800 + index * 40 }
                NumberAnimation { to: 0.8; duration: 1800 + index * 40 }
            }
        }
    }
    Rectangle { visible: Theme.themeId === "christmas"; x: 0; y: 0; width: parent.width; height: 2; color: "#9e4655" }
}
