import QtQuick
import Quoin 1.0
import QtQuick.Controls
import QtQuick.Dialogs

Item {
    id: root
    property var sourceModel: null
    property int filterIndex: 0
    property string searchText: ""
    // Follow keeps the newest line in view. Turning it off is how a person reads a line while a game
    // keeps logging; the count of what arrived meanwhile is what the jump button shows.
    property bool follow: true
    property bool wrap: true
    // Multi-line selection, kept as a set of indexes into the *filtered* model: a click picks one
    // line, ctrl-click toggles one, shift-click takes the range back to the last plain click.
    property var selection: ({})
    property int anchorIndex: -1
    property int cursorIndex: -1
    property bool dragging: false
    readonly property int selectedCount: Object.keys(selection).length
    property int pendingNew: 0
    property bool clearArmed: false
    property string notice: ""
    property int lastSourceCount: 0
    readonly property int visibleCount: visibleModel.count

    // Counts over the *source*, so the chips say what the log holds and not what the filter shows.
    property int countAll: 0
    property int countInfo: 0
    property int countWarn: 0
    property int countErr: 0

    signal clear()

    Dialog {
        id: disablePrivacyDialog
        parent: Overlay.overlay
        anchors.centerIn: parent
        title: "关闭隐私过滤？"
        modal: true
        standardButtons: Dialog.Ok | Dialog.Cancel
        Label {
            width: 360
            wrapMode: Text.Wrap
            text: "关闭后，新日志及导出可能包含路径、游戏名、搜索词和时间。切换会清空已有日志，分享前请自行检查。"
        }
        onAccepted: bridge.logPrivacy = false
    }

    ListModel { id: visibleModel }

    function levelOf(index) {
        return ["all", "INFO", "WARN", "ERR"][index]
    }

    function matches(row) {
        if (!row)
            return false
        var filter = levelOf(filterIndex)
        if (filter === "INFO" && row.lvl !== "INFO" && row.lvl !== "OK")
            return false
        if (filter !== "all" && filter !== "INFO" && row.lvl !== filter)
            return false
        if (searchText !== "") {
            var needle = searchText.toLowerCase()
            if (String(row.msg).toLowerCase().indexOf(needle) < 0
                && String(row.lvl).toLowerCase().indexOf(needle) < 0
                && String(row.t).toLowerCase().indexOf(needle) < 0)
                return false
        }
        return true
    }

    function recount() {
        var all = 0
        var info = 0
        var warn = 0
        var err = 0
        if (sourceModel) {
            for (var i = 0; i < sourceModel.count; ++i) {
                var row = sourceModel.get(i)
                all += 1
                if (row.lvl === "WARN")
                    warn += 1
                else if (row.lvl === "ERR")
                    err += 1
                else if (row.lvl === "OK")
                    info += 1
                else
                    info += 1
            }
        }
        countAll = all
        countInfo = info
        countWarn = warn
        countErr = err
    }

    function rebuild() {
        visibleModel.clear()
        pendingNew = 0
        if (sourceModel) {
            for (var i = 0; i < sourceModel.count; ++i) {
                var row = sourceModel.get(i)
                if (matches(row))
                    visibleModel.append(row)
            }
        }
        lastSourceCount = sourceModel ? sourceModel.count : 0
        recount()
        clearSelection()
    }

    // One new line is the common case, and rebuilding the whole table for it makes a logging game
    // stutter. Anything that is not exactly one appended line falls back to a full rebuild — a cleared
    // model, a trimmed one, or a new filter.
    function sync() {
        if (!sourceModel) {
            rebuild()
            return
        }
        var count = sourceModel.count
        if (count !== lastSourceCount + 1) {
            rebuild()
            return
        }
        lastSourceCount = count
        var row = sourceModel.get(count - 1)
        if (matches(row)) {
            visibleModel.append(row)
            if (!follow)
                pendingNew += 1
            else
                list.positionViewAtEnd()
        }
        recount()
    }

    function isSelected(index) {
        return root.selection[index] === true
    }

    function selectOnly(index) {
        var next = {}
        next[index] = true
        root.selection = next
        root.anchorIndex = index
        root.cursorIndex = index
    }

    function toggleSelected(index) {
        var next = {}
        for (var key in root.selection)
            next[key] = true
        if (next[index])
            delete next[index]
        else
            next[index] = true
        root.selection = next
        root.anchorIndex = index
        root.cursorIndex = index
    }

    function extendTo(index) {
        if (root.anchorIndex < 0) {
            root.selectOnly(index)
            return
        }
        var from = Math.min(root.anchorIndex, index)
        var to = Math.max(root.anchorIndex, index)
        var next = {}
        for (var i = from; i <= to; ++i)
            next[i] = true
        root.selection = next
        root.cursorIndex = index
    }

    /// A click on a row, with the modifiers that were held: plain picks one, ctrl toggles one, shift
    /// takes the range. It lives in a function so the self-test exercises the same path as the mouse.
    function handleClick(index, modifiers) {
        root.follow = false
        if (modifiers & Qt.ShiftModifier)
            root.extendTo(index)
        else if (modifiers & Qt.ControlModifier)
            root.toggleSelected(index)
        else
            root.selectOnly(index)
    }

    function selectAll() {
        var next = {}
        for (var i = 0; i < visibleModel.count; ++i)
            next[i] = true
        root.selection = next
    }

    function clearSelection() {
        root.selection = ({})
        root.anchorIndex = -1
        root.cursorIndex = -1
    }

    /// The picked lines, in the order they appear on screen — the order a person reading them means.
    function selectedText() {
        var indexes = Object.keys(root.selection).map(Number).sort(function (a, b) { return a - b })
        var lines = []
        for (var i = 0; i < indexes.length; ++i) {
            var index = indexes[i]
            if (index >= 0 && index < visibleModel.count)
                lines.push(lineText(visibleModel.get(index)))
        }
        return lines.join("\n")
    }

    function lineText(row) {
        return row.t + "  " + row.lvl + "  " + row.msg
    }

    function filteredText() {
        var lines = []
        for (var i = 0; i < visibleModel.count; ++i)
            lines.push(lineText(visibleModel.get(i)))
        return lines.join("\n")
    }

    function exportText() {
        var head = [
            "QuoinHLE " + bridge.version + " log",
            bridge.logPrivacy ? "privacy-filtered: true" : "exported: " + new Date().toISOString() + " (unfiltered)",
            "entries: " + visibleModel.count + " of " + (sourceModel ? sourceModel.count : 0),
            "filter: " + levelOf(filterIndex) + (!bridge.logPrivacy && searchText !== "" ? "  search: " + searchText : ""),
            ""
        ]
        return head.join("\n") + filteredText() + "\n"
    }

    function toast(text) {
        notice = text
        toastTimer.restart()
    }

    function copyText(text) {
        if (text === "") {
            toast(qsTr("Nothing to copy"))
            return
        }
        bridge.copyText(text)
        toast(qsTr("Copied %1 line(s)").arg(text.split("\n").length))
    }

    function copyFiltered() {
        copyText(filteredText())
    }

    function copySelected() {
        var text = selectedText()
        if (text !== "")
            copyText(text)
    }

    // What the Copy button does: the lines the reader picked, or the whole filtered log when nothing
    // is picked — the two things a person means by "copy this".
    function copySelectedOrAll() {
        if (root.selectedCount > 0)
            copySelected()
        else
            copyFiltered()
    }

    function localPath(url) {
        var path = String(url)
        if (path.indexOf("file:///") === 0)
            path = path.substring(8)
        return decodeURIComponent(path)
    }

    function exportToPath(url) {
        var path = localPath(url)
        if (bridge.writeTextFile(path, exportText()))
            toast(qsTr("Exported to %1").arg(path))
        else
            toast(qsTr("Export failed: %1").arg(path))
    }

    function defaultExportName() {
        if (bridge.logPrivacy) return "quoin-runtime.log"
        var stamp = new Date()
        var pad = function (n) { return (n < 10 ? "0" : "") + n }
        return "quoinhle-" + stamp.getFullYear() + pad(stamp.getMonth() + 1) + pad(stamp.getDate())
                + "-" + pad(stamp.getHours()) + pad(stamp.getMinutes()) + pad(stamp.getSeconds())
                + ".log"
    }

    onFilterIndexChanged: rebuild()
    onSearchTextChanged: rebuild()
    onSourceModelChanged: rebuild()
    Component.onCompleted: rebuild()

    Connections {
        target: root.sourceModel
        function onCountChanged() { root.sync() }
    }

    /// `--log-test`: prove the page's own promises instead of looking at a screenshot of them — the
    /// counts, the filter, the search, the export round trip, the clipboard, and the two-step clear.
    property bool devLogTest: Qt.application.arguments.indexOf("--log-test") >= 0
    property bool devLogDemo: Qt.application.arguments.indexOf("--log-demo") >= 0

    // `--log-demo` leaves a range picked so a screenshot shows what a multi-line selection looks like.
    Timer {
        interval: 600
        running: root.devLogDemo
        onTriggered: {
            root.selectOnly(1)
            root.extendTo(3)
        }
    }

    function runSelfTest() {
        var failures = []
        function expect(name, ok) { if (!ok) failures.push(name) }
        try {
            var seeded = sourceModel ? sourceModel.count : 0
            expect("counts cover the model", countAll === seeded)
            expect("info count is computed", countInfo > 0)

            filterIndex = 3
            expect("the error chip filters", visibleCount === countErr && countErr === 1)
            filterIndex = 1
            expect("the info chip filters", visibleCount === countInfo)
            filterIndex = 0
            expect("all shows everything", visibleCount === countAll)

            searchText = "needle"
            expect("search narrows", visibleCount === 2)
            searchText = "zzz nothing"
            expect("search with no match shows nothing", visibleCount === 0)
            searchText = ""

            var text = exportText()
            expect("export starts with a header", text.indexOf("QuoinHLE") === 0)
            expect("export carries every visible line", text.split("\n").length >= visibleCount)
            var path = bridge.dataDir + "/log-test-export.log"
            expect("export writes a file", bridge.writeTextFile(path, text))
            expect("export round-trips", bridge.readTextFile(path) === text)

            copyFiltered()
            expect("copy puts the log on the clipboard", bridge.clipboardText().indexOf("log-test") >= 0)

            handleClick(0, 0)
            expect("clicking a line selects exactly it", selectedCount === 1 && isSelected(0))
            handleClick(2, Qt.ShiftModifier)
            expect("shift-click takes the range", selectedCount === 3 && isSelected(1))
            copySelected()
            expect("copy takes every selected line", bridge.clipboardText().split("\n").length === 3)
            expect("copy keeps the order on screen",
                   bridge.clipboardText() === lineText(visibleModel.get(0)) + "\n"
                                              + lineText(visibleModel.get(1)) + "\n"
                                              + lineText(visibleModel.get(2)))
            handleClick(1, Qt.ControlModifier)
            expect("ctrl-click drops one line", selectedCount === 2 && !isSelected(1))
            handleClick(1, Qt.ControlModifier)
            expect("ctrl-click adds it back", selectedCount === 3 && isSelected(1))
            selectAll()
            expect("select all takes the visible rows", selectedCount === visibleCount)
            clearSelection()
            expect("clearing leaves nothing selected", selectedCount === 0)

            expect("filtered export omits searches", !bridge.logPrivacy || exportText().indexOf("search:") < 0)
            bridge.logPrivacy = false
            expect("raw mode clears source and view", countAll === 0 && visibleCount === 0)
            sourceModel.append({t: "0", lvl: "INFO", msg: "private-fixture"})
            bridge.logPrivacy = true
            expect("filtering clears raw source and view", countAll === 0 && visibleCount === 0)
            expect("filtered filename is fixed", defaultExportName() === "quoin-runtime.log")
            clear()
            // Clearing writes its own line, in the language of the window that did it — so the test
            // asks that the old entries are gone, not what the new one says.
            expect("clear drops the old entries", countAll <= 1)
            expect("none of the seeded lines survived", filteredText().indexOf("log-test") < 0)
        } catch (e) {
            failures.push("exception: " + e)
        }
        var ok = failures.length === 0
        notice = ok ? "LOG-TEST ok" : "LOG-TEST failed: " + failures.join("; ")
        bridge.writeTextFile(bridge.dataDir + "/log-test-verdict.txt",
                             (ok ? "ok\n" : "failed\n" + failures.join("\n") + "\n"))
        if (!ok) {
            noticeTimer.stop()
            Qt.exit(1)
        }
    }

    property alias noticeTimer: toastTimer

    Timer {
        id: selfTestTimer
        interval: 500
        running: root.devLogTest
        repeat: false
        onTriggered: root.runSelfTest()
    }

    Timer {
        id: toastTimer
        interval: 2600
        onTriggered: root.notice = ""
    }

    Timer {
        id: clearDisarm
        interval: 4000
        onTriggered: root.clearArmed = false
    }

    FileDialog {
        id: exportDialog
        title: qsTr("Export log")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "log"
        currentFile: "file:///" + root.defaultExportName()
        nameFilters: [qsTr("Log files (*.log)"), qsTr("Text files (*.txt)")]
        onAccepted: root.exportToPath(selectedFile.toString())
    }

    /// A level filter that also says how much the level holds.
    component LevelChip: Rectangle {
        id: chip
        property string text: ""
        property int count: 0
        property bool active: false
        signal clicked()

        width: label.width + amount.width + 30
        height: 26
        radius: 3
        color: active ? "#1d2946" : (hover.containsMouse ? Theme.cardHi : Theme.card)
        border.color: active ? Theme.brand : (hover.containsMouse ? Theme.line2 : Theme.line)

        Text {
            id: label
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            text: chip.text
            color: chip.active ? Theme.text : Theme.dim
            font.pixelSize: 11
            font.family: Theme.sans
        }
        Text {
            id: amount
            anchors.left: label.right
            anchors.leftMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            text: chip.count
            color: chip.active ? Theme.brandHi : "#5a6478"
            font.pixelSize: 10
            font.family: Theme.mono
        }
        MouseArea {
            id: hover
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: chip.clicked()
        }
    }

    /// One small bordered action. `usable` rather than `enabled`, which every `Item` already has.
    component Action: Rectangle {
        id: action
        property string text: ""
        property bool usable: true
        property bool armed: false
        signal clicked()

        width: caption.width + 22
        height: 26
        radius: 3
        color: !action.usable ? "#10181c"
               : action.armed ? "#3a1f24"
               : hover.containsMouse ? Theme.cardHi : Theme.card
        border.color: action.armed ? "#8a3b45" : (hover.containsMouse ? Theme.line2 : Theme.line)

        Text {
            id: caption
            anchors.centerIn: parent
            text: action.text
            color: !action.usable ? "#495162"
                   : action.armed ? "#ff9aa1"
                   : hover.containsMouse ? Theme.text : Theme.dim
            font.pixelSize: 11
            font.family: Theme.sans
        }
        MouseArea {
            id: hover
            anchors.fill: parent
            hoverEnabled: true
            enabled: action.usable
            cursorShape: action.usable ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: action.clicked()
        }
    }

    Column {
        anchors.fill: parent
        // The same inset every other page uses; without it the log panel ran under the window edge.
        anchors.margins: 22
        spacing: 10

    CheckBox {
        id: privacyToggle
        width: parent.width
        height: 36
        text: bridge.logPrivacy ? "隐私过滤：开启" : "隐私过滤：关闭（原始日志）"
        checked: bridge.logPrivacy
        onClicked: {
            if (!checked) disablePrivacyDialog.open()
            else bridge.logPrivacy = true
            checked = Qt.binding(function() { return bridge.logPrivacy })
        }
        ToolTip.visible: hovered
        ToolTip.text: "关闭后日志可能包含路径和游戏名。切换模式会清空已有日志；键盘输入和存档内容不会被新增采集。"
    }
        // Row one: level chips with their counts, the search field, and the actions that write
        // somewhere outside this window.
        Item {
            width: parent.width
            height: 30

            Row {
                id: chips
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                LevelChip {
                    text: qsTr("All")
                    count: root.countAll
                    active: root.filterIndex === 0
                    onClicked: root.filterIndex = 0
                }
                LevelChip {
                    text: qsTr("Info")
                    count: root.countInfo
                    active: root.filterIndex === 1
                    onClicked: root.filterIndex = 1
                }
                LevelChip {
                    text: qsTr("Warning")
                    count: root.countWarn
                    active: root.filterIndex === 2
                    onClicked: root.filterIndex = 2
                }
                LevelChip {
                    text: qsTr("Error")
                    count: root.countErr
                    active: root.filterIndex === 3
                    onClicked: root.filterIndex = 3
                }
            }

            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Action {
                    text: qsTr("Copy")
                    usable: root.visibleCount > 0
                    onClicked: root.copySelectedOrAll()
                }
                Action {
                    text: qsTr("Export log")
                    usable: root.visibleCount > 0
                    onClicked: exportDialog.open()
                }
                Action {
                    text: root.clearArmed ? qsTr("Clear log?") : qsTr("Clear log")
                    armed: root.clearArmed
                    usable: root.countAll > 0
                    onClicked: {
                        if (!root.clearArmed) {
                            root.clearArmed = true
                            clearDisarm.restart()
                            return
                        }
                        root.clearArmed = false
                        clearDisarm.stop()
                        root.clear()
                    }
                }
            }
        }

        // Row two: what is on screen, what is selected, and the two view switches.
        Item {
            width: parent.width
            height: 28

            Rectangle {
                id: searchBox
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: 220
                height: 26
                radius: 3
                color: "#0b0d11"
                border.color: searchField.activeFocus ? "#3d5185" : Theme.line

                // A bare TextInput with its own placeholder, the way the key-mapping page does it: a
                // TextField whose background is emptied loses the padding the style uses to place its
                // placeholder, and the text ends up sitting on the box's top border.
                TextInput {
                    id: searchField
                    anchors.fill: parent
                    anchors.leftMargin: 9
                    anchors.rightMargin: 9
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.text
                    font.pixelSize: 11
                    font.family: Theme.mono
                    selectByMouse: true
                    clip: true
                    onTextChanged: root.searchText = text
                    Keys.onEscapePressed: {
                        text = ""
                        root.searchText = ""
                    }
                }

                Text {
                    x: 9
                    anchors.verticalCenter: parent.verticalCenter
                    visible: searchField.text === ""
                    text: qsTr("Search log…")
                    color: "#4a5468"
                    font.pixelSize: 11
                    font.family: Theme.mono
                }
            }

            Text {
                id: statusText
                anchors.left: searchBox.right
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                text: root.selectedCount > 0
                      ? qsTr("%1 line(s) selected").arg(root.selectedCount)
                      : qsTr("Showing %1 of %2 entries").arg(root.visibleCount).arg(root.countAll)
                color: root.selectedCount > 0 ? "#9fb3d9" : "#6b7789"
                font.pixelSize: 10
                font.family: Theme.mono
            }

            // Two words rather than a hidden shortcut: shift-clicking a range is only useful if the
            // way to clear it is visible.
            Row {
                anchors.left: statusText.right
                anchors.leftMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                spacing: 14

                // The gestures are not guessable from a list of log lines, so they are written down
                // until something is picked — the moment they stop being needed.
                Text {
                    visible: root.selectedCount === 0 && root.visibleCount > 1
                    text: qsTr("Ctrl/Shift-click to select several")
                    color: "#4a5468"
                    font.pixelSize: 10
                    font.family: Theme.mono
                }

                Text {
                    visible: root.visibleCount > 0
                    text: qsTr("Select all")
                    color: selectAllArea.containsMouse ? Theme.text : "#5a6478"
                    font.pixelSize: 10
                    font.family: Theme.mono
                    MouseArea {
                        id: selectAllArea
                        anchors.fill: parent
                        anchors.margins: -4
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.selectAll()
                    }
                }

                Text {
                    visible: root.selectedCount > 0
                    text: qsTr("Clear selection")
                    color: clearSelectionArea.containsMouse ? Theme.text : "#5a6478"
                    font.pixelSize: 10
                    font.family: Theme.mono
                    MouseArea {
                        id: clearSelectionArea
                        anchors.fill: parent
                        anchors.margins: -4
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.clearSelection()
                    }
                }
            }

            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Wrap lines")
                    color: root.wrap ? "#9fb3d9" : "#5a6478"
                    font.pixelSize: 10
                    font.family: Theme.mono
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.wrap = !root.wrap
                    }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.follow ? qsTr("Following") : qsTr("Follow")
                    color: root.follow ? "#9fb3d9" : "#5a6478"
                    font.pixelSize: 10
                    font.family: Theme.mono
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.follow = !root.follow
                            root.pendingNew = 0
                            if (root.follow)
                                list.positionViewAtEnd()
                        }
                    }
                }
            }
        }

        // The log itself.
        Rectangle {
            width: parent.width
            height: parent.height - 36 - 30 - 28 - 30
            radius: 3
            color: "#0b0d11"
            border.color: Theme.line
            clip: true

            ListView {
                id: list
                anchors.fill: parent
                anchors.topMargin: 8
                anchors.bottomMargin: 8
                clip: true
                model: visibleModel
                spacing: 0
                focus: true
                onCountChanged: if (root.follow) positionViewAtEnd()
                Keys.onPressed: (event) => {
                    var ctrl = (event.modifiers & Qt.ControlModifier) !== 0
                    var shift = (event.modifiers & Qt.ShiftModifier) !== 0
                    if (ctrl && event.key === Qt.Key_A) {
                        root.selectAll()
                    } else if (ctrl && event.key === Qt.Key_C) {
                        root.copySelectedOrAll()
                    } else if (event.key === Qt.Key_Escape) {
                        root.clearSelection()
                    } else if (shift && (event.key === Qt.Key_Down || event.key === Qt.Key_Up)) {
                        var step = event.key === Qt.Key_Down ? 1 : -1
                        var from = root.cursorIndex >= 0 ? root.cursorIndex : 0
                        root.extendTo(Math.max(0, Math.min(root.visibleCount - 1, from + step)))
                    } else {
                        event.accepted = false
                        return
                    }
                    event.accepted = true
                }
                ScrollBar.vertical: ScrollBar {}

                delegate: Item {
                    id: rowItem
                    width: list.width
                    height: body.implicitHeight + 8
                    property bool chosen: root.isSelected(index)

                    Rectangle {
                        anchors.fill: parent
                        color: rowItem.chosen ? "#182546" : "transparent"
                    }

                    Text {
                        id: time
                        x: 13
                        y: 4
                        width: 58
                        text: t
                        color: "#3f4859"
                        font.pixelSize: 11
                        font.family: Theme.mono
                    }
                    Text {
                        id: level
                        x: 76
                        y: 4
                        width: 34
                        text: lvl
                        color: lvl === "OK" ? "#35d39a"
                               : lvl === "WARN" ? "#e0a94b"
                               : lvl === "ERR" ? "#ff6b74" : "#5d7ba6"
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        font.family: Theme.mono
                    }
                    Text {
                        id: body
                        x: 116
                        y: 4
                        width: list.width - 132
                        text: msg
                        color: lvl === "ERR" ? "#ff9aa1"
                               : lvl === "OK" ? "#a8e9d3" : "#9aa6ba"
                        font.pixelSize: 11
                        font.family: Theme.mono
                        wrapMode: root.wrap ? Text.Wrap : Text.NoWrap
                        elide: root.wrap ? Text.ElideNone : Text.ElideRight
                        lineHeight: 1.7
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: (mouse) => {
                            list.forceActiveFocus()
                            root.handleClick(index, mouse.modifiers)
                        }
                        // Press and drag down the list picks a range, the way a text list should —
                        // the row under the cursor is found in the list's own content coordinates,
                        // because the delegate's area is only as tall as one row.
                        onPressed: (mouse) => {
                            list.forceActiveFocus()
                            root.handleClick(index, mouse.modifiers)
                            root.dragging = true
                        }
                        onReleased: root.dragging = false
                        onPositionChanged: (mouse) => {
                            if (!root.dragging)
                                return
                            var point = mapToItem(list.contentItem, mouse.x, mouse.y)
                            var target = list.indexAt(point.x, point.y)
                            if (target >= 0 && target !== root.cursorIndex)
                                root.extendTo(target)
                        }
                        onDoubleClicked: {
                            root.selectOnly(index)
                            root.copySelected()
                        }
                    }
                }
            }

            // New lines arrived while the reader was scrolled away: offer the way back rather than
            // yanking the text out from under them.
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 14
                visible: root.pendingNew > 0
                width: jump.width + 26
                height: 26
                radius: 13
                color: "#1d2946"
                border.color: Theme.brand
                Text {
                    id: jump
                    anchors.centerIn: parent
                    text: qsTr("%1 new entries").arg(root.pendingNew)
                    color: Theme.text
                    font.pixelSize: 11
                    font.family: Theme.sans
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.follow = true
                        root.pendingNew = 0
                        list.positionViewAtEnd()
                    }
                }
            }

            Text {
                anchors.centerIn: parent
                visible: root.visibleCount === 0
                text: root.countAll === 0 ? qsTr("No log entries yet") : qsTr("No entry matches the filter")
                color: "#3f4859"
                font.pixelSize: 11
                font.family: Theme.mono
            }
        }
    }

    // The toast: one line, bottom right, gone on its own. A copy that says nothing is a copy nobody
    // can tell happened.
    Rectangle {
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: 6
        anchors.bottomMargin: 6
        visible: root.notice !== ""
        width: note.width + 24
        height: 28
        radius: 3
        color: "#1b2030"
        border.color: Theme.line2
        Text {
            id: note
            anchors.centerIn: parent
            text: root.notice
            color: Theme.text
            font.pixelSize: 11
            font.family: Theme.mono
        }
    }
}
