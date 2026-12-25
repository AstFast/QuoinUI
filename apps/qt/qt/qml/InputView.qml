import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import Quoin 1.0

Flickable {
    id: root

    // One row per key the device profile reports through AEE_DEVICEITEM_KEY_SUPPORT. A row holds a key
    // code and its modifier bits, never a sentence — the text beside it is a rendering (KeyLabels), so
    // respelling a key can neither invalidate the file nor make the run view disagree with this page.
    ListModel { id: keyModel }

    // What a fresh install starts with, and what "Reset to defaults" restores. The codes are the platform's:
    // the same 23 keys the device profile reports as supported.
    readonly property var defaultRows: [
        { section: qsTr("Soft keys"), avk: "AVK_SOFT1", label: qsTr("Soft key 1"), glyph: "S1", key: Qt.Key_Z, mods: 0 },
        { section: qsTr("Soft keys"), avk: "AVK_SOFT2", label: qsTr("Soft key 2"), glyph: "S2", key: Qt.Key_X, mods: 0 },
        { section: qsTr("Navigation"), avk: "AVK_UP", label: qsTr("Up"), glyph: "↑", key: Qt.Key_Up, mods: 0 },
        { section: qsTr("Navigation"), avk: "AVK_DOWN", label: qsTr("Down"), glyph: "↓", key: Qt.Key_Down, mods: 0 },
        { section: qsTr("Navigation"), avk: "AVK_LEFT", label: qsTr("Left"), glyph: "←", key: Qt.Key_Left, mods: 0 },
        { section: qsTr("Navigation"), avk: "AVK_RIGHT", label: qsTr("Right"), glyph: "→", key: Qt.Key_Right, mods: 0 },
        { section: qsTr("Navigation"), avk: "AVK_SELECT", label: qsTr("Select"), glyph: "OK", key: Qt.Key_Return, mods: 0 },
        { section: qsTr("System"), avk: "AVK_CLR", label: qsTr("Clear / Back"), glyph: "C", key: Qt.Key_Backspace, mods: 0 },
        { section: qsTr("System"), avk: "AVK_MENU", label: qsTr("Menu"), glyph: "≡", key: 0, mods: 0 },
        { section: qsTr("System"), avk: "AVK_END", label: qsTr("End"), glyph: "E", key: 0, mods: 0 },
        { section: qsTr("System"), avk: "AVK_SEND", label: qsTr("Send"), glyph: "S", key: 0, mods: 0 },
        { section: qsTr("Digits"), avk: "AVK_0", label: "0", glyph: "0", key: Qt.Key_0, mods: 0 },
        { section: qsTr("Digits"), avk: "AVK_1", label: "1", glyph: "1", key: Qt.Key_1, mods: 0 },
        { section: qsTr("Digits"), avk: "AVK_2", label: "2", glyph: "2", key: Qt.Key_2, mods: 0 },
        { section: qsTr("Digits"), avk: "AVK_3", label: "3", glyph: "3", key: Qt.Key_3, mods: 0 },
        { section: qsTr("Digits"), avk: "AVK_4", label: "4", glyph: "4", key: Qt.Key_4, mods: 0 },
        { section: qsTr("Digits"), avk: "AVK_5", label: "5", glyph: "5", key: Qt.Key_5, mods: 0 },
        { section: qsTr("Digits"), avk: "AVK_6", label: "6", glyph: "6", key: Qt.Key_6, mods: 0 },
        { section: qsTr("Digits"), avk: "AVK_7", label: "7", glyph: "7", key: Qt.Key_7, mods: 0 },
        { section: qsTr("Digits"), avk: "AVK_8", label: "8", glyph: "8", key: Qt.Key_8, mods: 0 },
        { section: qsTr("Digits"), avk: "AVK_9", label: "9", glyph: "9", key: Qt.Key_9, mods: 0 },
        { section: qsTr("Digits"), avk: "AVK_STAR", label: qsTr("Asterisk"), glyph: "*", key: 0, mods: 0 },
        { section: qsTr("Digits"), avk: "AVK_POUND", label: qsTr("Hash"), glyph: "#", key: 0, mods: 0 }
    ]

    // Extra bindings: another trigger for one AVK, with or without modifiers. They are looked up before
    // the table above, so the capture refuses to give two AVKs the same key either way round.
    ListModel { id: comboModel }

    property var bridge: null
    property bool persistenceReady: false
    property bool mappingsLoaded: false
    property bool migrationPending: false
    property bool devCombo: Qt.application.arguments.indexOf("--combo") >= 0
    property bool devConflictTest: Qt.application.arguments.indexOf("--conflict-test") >= 0
    property bool devProfileTest: Qt.application.arguments.indexOf("--profile-test") >= 0

    // The two tables this page can edit: the default one, and the selected pack's profile. `scopeKey`
    // is the pack identity Main computed; empty means nothing is selected and only the default is
    // reachable.
    property string profileKey: ""
    property string profileName: ""
    property bool editingPack: false
    property var document: null
    property string devProfileKey: ""
    property bool profileTestMayWrite: false
    readonly property string scopeKey: devProfileTest ? devProfileKey : profileKey

    // Every pack the library currently knows. A profile whose key is not in here belongs to a game that
    // is no longer on disk; the page offers to drop those rather than carrying them forever.
    property var knownProfileKeys: []
    property var devKnownProfileKeys: null
    readonly property var effectiveKnownKeys: devKnownProfileKeys !== null
                                             ? devKnownProfileKeys : knownProfileKeys
    property bool cleanupArmed: false

    // The key test panel: press a key here and see what the table on screen would send. Purely local —
    // nothing reaches a session, so it works with no game running and with no guest to confuse.
    property bool testingKeys: false
    property string testResult: ""
    property string testDetail: ""

    // Filters the table by label, AVK name or the key currently bound to it. Visual only: the rows keep
    // their index, because a capture is addressed by index and a filtered model would renumber them.
    property string searchText: ""

    property int captureIndex: -1
    // "rotate" / "pause" / "screenshot" / "exit" while a window shortcut is being captured.
    property string shortcutCapture: ""
    property string shortcutHint: ""
    property bool addingCombo: false
    property bool capturingCombo: false
    property int comboKey: 0
    property int comboMods: 0
    property string comboHint: ""
    property bool startAtBottom: false

    // A key can only send one AVK: the bridge looks a binding up by key plus modifiers, so a second row
    // claiming the same pair would never fire. Rather than let the player find that out mid-game, the
    // clash is reported here and the old binding is left alone.
    property string conflictHint: ""

    contentWidth: width
    contentHeight: column.height + 44
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar {}

    Component.onCompleted: {
        ensureModel()
        if (startAtBottom)
            bottomScroll.start()
        persistenceReady = true
        if (!devCombo && !devConflictTest)
            Qt.callLater(ensureMappings)
        if (devCombo) {
            keyModel.setProperty(0, "key", Qt.Key_Z)
            keyModel.setProperty(0, "mods", Qt.ControlModifier)
            comboModel.append({
                avk: "AVK_SOFT1", label: qsTr("Soft key 1"), key: Qt.Key_K,
                mods: Qt.ControlModifier, device: "keyboard"
            })
            comboKey = Qt.Key_J
            comboMods = Qt.AltModifier
            addingCombo = true
        }
        if (devConflictTest)
            runConflictTest()
    }

    function resetModel() {
        keyModel.clear()
        for (var i = 0; i < defaultRows.length; ++i)
            keyModel.append(defaultRows[i])
        captureIndex = -1
    }

    // The same 23 rows with nothing bound. Used for a section that exists but does not name a key: that
    // key is unbound for this scope, which is what the session will do with it.
    function resetModelUnbound() {
        keyModel.clear()
        for (var i = 0; i < defaultRows.length; ++i) {
            var row = defaultRows[i]
            keyModel.append({
                section: row.section,
                avk: row.avk,
                label: row.label,
                glyph: row.glyph,
                key: 0,
                mods: 0
            })
        }
        captureIndex = -1
    }

    // The bridge is assigned before Component.onCompleted, so a load can start while the table is still
    // empty. Building it on demand is what keeps that first load from reading zero rows and then marking
    // itself done — which is how a player's file would be silently ignored for the whole session.
    function ensureModel() {
        if (keyModel.count === 0)
            resetModel()
    }

    function textFor(key, mods) {
        return key > 0 ? KeyLabels.chord(key, mods) : qsTr("Unbound")
    }

    function rowMatches(index) {
        var query = searchText.trim().toLowerCase()
        if (query === "") {
            return true
        }
        var row = keyModel.get(index)
        if (String(row.label).toLowerCase().indexOf(query) >= 0)
            return true
        if (String(row.avk).toLowerCase().indexOf(query) >= 0)
            return true
        return textFor(row.key, row.mods).toLowerCase().indexOf(query) >= 0
    }

    function anyMatch() {
        for (var i = 0; i < keyModel.count; ++i) {
            if (rowMatches(i))
                return true
        }
        return false
    }

    // The first row of its section that survives the filter; the section label hangs on this one.
    function isSectionHead(index) {
        // A rebuilt model can be asked about an index it no longer has: the library now fills in one
        // game at a time, so its profile list changes under the repeater between frames.
        var row = keyModel.get(index)
        if (!row)
            return false
        var section = row.section
        for (var i = index - 1; i >= 0; --i) {
            if (!rowMatches(i))
                continue
            var previous = keyModel.get(i)
            return !previous || previous.section !== section
        }
        return true
    }

    function localPath(url) {
        var path = String(url)
        if (path.indexOf("file:///") === 0)
            path = path.substring(8)
        return decodeURIComponent(path)
    }

    // The whole file, profiles included, pretty-printed: an export is also something a person may read
    // or hand-edit, not just something this window can import back.
    function exportToPath(url) {
        if (!document)
            return
        var path = localPath(url)
        if (bridge.writeTextFile(path, JSON.stringify(document, null, 2)))
            conflictHint = qsTr("Exported to %1").arg(path)
        else
            conflictHint = qsTr("Export failed: %1").arg(path)
    }

    function importFromPath(url) {
        var path = localPath(url)
        var raw = bridge.readTextFile(path)
        if (raw === "") {
            conflictHint = qsTr("Could not read: %1").arg(path)
            return
        }
        var data
        try {
            data = JSON.parse(raw)
        } catch (e) {
            conflictHint = qsTr("Not valid JSON: %1").arg(path)
            return
        }
        if (!data || typeof data !== "object" || !data.keys || typeof data.keys !== "object") {
            conflictHint = qsTr("Not a key-mapping file (no keys): %1").arg(path)
            return
        }
        if (!data.profiles || typeof data.profiles !== "object")
            data.profiles = {}
        if (data.version !== 3) {
            data.version = 3
            migrationPending = true
        }
        document = data
        editingPack = false
        applyScope()
        saveMappings()
        conflictHint = qsTr("Imported: %1").arg(path)
                + (conflictHint !== "" ? "；" + conflictHint : "")
    }

    function chipsOf(key, mods) {
        return key > 0 ? KeyLabels.chord(key, mods).split(" + ") : []
    }

    // The row that already owns this key and these modifiers, or null.
    function bindingOwner(key, mods, exceptIndex) {
        if (key <= 0)
            return null
        var bits = mods & KeyLabels.modifierMask
        for (var i = 0; i < keyModel.count; ++i) {
            if (i === exceptIndex)
                continue
            var row = keyModel.get(i)
            if (row.key === key && (row.mods & KeyLabels.modifierMask) === bits)
                return row
        }
        return null
    }

    function comboOwner(key, mods, exceptIndex) {
        if (key <= 0)
            return null
        var bits = mods & KeyLabels.modifierMask
        for (var i = 0; i < comboModel.count; ++i) {
            if (i === exceptIndex)
                continue
            var combo = comboModel.get(i)
            if (combo.key === key && (combo.mods & KeyLabels.modifierMask) === bits)
                return combo
        }
        return null
    }

    function describeConflict(label, owner) {
        return qsTr("“%1” is already bound to %2 · %3 — change that one first, or reset to defaults")
                .arg(label).arg(owner.label).arg(owner.avk)
    }

    /// The four window shortcuts, by name, in one place so the panel and the capture agree.
    readonly property var shortcutActions: ["rotate", "pause", "screenshot", "exit"]

    function shortcutValue(action) {
        if (!bridge)
            return 0
        if (action === "rotate")
            return bridge.shortcutRotate
        if (action === "pause")
            return bridge.shortcutPause
        if (action === "screenshot")
            return bridge.shortcutScreenshot
        return bridge.shortcutExit
    }

    function shortcutText(action) {
        if (!bridge)
            return ""
        return bridge.shortcutName(shortcutValue(action))
    }

    function beginShortcutCapture(action) {
        shortcutHint = ""
        shortcutCapture = action
        forceActiveFocus()
    }

    function applyShortcutCapture(key, mods) {
        if (!bridge || shortcutCapture === "")
            return
        for (var i = 0; i < shortcutActions.length; ++i) {
            var other = shortcutActions[i]
            if (other !== shortcutCapture && shortcutValue(other) === key) {
                shortcutHint = qsTr("That key already triggers another window shortcut")
                shortcutCapture = ""
                return
            }
        }
        bridge.setShortcut(shortcutCapture, key)
        shortcutHint = ""
        shortcutCapture = ""
    }

    // The one place a captured key is written into the table, so the clash rules cannot be bypassed by a
    // second caller. Returns false when the key and modifiers already belong to another binding.
    function applyCapture(key, mods) {
        if (captureIndex < 0 || key <= 0)
            return false
        var bits = mods & KeyLabels.modifierMask
        var label = KeyLabels.chord(key, bits)
        var owner = bindingOwner(key, bits, captureIndex)
        if (owner !== null) {
            conflictHint = describeConflict(label, owner)
            captureIndex = -1
            return false
        }
        var combo = comboOwner(key, bits, -1)
        if (combo !== null) {
            conflictHint = qsTr("“%1” is already the extra key of %2 · %3; one key can send only one AVK")
                    .arg(label).arg(combo.label).arg(combo.avk)
            captureIndex = -1
            return false
        }
        keyModel.setProperty(captureIndex, "key", key)
        keyModel.setProperty(captureIndex, "mods", bits)
        conflictHint = ""
        saveMappings()
        captureIndex = -1
        return true
    }

    // One row back to unbound. Its key is then free for another row — which is the only way out of a
    // clash when both rows are already taken.
    function unbind(index) {
        if (index < 0 || index >= keyModel.count)
            return
        keyModel.setProperty(index, "key", 0)
        keyModel.setProperty(index, "mods", 0)
        conflictHint = ""
        saveMappings()
    }

    // Files from an older build, or edited by hand, can already hold duplicates. Count them so a dead
    // binding is visible on this page instead of only in game.
    function conflictSummary() {
        var seenKeys = {}
        var clashes = 0
        for (var i = 0; i < keyModel.count; ++i) {
            var row = keyModel.get(i)
            if (row.key <= 0)
                continue
            var identity = row.key + "@" + (row.mods & KeyLabels.modifierMask)
            if (seenKeys[identity] !== undefined)
                clashes += 1
            else
                seenKeys[identity] = row.avk
        }
        var seenCombos = {}
        for (var j = 0; j < comboModel.count; ++j) {
            var combo = comboModel.get(j)
            if (combo.key <= 0)
                continue
            var comboIdentity = combo.key + "@" + (combo.mods & KeyLabels.modifierMask)
            if (seenCombos[comboIdentity] !== undefined)
                clashes += 1
            else
                seenCombos[comboIdentity] = true
        }
        if (clashes === 0)
            return ""
        return qsTr("%1 duplicate bindings: only the first of a group fires — fix them one by one").arg(clashes)
    }

    function emptyDocument() {
        return { version: 3, keys: {}, combos: [], profiles: {} }
    }

    // One section normalised to numbers: the document's own keys/combos or one pack's profile. The text
    // form older builds wrote is converted here, and the counts are what the page reports afterwards.
    function normaliseSection(section) {
        var out = { keys: {}, combos: [], migrated: 0, dropped: 0 }
        if (!section)
            return out
        var keys = section.keys || {}
        for (var avk in keys) {
            var value = keys[avk]
            if (value && typeof value === "object") {
                out.keys[avk] = { key: Number(value.k) || 0,
                                  mods: (Number(value.m) || 0) & KeyLabels.modifierMask }
            } else if (typeof value === "string") {
                // "—" is this format's own way of saying unbound, not a leftover from the text format.
                if (value === "—") {
                    out.keys[avk] = { key: 0, mods: 0 }
                    continue
                }
                out.migrated += 1
                var parsed = KeyLabels.parse(value)
                if (parsed === null)
                    out.dropped += 1
                else
                    out.keys[avk] = { key: parsed.key, mods: parsed.modifiers }
            }
        }
        var list = section.combos || []
        for (var i = 0; i < list.length; ++i) {
            var combo = list[i]
            if (!combo || typeof combo.avk !== "string")
                continue
            if (combo.k !== undefined) {
                var key = Number(combo.k) || 0
                if (key <= 0)
                    continue
                out.combos.push({
                    avk: combo.avk,
                    key: key,
                    mods: (Number(combo.m) || 0) & KeyLabels.modifierMask,
                    device: typeof combo.device === "string" ? combo.device : "keyboard"
                })
            } else if (typeof combo.keys === "string") {
                out.migrated += 1
                var older = KeyLabels.parse(combo.keys)
                if (older === null) {
                    out.dropped += 1
                    continue
                }
                out.combos.push({
                    avk: combo.avk,
                    key: older.key,
                    mods: older.modifiers,
                    device: typeof combo.device === "string" ? combo.device : "keyboard"
                })
            }
        }
        return out
    }

    // Fill the table from one section. The model is rebuilt first, so a scope with fewer entries shows
    // the built-in defaults for the rest — which is also what the per-pack scope starts from.
    function showSection(section) {
        var table = normaliseSection(section)
        // A section that exists is the whole truth for its scope: a key it does not name is unbound, not
        // "whatever the default says", because that is how the session resolves it. Only a scope with no
        // section yet starts from the defaults — which is what the per-pack scope hands the player.
        if (section)
            resetModelUnbound()
        else
            resetModel()
        comboModel.clear()
        for (var i = 0; i < keyModel.count; ++i) {
            var value = table.keys[keyModel.get(i).avk]
            if (value) {
                keyModel.setProperty(i, "key", value.key)
                keyModel.setProperty(i, "mods", value.mods)
            }
        }
        for (var j = 0; j < table.combos.length; ++j) {
            var combo = table.combos[j]
            var found = -1
            for (var r = 0; r < keyModel.count; ++r) {
                if (keyModel.get(r).avk === combo.avk) {
                    found = r
                    break
                }
            }
            if (found < 0)
                continue
            comboModel.append({
                avk: combo.avk,
                label: keyModel.get(found).label,
                key: combo.key,
                mods: combo.mods,
                device: combo.device
            })
        }
        return table
    }

    function scopeSection() {
        if (!editingPack)
            return document
        if (scopeKey === "" || !document || !document.profiles)
            return null
        return document.profiles[scopeKey] !== undefined ? document.profiles[scopeKey] : null
    }

    function hasProfile() {
        return scopeKey !== "" && document && document.profiles
                && document.profiles[scopeKey] !== undefined
    }

    function applyScope() {
        var table = showSection(scopeSection())
        // A test result belongs to the table that produced it.
        testResult = ""
        testDetail = ""
        var notices = []
        if (table.migrated > 0) {
            // Deferred: loadMappings can run before the window is ready to write (the bridge is assigned
            // during construction), and a dropped write would leave every binding dead on disk.
            migrationPending = true
            notices.push(qsTr("Converted %1 binding(s) from the old format").arg(table.migrated))
        }
        if (table.dropped > 0)
            notices.push(qsTr("%1 of them were unrecognised and were reset to the defaults").arg(table.dropped))
        var clashes = conflictSummary()
        if (clashes !== "")
            notices.push(clashes)
        conflictHint = notices.join("；")
    }

    function switchScope(toPack) {
        if (toPack && scopeKey === "")
            return
        if (editingPack === toPack)
            return
        editingPack = toPack
        applyScope()
    }

    // Called when the player asks for this pack's keys from the library (the drawer's "Keys").
    function editPackScope() {
        if (scopeKey === "")
            return
        editingPack = true
        applyScope()
    }

    function loadMappings() {
        if (!bridge || mappingsLoaded)
            return
        mappingsLoaded = true
        ensureModel()
        var raw = bridge.loadInputMap()
        if (raw === "") {
            document = emptyDocument()
            return
        }
        var data
        try {
            data = JSON.parse(raw)
        } catch (e) {
            conflictHint = qsTr("The mapping file could not be parsed; showing the defaults")
            document = emptyDocument()
            return
        }
        if (!data || typeof data !== "object") {
            document = emptyDocument()
            return
        }
        if (!data.profiles)
            data.profiles = {}
        if (data.version !== 3) {
            // v1 is text bindings, v2 is numbers without profiles; both become v3 on the next write.
            // The text conversion itself happens per section, in `normaliseSection`.
            data.version = 3
            migrationPending = true
        }
        document = data
        applyScope()
    }

    function saveMappings() {
        if (!bridge || !persistenceReady || devCombo || devConflictTest)
            return
        if (devProfileTest && !profileTestMayWrite)
            return
        if (!document)
            document = emptyDocument()

        var keys = {}
        for (var i = 0; i < keyModel.count; ++i) {
            var row = keyModel.get(i)
            keys[row.avk] = row.key > 0
                    ? { k: row.key, m: row.mods & KeyLabels.modifierMask }
                    : "—"
        }
        var combos = []
        for (var j = 0; j < comboModel.count; ++j) {
            var combo = comboModel.get(j)
            combos.push({
                avk: combo.avk,
                k: combo.key,
                m: combo.mods & KeyLabels.modifierMask,
                device: combo.device
            })
        }

        if (editingPack && scopeKey !== "") {
            // A profile is a snapshot of this table, not a diff: merging would let a later default
            // re-bind a key the player had deliberately cleared here.
            if (!document.profiles)
                document.profiles = {}
            document.profiles[scopeKey] = {
                name: profileName !== "" ? profileName : scopeKey,
                keys: keys,
                combos: combos
            }
        } else {
            document.keys = keys
            document.combos = combos
        }
        document.version = 3
        if (!bridge.saveInputMap(JSON.stringify(document)))
            conflictHint = qsTr("Could not write the mapping file; this change may not be saved")
    }

    function ensureMappings() {
        if (!bridge)
            return
        loadMappings()
        if (migrationPending && persistenceReady) {
            migrationPending = false
            saveMappings()
        }
        if (!devCombo && !devConflictTest && !bridge.inputMapExists())
            saveMappings()
    }

    // Defaults are key pairs, so the table can be rebuilt from one list instead of a second copy.
    function resetMappings() {
        resetModel()
        comboModel.clear()
        conflictHint = ""
        saveMappings()
    }

    function packScopeText() {
        if (scopeKey === "")
            return qsTr("This game (select one in the library first)")
        var name = profileName !== "" ? profileName : qsTr("Selected game")
        return hasProfile() ? qsTr("This game: %1 · configured").arg(name) : qsTr("This game: %1").arg(name)
    }

    // Removing a pack's profile is not the same as resetting it: the pack goes back to following the
    // default table instead of carrying a copy of it.
    function deleteProfile() {
        if (!hasProfile())
            return
        delete document.profiles[scopeKey]
        editingPack = false
        applyScope()
        saveMappings()
        conflictHint = qsTr("Removed this game’s own mapping; it follows the defaults again")
    }

    onScopeKeyChanged: {
        if (!mappingsLoaded)
            return
        conflictHint = ""
        applyScope()
    }

    // A profile whose pack is not in the library any more. Only answerable once the scan has produced
    // something: an empty scan would make every profile look orphaned.
    function orphanProfileKeys() {
        if (!document || !document.profiles)
            return []
        var keys = []
        for (var key in document.profiles) {
            if (effectiveKnownKeys.indexOf(key) < 0)
                keys.push(key)
        }
        return keys
    }

    function orphanNames() {
        var keys = orphanProfileKeys()
        var names = []
        for (var i = 0; i < keys.length; ++i) {
            var entry = document.profiles[keys[i]]
            names.push(entry && entry.name ? entry.name : keys[i])
        }
        return names
    }

    function canJudgeOrphans() {
        return effectiveKnownKeys.length > 0 && orphanProfileKeys().length > 0
    }

    // Two steps on purpose: the first click says what would go, the second one does it.
    function requestCleanup() {
        if (!canJudgeOrphans())
            return
        if (!cleanupArmed) {
            cleanupArmed = true
            cleanupDisarm.restart()
            return
        }
        cleanupArmed = false
        var keys = orphanProfileKeys()
        for (var i = 0; i < keys.length; ++i)
            delete document.profiles[keys[i]]
        conflictHint = qsTr("Cleaned up %1 mapping(s) whose game is no longer in the library").arg(keys.length)
        saveMappings()
    }

    function beginKeyTest() {
        testingKeys = true
        testResult = ""
        testDetail = ""
        forceActiveFocus()
    }

    // Mirrors the bridge's order — extra bindings first, then the table — because a test that reported
    // the table where the bridge would answer from an extra binding would teach the wrong lesson.
    function runKeyTest(key, mods) {
        if (key <= 0)
            return
        var label = KeyLabels.chord(key, mods)
        var combo = comboOwner(key, mods, -1)
        if (combo !== null) {
            testResult = label
            testDetail = qsTr("→ %1 · %2 (extra key)").arg(combo.label).arg(combo.avk)
            return
        }
        var row = bindingOwner(key, mods, -1)
        if (row !== null) {
            testResult = label
            testDetail = qsTr("→ %1 · %2 (primary)").arg(row.label).arg(row.avk)
            return
        }
        testResult = label
        testDetail = qsTr("→ unbound: this table sends no AVK for it")
    }

    // `--conflict-test` drives the same entry points the keyboard drives, so the clash rules are exercised
    // without a hand on the keyboard. Nothing reaches the file: see saveMappings.
    function runConflictTest() {
        var failures = []
        function expect(name, condition) {
            if (!condition)
                failures.push(name)
        }

        captureIndex = 1
        expect("own key accepted", applyCapture(Qt.Key_X, 0))
        expect("own key kept", keyModel.get(1).key === Qt.Key_X)

        comboModel.append({
            avk: "AVK_SOFT1", label: qsTr("Soft key 1"), key: Qt.Key_K,
            mods: Qt.ControlModifier, device: "keyboard"
        })
        targetCombo.currentIndex = 0

        comboKey = Qt.Key_C
        comboMods = 0
        saveCombo()
        expect("plain key as an extra binding", comboModel.count === 2)

        comboHint = ""
        comboKey = Qt.Key_K
        comboMods = Qt.ControlModifier
        saveCombo()
        expect("duplicate extra binding rejected", comboHint !== "")

        keyModel.setProperty(2, "key", Qt.Key_U)
        keyModel.setProperty(2, "mods", Qt.ControlModifier)
        comboHint = ""
        comboKey = Qt.Key_U
        comboMods = Qt.ControlModifier
        saveCombo()
        expect("extra binding cannot shadow a row", comboHint !== "")

        captureIndex = 2
        expect("row cannot take an extra binding's chord", !applyCapture(Qt.Key_K, Qt.ControlModifier))
        captureIndex = 0
        expect("row cannot take another row's key", !applyCapture(Qt.Key_X, 0))
        expect("first row kept its key", keyModel.get(0).key === Qt.Key_Z)

        unbind(1)
        expect("unbind clears the key", keyModel.get(1).key === 0)
        captureIndex = 0
        expect("a freed key can be taken", applyCapture(Qt.Key_X, 0))

        var parsed = KeyLabels.parse("Ctrl + Shift + K")
        expect("legacy chord parses", parsed !== null && parsed.key === Qt.Key_K
               && parsed.modifiers === (Qt.ControlModifier | Qt.ShiftModifier))
        var arrow = KeyLabels.parse("↑")
        expect("legacy arrow parses", arrow !== null && arrow.key === Qt.Key_Up)
        expect("label round-trips", KeyLabels.chord(Qt.Key_Up, 0) === "↑")
        expect("label joins modifiers",
               KeyLabels.chord(Qt.Key_K, Qt.ControlModifier | Qt.ShiftModifier) === "Ctrl + Shift + K")

        // Leave a readable page behind: defaults plus the clash message the screenshot is looking for.
        resetModel()
        comboModel.clear()
        captureIndex = 0
        applyCapture(Qt.Key_X, 0)

        var ok = failures.length === 0
        console.log(ok ? "CONFLICT-TEST ok" : "CONFLICT-TEST failed: " + failures.join(", "))
        if (!ok)
            Qt.exit(1)
    }

    onBridgeChanged: {
        if (!devCombo && !devConflictTest)
            ensureMappings()
    }

    // `--profile-test` checks the one rule the profile feature exists for: editing a pack must not move
    // the default table, and the profile must survive a round trip through the file. The write only
    // happens when the caller pointed QUOIN_INPUT_MAP at a scratch file, so this flag can never rewrite
    // a player's own configuration.
    function runProfileTest() {
        var failures = []
        function expect(name, condition) {
            if (!condition)
                failures.push(name)
        }

        profileTestMayWrite = bridge !== null && bridge.inputMapOverridden()
        try {
        devProfileKey = "profile-self-test"
        profileName = "Profile Self Test"
        // The flag has to be re-runnable: a profile this test wrote on an earlier run would otherwise be
        // the starting table, and the first assertion would fail on a file the test itself produced.
        if (document && document.profiles)
            delete document.profiles[devProfileKey]
        editingPack = true
        applyScope()
        expect("pack scope starts from the default table", keyModel.get(0).key === Qt.Key_Z)

        unbind(0)                                       // 软键 1 unbound inside this profile only
        captureIndex = 1
        expect("profile accepted a free key", applyCapture(Qt.Key_Z, 0))
        expect("profile holds its own table", keyModel.get(1).key === Qt.Key_Z)

        editingPack = false
        applyScope()
        expect("default table untouched", keyModel.get(0).key === Qt.Key_Z)
        expect("default kept its own soft key 2", keyModel.get(1).key === Qt.Key_X)

        // The key test answers from the table on screen, in the bridge's own order.
        runKeyTest(Qt.Key_Z, 0)
        expect("default scope test resolves Z to soft key 1",
               testDetail.indexOf("AVK_SOFT1") >= 0)

        // A profile whose pack is gone is offered for cleanup, and only a second click removes it.
        if (!document.profiles)
            document.profiles = {}
        document.profiles["orphan-self-test"] = { name: "Orphan", keys: {}, combos: [] }
        devKnownProfileKeys = [devProfileKey]
        expect("orphan detected", orphanProfileKeys().indexOf("orphan-self-test") >= 0)
        expect("a profile the library knows is not an orphan",
               orphanProfileKeys().indexOf(devProfileKey) < 0)
        requestCleanup()
        expect("cleanup waits for a second click",
               orphanProfileKeys().indexOf("orphan-self-test") >= 0)
        requestCleanup()
        expect("cleanup removed the orphan",
               document.profiles["orphan-self-test"] === undefined)

        if (profileTestMayWrite) {
            // Read it back through the bridge: the only check that says the profile reached the file and
            // not just `document`.
            mappingsLoaded = false
            document = null
            loadMappings()
            editingPack = true
            applyScope()
            expect("profile survived a reload", keyModel.get(0).key === 0
                   && keyModel.get(1).key === Qt.Key_Z)

            // Export and import are the same bytes the runtime reads: write one out, read it back, and
            // the profile has to survive both directions.
            var mapPath = bridge.inputMapPath
            var cut = Math.max(mapPath.lastIndexOf("/"), mapPath.lastIndexOf("\\"))
            var exportPath = mapPath.substring(0, cut + 1) + "profile-export-test.json"
            exportToPath(exportPath)
            expect("export wrote a file", bridge.readTextFile(exportPath).length > 0)
            importFromPath(exportPath)
            expect("import kept the profile", document.profiles[devProfileKey] !== undefined)
        }

        // Leave the page on the profile: the screenshot then shows what a configured pack looks like.
        editingPack = true
        applyScope()

        // The filter looks at the label, the AVK name and the key the row currently carries.
        searchText = "AVK_SOFT2"
        expect("search matches an AVK name", rowMatches(1) && !rowMatches(0))
        searchText = qsTr("Soft keys")
        expect("search matches a label", rowMatches(0) && rowMatches(1))
        searchText = "Z"
        expect("search matches a bound key", rowMatches(1) && !rowMatches(0))
        searchText = "zzz no such key"
        expect("search reports nothing", !anyMatch())
        expect("search reports nothing", !anyMatch())
        searchText = ""

        testingKeys = true
        runKeyTest(Qt.Key_Z, 0)
        expect("pack scope test resolves Z against its own table",
               testDetail.indexOf("AVK_SOFT2") >= 0)

        } catch (e) {
            // An exception here used to look exactly like a pass: the app kept running and the
            // screenshot path exited 0. The verdict is drawn on the page and an exception fails the run.
            failures.push("exception: " + e)
        }

        var ok = failures.length === 0
        conflictHint = ok ? "PROFILE-TEST ok"
                          : "PROFILE-TEST failed: " + failures.join("；")
        // A failing run quits before the screenshot, so the verdict also goes to a file next to the
        // scratch map — otherwise the only readable copy is the one nobody can see.
        if (profileTestMayWrite) {
            var verdictPath = bridge.inputMapPath
            var verdictCut = Math.max(verdictPath.lastIndexOf("/"), verdictPath.lastIndexOf("\\"))
            bridge.writeTextFile(verdictPath.substring(0, verdictCut + 1) + "profile-test-verdict.txt",
                                 conflictHint)
        }
        console.log(conflictHint + " saved=" + profileTestMayWrite)
        if (!ok)
            Qt.exit(1)
    }

    function beginComboCapture() {
        comboKey = 0
        comboMods = 0
        comboHint = ""
        capturingCombo = true
        forceActiveFocus()
    }

    function saveCombo() {
        if (comboKey <= 0) {
            comboHint = qsTr("Press a key, or modifier + key, e.g. C or Ctrl + K")
            return
        }
        var label = KeyLabels.chord(comboKey, comboMods)
        var duplicate = comboOwner(comboKey, comboMods, -1)
        if (duplicate !== null) {
            comboHint = qsTr("“%1” already has an extra key bound to %2 · %3")
                    .arg(label).arg(duplicate.label).arg(duplicate.avk)
            return
        }
        var shadowed = bindingOwner(comboKey, comboMods, -1)
        if (shadowed !== null) {
            comboHint = qsTr("“%1” is already bound to %2 · %3; an extra key preempts it — change that one first")
                    .arg(label).arg(shadowed.label).arg(shadowed.avk)
            return
        }
        var target = keyModel.get(targetCombo.currentIndex)
        comboModel.append({
            avk: target.avk,
            label: target.label,
            key: comboKey,
            mods: comboMods & KeyLabels.modifierMask,
            device: "keyboard"
        })
        comboKey = 0
        comboMods = 0
        comboHint = ""
        addingCombo = false
        capturingCombo = false
        targetCombo.currentIndex = 0
        saveMappings()
    }

    function cancelCombo() {
        addingCombo = false
        capturingCombo = false
        comboKey = 0
        comboMods = 0
        comboHint = ""
    }

    onCaptureIndexChanged: {
        if (captureIndex >= 0)
            forceActiveFocus()
    }

    onCapturingComboChanged: {
        if (capturingCombo)
            forceActiveFocus()
    }

    // The table is filled after the component completes, so its height is not final in that same turn;
    // a delayed scroll is what lets the --bottom dev flag land on the real bottom.
    Timer {
        id: bottomScroll
        interval: 350
        repeat: false
        onTriggered: root.contentY = Math.max(0, root.contentHeight - root.height)
    }

    // An armed cleanup disarms itself: a button that stays on "confirm" is a button that gets pressed by
    // accident two minutes later.
    // The profile test runs on a timer, not through Qt.callLater: callLater takes a function value, and
    // handing it a method name silently did nothing — a test that never ran looked exactly like a pass.
    Timer {
        interval: 250
        repeat: false
        running: root.devProfileTest
        onTriggered: root.runProfileTest()
    }

    Timer {
        id: cleanupDisarm
        interval: 4000
        repeat: false
        onTriggered: root.cleanupArmed = false
    }

    FileDialog {
        id: exportDialog
        title: qsTr("Export key mapping")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: [qsTr("JSON files (*.json)")]
        onAccepted: root.exportToPath(selectedFile.toString())
    }

    FileDialog {
        id: importDialog
        title: qsTr("Import key mapping")
        fileMode: FileDialog.OpenFile
        nameFilters: [qsTr("JSON files (*.json)")]
        onAccepted: root.importFromPath(selectedFile.toString())
    }

    // One of the two tables this page can edit.
    component ScopeChip: Rectangle {
        id: chip
        property string text: ""
        property bool active: false
        property bool usable: true
        signal clicked()

        width: labelText.width + 26
        height: 26
        radius: 3
        color: chip.active ? "#1a2440" : (hover.containsMouse && chip.usable ? "#171c26" : Theme.card)
        border.color: chip.active ? "#4564a8" : Theme.line
        opacity: chip.usable ? 1 : 0.45

        Text {
            id: labelText
            width: Math.min(implicitWidth, 240)
            anchors.centerIn: parent
            text: chip.text
            elide: Text.ElideMiddle
            color: chip.active ? "#a9c4ff" : Theme.dim
            font.pixelSize: 11
            font.family: Theme.sans
        }

        MouseArea {
            id: hover
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: if (chip.usable) chip.clicked()
        }
    }

    Column {
        id: column
        x: 22
        y: 22
        width: root.width - 44
        spacing: 16

        QPanel {
            width: parent.width
            title: qsTr("Key mapping")
            hint: root.editingPack ? qsTr("CURRENT MAPPINGS · this game") : qsTr("CURRENT MAPPINGS · default")
            actionText: qsTr("Reset to defaults")
            onAction: root.resetMappings()

            Column {
                width: parent.width

                Row {
                    width: parent.width
                    height: 44
                    spacing: 8

                    ScopeChip {
                        text: qsTr("Default (all games)")
                        active: !root.editingPack
                        onClicked: root.switchScope(false)
                    }

                    ScopeChip {
                        text: root.packScopeText()
                        active: root.editingPack
                        usable: root.scopeKey !== ""
                        onClicked: root.switchScope(true)
                    }

                    ScopeChip {
                        visible: root.editingPack && root.hasProfile()
                        text: qsTr("Delete this game’s mapping")
                        onClicked: root.deleteProfile()
                    }
                }

                // Profiles whose game is gone. Hidden until the library has produced something, because
                // with an empty scan every profile looks orphaned and "clean up" would mean "delete all".
                Item {
                    visible: root.canJudgeOrphans()
                    width: parent.width
                    height: visible ? 38 : 0

                    Text {
                        anchors.left: parent.left
                        anchors.right: cleanupChip.left
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: qsTr("%1 mapping(s) belong to games that are no longer in the library:").arg(root.orphanProfileKeys().length)
                              + root.orphanNames().slice(0, 4).join("、")
                              + (root.orphanNames().length > 4 ? qsTr(" etc.") : "")
                        color: "#e0a94b"
                        font.pixelSize: 10
                        font.family: Theme.sans
                        elide: Text.ElideRight
                    }

                    ScopeChip {
                        id: cleanupChip
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.cleanupArmed ? qsTr("Confirm cleanup") : qsTr("Clean up unused mappings")
                        onClicked: root.requestCleanup()
                    }
                }

                Item {
                    width: parent.width
                    height: 46

                    Rectangle {
                        id: searchBox
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: 260
                        height: 28
                        radius: 3
                        color: "#10181c"
                        border.color: searchInput.activeFocus ? Theme.brand : "#2a3140"

                        TextInput {
                            id: searchInput
                            anchors.fill: parent
                            anchors.leftMargin: 9
                            anchors.rightMargin: 9
                            verticalAlignment: TextInput.AlignVCenter
                            color: "#c9d3e2"
                            font.pixelSize: 11
                            font.family: Theme.mono
                            selectByMouse: true
                            clip: true
                            onTextChanged: root.searchText = text
                        }

                        Text {
                            x: 9
                            anchors.verticalCenter: parent.verticalCenter
                            visible: searchInput.text === ""
                            text: qsTr("Search name / AVK / key")
                            color: "#4d566a"
                            font.pixelSize: 11
                            font.family: Theme.mono
                        }
                    }

                    ScopeChip {
                        id: clearSearchChip
                        anchors.left: searchBox.right
                        anchors.leftMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.searchText !== ""
                        text: qsTr("Clear search")
                        onClicked: {
                            searchInput.text = ""
                            root.searchText = ""
                        }
                    }

                    Text {
                        anchors.left: clearSearchChip.right
                        anchors.leftMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.searchText !== "" && !root.anyMatch()
                        text: qsTr("No matching keys")
                        color: "#e0a94b"
                        font.pixelSize: 10
                        font.family: Theme.sans
                    }

                    ScopeChip {
                        anchors.right: exportChip.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: qsTr("Import")
                        onClicked: importDialog.open()
                    }

                    ScopeChip {
                        id: exportChip
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: qsTr("Export")
                        onClicked: exportDialog.open()
                    }
                }

                // The search row is the table's toolbar, so it ends where the table begins.
                Rectangle {
                    width: parent.width
                    height: 1
                    color: Theme.rowLine
                }

                Item { width: parent.width; height: 6 }

                Repeater {
                    model: keyModel
                    Item {
                        id: row
                        property bool rowVisible: root.rowMatches(index)
                        property bool showSection: rowVisible && root.isSectionHead(index)
                        visible: rowVisible
                        width: parent.width
                        height: rowVisible ? (showSection ? 30 : 0) + 48 : 0

                        Text {
                            id: sectionLabel
                            visible: row.showSection
                            width: parent.width
                            height: 30
                            topPadding: 8
                            verticalAlignment: Text.AlignVCenter
                            text: section
                            color: Theme.dim
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            font.family: Theme.sans
                        }

                        Item {
                            y: row.showSection ? 30 : 0
                            width: parent.width
                            height: 48

                            Rectangle {
                                id: glyphBox
                                x: 0
                                anchors.verticalCenter: parent.verticalCenter
                                width: 24
                                height: 24
                                radius: 5
                                color: "#181d26"
                                border.color: "#242b37"
                                Text {
                                    anchors.centerIn: parent
                                    text: glyph
                                    color: Theme.dim
                                    font.pixelSize: 10
                                    font.family: Theme.mono
                                }
                            }

                            Column {
                                anchors.left: glyphBox.right
                                anchors.leftMargin: 9
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 2

                                Text {
                                    text: label
                                    color: Theme.text
                                    font.pixelSize: 13
                                    font.family: Theme.sans
                                }

                                Text {
                                    text: avk
                                    color: "#5f697c"
                                    font.pixelSize: 10
                                    font.family: Theme.mono
                                }
                            }

                            Row {
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 10

                                Rectangle {
                                    width: Math.max(44, keyText.implicitWidth + 18)
                                    height: 27
                                    radius: 3
                                    color: root.captureIndex === index ? "#1a2440" : "#181d26"
                                    border.color: root.captureIndex === index ? "#4564a8" : "#2a3140"
                                    Text {
                                        id: keyText
                                        anchors.centerIn: parent
                                        text: root.captureIndex === index
                                              ? qsTr("Press a key…")
                                              : root.textFor(key, mods)
                                        color: root.captureIndex === index ? "#a9c4ff"
                                               : (key > 0 ? "#c9d3e2" : "#525c6f")
                                        font.pixelSize: 11
                                        font.family: Theme.mono
                                    }
                                    SequentialAnimation on opacity {
                                        running: root.captureIndex === index
                                        loops: Animation.Infinite
                                        NumberAnimation { from: 1; to: 0.45; duration: 550 }
                                        NumberAnimation { from: 0.45; to: 1; duration: 550 }
                                    }
                                }

                                // Only shown while the row is bound: an empty row has nothing to clear,
                                // and a disabled-looking button on every row would read as broken.
                                Rectangle {
                                    width: 46
                                    height: 26
                                    radius: 3
                                    visible: key > 0
                                    color: clearBtn.containsMouse ? Theme.cardHi : Theme.card
                                    border.color: clearBtn.containsMouse ? Theme.line2 : Theme.line
                                    Text {
                                        anchors.centerIn: parent
                                        text: qsTr("Clear")
                                        color: "#7d8798"
                                        font.pixelSize: 11
                                        font.family: Theme.sans
                                    }
                                    MouseArea {
                                        id: clearBtn
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.captureIndex = -1
                                            root.unbind(index)
                                        }
                                    }
                                }

                                Rectangle {
                                    width: 54
                                    height: 26
                                    radius: 3
                                    color: mapBtn.containsMouse ? Theme.cardHi : Theme.card
                                    border.color: mapBtn.containsMouse ? Theme.line2 : Theme.line
                                    Text {
                                        anchors.centerIn: parent
                                        text: root.captureIndex === index ? qsTr("Cancel") : qsTr("Change")
                                        color: Theme.dim
                                        font.pixelSize: 11
                                        font.family: Theme.sans
                                    }
                                    MouseArea {
                                        id: mapBtn
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.captureIndex = root.captureIndex === index ? -1 : index
                                            root.conflictHint = ""
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                height: 1
                                color: Theme.rowLine
                            }
                        }
                    }
                }

                Text {
                    visible: root.conflictHint !== ""
                    width: parent.width
                    topPadding: 12
                    bottomPadding: 14
                    text: root.conflictHint
                    color: "#e0a94b"
                    font.pixelSize: 10
                    font.family: Theme.sans
                    wrapMode: Text.Wrap
                }
            }
        }

        QPanel {
            width: parent.width
            title: qsTr("Extra keys")
            hint: "EXTRA BINDINGS"

            Column {
                width: parent.width
                spacing: 0

                // The button is anchored to the panel's edge and the caption takes what is left, with
                // elision — a spacer sized from a guess at the caption's width pushed the button off the
                // panel as soon as the caption got longer than the guess.
                Item {
                    width: parent.width
                    height: 38

                    Rectangle {
                        id: addButton
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(132, addCaption.implicitWidth + 26)
                        height: 27
                        radius: 3
                        color: addBtn.containsMouse ? "#1a2440" : Theme.card
                        border.color: addBtn.containsMouse ? "#4564a8" : "#2a3140"

                        Text {
                            id: addCaption
                            anchors.centerIn: parent
                            text: qsTr("+ Add an extra key")
                            color: "#a9c4ff"
                            font.pixelSize: 11
                            font.family: Theme.sans
                        }
                        MouseArea {
                            id: addBtn
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.addingCombo = true
                                root.comboHint = ""
                            }
                        }
                    }

                    Text {
                        anchors.left: parent.left
                        anchors.right: addButton.left
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        // A plain key is allowed: one AVK often needs a second trigger, and demanding a
                        // modifier for it was the reason two soft keys could not share one hand.
                        text: qsTr("Give an AVK a second key (modifiers allowed)")
                        color: Theme.mute
                        font.pixelSize: 11
                        font.family: Theme.sans
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    visible: root.addingCombo
                    width: parent.width
                    height: 76
                    color: "#141821"
                    radius: 3
                    border.color: "#242b37"

                    Row {
                        x: 10
                        y: 10
                        spacing: 8

                        ComboBox {
                            id: targetCombo
                            width: 230
                            height: 30
                            model: keyModel
                            textRole: "label"
                            currentIndex: 0

                            background: Rectangle {
                                color: "#10181c"
                                radius: 3
                                border.color: targetCombo.activeFocus ? Theme.brand : "#2a3140"
                            }

                            contentItem: Text {
                                leftPadding: 9
                                rightPadding: 24
                                text: targetCombo.displayText
                                color: "#c9d3e2"
                                font.pixelSize: 11
                                font.family: Theme.mono
                                verticalAlignment: Text.AlignVCenter
                                elide: Text.ElideRight
                            }

                            popup: Popup {
                                y: targetCombo.height
                                width: targetCombo.width
                                padding: 1

                                contentItem: ListView {
                                    clip: true
                                    implicitHeight: Math.min(contentHeight, 260)
                                    model: targetCombo.popup.visible ? targetCombo.delegateModel : null
                                    currentIndex: targetCombo.highlightedIndex
                                    ScrollIndicator.vertical: ScrollIndicator {}
                                }

                                background: Rectangle {
                                    color: "#141821"
                                    radius: 3
                                    border.color: "#2a3140"
                                }
                            }

                            delegate: ItemDelegate {
                                width: targetCombo.width
                                contentItem: Text {
                                    text: model.label + " · " + model.avk
                                    color: highlighted ? "#d6e3ff" : "#c9d3e2"
                                    font.pixelSize: 11
                                    font.family: Theme.mono
                                    verticalAlignment: Text.AlignVCenter
                                    elide: Text.ElideRight
                                }
                                background: Rectangle {
                                    color: highlighted ? "#254a43" : "transparent"
                                }
                            }
                        }

                        Rectangle {
                            width: 200
                            height: 30
                            radius: 3
                            color: root.capturingCombo ? "#1a2440" : "#10181c"
                            border.color: root.capturingCombo ? "#4564a8" : "#2a3140"
                            Text {
                                anchors.centerIn: parent
                                text: root.comboKey > 0
                                      ? KeyLabels.chord(root.comboKey, root.comboMods)
                                      : (root.capturingCombo
                                         ? (root.comboMods !== 0
                                            ? KeyLabels.modifiersText(root.comboMods) + " + …"
                                            : "按下按键…")
                                         : qsTr("Click to record a key"))
                                color: root.comboKey > 0 ? "#a9c4ff" : Theme.mute
                                font.pixelSize: 11
                                font.family: Theme.mono
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.beginComboCapture()
                            }
                        }

                        Rectangle {
                            width: 52
                            height: 30
                            radius: 3
                            color: "#2a3f6e"
                            border.color: "#4564a8"
                            Text {
                                anchors.centerIn: parent
                                text: qsTr("Save")
                                color: "#d6e3ff"
                                font.pixelSize: 11
                                font.family: Theme.sans
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.saveCombo()
                            }
                        }

                        Rectangle {
                            width: 52
                            height: 30
                            radius: 3
                            color: Theme.card
                            border.color: "#2a3140"
                            Text {
                                anchors.centerIn: parent
                                text: qsTr("Cancel")
                                color: Theme.dim
                                font.pixelSize: 11
                                font.family: Theme.sans
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.cancelCombo()
                            }
                        }
                    }

                    Text {
                        x: 10
                        y: 48
                        text: root.comboHint !== "" ? root.comboHint : qsTr("A key or chord, e.g. C or Ctrl + K")
                        color: root.comboHint !== "" ? "#e0a94b" : "#525c6f"
                        font.pixelSize: 10
                        font.family: Theme.sans
                    }
                }

                Repeater {
                    model: comboModel
                    Item {
                        width: parent.width
                        height: 44

                        Column {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            Text {
                                text: label
                                color: Theme.text
                                font.pixelSize: 13
                                font.family: Theme.sans
                            }

                            Text {
                                text: avk
                                color: "#5f697c"
                                font.pixelSize: 10
                                font.family: Theme.mono
                            }
                        }

                        Row {
                            anchors.right: removeBtn.left
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 5

                            Repeater {
                                model: root.chipsOf(key, mods)
                                Rectangle {
                                    width: Math.max(34, partText.implicitWidth + 16)
                                    height: 25
                                    radius: 3
                                    color: "#181d26"
                                    border.color: "#2a3140"
                                    Text {
                                        id: partText
                                        anchors.centerIn: parent
                                        text: modelData
                                        color: "#c9d3e2"
                                        font.pixelSize: 11
                                        font.family: Theme.mono
                                    }
                                }
                            }
                        }

                        Rectangle {
                            id: removeBtn
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: 46
                            height: 25
                            radius: 3
                            color: removeArea.containsMouse ? Theme.cardHi : Theme.card
                            border.color: removeArea.containsMouse ? Theme.line2 : Theme.line
                            Text {
                                anchors.centerIn: parent
                                text: qsTr("Delete")
                                color: "#7d8798"
                                font.pixelSize: 11
                                font.family: Theme.sans
                            }
                            MouseArea {
                                id: removeArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                comboModel.remove(index)
                                root.saveMappings()
                            }
                            }
                        }

                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: 1
                            color: Theme.rowLine
                        }
                    }
                }

                Text {
                    visible: comboModel.count === 0 && !root.addingCombo
                    width: parent.width
                    topPadding: 22
                    bottomPadding: 22
                    horizontalAlignment: Text.AlignHCenter
                    text: qsTr("No extra keys yet")
                    color: "#525c6f"
                    font.pixelSize: 11
                    font.family: Theme.sans
                }
            }
        }

        QPanel {
            width: parent.width
            title: qsTr("Window shortcuts")
            hint: "SHORTCUTS"

            Column {
                width: parent.width
                spacing: 8

                Repeater {
                    model: [
                        { action: "rotate", label: qsTr("Rotate the screen") },
                        { action: "pause", label: qsTr("Pause / resume") },
                        { action: "screenshot", label: qsTr("Screenshot") },
                        { action: "exit", label: qsTr("Exit the game") }
                    ]

                    delegate: Item {
                        required property var modelData
                        width: parent.width
                        height: 32

                        Text {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.label
                            color: "#c9d3e2"
                            font.pixelSize: 12
                            font.family: Theme.sans
                        }

                        Rectangle {
                            id: shortcutChip
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: 132
                            height: 28
                            radius: 3
                            color: root.shortcutCapture === modelData.action ? "#1a2440" : "#10181c"
                            border.color: root.shortcutCapture === modelData.action ? "#4564a8" : "#2a3140"

                            Text {
                                anchors.centerIn: parent
                                text: root.shortcutCapture === modelData.action
                                      ? qsTr("Press a key…")
                                      : root.shortcutText(modelData.action)
                                color: root.shortcutCapture === modelData.action ? "#a9c4ff" : Theme.dim
                                font.pixelSize: 11
                                font.family: Theme.mono
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.beginShortcutCapture(modelData.action)
                            }
                        }
                    }
                }

                Text {
                    width: parent.width
                    visible: root.shortcutHint !== ""
                    text: root.shortcutHint
                    color: "#d08a6a"
                    font.pixelSize: 10
                    font.family: Theme.sans
                    wrapMode: Text.WordWrap
                }

                Text {
                    width: parent.width
                    text: qsTr("Shortcuts belong to the window and work while a game is running; they are never sent to the game")
                    color: "#525c6f"
                    font.pixelSize: 10
                    font.family: Theme.sans
                    wrapMode: Text.WordWrap
                }
            }
        }

        QPanel {
            width: parent.width
            title: qsTr("Key test")
            hint: "KEY TEST"

            Item {
                width: parent.width
                height: 56

                Rectangle {
                    id: testBox
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: 220
                    height: 30
                    radius: 3
                    color: root.testingKeys ? "#1a2440" : "#10181c"
                    border.color: root.testingKeys ? "#4564a8" : "#2a3140"

                    Text {
                        anchors.centerIn: parent
                        text: root.testingKeys
                              ? (root.testResult !== "" ? root.testResult : "按下按键…")
                              : qsTr("Click to start testing")
                        color: root.testingKeys ? "#a9c4ff" : Theme.mute
                        font.pixelSize: 11
                        font.family: Theme.mono
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.testingKeys) {
                                root.testingKeys = false
                                return
                            }
                            root.beginKeyTest()
                        }
                    }
                }

                Text {
                    anchors.left: testBox.right
                    anchors.leftMargin: 12
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.testDetail !== ""
                          ? root.testDetail
                          : (root.testingKeys
                             ? qsTr("Press Esc, or click again, to stop")
                             : (root.editingPack
                                ? qsTr("Tests this game’s table; nothing is sent to the game")
                                : qsTr("Tests the default table; nothing is sent to the game")))
                    color: root.testDetail !== "" ? "#c9d3e2" : "#525c6f"
                    font.pixelSize: 10
                    font.family: Theme.sans
                    elide: Text.ElideRight
                }
            }
        }
    }

    focus: captureIndex >= 0 || capturingCombo || testingKeys || shortcutCapture !== ""
    Keys.onPressed: (event) => {
        if (shortcutCapture !== "") {
            if (event.key === Qt.Key_Escape) {
                shortcutCapture = ""
                event.accepted = true
                return
            }
            if (KeyLabels.isModifier(event.key))
                return
            applyShortcutCapture(event.key, event.modifiers)
            event.accepted = true
            return
        }

        if (testingKeys) {
            if (event.key === Qt.Key_Escape) {
                testingKeys = false
                event.accepted = true
                return
            }
            if (KeyLabels.isModifier(event.key))
                return
            runKeyTest(event.key, event.modifiers)
            event.accepted = true
            return
        }

        if (capturingCombo) {
            if (event.key === Qt.Key_Escape) {
                capturingCombo = false
                comboKey = 0
                comboMods = 0
                event.accepted = true
                return
            }
            // A modifier only widens the chord; the capture ends on the first real key, so "Ctrl + K"
            // and a plain "C" are recorded by the same path.
            if (KeyLabels.isModifier(event.key)) {
                comboMods = (comboMods | event.modifiers | KeyLabels.modifierBit(event.key))
                        & KeyLabels.modifierMask
                event.accepted = true
                return
            }
            comboKey = event.key
            comboMods = (event.modifiers | comboMods) & KeyLabels.modifierMask
            capturingCombo = false
            event.accepted = true
            return
        }

        if (captureIndex < 0)
            return
        if (event.key === Qt.Key_Escape) {
            captureIndex = -1
            event.accepted = true
            return
        }
        if (KeyLabels.isModifier(event.key))
            return

        applyCapture(event.key, event.modifiers)
        event.accepted = true
    }
}