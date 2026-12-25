import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quoin 1.0

Popup {
    id: root
    objectName: "libraryGuide"
    property var bridge: null
    property bool initial: true
    property int step: 0
    property bool builtin: true
    property string folder: ""
    property string errorText: ""
    signal browse()
    signal completed()
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(720, parent ? parent.width - 48 : 720)
    height: Math.min(570, parent ? parent.height - 32 : 570)
    modal: true
    focus: true
    closePolicy: initial ? Popup.NoAutoClose : Popup.CloseOnEscape
    padding: 26
    background: Rectangle { color: Theme.side; radius: 10; border.color: Theme.line2 }
    Overlay.modal: Rectangle { color: "#c9000000" }
    onOpened: {
        step = 0
        builtin = !bridge || bridge.libraryRoot === "" || bridge.libraryRoot === bridge.defaultLibraryRoot()
        folder = bridge ? (builtin ? bridge.defaultLibraryRoot() : bridge.libraryRoot) : ""
    }
    function chooseFolder(path) { builtin = false; folder = path; errorText = "" }
    function advance() {
        errorText = bridge.libraryFolderError(folder, builtin)
        if (errorText === "") step = 1
    }
    function finish() {
        errorText = bridge.configureLibrary(folder, builtin)
        if (errorText !== "") { step = 0; return }
        root.close()
        root.completed()
    }
    contentItem: ColumnLayout {
        spacing: 14
        RowLayout {
            Layout.fillWidth: true
            Text { text: "QUOIN / SETUP"; color: Theme.brand; font.family: Theme.mono; font.pixelSize: 11; font.letterSpacing: 2 }
            Item { Layout.fillWidth: true }
            Text { text: root.step === 0 ? qsTr("01 / Library") : qsTr("02 / Appearance"); color: Theme.dim; font.pixelSize: 12 }
        }
        Text { Layout.fillWidth: true; text: root.step === 0 ? (root.initial ? qsTr("Your games. Your workspace.") : qsTr("Choose your game library")) : qsTr("Make it feel like yours."); color: Theme.text; font.pixelSize: 27; font.bold: true; wrapMode: Text.Wrap }
        Text { Layout.fillWidth: true; text: root.step === 0 ? qsTr("Choose once. Your library will be restored the next time you open Quoin. Existing games stay where they are.") : qsTr("Pick a style now. You can change colors and decorations later in Settings."); color: Theme.dim; wrapMode: Text.Wrap; font.pixelSize: 13 }
        ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth
            Column {
                width: parent.width
                spacing: 12
                Column {
                    width: parent.width
                    spacing: 12
                    visible: root.step === 0
                    Repeater {
                        model: [ { builtin: true, title: qsTr("Built-in directory"), description: qsTr("Keep the library in data/ beside this application.") },
                                 { builtin: false, title: qsTr("Choose an existing directory"), description: qsTr("Use games already on your computer or another drive. No re-import needed.") } ]
                        Rectangle {
                            required property var modelData
                            width: parent.width; height: 86; radius: 6
                            color: root.builtin === modelData.builtin ? Theme.brandSoft : Theme.card
                            border.color: root.builtin === modelData.builtin ? Theme.brand : Theme.line
                            Column {
                                x: 16; y: 15; width: parent.width - 32; spacing: 7
                                Text { text: modelData.title; color: Theme.text; font.pixelSize: 15; font.bold: true }
                                Text { width: parent.width; text: modelData.description; color: Theme.dim; font.pixelSize: 12; wrapMode: Text.Wrap }
                            }
                            activeFocusOnTab: true
                            Accessible.role: Accessible.RadioButton
                            Accessible.name: modelData.title
                            function activate() {
                                root.errorText = ""
                                if (modelData.builtin) { root.builtin = true; root.folder = root.bridge.defaultLibraryRoot() }
                                else root.browse()
                            }
                            Keys.onSpacePressed: activate()
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: parent.activate() }
                        }
                    }
                    Text { width: parent.width; text: root.folder || qsTr("No folder selected"); textFormat: Text.PlainText; color: Theme.brandHi; font.family: Theme.mono; font.pixelSize: 12; wrapMode: Text.WrapAnywhere }
                    Button { visible: !root.builtin; text: qsTr("Browse…"); onClicked: root.browse() }
                    Text { width: parent.width; text: qsTr("Changing the root does not move or delete games."); color: Theme.mute; font.pixelSize: 12; wrapMode: Text.Wrap }
                }
                AppearancePanel { width: parent.width; visible: root.step === 1; bridge: root.bridge }
            }
        }
        Text { Layout.fillWidth: true; visible: text !== ""; text: root.errorText; textFormat: Text.PlainText; color: Theme.err; wrapMode: Text.Wrap; font.pixelSize: 12 }
        RowLayout {
            Layout.fillWidth: true
            Button { visible: !root.initial || root.step === 1; text: root.step === 1 ? qsTr("Back") : qsTr("Cancel"); onClicked: root.step === 1 ? root.step = 0 : root.close() }
            Item { Layout.fillWidth: true }
            Button { highlighted: true; text: root.step === 0 ? qsTr("Continue") : qsTr("Open library"); onClicked: root.step === 0 ? root.advance() : root.finish() }
        }
    }
}
