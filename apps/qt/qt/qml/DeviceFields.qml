import QtQuick
import Quoin 1.0
import QtQuick.Controls

// A device document as fields, one control per JSON type.
//
// Schema-driven on purpose: it walks whatever the document holds, so a profile that grows a field
// needs no change here — which is why this survived the merge instead of being rewritten by hand.
// The page owns the text; a field edit reports the whole document back, and that is what keeps this
// view and the JSON tab on one draft.
Item {
    id: root
    property var bridge: null
    property string text: ""
    property string source: ""        // the text `parsed` was built from
    property var parsed: ({})
    property var rows: []
    property string problem: ""

    signal edited(string document)

    onTextChanged: if (text !== source) rebuild()
    Component.onCompleted: rebuild()

    function rebuild() {
        source = text
        problem = ""
        rows = []
        parsed = ({})
        if (text === "")
            return
        try {
            parsed = JSON.parse(text)
        } catch (error) {
            problem = String(error)
            return
        }
        var built = []
        for (var section in parsed) {
            if (section === "version" || section.charAt(0) === "_")
                continue
            var body = parsed[section]
            if (body === null || typeof body !== "object")
                continue
            built.push({ kind: "section", label: section, path: [] })
            collect(built, body, [section], section)
        }
        rows = built
    }

    function collect(fields, body, path, label) {
        for (var key in body) {
            var value = body[key]
            if (value === null || value === undefined)
                continue
            if (Array.isArray(value)) {
                fields.push({ kind: "array", label: label + "." + key, path: path.concat([key]),
                              text: value.join(" · ") })
            } else if (typeof value === "object") {
                fields.push({ kind: "header", label: label + "." + key, path: [] })
                collect(fields, value, path.concat([key]), label + "." + key)
            } else {
                fields.push({
                    kind: typeof value === "boolean" ? "bool" : (typeof value === "number" ? "number" : "text"),
                    label: key,
                    path: path.concat([key]),
                    value: value
                })
            }
        }
    }

    // Writes one edited value back, keeping the section it came from. `source` moves with the text so
    // the rebuild below is not triggered by this component's own edit — a form that re-created every
    // delegate on each keystroke would drop the caret out of the field being typed in.
    function put(path, value) {
        var target = parsed
        for (var i = 0; i < path.length - 1; ++i)
            target = target[path[i]]
        if (typeof target[path[path.length - 1]] === "number")
            value = Number(value)
        target[path[path.length - 1]] = value
        var next = JSON.stringify(parsed, null, 2) + "\n"
        source = next
        edited(next)
    }

    Text {
        anchors.centerIn: parent
        width: parent.width - 40
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        visible: root.problem !== ""
        text: qsTr("This document does not read as JSON; edit it in the JSON tab")
        color: "#d4737f"
        font.pixelSize: 10
        font.family: Theme.mono
    }

    Flickable {
        anchors.fill: parent
        visible: root.problem === ""
        contentWidth: width
        contentHeight: sectionColumn.height
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar {}

        Column {
            id: sectionColumn
            width: parent.width
            spacing: 14

            Repeater {
                model: root.rows

                Item {
                    width: sectionColumn.width
                    height: modelData.kind === "section" ? 34
                          : modelData.kind === "header" ? 24 : 40

                    // A section title is the bar the panel would have drawn, without the second
                    // level of delegates a panel would need.
                    Rectangle {
                        visible: modelData.kind === "section"
                        anchors.fill: parent
                        radius: 3
                        color: "#10181c"
                        border.color: Theme.line

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.label || ""
                            color: Theme.text
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            font.family: Theme.mono
                        }
                    }

                    Text {
                        visible: modelData.kind === "header"
                        anchors.left: parent.left
                        anchors.leftMargin: 15
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 4
                        text: modelData.label
                        color: Theme.mute
                        font.pixelSize: 10
                        font.family: Theme.mono
                    }

                    Text {
                        visible: modelData.kind !== "section" && modelData.kind !== "header"
                        anchors.left: parent.left
                        anchors.leftMargin: 15
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: "#c3ccda"
                        font.pixelSize: 11
                        font.family: Theme.mono
                    }

                    Text {
                        visible: modelData.kind === "array"
                        anchors.right: parent.right
                        anchors.rightMargin: 15
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width * 0.55
                        horizontalAlignment: Text.AlignRight
                        text: modelData.text || ""
                        color: "#7f8ba0"
                        font.pixelSize: 10
                        font.family: Theme.mono
                        elide: Text.ElideRight
                    }

                    ToggleSwitch {
                        visible: modelData.kind === "bool"
                        anchors.right: parent.right
                        anchors.rightMargin: 15
                        anchors.verticalCenter: parent.verticalCenter
                        checked: modelData.kind === "bool" ? modelData.value : false
                        onToggled: (on) => root.put(modelData.path, on)
                    }

                    Rectangle {
                        visible: modelData.kind === "text" || modelData.kind === "number"
                        anchors.right: parent.right
                        anchors.rightMargin: 15
                        anchors.verticalCenter: parent.verticalCenter
                        width: 260
                        height: 26
                        radius: 3
                        color: "#0b0d11"
                        border.color: field.activeFocus ? Theme.brand : Theme.line

                        TextInput {
                            id: field
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            verticalAlignment: TextInput.AlignVCenter
                            text: modelData.value !== undefined ? modelData.value : ""
                            color: Theme.text
                            font.pixelSize: 11
                            font.family: Theme.mono
                            selectByMouse: true
                            clip: true
                            onEditingFinished: root.put(modelData.path, text)
                        }
                    }

                    Rectangle {
                        visible: modelData.kind !== "section"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 1
                        color: "#233238"
                    }
                }
            }

            Item { width: 1; height: 8 }
        }
    }
}
