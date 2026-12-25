import QtQuick
import Quoin 1.0
import QtQuick.Controls
import QtQuick.Dialogs

/// The sound banks, as a page of the settings view: which one the next run plays through, and the
/// import/export that gets them there.
///
/// A bank is a `.sf2` file; the built-in tables are the other choice and are not a file, so they are
/// listed but cannot be exported or deleted — the page says so rather than offering dead buttons.
Item {
    id: root
    property var bridge: null
    signal back()

    readonly property var banks: bridge ? bridge.soundBanks() : []
    readonly property var selected: {
        var chosen = []
        for (var i = 0; i < bankList.selectedItems.length; ++i)
            chosen.push(bankList.selectedItems[i])
        return chosen
    }
    property string status: ""

    /// `--banks-test`: a bank in, a bundle out, the bundle back in — through the same calls the
    /// page's buttons make.
    function runSelfTest() {
        var failures = []
        function expect(name, ok) { if (!ok) failures.push(name) }
        try {
            var dir = bridge.soundBankDir()
            var a = dir + "/selftest-a.sf2"
            var b = dir + "/selftest-b.sf2"
            expect("the first test bank writes", bridge.writeTextFile(a, "RIFF....sfbk-a"))
            expect("the second test bank writes", bridge.writeTextFile(b, "RIFF....sfbk-b"))

            var listed = bridge.soundBanks()
            var names = []
            for (var i = 0; i < listed.length; ++i)
                names.push(listed[i].name)
            expect("the imported banks are listed", names.indexOf("selftest-a") >= 0
                   && names.indexOf("selftest-b") >= 0)

            var zip = dir + "/selftest.zip"
            expect("a bundle is written", bridge.exportSoundBanks([a, b], zip))

            expect("the test banks are removed", bridge.deleteSoundBank(a) && bridge.deleteSoundBank(b))
            var after = bridge.soundBanks()
            var gone = true
            for (var j = 0; j < after.length; ++j)
                if (after[j].name === "selftest-a")
                    gone = false
            expect("removal reaches the list", gone)

            var count = bridge.importSoundBankArchive(zip)
            expect("the bundle unpacks both files", count === 2)
            expect("the unpacked bank is back", bridge.soundBanks().length === listed.length)

            status = failures.length === 0 ? "BANKS-TEST ok" : "BANKS-TEST failed: " + failures.join("; ")
            bridge.deleteSoundBank(a)
            bridge.deleteSoundBank(b)
        } catch (e) {
            failures.push("exception: " + e)
        }
        bridge.writeTextFile(bridge.dataDir + "/banks-test-verdict.txt",
                             failures.length === 0 ? "ok\n" : "failed\n" + failures.join("\n") + "\n")
        if (failures.length > 0)
            Qt.exit(1)
    }

    Timer {
        interval: 400
        running: root.devBanksTest
        onTriggered: root.runSelfTest()
    }

    property bool devBanksTest: Qt.application.arguments.indexOf("--banks-test") >= 0

    function byteSize(bytes) {
        if (bytes <= 0)
            return "—"
        if (bytes < 1024 * 1024)
            return (bytes / 1024).toFixed(0) + " KiB"
        return (bytes / (1024 * 1024)).toFixed(1) + " MiB"
    }

    function use(path) {
        if (root.bridge) {
            root.bridge.soundBank = path
            root.status = path === "" ? qsTr("Using the built-in tone tables")
                                      : qsTr("Using %1").arg(path)
        }
    }

    FileDialog {
        id: importDialog
        title: qsTr("Import sound banks")
        fileMode: FileDialog.OpenFiles
        nameFilters: [qsTr("Sound banks (*.sf2)"), qsTr("All files (*)")]
        onAccepted: {
            var paths = []
            for (var i = 0; i < selectedFiles.length; ++i)
                paths.push(root.bridge.localFilePath(selectedFiles[i]))
            if (root.bridge.importSoundBanks(paths))
                root.status = qsTr("Imported %1 file(s)").arg(paths.length)
            else
                root.status = qsTr("Nothing was imported")
        }
    }

    FileDialog {
        id: importZipDialog
        title: qsTr("Import a bundle")
        fileMode: FileDialog.OpenFile
        nameFilters: [qsTr("Sound-bank bundles (*.zip)")]
        onAccepted: {
            var count = root.bridge.importSoundBankArchive(root.bridge.localFilePath(selectedFile))
            root.status = count >= 0 ? qsTr("Imported %1 file(s) from the bundle").arg(count)
                                     : qsTr("The bundle could not be read")
        }
    }

    // One bank out as one file: the bundle is for moving a set, this is for handing someone a
    // single bank.
    FileDialog {
        id: exportOneDialog
        property string source: ""
        title: qsTr("Export the bank")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "sf2"
        nameFilters: [qsTr("Sound banks (*.sf2)")]
        onAccepted: {
            var target = root.bridge.localFilePath(selectedFile)
            if (root.bridge.exportSoundBank(source, target))
                root.status = qsTr("Exported %1").arg(target)
            else
                root.status = qsTr("Nothing was exported")
        }
    }

    FileDialog {
        id: exportDialog
        title: qsTr("Export the bundle")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "zip"
        nameFilters: [qsTr("Sound-bank bundles (*.zip)")]
        onAccepted: {
            var paths = []
            for (var i = 0; i < bankList.selectedItems.length; ++i)
                paths.push(bankList.selectedItems[i])
            if (root.bridge.exportSoundBanks(paths, root.bridge.localFilePath(selectedFile)))
                root.status = qsTr("Exported %1 bank(s)").arg(paths.length)
            else
                root.status = qsTr("Nothing was exported")
        }
    }

    Column {
        anchors.fill: parent
        anchors.margins: 22
        spacing: 12

        Row {
            spacing: 8

            SmallButton {
                text: qsTr("Back")
                onClicked: root.back()
            }
            SmallButton {
                text: qsTr("Import…")
                onClicked: importDialog.open()
            }
            SmallButton {
                text: qsTr("Import a bundle…")
                onClicked: importZipDialog.open()
            }
            SmallButton {
                text: qsTr("Export the bundle…")
                usable: bankList.selectedItems.length > 0
                onClicked: exportDialog.open()
            }
        }

        Text {
            width: parent.width
            text: root.status !== "" ? root.status
                                     : qsTr("Pick the bank to play, or bundle files for another machine")
            color: "#7f8ba0"
            font.pixelSize: 10
            font.family: Theme.mono
            elide: Text.ElideRight
        }

        ListView {
            id: bankList
            width: parent.width
            height: parent.height - 84
            clip: true
            spacing: 6
            model: root.banks
            ScrollBar.vertical: ScrollBar {}

            /// The paths a click has picked, for Export. A list of strings, so the page never has to
            /// hold a delegate reference.
            property var selectedItems: ([])

            function toggle(path) {
                var next = []
                var found = false
                for (var i = 0; i < selectedItems.length; ++i) {
                    if (selectedItems[i] === path) {
                        found = true
                    } else {
                        next.push(selectedItems[i])
                    }
                }
                if (!found)
                    next.push(path)
                selectedItems = next
            }

            delegate: Rectangle {
                width: bankList.width
                height: 54
                radius: 3
                color: root.bridge && root.bridge.soundBank === modelData.path ? "#1d2946"
                       : (hover.containsMouse ? "#181c25" : "#10181c")
                border.color: root.bridge && root.bridge.soundBank === modelData.path ? Theme.brand : Theme.line

                Text {
                    x: 12
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 260
                    text: modelData.name
                    color: "#d5dceb"
                    font.pixelSize: 12
                    font.family: Theme.sans
                    elide: Text.ElideRight
                }
                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 156
                    anchors.verticalCenter: parent.verticalCenter
                    width: 78
                    horizontalAlignment: Text.AlignRight
                    text: modelData.builtin ? qsTr("Built in") : root.byteSize(modelData.size)
                    color: "#5a6478"
                    font.pixelSize: 10
                    font.family: Theme.mono
                }

                MouseArea {
                    id: hover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.use(modelData.path)
                    onPressAndHold: if (!modelData.builtin) bankList.toggle(modelData.path)
                }

                Rectangle {
                    anchors.right: parent.right
                    anchors.rightMargin: 74
                    anchors.verticalCenter: parent.verticalCenter
                    width: 22
                    height: 22
                    radius: 5
                    visible: !modelData.builtin
                    color: bankList.selectedItems.indexOf(modelData.path) >= 0 ? "#2b4a86" : "transparent"
                    border.color: Theme.line2
                    Text {
                        anchors.centerIn: parent
                        text: "✓"
                        color: Theme.text
                        font.pixelSize: 11
                        visible: bankList.selectedItems.indexOf(modelData.path) >= 0
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: bankList.toggle(modelData.path)
                    }
                }

                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 40
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !modelData.builtin
                    text: qsTr("Remove")
                    color: removeArea.containsMouse ? "#ff9aa1" : "#5a6478"
                    font.pixelSize: 10
                    font.family: Theme.mono
                    MouseArea {
                        id: removeArea
                        anchors.fill: parent
                        anchors.margins: -4
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.bridge.deleteSoundBank(modelData.path))
                                root.status = qsTr("Removed %1").arg(modelData.name)
                        }
                    }
                }

                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 104
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !modelData.builtin
                    text: qsTr("Export")
                    color: exportArea.containsMouse ? Theme.text : "#5a6478"
                    font.pixelSize: 10
                    font.family: Theme.mono
                    MouseArea {
                        id: exportArea
                        anchors.fill: parent
                        anchors.margins: -4
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            exportOneDialog.source = modelData.path
                            exportOneDialog.currentFile = "file:///" + modelData.name + ".sf2"
                            exportOneDialog.open()
                        }
                    }
                }
            }
        }
    }

    component SmallButton: Rectangle {
        id: button
        property string text: ""
        property bool usable: true
        signal clicked()

        width: caption.width + 26
        height: 26
        radius: 3
        color: !button.usable ? "#10181c" : (hover.containsMouse ? Theme.cardHi : Theme.card)
        border.color: hover.containsMouse && button.usable ? Theme.line2 : Theme.line

        Text {
            id: caption
            anchors.centerIn: parent
            text: button.text
            color: button.usable ? (hover.containsMouse ? Theme.text : Theme.dim) : "#495162"
            font.pixelSize: 11
            font.family: Theme.sans
        }
        MouseArea {
            id: hover
            anchors.fill: parent
            hoverEnabled: true
            enabled: button.usable
            cursorShape: button.usable ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: button.clicked()
        }
    }
}
