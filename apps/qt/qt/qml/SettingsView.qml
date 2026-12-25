import QtQuick
import Quoin 1.0
import QtQuick.Controls

Item {
    id: root
    property var bridge: null
    property string activeRoot: ""
    /// The library folder is a setting like any other, and this is where a person goes looking for
    /// one. The page cannot open the dialog itself — that lives with the window whose FolderDialog it
    /// is — so it asks, and `Main` answers.
    signal chooseRoot()
    signal useBuiltinRoot()
    // `--lang-pending ja`: pretend the language row was just clicked, so the restart notice can be
    // photographed without a hand on the mouse.
    Component.onCompleted: {
        var index = Qt.application.arguments.indexOf("--lang-pending")
        if (index >= 0 && index + 1 < Qt.application.arguments.length && bridge)
            bridge.language = Qt.application.arguments[index + 1]
    }

    // `--wireless-test`: write what a title would see through the radio seam, so the three modes can
    // be checked from a script without a hand on the segmented controls.
    property bool devWirelessTest: Qt.application.arguments.indexOf("--wireless-test") >= 0

    Timer {
        interval: 800
        repeat: false
        running: root.devWirelessTest
        onTriggered: {
            if (root.bridge)
                root.bridge.writeTextFile(root.bridge.dataDir + "/wireless-test.txt",
                                          root.bridge.wifiGuestReport())
            Qt.quit()
        }
    }

    property bool showBanks: Qt.application.arguments.indexOf("--banks") >= 0
    property bool devBanksTest: Qt.application.arguments.indexOf("--banks-test") >= 0
    property bool showFonts: Qt.application.arguments.indexOf("--fonts") >= 0
    // `--scroll N`: start the settings list N pixels down, so a panel below the fold can be
    // photographed without a hand on the wheel.
    property int devScroll: {
        var index = Qt.application.arguments.indexOf("--scroll")
        if (index < 0 || index + 1 >= Qt.application.arguments.length)
            return 0
        var value = parseInt(Qt.application.arguments[index + 1])
        return isNaN(value) ? 0 : value
    }
    // `--font-import <file>`: the import the page's button starts, without a hand on the dialog, so
    // the conversion and the list it lands in can be photographed.
    property string devFontImport: {
        var index = Qt.application.arguments.indexOf("--font-import")
        if (index < 0 || index + 1 >= Qt.application.arguments.length)
            return ""
        return Qt.application.arguments[index + 1]
    }

    // The language codes, in the order the row lists them. `auto` is the setting as stored; the
    // catalogue it resolves to is the machine's, and the panel says which that was.
    readonly property var languageCodes: ["auto", "en", "zh_CN", "zh_TW", "ko", "ja"]
    readonly property var languageNames: [qsTr("Follow system"), "English", "简体中文", "繁體中文", "한국어", "日本語"]

    // The sentence the wireless rows print before the three-way control.
    function wifiStatusText() {
        if (!root.bridge)
            return ""
        switch (root.bridge.wifiStatus) {
        case "internal":
            return qsTr("Internal connection")
        case "connected":
            return root.bridge.wifiSsid !== "" ? qsTr("Connected to %1").arg(root.bridge.wifiSsid)
                                               : qsTr("Connected")
        default:
            return qsTr("Not connected")
        }
    }

    function btStatusText() {
        if (!root.bridge)
            return ""
        switch (root.bridge.btStatus) {
        case "internal":
            return qsTr("Internal connection")
        case "connected":
            return root.bridge.btName !== "" ? qsTr("Connected to %1").arg(root.bridge.btName)
                                             : qsTr("Connected")
        default:
            return qsTr("Not connected")
        }
    }

    function backendBuilt(name) {
        if (!root.bridge)
            return false
        var info = root.bridge.audioInfo()
        var backends = info.backends !== undefined ? info.backends : []
        for (var i = 0; i < backends.length; ++i) {
            if (backends[i].name === name)
                return backends[i].available === true
        }
        return false
    }

    function decoderLine() {
        if (!root.bridge)
            return ""
        var info = root.bridge.audioInfo()
        var line = ""
        var backends = info.backends !== undefined ? info.backends : []
        for (var i = 0; i < backends.length; ++i) {
            if (line !== "")
                line += " · "
            line += backends[i].label
        }
        return line
    }

    function bankName() {
        if (!root.bridge)
            return ""
        var banks = root.bridge.soundBanks()
        for (var i = 0; i < banks.length; ++i) {
            if (banks[i].path === root.bridge.soundBank)
                return banks[i].name
        }
        return qsTr("Built-in tone tables")
    }

    function fontName() {
        if (!root.bridge)
            return ""
        var fonts = root.bridge.fonts()
        for (var i = 0; i < fonts.length; ++i) {
            if (fonts[i].path === root.bridge.font)
                return fonts[i].name
        }
        return qsTr("System font")
    }

    function languageIndex(code) {
        var index = root.languageCodes.indexOf(code)
        return index < 0 ? 0 : index
    }

    // The bank page takes the whole view — as a *sibling* of the scrolling column, not a child of
    // it: inside the Flickable it inherited the settings page's scroll position and opened at the
    // bottom, which is exactly how it looked broken.
    SoundBankView {
        anchors.fill: parent
        visible: root.showBanks
        bridge: root.bridge
        onBack: root.showBanks = false
    }

    FontView {
        anchors.fill: parent
        visible: root.showFonts
        bridge: root.bridge
        onBack: root.showFonts = false
    }

    Timer {
        interval: 600
        repeat: false
        running: root.devFontImport !== ""
        onTriggered: if (root.bridge)
                         root.bridge.importFonts([root.devFontImport])
    }

    Flickable {
        id: settingsScroll
        anchors.fill: parent
        visible: !root.showBanks && !root.showFonts
        contentWidth: width
        contentHeight: column.height + 44
        contentY: root.devScroll
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar {}

    Column {
        id: column
        x: 22
        y: 22
        width: root.width - 44
        spacing: 16

        // First, because it is the one setting that decides whether the rest of the window shows
        // anything at all: a library pointed at the wrong folder is an empty screen with no
        // explanation, which is exactly how this setting came to be asked for.
        QPanel {
            width: parent.width
            title: qsTr("Game library")
            hint: "LIBRARY"

            QRow {
                title: qsTr("Folder")
                description: qsTr("Where the library looks for packs")
                // The chosen folder, or the build's own answer when none was chosen — never the word
                // "default", because the point of the row is to show a path.
                value: root.activeRoot || (root.bridge
                    ? (root.bridge.libraryRoot !== "" ? root.bridge.libraryRoot
                                                      : root.bridge.defaultLibraryRoot())
                    : "")

                Row {
                    spacing: 8

                    SmallButton {
                        text: qsTr("Change…")
                        onClicked: root.chooseRoot()
                    }
                    SmallButton {
                        text: qsTr("Built-in directory")
                        onClicked: root.useBuiltinRoot()
                    }
                }
            }
        }

        AppearancePanel { width: parent.width; bridge: root.bridge }

        QPanel {
            width: parent.width
            title: qsTr("Language")
            hint: "LANGUAGE"

            QRow {
                title: qsTr("Interface language")
                description: qsTr("Window text only; the log stays English")
                value: ""
                Segmented {
                    options: root.languageNames
                    currentIndex: root.languageIndex(root.bridge ? root.bridge.language : "auto")
                    onChanged: (index) => {
                        if (root.bridge)
                            root.bridge.language = root.languageCodes[index]
                    }
                }
            }

            // The notice is translated into the language that was *asked for*, not the one on screen:
            // a person who cannot read the current interface still has to be able to read this.
            Rectangle {
                visible: root.bridge && root.bridge.language !== root.bridge.startupLanguage
                width: parent.width - 30
                x: 15
                height: 44
                radius: 3
                color: Theme.cardHi
                border.color: Theme.brand

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 12
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 24
                    wrapMode: Text.WordWrap
                    text: root.bridge
                          ? root.bridge.translateIn(root.bridge.language, "SettingsView",
                                                    "Saved; restart to apply")
                          : ""
                    color: Theme.text
                    font.pixelSize: 11
                    font.family: Theme.sans
                }
            }
        }

        QPanel {
            width: parent.width
            title: qsTr("Sound")
            hint: "AUDIO"

            QRow {
                title: qsTr("Enable sound")
                description: qsTr("Takes effect on the next launch")
                ToggleSwitch {
                    checked: root.bridge ? root.bridge.soundEnabled : true
                    onToggled: (on) => {
                        if (root.bridge)
                            root.bridge.soundEnabled = on
                    }
                }
            }

            QRow {
                // The description says what the setting *does*. Whether this build carries a decoder
                // is the segment's own business: an option that cannot be picked is grey, and that is
                // the whole signal — a sentence about the build belongs in a build report, not here.
                title: qsTr("Decoder")
                description: qsTr("How game audio is decoded")
                Segmented {
                    options: [qsTr("Built-in"), "FFmpeg", "vgmstream"]
                    currentIndex: root.bridge && root.bridge.decoder === "ffmpeg" ? 1
                                  : root.bridge && root.bridge.decoder === "vgmstream" ? 2 : 0
                    disabled: {
                        var greyed = []
                        if (!root.backendBuilt("ffmpeg"))
                            greyed.push(1)
                        if (!root.backendBuilt("vgmstream"))
                            greyed.push(2)
                        return greyed
                    }
                    onChanged: (index) => {
                        if (root.bridge)
                            root.bridge.decoder = index === 1 ? "ffmpeg"
                                                : index === 2 ? "vgmstream" : "rust"
                    }
                }
            }

            QRow {
                title: qsTr("Sound bank")
                description: qsTr("Import .sf2, or bundle several into one")
                value: root.bankName()
                SmallButton {
                    text: qsTr("Manage…")
                    onClicked: root.showBanks = true
                }
            }
        }

        QPanel {
            width: parent.width
            title: qsTr("Font")
            hint: "TEXT"

            QRow {
                title: qsTr("Guest font")
                description: qsTr("Bold and large stay on the system face")
                value: root.fontName()
                SmallButton {
                    text: qsTr("Manage…")
                    onClicked: root.showFonts = true
                }
            }
        }

        QPanel {
            width: parent.width
            title: qsTr("Wireless")
            hint: "WIRELESS"

            // Each choice unfolds its own settings: what "direct" is following, what "internal"
            // is named and reachable at, and what "off" tells a title.
            QRow {
                title: qsTr("Wi-Fi")
                description: qsTr("Direct: this machine. Internal: only here. Off: no radio")
                value: root.wifiStatusText()
                Segmented {
                    options: [qsTr("Direct"), qsTr("Internal"), qsTr("Off")]
                    currentIndex: root.bridge ? root.bridge.wifiMode : 0
                    onChanged: (index) => {
                        if (root.bridge)
                            root.bridge.wifiMode = index
                    }
                }
            }

            Column {
                x: 10
                width: parent.width - 10
                spacing: 6
                visible: root.bridge && root.bridge.wifiMode === 0

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: qsTr("Chosen in the system; passed on to the game")
                    color: Theme.mute
                    font.pixelSize: 10
                    font.family: Theme.sans
                }
                SmallButton {
                    text: qsTr("Open system network settings")
                    onClicked: if (root.bridge)
                                   root.bridge.openNetworkSettings()
                }
            }

            Column {
                x: 10
                width: parent.width - 10
                spacing: 6
                visible: root.bridge && root.bridge.wifiMode === 1

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: qsTr("127.0.0.1; only this machine's instances")
                    color: Theme.mute
                    font.pixelSize: 10
                    font.family: Theme.sans
                }

                Row {
                    spacing: 8

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: qsTr("Instance name")
                        color: Theme.dim
                        font.pixelSize: 10
                        font.family: Theme.sans
                    }

                    Rectangle {
                        width: 180
                        height: 26
                        radius: 3
                        color: "#0b0d11"
                        border.color: instanceField.activeFocus ? "#3d5185" : Theme.line

                        TextInput {
                            id: instanceField
                            anchors.fill: parent
                            anchors.leftMargin: 9
                            anchors.rightMargin: 9
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.text
                            font.pixelSize: 11
                            font.family: Theme.mono
                            selectByMouse: true
                            clip: true
                            text: root.bridge ? root.bridge.instanceName : ""
                            onEditingFinished: if (root.bridge)
                                                   root.bridge.instanceName = text
                        }
                    }
                }

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: qsTr("Another instance reaches it on the same port")
                    color: Theme.mute
                    font.pixelSize: 10
                    font.family: Theme.sans
                }
            }

            Column {
                x: 10
                width: parent.width - 10
                spacing: 6
                visible: root.bridge && root.bridge.wifiMode === 2

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: qsTr("The game sees no Wi-Fi")
                    color: Theme.mute
                    font.pixelSize: 10
                    font.family: Theme.sans
                }
            }

            QRow {
                title: qsTr("Bluetooth")
                description: qsTr("Direct: paired devices. Internal: only here. Off: no radio")
                value: root.btStatusText()
                Segmented {
                    options: [qsTr("Direct"), qsTr("Internal"), qsTr("Off")]
                    currentIndex: root.bridge ? root.bridge.btMode : 0
                    onChanged: (index) => {
                        if (root.bridge)
                            root.bridge.btMode = index
                    }
                }
            }

            Column {
                x: 10
                width: parent.width - 10
                spacing: 6
                visible: root.bridge && root.bridge.btMode === 0

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: qsTr("From the system; passed on to the game")
                    color: Theme.mute
                    font.pixelSize: 10
                    font.family: Theme.sans
                }
            }

            Column {
                x: 10
                width: parent.width - 10
                spacing: 6
                visible: root.bridge && root.bridge.btMode === 1

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: qsTr("Adapter QuoinHLE; stays local")
                    color: Theme.mute
                    font.pixelSize: 10
                    font.family: Theme.sans
                }
            }

            Column {
                x: 10
                width: parent.width - 10
                spacing: 6
                visible: root.bridge && root.bridge.btMode === 2

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: qsTr("The game sees no Bluetooth")
                    color: Theme.mute
                    font.pixelSize: 10
                    font.family: Theme.sans
                }
            }
        }

        QPanel {
            width: parent.width
            title: qsTr("Startup and data")
            hint: "STARTUP"

            QRow {
                title: qsTr("Scan the library at start")
                description: qsTr("Re-reads every folder on open")
                ToggleSwitch {
                    checked: root.bridge ? root.bridge.scanOnStart : true
                    onToggled: (on) => {
                        if (root.bridge)
                            root.bridge.scanOnStart = on
                    }
                }
            }

            QRow {
                title: qsTr("Data folder")
                description: qsTr("Screenshots, saves and run files")
                SmallButton {
                    text: qsTr("Open")
                    onClicked: if (root.bridge)
                                   root.bridge.openPath(root.bridge.dataDir)
                }
            }

            QRow {
                title: qsTr("Key mapping file")
                description: qsTr("The file the key mapping page edits")
                SmallButton {
                    text: qsTr("Open")
                    onClicked: if (root.bridge)
                                   root.bridge.openPath(root.bridge.inputMapPath)
                }
            }
        }
        QPanel {
            width: parent.width
            title: "重置设置"
            hint: "RESET"
            QRow {
                title: "恢复默认设置"
                description: "保留游戏、存档和游戏库目录"
    Row {
        spacing: 8
        Button { text: qsTranslate("AppearancePanel", "Reset appearance"); onClicked: if (root.bridge) root.bridge.resetPreferences(true) }
        Button { text: qsTranslate("AppearancePanel", "Reset preferences…"); onClicked: resetDialog.open() }
    }
    Dialog {
        id: resetDialog
        title: qsTranslate("AppearancePanel", "Reset preferences?")
        modal: true
        standardButtons: Dialog.Ok | Dialog.Cancel
        Label { text: qsTranslate("AppearancePanel", "Restore default preferences. Games, saves and the library directory are kept. Restart to apply all changes."); width: 340; wrapMode: Text.Wrap }
        onAccepted: if (root.bridge) root.bridge.resetPreferences(false)
    }
            }
        }

    }

    /// A small bordered button, the same shape the key-mapping page uses for its actions.
}

    component SmallButton: Rectangle {
        id: button
        property string text: ""
        signal clicked()

        width: caption.width + 26
        height: 26
        radius: 3
        color: hover.containsMouse ? Theme.cardHi : Theme.card
        border.color: hover.containsMouse ? Theme.line2 : Theme.line

        Text {
            id: caption
            anchors.centerIn: parent
            text: button.text
            color: hover.containsMouse ? Theme.text : Theme.dim
            font.pixelSize: 11
            font.family: Theme.sans
        }
        MouseArea {
            id: hover
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: button.clicked()
        }
    }
}
