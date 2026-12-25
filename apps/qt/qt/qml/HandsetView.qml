import QtQuick
import Quoin 1.0
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs

// Which handset this window plays as.
//
// The page owns three different things and keeps them apart on purpose:
//   * the list of profiles — what the machine *can* be (built-in, shipped beside the sources, or the
//     player's own files);
//   * the selected profile's facts — what that machine answers when a pack asks (screen, depth,
//     fonts, encoding, identity);
//   * the firmware the run answers as — generation and operator, preset from the profile's own file
//     name and overridable, because the profile describes a handset and the firmware describes what
//     the carrier shipped on it.
Item {
    id: root
    property var bridge: null

    property var profiles: []
    property string selectedPath: ""
    property string filter: ""
    property string source: "all"          // all | builtin | shipped | own

    // Paid-content authorization: the files on offer and the one this window answers from. The
    // decision itself lives in the core; this page only says which file and shows what it says.
    property var authProfiles: []

    property string document: ""           // the selected profile as the core wrote it
    property var facts: ({})
    property string factsError: ""

    property bool editing: false
    property string draft: ""
    property string verdict: ""
    property string status: ""

    // The detail panel scrolls only when the facts plus the firmware block run past the fold. The
    // two fades read the scrollbar's own geometry, so they follow a resize or a font change without
    // a second source of truth about "is there more".
    readonly property real scrollSpan: detailScroll.ScrollBar.vertical.size
    readonly property real scrollPos: detailScroll.ScrollBar.vertical.position
    readonly property bool scrollable: scrollSpan > 0 && scrollSpan < 0.999
    readonly property bool moreBelow: scrollable && (scrollPos + scrollSpan) < 0.995
    readonly property bool moreAbove: scrollable && scrollPos > 0.005

    // The page opens with the list focused: arrow keys are the reason a person comes here twice.
    onVisibleChanged: if (visible && !root.editing)
                          list.forceActiveFocus()
    // Closing the editor puts the keyboard back where it was: in the list.
    onEditingChanged: if (!root.editing)
                          list.forceActiveFocus()
    onBridgeChanged: if (bridge) Qt.callLater(root.reload)

    readonly property var sourceFilters: [
        { key: "all", label: qsTr("All") },
        { key: "builtin", label: qsTr("Built-in") },
        { key: "shipped", label: qsTr("Shipped") },
        { key: "own", label: qsTr("Mine") }
    ]

    signal requestDocumentEditor(string path)

    Component.onCompleted: {
        root.reload()
        if (root.selectedPath === "" && root.profiles.length > 0)
            root.selectedPath = root.profiles[0].path
        root.loadFacts()
    }

    Connections {
        target: root.bridge
        function onSettingsChanged() { root.reload() }
    }

    // ---- data ---------------------------------------------------------------------------------

    function reload() {
        if (!root.bridge) {
            return
        }
        // `deviceProfiles()` hands out a fresh list; the selection is kept by path, not by index,
        // because the list order is the file system's and a save can move a file within it.
        root.profiles = root.bridge.deviceProfiles()
        if (root.selectedPath !== "") {
            var found = false
            for (var i = 0; i < root.profiles.length; ++i)
                if (root.profiles[i].path === root.selectedPath)
                    found = true
            if (!found)
                root.selectedPath = root.bridge.deviceFile
        }
        if (root.selectedPath === "" && root.bridge.deviceFile !== "")
            root.selectedPath = root.bridge.deviceFile
        root.loadFacts()
        root.authProfiles = root.bridge.authProfiles()
        // A profile deleted from the folder would fail the next launch with the reader's message,
        // and the combo would show "none" while the setting still named a dead path. Clearing it is
        // the same answer the picker already gives.
        if (root.bridge.authProfile !== "" && root.authEntry() === null)
            root.bridge.authProfile = ""
    }

    function loadFacts() {
        if (!root.bridge) {
            root.facts = ({})
            return
        }
        root.document = root.bridge.deviceProfileText(root.selectedPath)
        try {
            root.facts = JSON.parse(root.document)
            root.factsError = root.facts.error ? String(root.facts.error) : ""
        } catch (error) {
            root.facts = ({})
            root.factsError = String(error)
        }
    }

    function entries() {
        var out = []
        for (var i = 0; i < root.profiles.length; ++i) {
            var entry = root.profiles[i]
            if (!root.matches(entry))
                continue
            out.push(entry)
        }
        return out
    }

    function matches(entry) {
        if (root.source === "builtin" && !entry.builtin)
            return false
        if (root.source === "shipped" && (entry.builtin || entry.own))
            return false
        if (root.source === "own" && entry.own !== true)
            return false
        if (root.filter === "")
            return true
        var needle = root.filter.toLowerCase()
        var name = String(entry.name || "").toLowerCase()
        var model = String(entry.model || "").toLowerCase()
        return name.indexOf(needle) >= 0 || model.indexOf(needle) >= 0
    }

    function selectedEntry() {
        for (var i = 0; i < root.profiles.length; ++i)
            if (root.profiles[i].path === root.selectedPath)
                return root.profiles[i]
        return null
    }

    function sourceTag(entry) {
        if (entry.builtin)
            return qsTr("Built-in")
        return entry.own ? qsTr("Mine") : qsTr("Shipped")
    }

    function presetHint(path) {
        var base = String(path || "").split("/").pop().toLowerCase()
        if (base.indexOf("kddi-") === 0)
            return qsTr("KDDI · 3.1.2")
        if (base.indexOf("ktf-") === 0)
            return qsTr("KTF · 1.2.3")
        return ""
    }

    function section(name) {
        var body = root.facts ? root.facts[name] : null
        return body && typeof body === "object" ? body : ({})
    }

    function factRows() {
        var screen = root.section("screen")
        var text = root.section("text")
        var identity = root.section("identity")
        var rows = []
        rows.push({ label: qsTr("Screen"),
                    value: (screen.width && screen.height)
                           ? screen.width + "×" + screen.height : "—" })
        rows.push({ label: qsTr("Colour depth"),
                    value: screen.color_depth ? screen.color_depth + " bpp" : "—" })
        rows.push({ label: qsTr("Fonts"),
                    value: (text.font_normal || text.font_large)
                           ? (text.font_normal || "—") + " / " + (text.font_large || "—") + " px" : "—" })
        rows.push({ label: qsTr("Text encoding"),
                    value: text.encoding ? "0x" + Number(text.encoding).toString(16) : "—" })
        rows.push({ label: qsTr("Model"), value: identity.model_name || "—" })
        rows.push({ label: qsTr("Maker"), value: identity.manufacturer || "—" })
        rows.push({ label: qsTr("Chip"), value: identity.chip_id || "—" })
        rows.push({ label: qsTr("Subscriber"), value: identity.subscriber_number || "—" })
        return rows
    }

    // ---- actions ------------------------------------------------------------------------------

    function select(path) {
        root.selectedPath = path
        root.status = ""
        root.loadFacts()
    }

    // Arrow keys walk the *visible* rows, not the profile array: the filter is what the person is
    // looking at, and stepping onto a row the filter hid would move the selection somewhere the eye
    // cannot follow.
    function stepSelection(delta) {
        var items = root.entries()
        if (items.length === 0)
            return
        var at = -1
        for (var i = 0; i < items.length; ++i)
            if (items[i].path === root.selectedPath)
                at = i
        if (at < 0)
            at = delta > 0 ? -1 : items.length
        var next = Math.max(0, Math.min(items.length - 1, at + delta))
        root.select(items[next].path)
        list.positionViewAtIndex(next, ListView.Contain)
    }

    function selectIndex(index) {
        var items = root.entries()
        if (items.length === 0)
            return
        var at = Math.max(0, Math.min(items.length - 1, index))
        root.select(items[at].path)
        list.positionViewAtIndex(at, ListView.Contain)
    }

    function pageRows() {
        // 52 px row + 2 px spacing; one row of overlap keeps the eye oriented across a page jump.
        return Math.max(1, Math.floor(list.height / 54) - 1)
    }

    // ---- authorization ------------------------------------------------------------------------

    // The combo's list is the empty choice plus every file the bridge found, in the order the file
    // system gives. `valueRole` makes the selection a path, so a renamed file cannot look chosen.
    function authChoices() {
        var out = [{ name: qsTr("None (reference behaviour)"), path: "" }]
        for (var i = 0; i < root.authProfiles.length; ++i)
            out.push({ name: root.authProfiles[i].name, path: root.authProfiles[i].path })
        return out
    }

    function authEntry() {
        var path = root.bridge ? root.bridge.authProfile : ""
        for (var i = 0; i < root.authProfiles.length; ++i)
            if (root.authProfiles[i].path === path)
                return root.authProfiles[i]
        return null
    }

    function authSummary() {
        var entry = root.authEntry()
        if (!root.bridge || root.bridge.authProfile === "")
            return qsTr("No profile: paid content is refused, as without a subscription")
        if (!entry)
            return qsTr("This profile is no longer on disk")
        if (entry.ok !== true)
            return String(entry.error || "")
        var apps = entry.apps
        var count = apps && apps.length !== undefined ? apps.length : 0
        return qsTr("%1 · default %2 · %3 titles")
                .arg(String(entry.subscriber || "—"))
                .arg(String(entry.default))
                .arg(count)
    }

    function authSummaryIsError() {
        if (!root.bridge || root.bridge.authProfile === "")
            return false
        var entry = root.authEntry()
        return !entry || entry.ok !== true
    }

    function beginAuthEdit(path) {
        if (!root.bridge)
            return
        root.draft = path === "" ? root.bridge.authTemplate() : root.bridge.readTextFile(path)
        root.editingKind = "auth"
        root.editorTab = 1
        root.editingPath = path
        root.verdict = ""
        root.editing = true
    }

    function removeAuth(path) {
        if (!root.bridge || path === "" || !root.bridge.deleteAuthProfile(path))
            return
        root.reload()
        root.status = qsTr("Deleted %1").arg(String(path).split("/").pop())
    }

    // The regression harness that used to live on the removed device page: it walks the shipped
    // profiles, edits a field through the form, and insists the core accepts the result. Same flag,
    // same verdict file, so whatever ran it before still does.
    property bool devDeviceTest: Qt.application.arguments.indexOf("--device-test") >= 0

    function runSelfTest() {
        var failures = []
        function expect(name, ok) { if (!ok) failures.push(name) }
        try {
            var shipped = ""
            for (var i = 0; i < root.profiles.length; ++i) {
                if (!root.profiles[i].builtin && !root.profiles[i].own) {
                    shipped = root.profiles[i].path
                    break
                }
            }
            expect("a shipped profile is on offer", shipped !== "")
            root.select(shipped)
            expect("the document parsed", root.facts && root.facts.identity !== undefined)
            expect("the chip of the file survived", root.facts.identity && root.facts.identity.chip_id !== undefined)

            // Through the form, not around it: the field list is what the merge had to keep working.
            root.beginEdit(shipped)
            expect("the editor opened", root.editing)
            deviceForm.put(["identity", "chip_id"], "MSM7500-TEST")
            expect("an edit reaches the document", String(root.draft).indexOf("MSM7500-TEST") >= 0)
            var text = root.draft
            root.editing = false

            expect("the core accepts the edited document", root.bridge.deviceCheck(text) === "")

            var target = root.bridge.devicesDir() + "/selftest.json"
            expect("the file writes", root.bridge.saveDeviceFile(target, text))
            var back = JSON.parse(root.bridge.deviceProfileText(target))
            expect("the saved file reads back the edit", back.identity.chip_id === "MSM7500-TEST")

            // a broken document is refused rather than written over a good one
            var broken = JSON.parse(text)
            broken.version = "9.0"
            expect("the core refuses an unknown format version",
                   root.bridge.deviceCheck(JSON.stringify(broken)) !== "")

            root.status = failures.length === 0 ? "DEVICE-TEST ok" : "DEVICE-TEST failed: " + failures.join("; ")
        } catch (e) {
            root.status = "DEVICE-TEST failed: exception " + e
            Qt.exit(1)
            return
        }
        root.bridge.writeTextFile(root.bridge.dataDir + "/device-test-verdict.txt",
                                  failures.length === 0 ? "ok\n" : "failed\n" + failures.join("\n") + "\n")
        if (failures.length > 0)
            Qt.exit(1)
    }

    Timer {
        interval: 400
        running: root.devDeviceTest
        onTriggered: root.runSelfTest()
    }

    function useSelected() {
        if (!root.bridge || root.selectedPath === root.bridge.deviceFile)
            return
        root.bridge.deviceFile = root.selectedPath
        if (root.bridge.deviceFile !== root.selectedPath) {
            root.status = qsTr("Invalid device profile")
            return
        }
        root.status = qsTr("This window now plays as %1").arg(root.bridge.deviceTitle(root.selectedPath))
    }

    function applyPreset() {
        if (!root.bridge)
            return
        root.bridge.setDeviceFile(root.selectedPath)
        root.status = qsTr("Firmware preset applied: %1 / %2")
                .arg(root.bridge.platformName).arg(root.bridge.carrierName)
    }

    function beginEdit(path) {
        if (!root.bridge)
            return
        root.draft = path === "" ? root.bridge.deviceProfileText("") : root.bridge.readTextFile(path)
        if (root.draft === "")
            root.draft = "{\n  \"version\": \"1.0\",\n  \"screen\": { \"width\": 240, \"height\": 320 },\n  \"identity\": { \"model_name\": \"Custom\" }\n}"
        root.editingKind = "device"
        root.editorTab = 0
        root.editingPath = path
        root.verdict = ""
        root.editing = true
    }

    function saveDraft() {
        if (!root.bridge)
            return
        if (root.editingKind === "auth") {
            var authPath = root.editingPath
            var created = authPath === ""
            if (created)
                authPath = root.bridge.newAuthPath("auth")
            root.verdict = root.bridge.authCheck(root.draft)
            if (root.verdict !== "")
                return
            if (!root.bridge.saveAuthProfile(authPath, root.draft)) {
                root.verdict = qsTr("Could not write the file")
                return
            }
            root.editing = false
            // A profile written from here is a profile somebody wants to use; an edit to one that
            // was already on disk does not change this window's answer behind their back.
            if (created)
                root.bridge.authProfile = authPath
            root.reload()
            root.status = created
                    ? qsTr("This window now authorizes from %1").arg(authPath.split("/").pop())
                    : qsTr("Saved %1").arg(authPath.split("/").pop())
            return
        }
        var path = root.editingPath
        if (path === "" || path.indexOf(root.bridge.devicesDir() + "/") !== 0)
            path = root.bridge.newDevicePath(path === "" ? "device" : String(path).split("/").pop().replace(/\.json$/i, ""))
        root.verdict = root.bridge.deviceCheck(root.draft)
        if (root.verdict !== "")
            return
        if (!root.bridge.saveDeviceFile(path, root.draft)) {
            root.verdict = qsTr("Could not write the file")
            return
        }
        root.editing = false
        if (root.editingPath !== path && root.bridge.deviceFile === root.editingPath && root.editingPath !== "")
            root.bridge.deviceFile = path
        root.reload()
        root.select(path)
        root.status = qsTr("Saved %1").arg(path.split("/").pop())
    }

    function duplicate(path) {
        if (!root.bridge)
            return
        var text = root.bridge.readTextFile(path)
        var stem = String(path).split("/").pop().replace(/\.json$/i, "") + "-copy"
        var target = root.bridge.newDevicePath(stem)
        if (root.bridge.saveDeviceFile(target, text)) {
            root.reload()
            root.select(target)
            root.status = qsTr("Copied to %1").arg(target.split("/").pop())
        }
    }

    function remove(path) {
        if (!root.bridge || !root.bridge.deleteDeviceFile(path))
            return
        if (root.bridge.deviceFile === path)
            root.bridge.deviceFile = ""
        root.reload()
        root.status = qsTr("Deleted %1").arg(path.split("/").pop())
    }

    function importProfile(path) {
        if (!root.bridge || !path)
            return
        var text = root.bridge.readTextFile(path)
        var problem = root.bridge.deviceCheck(text)
        if (problem !== "") {
            root.draft = text
            root.editingPath = ""
            root.verdict = problem
            root.editing = true
            return
        }
        var stem = String(path).split(/[\\/]/).pop().replace(/\.json$/i, "")
        var target = root.bridge.newDevicePath(stem)
        if (root.bridge.saveDeviceFile(target, text)) {
            root.reload()
            root.select(target)
            root.status = qsTr("Imported %1").arg(target.split("/").pop())
        }
    }

    // Which document the overlay is editing. The two share the editor because they share the one
    // promise it makes: nothing is written until the core's own reader accepts it.
    property string editingKind: "device"
    // 0 = fields, 1 = the raw JSON. The page opens a device on the fields and an authorization file
    // on the text, because the latter has no field view.
    property int editorTab: 0
    property string editingPath: ""

    FileDialog {
        id: importDialog
        title: qsTr("Import a handset profile")
        nameFilters: [qsTr("Handset profiles (*.json)")]
        onAccepted: root.importProfile(root.bridge.localFilePath(selectedFile))
    }

    // ---- layout -------------------------------------------------------------------------------

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 22
        anchors.rightMargin: 22
        anchors.topMargin: 18
        anchors.bottomMargin: 16
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            ColumnLayout {
                spacing: 2
                Text {
                    text: qsTr("Handset")
                    color: Theme.text
                    font.pixelSize: 18
                    font.weight: Font.DemiBold
                    font.family: Theme.sans
                }
                Text {
                    text: qsTr("Screen, fonts and private classes from the profile; firmware from generation and carrier")
                    color: Theme.mute
                    font.pixelSize: 10
                    font.family: Theme.sans
                    elide: Text.ElideRight
                    Layout.maximumWidth: 620
                }
            }

            Item { Layout.fillWidth: true }

            ColumnLayout {
                spacing: 2
                Text {
                    text: root.bridge ? root.bridge.deviceTitle(root.bridge.deviceFile)
                                      : qsTr("Built-in handset")
                    color: "#c3cad6"
                    font.pixelSize: 12
                    font.family: Theme.sans
                    horizontalAlignment: Text.AlignRight
                    Layout.alignment: Qt.AlignRight
                    elide: Text.ElideRight
                    Layout.maximumWidth: 260
                }
                Text {
                    text: root.bridge ? root.bridge.deviceSummary(root.bridge.deviceFile) : ""
                    color: Theme.mute
                    font.pixelSize: 10
                    font.family: Theme.mono
                    horizontalAlignment: Text.AlignRight
                    Layout.alignment: Qt.AlignRight
                }
            }
        }

        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.line }

        // Two lanes, anchored rather than laid out: a RowLayout lets a child's implicit width win
        // over the space that is actually there, and at the window's minimum size that pushed the
        // detail panel past the right edge. Anchors cannot overflow.
        Item {
            id: bodyRow
            Layout.fillWidth: true
            Layout.fillHeight: true
            // Shrinkable: a child's implicit height (the panel's scrolling content) would otherwise
            // be the body's minimum and push the footer past the window's bottom at 600 px.
            implicitHeight: 0
            Layout.minimumHeight: 0
            Layout.preferredHeight: 0

            // ---- the list ----------------------------------------------------------------
            ColumnLayout {
                id: listLane
                // 340 px when there is room, never more than 42% of the page, never below 240.
                readonly property int lane: Math.min(340, Math.max(240, Math.round(root.width * 0.42)))
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: lane
                spacing: 8

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 30
                    radius: 3
                    color: "#0a0c11"
                    border.color: search.activeFocus ? "#355be0" : Theme.line

                    TextInput {
                        id: search
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        verticalAlignment: TextInput.AlignVCenter
                        color: "#c9d3e2"
                        selectionColor: "#2a3f6d"
                        font.pixelSize: 11
                        font.family: Theme.sans
                        clip: true
                        text: root.filter
                        onTextChanged: root.filter = text
                        // Typing narrows the list; the next key a person presses is usually "down".
                        Keys.onDownPressed: {
                            event.accepted = true
                            list.forceActiveFocus()
                            root.stepSelection(1)
                        }
                        Keys.onUpPressed: {
                            event.accepted = true
                            list.forceActiveFocus()
                            root.stepSelection(-1)
                        }
                        Keys.onEscapePressed: {
                            event.accepted = true
                            search.text = ""
                            list.forceActiveFocus()
                        }
                    }
                    Text {
                        anchors.left: search.left
                        anchors.verticalCenter: parent.verticalCenter
                        visible: search.text === "" && !search.activeFocus
                        text: qsTr("Search a model or a file name")
                        color: "#4b5566"
                        font.pixelSize: 11
                        font.family: Theme.sans
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.IBeamCursor
                        onClicked: search.forceActiveFocus()
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    Repeater {
                        model: root.sourceFilters
                        delegate: Rectangle {
                            required property var modelData
                            implicitWidth: chip.implicitWidth + 18
                            implicitHeight: 22
                            radius: 3
                            color: root.source === modelData.key ? "#1b2a4a" : "#10141c"
                            border.color: root.source === modelData.key ? "#355be0" : Theme.line
                            Text {
                                id: chip
                                anchors.centerIn: parent
                                text: modelData.label
                                color: root.source === modelData.key ? "#c9d6ff" : Theme.dim
                                font.pixelSize: 9
                                font.family: Theme.sans
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.source = modelData.key
                            }
                        }
                    }
                }

                Rectangle {
                    id: listFrame
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 3
                    color: "#0b0e14"
                    border.color: list.activeFocus ? "#355be0" : Theme.line

                    ListView {
                        id: list
                        anchors.fill: parent
                        anchors.margins: 4
                        clip: true
                        spacing: 2
                        boundsBehavior: Flickable.StopAtBounds
                        activeFocusOnTab: true
                        // The native navigation moves `currentIndex`, which nothing here reads, and it
                        // accepts the arrow keys before the handlers below see them. One owner of the
                        // selection is enough.
                        keyNavigationEnabled: false
                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                        model: root.entries()

                        Keys.onPressed: (event) => {
                            switch (event.key) {
                            case Qt.Key_Down:
                                event.accepted = true
                                root.stepSelection(1)
                                break
                            case Qt.Key_Up:
                                event.accepted = true
                                root.stepSelection(-1)
                                break
                            case Qt.Key_PageDown:
                                event.accepted = true
                                root.stepSelection(root.pageRows())
                                break
                            case Qt.Key_PageUp:
                                event.accepted = true
                                root.stepSelection(-root.pageRows())
                                break
                            case Qt.Key_Home:
                                event.accepted = true
                                root.selectIndex(0)
                                break
                            case Qt.Key_End:
                                event.accepted = true
                                root.selectIndex(root.entries().length - 1)
                                break
                            case Qt.Key_Return:
                            case Qt.Key_Enter:
                                // Activating the row is the page's primary verb; the same button still
                                // has to be clicked for the rest, because those change what is stored.
                                event.accepted = true
                                root.useSelected()
                                break
                            }
                        }

                        delegate: Rectangle {
                            required property var modelData
                            width: ListView.view.width
                            height: 52
                            radius: 3
                            color: mouse.containsMouse ? "#141a24"
                                 : (modelData.path === root.selectedPath ? "#111722" : "transparent")
                            border.color: modelData.path === root.selectedPath ? Theme.line2 : "transparent"

                            // Boundaries: a name is elided against the width it actually has, so a
                            // long profile name shortens instead of pushing the facts off the row.
                            Column {
                                anchors.left: parent.left
                                anchors.leftMargin: 10
                                anchors.right: parent.right
                                anchors.rightMargin: 74
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 2
                                Row {
                                    width: parent.width
                                    spacing: 6
                                    Text {
                                        width: Math.max(40, parent.width - tag.width - 10)
                                        text: (modelData.name && modelData.name.length > 0)
                                              ? modelData.name : qsTr("Built-in handset")
                                        color: "#d5dbe6"
                                        font.pixelSize: 12
                                        font.family: Theme.sans
                                        elide: Text.ElideRight
                                    }
                                    Rectangle {
                                        id: tag
                                        width: tagText.implicitWidth + 10
                                        height: 14
                                        radius: 3
                                        color: "#151a23"
                                        border.color: Theme.line
                                        Text {
                                            id: tagText
                                            anchors.centerIn: parent
                                            text: root.sourceTag(modelData)
                                            color: Theme.dim
                                            font.pixelSize: 8
                                            font.family: Theme.mono
                                        }
                                    }
                                }
                                Text {
                                    width: parent.width
                                    text: (modelData.model ? modelData.model : qsTr("No model name"))
                                          + (root.presetHint(modelData.path) !== ""
                                             ? " · " + root.presetHint(modelData.path) : "")
                                    color: Theme.mute
                                    font.pixelSize: 9
                                    font.family: Theme.mono
                                    elide: Text.ElideRight
                                }
                            }

                            Text {
                                anchors.right: parent.right
                                anchors.rightMargin: 10
                                anchors.verticalCenter: parent.verticalCenter
                                text: (modelData.width > 0 && modelData.height > 0)
                                      ? modelData.width + "×" + modelData.height : ""
                                color: Theme.mute
                                font.pixelSize: 10
                                font.family: Theme.mono
                            }

                            MouseArea {
                                id: mouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.select(modelData.path)
                                    list.forceActiveFocus()
                                }
                            }
                        }
                    }

                    Text {
                        anchors.centerIn: parent
                        width: parent.width - 40
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        visible: list.count === 0
                        text: root.profiles.length === 0 ? qsTr("No handset profiles are visible")
                                                         : qsTr("No profile matches this filter")
                        color: "#4b5566"
                        font.pixelSize: 11
                        font.family: Theme.sans
                    }
                }
            }

            // ---- the selected profile ----------------------------------------------------
            Rectangle {
                id: detailPanel
                anchors.left: listLane.right
                anchors.leftMargin: 14
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                implicitHeight: 0
                radius: 3
                color: "#0b0e14"
                border.color: Theme.line

                // The editor is not a section that scrolls into view: it takes the panel, because a
                // document that runs past the fold is the one thing this page must not do.
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 16
                    visible: root.editing
                    // Declared before the scroll view; the z is what puts it over it.
                    z: 2
                    color: "#0b0e14"
                    radius: 3

                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                text: root.editingKind === "auth"
                                      ? (root.editingPath === "" ? qsTr("New authorization profile")
                                                                 : qsTr("Edit authorization profile"))
                                      : (root.editingPath === "" ? qsTr("New profile") : qsTr("Edit profile"))
                                color: Theme.text
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                                font.family: Theme.sans
                            }
                            Item { Layout.fillWidth: true }
                            // A device document is edited either as fields or as text; the tab is
                            // hidden for authorization files, which have no field view.
                            Segmented {
                                visible: root.editingKind === "device"
                                options: [qsTr("Form"), qsTr("JSON")]
                                currentIndex: root.editorTab
                                onChanged: (index) => root.editorTab = index
                            }
                            Text {
                                text: root.editingPath === "" ? qsTr("saved under your profiles")
                                                              : root.editingPath.split("/").pop()
                                color: "#3f4859"
                                font.pixelSize: 9
                                font.family: Theme.mono
                                elide: Text.ElideMiddle
                                Layout.maximumWidth: 220
                            }
                        }

                        // Both editors read and write `root.draft`, so switching tabs keeps the
                        // edit, and there is exactly one document to save.
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            implicitHeight: 0
                            Layout.minimumHeight: 0

                            TextArea {
                                id: editor
                                anchors.fill: parent
                                visible: root.editingKind !== "device" || root.editorTab === 1
                                text: root.draft
                                wrapMode: TextArea.WrapAnywhere
                                selectByMouse: true
                                color: "#c9d3e2"
                                font.family: Theme.mono
                                font.pixelSize: 11
                                background: Rectangle {
                                    color: "#080a0f"
                                    border.color: Theme.line
                                    radius: 3
                                }
                                onTextChanged: if (text !== root.draft)
                                                   root.draft = text
                            }

                            DeviceFields {
                                id: deviceForm
                                anchors.fill: parent
                                visible: root.editingKind === "device" && root.editorTab === 0
                                bridge: root.bridge
                                text: root.draft
                                onEdited: (document) => root.draft = document
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                            visible: root.verdict !== ""
                            text: root.verdict
                            color: "#d4737f"
                            font.pixelSize: 10
                            font.family: Theme.mono
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            ActionButton {
                                text: qsTr("Save")
                                emphasis: true
                                onClicked: root.saveDraft()
                            }
                            ActionButton {
                                text: qsTr("Cancel")
                                onClicked: root.editing = false
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                text: qsTr("The reader checks the document before anything is written")
                                color: "#3f4859"
                                font.pixelSize: 9
                                font.family: Theme.sans
                            }
                        }
                    }
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10

                    // The panel's scrolling body. The fades are drawn over it, not inside it: content
                    // cannot announce that more content exists, and a scrollbar is easy to miss on a
                    // dark panel.
                    Item {
                        id: detailBody
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        implicitHeight: 0
                        Layout.minimumHeight: 0
                        ScrollView {
                            id: detailScroll
                            // Anchored, not laid out: the wrapper is a plain Item, so `Layout.*`
                            // attached properties would be ignored and the view would size itself to
                            // its content, painting past the panel's fold.
                            anchors.fill: parent
                            clip: true
                            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                            ColumnLayout {
                                width: parent.width
                                spacing: 12

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Text {
                                        Layout.fillWidth: true
                                        text: {
                                            var entry = root.selectedEntry()
                                            return entry ? (entry.name && entry.name.length > 0 ? entry.name
                                                                                                 : qsTr("Built-in handset"))
                                                         : qsTr("Nothing selected")
                                        }
                                        color: Theme.text
                                        font.pixelSize: 14
                                        font.weight: Font.DemiBold
                                        font.family: Theme.sans
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        text: root.selectedPath === "" ? qsTr("the built-in handset")
                                                                      : root.selectedPath.split("/").pop()
                                        color: "#3f4859"
                                        font.pixelSize: 9
                                        font.family: Theme.mono
                                        elide: Text.ElideLeft
                                        Layout.maximumWidth: 220
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: root.selectedPath !== ""
                                    text: root.selectedPath
                                    color: "#3f4859"
                                    font.pixelSize: 9
                                    font.family: Theme.mono
                                    elide: Text.ElideMiddle
                                }

                                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.line }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: 2
                                    columnSpacing: 18
                                    rowSpacing: 8
                                    Layout.preferredWidth: 0

                                    Repeater {
                                        model: root.factRows()
                                        delegate: Item {
                                            required property var modelData
                                            Layout.fillWidth: true
                                            Layout.preferredWidth: 1
                                            implicitHeight: 30
                                            Column {
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.verticalCenter: parent.verticalCenter
                                                spacing: 1
                                                Text {
                                                    text: modelData.label
                                                    color: Theme.mute
                                                    font.pixelSize: 9
                                                    font.family: Theme.sans
                                                    elide: Text.ElideRight
                                                    width: parent.width
                                                }
                                                Text {
                                                    text: modelData.value
                                                    color: "#c3cad6"
                                                    font.pixelSize: 11
                                                    font.family: Theme.sans
                                                    elide: Text.ElideRight
                                                    width: parent.width
                                                }
                                            }
                                        }
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: root.factsError !== ""
                                    text: root.factsError
                                    color: "#d4737f"
                                    font.pixelSize: 10
                                    font.family: Theme.mono
                                    wrapMode: Text.WordWrap
                                }

                                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.line }

                                Text {
                                    text: qsTr("Firmware this window answers as")
                                    color: Theme.dim
                                    font.pixelSize: 11
                                    font.family: Theme.sans
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10
                                    Text {
                                        Layout.preferredWidth: 64
                                        text: qsTr("Platform")
                                        color: Theme.dim
                                        font.pixelSize: 11
                                        font.family: Theme.sans
                                    }
                                    ComboBox {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 32
                                        implicitHeight: 32
                                        model: window.platformOptions
                                        currentIndex: Math.max(0, model.indexOf(root.bridge ? root.bridge.platformName : "auto"))
                                        onActivated: if (root.bridge)
                                                         root.bridge.platformName = model[index]
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10
                                    Text {
                                        Layout.preferredWidth: 64
                                        text: qsTr("Carrier")
                                        color: Theme.dim
                                        font.pixelSize: 11
                                        font.family: Theme.sans
                                    }
                                    ComboBox {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 32
                                        implicitHeight: 32
                                        model: window.carrierOptions
                                        currentIndex: Math.max(0, model.indexOf(root.bridge ? root.bridge.carrierName : "auto"))
                                        onActivated: if (root.bridge)
                                                         root.bridge.carrierName = model[index]
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    text: qsTr("kddi- presets KDDI 3.1.2, ktf- presets KTF 1.2.3, anything else stays auto")
                                    color: "#4b5566"
                                    font.pixelSize: 9
                                    font.family: Theme.sans
                                }

                                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.line }

                                Text {
                                    text: qsTr("Paid-content authorization")
                                    color: Theme.dim
                                    font.pixelSize: 11
                                    font.family: Theme.sans
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10
                                    Text {
                                        Layout.preferredWidth: 64
                                        text: qsTr("Profile")
                                        color: Theme.dim
                                        font.pixelSize: 11
                                        font.family: Theme.sans
                                    }
                                    ComboBox {
                                        id: authCombo
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 32
                                        implicitHeight: 32
                                        model: root.authChoices()
                                        textRole: "name"
                                        valueRole: "path"
                                        // The index is looked up in the list this delegate is showing,
                                        // so the selection follows a profile that appears or disappears;
                                        // `indexOfValue` alone would keep the index it first computed.
                                        currentIndex: {
                                            var path = root.bridge ? root.bridge.authProfile : ""
                                            var choices = root.authChoices()
                                            for (var i = 0; i < choices.length; ++i)
                                                if (choices[i].path === path)
                                                    return i
                                            return 0
                                        }
                                        onActivated: if (root.bridge)
                                                         root.bridge.authProfile = currentValue
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    text: root.authSummary()
                                    color: root.authSummaryIsError() ? "#d4737f" : Theme.mute
                                    font.pixelSize: 9
                                    font.family: Theme.mono
                                }

                                Flow {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    ActionButton {
                                        text: qsTr("New")
                                        onClicked: root.beginAuthEdit("")
                                    }
                                    ActionButton {
                                        text: qsTr("Edit")
                                        enabled: root.bridge !== null && root.bridge.authProfile !== ""
                                        onClicked: root.beginAuthEdit(root.bridge.authProfile)
                                    }
                                    ActionButton {
                                        text: qsTr("Delete")
                                        enabled: root.authEntry() ? root.authEntry().own === true : false
                                        onClicked: root.removeAuth(root.bridge.authProfile)
                                    }
                                    ActionButton {
                                        text: qsTr("Open the profile folder")
                                        onClicked: if (root.bridge)
                                                       root.bridge.openPath(root.bridge.authDir())
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    text: qsTr("Names the titles it may open and the subscriber; not a key, not a store")
                                    color: "#4b5566"
                                    font.pixelSize: 9
                                    font.family: Theme.sans
                                }

                                Item { Layout.fillHeight: true }
                            }
                        }
                        // A fade at an edge that still has content behind it, in the panel's own colour,
                        // so the row under it reads as "cut off" rather than "dimmed".
                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            height: 20
                            visible: root.moreAbove
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: "#0b0e14" }
                                GradientStop { position: 1.0; color: "#000b0e14" }
                            }
                        }

                        // Tall enough to swallow a whole cut row, and opaque from the middle down:
                        // a fade that only reaches full strength on the clip line hides nothing,
                        // because there is nothing to hide down there. Kept short of the label's
                        // baseline so the row is muted rather than erased.
                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: 32
                            visible: root.moreBelow
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: "#000b0e14" }
                                GradientStop { position: 0.70; color: "#8c0b0e14" }
                                GradientStop { position: 1.0; color: "#0b0e14" }
                            }
                        }
                    }

                    // The actions stay outside the scrolling column: a button half under the fold
                    // reads as a broken control, not as "there is more below".
                            Flow {
                                Layout.fillWidth: true
                                Layout.preferredHeight: childrenRect.height
                                spacing: 8

                                ActionButton {
                                    text: qsTr("Use as this window's handset")
                                    emphasis: true
                                    enabled: root.selectedPath !== (root.bridge ? root.bridge.deviceFile : "")
                                    onClicked: root.useSelected()
                                }
                                ActionButton {
                                    text: qsTr("Apply firmware preset")
                                    onClicked: root.applyPreset()
                                }
                                ActionButton {
                                    text: qsTr("Edit document")
                                    onClicked: root.beginEdit(root.selectedPath)
                                }
                                ActionButton {
                                    text: qsTr("Copy")
                                    onClicked: root.duplicate(root.selectedPath)
                                }
                                ActionButton {
                                    text: qsTr("Delete")
                                    enabled: {
                                        var entry = root.selectedEntry()
                                        return entry ? entry.own === true : false
                                    }
                                    onClicked: root.remove(root.selectedPath)
                                }
                                ActionButton {
                                    text: qsTr("Import")
                                    onClicked: importDialog.open()
                                }
                                ActionButton {
                                    text: qsTr("New")
                                    onClicked: root.beginEdit("")
                                }
                                ActionButton {
                                    text: qsTr("Open the profile folder")
                                    onClicked: if (root.bridge)
                                                   root.bridge.openPath(root.bridge.devicesDir())
                                }
                            }
                }
            }
        }

        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.line }

        Text {
            Layout.fillWidth: true
            text: root.status !== "" ? root.status
                                     : qsTr("Applies to the next launch")
            color: root.status !== "" ? Theme.brandHi : "#4b5566"
            font.pixelSize: 10
            font.family: Theme.sans
            elide: Text.ElideRight
        }
    }

    // The page's own button: the platform style's `Button` is a Material pill, which is a different
    // machine from every other control here.
    component ActionButton: Rectangle {
        id: action
        property string text: ""
        property bool emphasis: false
        property bool enabled: true
        signal clicked()
        implicitWidth: label.implicitWidth + 26
        implicitHeight: 30
        radius: 3
        opacity: action.enabled ? 1 : 0.45
        color: emphasis ? (mouse.containsMouse ? "#3f6bff" : "#355be0")
                        : (mouse.containsMouse ? "#1a202b" : "#131822")
        border.color: emphasis ? "#4a74ff" : Theme.line
        Text {
            id: label
            anchors.centerIn: parent
            text: action.text
            color: action.emphasis ? "#ffffff" : (action.enabled ? "#c3cad6" : Theme.dim)
            font.pixelSize: 11
            font.family: Theme.sans
        }
        MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: action.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: if (action.enabled) action.clicked()
        }
    }

}
