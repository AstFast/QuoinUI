import QtQuick
import Quoin 1.0
import QtQuick.Controls
import QtQuick.Dialogs

/// The guest's text face, as a page of the settings view: which font the next run draws with, and
/// the import/export that gets the files there.
///
/// A font is a `.bbf` — the bitmap container the runtime reads — and importing a `.ttf`/`.otf`
/// rasterizes one on the spot, so a person does not have to run the command line first. The system
/// face is the other choice and is not a file, so it is listed but cannot be exported or deleted.
Item {
    id: root
    property var bridge: null
    signal back()

    // Rebuilt on demand rather than bound to a function call: an import rewrites the directory, and
    // a list that was read once would keep showing the files that were there before it.
    property var rows: []
    property string selectedPath: ""
    property string status: ""

    function reload() {
        rows = bridge ? bridge.fonts() : []
        if (bridge && root.selectedPath === "" && bridge.font !== "")
            root.selectedPath = bridge.font
    }

    function use(path) {
        if (!root.bridge)
            return
        root.bridge.font = path
        root.selectedPath = path
        root.status = path === "" ? qsTr("Using built-in fonts (automatic)")
                                  : qsTr("Using %1").arg(root.nameOf(path))
    }

    function nameOf(path) {
        for (var i = 0; i < root.rows.length; ++i)
            if (root.rows[i].path === path)
                return root.rows[i].name
        return path
    }

    function byteSize(bytes) {
        if (bytes <= 0)
            return "—"
        if (bytes < 1024 * 1024)
            return (bytes / 1024).toFixed(0) + " KiB"
        return (bytes / (1024 * 1024)).toFixed(1) + " MiB"
    }

    Connections {
        target: root.bridge
        function onFontsChanged() { root.reload() }
        function onFontImportStarted(count) {
            root.status = qsTr("Converting %1 font(s)…").arg(count)
        }
        function onFontImportFinished(imported, failed) {
            root.reload()
            if (imported > 0 && failed === 0)
                root.status = qsTr("Imported %1 font(s)").arg(imported)
            else if (imported > 0)
                root.status = qsTr("Imported %1; %2 unreadable").arg(imported).arg(failed)
            else
                root.status = qsTr("Nothing was imported")
        }
    }

    Component.onCompleted: root.reload()
    onVisibleChanged: if (visible) root.reload()

    property bool devFontsTest: Qt.application.arguments.indexOf("--fonts-test") >= 0

    /// `--fonts-test`: a bundle in, the files out, the bundle back in — through the same calls the
    /// page's buttons make. Needs at least one installed font, which is also what a player has.
    function runSelfTest() {
        var failures = []
        function expect(name, ok) { if (!ok) failures.push(name) }
        try {
            var dir = root.bridge.fontsDir()
            var zip = dir + "/selftest.zip"
            var fonts = root.bridge.fonts()
            var userFonts = []
            for (var i = 0; i < fonts.length; ++i)
                if (!fonts[i].builtin && fonts[i].readable)
                    userFonts.push(fonts[i].path)
            if (userFonts.length === 0) {
                // Nothing to bundle. A machine with no imported face still gets an honest answer
                // rather than a red verdict for a test that had no input.
                root.status = "FONTS-TEST skipped: no fonts installed"
                root.bridge.writeTextFile(root.bridge.dataDir + "/fonts-test-verdict.txt",
                                          "skipped: no fonts installed\n")
                Qt.quit()
                return
            }
            {
                var before = fonts.length
                expect("a bundle is written", root.bridge.exportFonts(userFonts, zip))
                expect("a font is removed", root.bridge.deleteFont(userFonts[0]))
                expect("removal reaches the list", root.bridge.fonts().length === before - 1)
                expect("the bundle unpacks", root.bridge.importFontArchive(zip) > 0)
                expect("the font is back", root.bridge.fonts().length === before)
                root.bridge.deleteFont(zip)
            }
        } catch (e) {
            failures.push("exception: " + e)
        }
        root.status = failures.length === 0 ? "FONTS-TEST ok" : "FONTS-TEST failed: " + failures.join("; ")
        root.bridge.writeTextFile(root.bridge.dataDir + "/fonts-test-verdict.txt",
                                  failures.length === 0 ? "ok\n" : "failed\n" + failures.join("\n") + "\n")
        if (failures.length > 0)
            Qt.exit(1)
        else
            Qt.quit()
    }

    Timer {
        interval: 500
        repeat: false
        running: root.devFontsTest
        onTriggered: root.runSelfTest()
    }

    FileDialog {
        id: importDialog
        title: qsTr("Import fonts")
        fileMode: FileDialog.OpenFiles
        nameFilters: [qsTr("Fonts (*.bbf *.ttf *.otf *.ttc)"), qsTr("All files (*)")]
        onAccepted: {
            var paths = []
            for (var i = 0; i < selectedFiles.length; ++i)
                paths.push(root.bridge.localFilePath(selectedFiles[i]))
            root.status = qsTr("Converting %1 font(s)…").arg(paths.length)
            root.bridge.importFonts(paths)
        }
    }

    FileDialog {
        id: importZipDialog
        title: qsTr("Import a font bundle")
        fileMode: FileDialog.OpenFile
        nameFilters: [qsTr("Font bundles (*.zip)")]
        onAccepted: {
            var count = root.bridge.importFontArchive(root.bridge.localFilePath(selectedFile))
            root.reload()
            root.status = count >= 0 ? qsTr("Imported %1 file(s) from the bundle").arg(count)
                                     : qsTr("The bundle could not be read")
        }
    }

    FileDialog {
        id: exportOneDialog
        property string source: ""
        title: qsTr("Export the font")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "bbf"
        nameFilters: [qsTr("Fonts (*.bbf)")]
        onAccepted: {
            var target = root.bridge.localFilePath(selectedFile)
            if (root.bridge.exportFont(source, target))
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
        nameFilters: [qsTr("Font bundles (*.zip)")]
        onAccepted: {
            var paths = []
            for (var i = 0; i < root.rows.length; ++i) {
                var row = root.rows[i]
                if (!row.builtin && root.checked(row.path))
                    paths.push(row.path)
            }
            if (root.bridge.exportFonts(paths, root.bridge.localFilePath(selectedFile)))
                root.status = qsTr("Exported %1 font(s)").arg(paths.length)
            else
                root.status = qsTr("Nothing was exported")
        }
    }

    // Which files the bundle export takes. A plain list of paths, so a delegate never has to be
    // held on to.
    property var picks: []
    Dialog {
        id: licenseDialog
        title: qsTr("Built-in font licenses")
        modal: true
        width: Math.min(640, root.width - 40)
        height: Math.min(500, root.height - 40)
        x: (root.width - width) / 2
        y: (root.height - height) / 2
        standardButtons: Dialog.Close
        contentItem: ScrollView {
            clip: true
            TextArea {
                readOnly: true
                selectByMouse: true
                wrapMode: TextEdit.Wrap
                font.pixelSize: 12
                text: {
                    if (!root.bridge) return ""
                    var sections = []
                    for (var locale of ["en", "zh", "ja", "ko"])
                        sections.push(root.bridge.readTextFile(":/font-licenses/" + locale + "/manifest.json") + "\n" + root.bridge.readTextFile(":/font-licenses/" + locale + "/OFL.txt"))
                    return sections.join("\n\n")
                }
            }
        }
    }

    function checked(path) {
        return root.picks.indexOf(path) >= 0
    }

    function toggle(path) {
        var next = []
        var found = false
        for (var i = 0; i < root.picks.length; ++i) {
            if (root.picks[i] === path)
                found = true
            else
                next.push(root.picks[i])
        }
        if (!found)
            next.push(path)
        root.picks = next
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
                text: qsTr("Font licenses")
                onClicked: licenseDialog.open()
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
                usable: root.picks.length > 0
                onClicked: exportDialog.open()
            }
        }

        Text {
            width: parent.width
            text: root.status !== "" ? root.status
                                     : qsTr("Pick a face, or import .bbf/.ttf")
            color: "#7f8ba0"
            font.pixelSize: 10
            font.family: Theme.mono
            elide: Text.ElideRight
        }

        // A face replaces the whole table, so a Latin-only file draws nothing for a Chinese pack's
        // characters. Saying so here is cheaper than a blank screenshot later.
        Text {
            width: parent.width
            wrapMode: Text.WordWrap
            text: qsTr("Built-in Chinese, Japanese, Korean and English fonts need no download. Custom Latin-only fonts may miss CJK characters.")
            color: Theme.mute
            font.pixelSize: 10
            font.family: Theme.sans
        }

        ListView {
            id: fontList
            width: parent.width
            height: parent.height - 108
            clip: true
            spacing: 6
            model: root.rows
            ScrollBar.vertical: ScrollBar {}

            delegate: Rectangle {
                width: fontList.width
                height: 54
                radius: 3
                color: root.selectedPath === modelData.path ? "#1d2946"
                       : (hover.containsMouse ? "#181c25" : "#10181c")
                border.color: root.selectedPath === modelData.path ? Theme.brand : Theme.line

                Text {
                    x: 12
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 280
                    text: modelData.name
                    color: modelData.readable === false ? "#6b7488" : "#d5dceb"
                    font.pixelSize: 12
                    font.family: Theme.sans
                    elide: Text.ElideRight
                }

                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 168
                    anchors.verticalCenter: parent.verticalCenter
                    width: 84
                    horizontalAlignment: Text.AlignRight
                    text: modelData.builtin ? qsTr("Built in")
                                            : (modelData.readable === false ? qsTr("Unreadable")
                                                                            : qsTr("%1 px").arg(modelData.cell))
                    color: "#5a6478"
                    font.pixelSize: 10
                    font.family: Theme.mono
                }

                MouseArea {
                    id: hover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (!modelData.builtin && modelData.readable === false) {
                            root.status = qsTr("%1 is not a font this build can read").arg(modelData.name)
                            return
                        }
                        root.use(modelData.path)
                    }
                    onPressAndHold: if (!modelData.builtin) root.toggle(modelData.path)
                }

                Rectangle {
                    anchors.right: parent.right
                    anchors.rightMargin: 78
                    anchors.verticalCenter: parent.verticalCenter
                    width: 22
                    height: 22
                    radius: 5
                    visible: !modelData.builtin
                    color: root.checked(modelData.path) ? "#2b4a86" : "transparent"
                    border.color: Theme.line2
                    Text {
                        anchors.centerIn: parent
                        text: "✓"
                        color: Theme.text
                        font.pixelSize: 11
                        visible: root.checked(modelData.path)
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.toggle(modelData.path)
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
                            if (root.bridge.deleteFont(modelData.path)) {
                                root.status = qsTr("Removed %1").arg(modelData.name)
                                root.reload()
                            }
                        }
                    }
                }

                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 108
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
                            exportOneDialog.currentFile = "file:///" + modelData.name + ".bbf"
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
