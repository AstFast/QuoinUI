pragma Singleton
import QtQuick

// The one place that turns a key and its modifiers into text, and back.
//
// Two views need this — the mapping table that writes a binding and the run view that reports the key
// the player just pressed — and a second copy of it is how the two end up disagreeing about what "Ctrl
// + Z" means. Nothing here is persisted: the mapping file holds the key code and the modifier bits, so
// spelling a key differently cannot invalidate a player's bindings. `parse` exists only to read files
// written before that was true.
QtObject {
    id: labels

    readonly property int modifierMask: Qt.ControlModifier | Qt.ShiftModifier
                                        | Qt.AltModifier | Qt.MetaModifier

    // Fixed order, so one key plus one set of modifiers has exactly one spelling.
    readonly property var modifierOrder: [
        { bit: Qt.ControlModifier, name: "Ctrl" },
        { bit: Qt.ShiftModifier, name: "Shift" },
        { bit: Qt.AltModifier, name: "Alt" },
        { bit: Qt.MetaModifier, name: "Win" }
    ]

    // Keys whose spelling is not their code. Anything outside this table still renders — as its code —
    // because a binding that cannot be named is better shown as a number than as nothing.
    readonly property var namedKeys: ({
        "Space": Qt.Key_Space,
        "Enter": Qt.Key_Return,
        "Tab": Qt.Key_Tab,
        "Backspace": Qt.Key_Backspace,
        "Esc": Qt.Key_Escape,
        "Insert": Qt.Key_Insert,
        "Delete": Qt.Key_Delete,
        "Home": Qt.Key_Home,
        "End": Qt.Key_End,
        "PageUp": Qt.Key_PageUp,
        "PageDown": Qt.Key_PageDown,
        "↑": Qt.Key_Up,
        "↓": Qt.Key_Down,
        "←": Qt.Key_Left,
        "→": Qt.Key_Right,
        "F1": Qt.Key_F1,
        "F2": Qt.Key_F2,
        "F3": Qt.Key_F3,
        "F4": Qt.Key_F4,
        "F5": Qt.Key_F5,
        "F6": Qt.Key_F6,
        "F7": Qt.Key_F7,
        "F8": Qt.Key_F8,
        "F9": Qt.Key_F9,
        "F10": Qt.Key_F10,
        "F11": Qt.Key_F11,
        "F12": Qt.Key_F12
    })

    function isModifier(key) {
        return key === Qt.Key_Control || key === Qt.Key_Shift
                || key === Qt.Key_Alt || key === Qt.Key_Meta
    }

    // The bit a modifier key stands for, so a capture can show "Ctrl + …" while it waits for the main key.
    function modifierBit(key) {
        if (key === Qt.Key_Control)
            return Qt.ControlModifier
        if (key === Qt.Key_Shift)
            return Qt.ShiftModifier
        if (key === Qt.Key_Alt)
            return Qt.AltModifier
        if (key === Qt.Key_Meta)
            return Qt.MetaModifier
        return 0
    }

    function modifiersText(modifiers) {
        var parts = []
        var bits = modifiers & modifierMask
        for (var i = 0; i < modifierOrder.length; ++i) {
            if (bits & modifierOrder[i].bit)
                parts.push(modifierOrder[i].name)
        }
        return parts.join(" + ")
    }

    function part(key) {
        if (key <= 0)
            return qsTr("Unbound")
        for (var name in namedKeys) {
            if (namedKeys[name] === key)
                return name
        }
        if (key >= 0x20 && key <= 0x7e)
            return String.fromCharCode(key).toUpperCase()
        return String(key)
    }

    function chord(key, modifiers) {
        if (key <= 0)
            return qsTr("Unbound")
        var prefix = modifiersText(modifiers)
        return prefix === "" ? part(key) : prefix + " + " + part(key)
    }

    // A single key as a token: the last piece of a chord.
    function parseKey(token) {
        if (token === undefined || token === "")
            return 0
        var text = String(token)
        if (namedKeys[text] !== undefined)
            return namedKeys[text]
        if (text.length === 1) {
            var code = text.toUpperCase().charCodeAt(0)
            if (code >= 0x20 && code <= 0x7e)
                return code
        }
        if (/^\d+$/.test(text))
            return Number(text)
        return 0
    }

    // "Ctrl + K" -> { key, modifiers }. Null means the text is not something this build writes, which
    // is the only honest answer for a file written by a version whose spelling we no longer know.
    function parse(text) {
        var raw = String(text)
        if (raw === "" || raw === qsTr("Unbound") || raw === "—")
            return { key: 0, modifiers: 0 }
        var pieces = raw.split(" + ")
        if (pieces.length === 0)
            return null
        var modifiers = 0
        for (var i = 0; i < pieces.length - 1; ++i) {
            var name = pieces[i]
            if (name === "Ctrl")
                modifiers |= Qt.ControlModifier
            else if (name === "Shift")
                modifiers |= Qt.ShiftModifier
            else if (name === "Alt")
                modifiers |= Qt.AltModifier
            else if (name === "Win" || name === "Meta")
                modifiers |= Qt.MetaModifier
            else
                return null
        }
        var key = parseKey(pieces[pieces.length - 1])
        if (key <= 0)
            return null
        return { key: key, modifiers: modifiers & modifierMask }
    }
}
