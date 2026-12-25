import QtQuick
import Quoin 1.0
import QtQuick.Controls
import QtQuick.Dialogs
import Qt.labs.settings 1.1

Rectangle {
    id: root
    property var pack: null
    property bool open: false
    property string iconUrl: ""
    property int iconWidth: 0
    property int iconHeight: 0
    signal close()
    signal launch()
    signal newClone()
    signal continueClone(string space)
    signal deleteClone(string space)
    signal configureKeys()
    /// The clone spaces of this pack, as `{ name, updated }`; the manager fills it when the drawer
    /// opens and after a delete.
    property var cloneRows: []
    property string legacyClonePath: ""

    // What the pack's own manifest says about itself, when the library found one to read: the name it
    // gives the app, its version and who published it. Empty when no manifest carried them, which is a
    // shape worth showing as nothing rather than as a paragraph of guesses.
    readonly property string detailLine: {
        if (!pack)
            return ""
        var parts = []
        if (pack.name && pack.name !== pack.title)
            parts.push(pack.name)
        if (pack.version)
            parts.push(qsTr("Version %1").arg(pack.version))
        if (pack.vendor)
            parts.push(pack.vendor)
        return parts.join(" · ")
    }

    width: Math.min(396, parent ? parent.width : 396)
    height: parent ? parent.height : 0
    /// 0 shut, 1 open. The *openness* is what animates; the position is derived from it and the
    /// window's width, so widening the window moves the drawer at once instead of sliding it there —
    /// which is what used to leave a strip of the page showing along the drawer's edge.
    property real slide: open ? 1 : 0
    x: parent ? parent.width - width * slide : 0
    color: "#10181c"
    border.color: Theme.line
    Behavior on slide { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

    /// The size this pack is launched at, when a person has chosen one here. Stored per pack, so a
    /// title that only draws at one size keeps that size while the rest of the library keeps theirs.
    ///
    /// `sizePrefs.category` has to match the one `Main.qml` reads at launch: two `Settings` objects
    /// on the same category are one store, which is how the choice survives the drawer closing.
    Settings {
        id: sizePrefs
        category: "packSize"
    }

    readonly property string sizeKey: root.pack ? root.pack.path : ""

    /// Per-pack font sizes, in their own store so a choice here never changes another title.
    /// The bridge reads the same category and key at launch; both sides use `sizeKey` as the
    /// first component, exactly as the screen-size store above does.
    Settings {
        id: fontPrefs
        category: "packFont"
    }

    /// Bumped when a size is written. `Settings.value` does not notify, so the inputs are
    /// refreshed through this counter rather than through a binding that user typing would break.
    property int fontToken: 0
    property string fontStatus: ""

    readonly property string fontNormalPx: {
        var token = root.fontToken
        return sizeKey !== "" ? String(fontPrefs.value(sizeKey + "/normal", "")) : ""
    }
    readonly property string fontLargePx: {
        var token = root.fontToken
        return sizeKey !== "" ? String(fontPrefs.value(sizeKey + "/large", "")) : ""
    }
    readonly property string fontAdvancePx: {
        var token = root.fontToken
        return sizeKey !== "" ? String(fontPrefs.value(sizeKey + "/advance", "")) : ""
    }
    readonly property string brewfontsPx: {
        var token = root.fontToken
        return sizeKey !== "" ? String(fontPrefs.value(sizeKey + "/brewfonts", "")) : ""
    }

    function refreshFontFields() {
        if (normalPxInput)
            normalPxInput.text = root.fontNormalPx
        if (largePxInput)
            largePxInput.text = root.fontLargePx
        if (advancePxInput)
            advancePxInput.text = root.fontAdvancePx
        if (brewfontsInput)
            brewfontsInput.text = root.brewfontsPx
    }

    function setFontCell(kind, text) {
        if (sizeKey === "")
            return
        var value = String(text).trim()
        if (value === "") {
            fontPrefs.setValue(sizeKey + "/" + kind, "")
        } else {
            var px = parseInt(value)
            if (!(px >= 4 && px <= 128)) {
                root.fontStatus = qsTr("Font sizes are 4–128 px")
                root.fontToken = root.fontToken + 1
                return
            }
            fontPrefs.setValue(sizeKey + "/" + kind, String(px))
        }
        root.fontStatus = ""
        root.fontToken = root.fontToken + 1
    }

    function setBrewfonts(text) {
        if (sizeKey === "")
            return
        var value = String(text).trim()
        if (value === "") {
            fontPrefs.setValue(sizeKey + "/brewfonts", "")
            root.fontStatus = ""
            root.fontToken = root.fontToken + 1
            return
        }
        var parts = value.split(",")
        var out = []
        for (var i = 0; i < parts.length && i < 11; ++i) {
            var px = parseInt(parts[i])
            if (!(px >= 0 && px <= 128)) {
                root.fontStatus = qsTr("BREWFONTS takes up to 11 values, 0–128 px")
                root.fontToken = root.fontToken + 1
                return
            }
            out.push(px)
        }
        fontPrefs.setValue(sizeKey + "/brewfonts", out.join(","))
        root.fontStatus = ""
        root.fontToken = root.fontToken + 1
    }

    function clearFontSizes() {
        if (sizeKey === "")
            return
        fontPrefs.setValue(sizeKey + "/normal", "")
        fontPrefs.setValue(sizeKey + "/large", "")
        fontPrefs.setValue(sizeKey + "/advance", "")
        fontPrefs.setValue(sizeKey + "/brewfonts", "")
        root.fontStatus = ""
        root.fontToken = root.fontToken + 1
    }

    /// A profile is `{"normal":16,"large":32,"brewfonts":[16,...]}`; the `_px` spellings the
    /// bridge writes are accepted too, so a file exported from a run can be imported back.
    function importFontSizes(path) {
        var text = bridge ? bridge.readTextFile(path) : ""
        try {
            var obj = JSON.parse(text)
            var normal = obj.normal !== undefined ? obj.normal : obj.normal_px
            var large = obj.large !== undefined ? obj.large : obj.large_px
            var advance = obj.advance !== undefined ? obj.advance : obj.advance_px
            var brew = obj.brewfonts !== undefined ? obj.brewfonts : obj.brewfonts_px
            if (normal !== undefined)
                setFontCell("normal", String(normal))
            if (large !== undefined)
                setFontCell("large", String(large))
            if (advance !== undefined)
                setFontCell("advance", String(advance))
            if (brew !== undefined)
                setBrewfonts(Array.isArray(brew) ? brew.join(",") : String(brew))
            root.fontStatus = qsTr("Imported font sizes")
        } catch (e) {
            root.fontStatus = qsTr("That file has no font sizes")
        }
    }

    onPackChanged: refreshFontFields()
    Component.onCompleted: refreshFontFields()
    onFontTokenChanged: refreshFontFields()

    /// What this pack launches at: the choice here, or what the library read from the pack itself.
    /// The handset this pack is launched as, when a person changed it here. `"follow"` is the
    /// setting, `"builtin"` is the reference machine, anything else is a profile file — three
    /// different answers that all need to survive the drawer closing.
    ///
    /// It is stored beside the size, in the same per-pack store, because they are the same kind of
    /// decision: this game, launched like this. Changing it here does not touch what every other
    /// launch uses, which is what makes it temporary.
    property int deviceToken: 0

    readonly property var deviceOptions: {
        var token = root.deviceToken
        var pack = root.pack
        var out = [{ label: qsTr("Follow settings"), path: "follow" },
                   { label: qsTr("Reference machine"), path: "builtin" }]
        var list = bridge ? bridge.deviceProfiles() : []
        for (var i = 0; i < list.length; ++i) {
            var entry = list[i]
            if (entry.builtin)
                continue
            out.push({ label: String(entry.name), path: String(entry.path) })
        }
        return out
    }

    readonly property string launchDevice: {
        var token = root.deviceToken
        if (!root.pack || sizeKey === "")
            return "follow"
        var stored = String(sizePrefs.value("device/" + sizeKey, ""))
        return stored === "" ? "follow" : stored
    }

    function deviceLabels() {
        var out = []
        for (var i = 0; i < deviceOptions.length; ++i)
            out.push(deviceOptions[i].label)
        return out
    }

    function deviceIndex() {
        for (var i = 0; i < deviceOptions.length; ++i) {
            if (deviceOptions[i].path === launchDevice)
                return i
        }
        return 0
    }

    function setDevice(path) {
        if (sizeKey === "")
            return
        if (path === "follow")
            sizePrefs.setValue("device/" + sizeKey, "")
        else
            sizePrefs.setValue("device/" + sizeKey, path)
        root.deviceToken = root.deviceToken + 1
    }

    /// The firmware this title is launched as, chosen per pack: the window's own answer, one of the
    /// two carrier presets, or one generation by name. `auto` is "follow the window's settings", the
    /// same shape the handset row uses, so a title that needs a different machine can have one while
    /// the rest of the library keeps the default.
    property int platformToken: 0

    readonly property var platformChoices: [
        { label: qsTr("Default (follow settings)"), value: "auto" },
        { label: "Classic 1.1", value: "classic-1.1" },
        { label: "Classic 1.2.3", value: "classic-1.2.3" },
        { label: "Classic 2.0", value: "classic-2.0" },
        { label: "Classic 3.1.2", value: "classic-3.1.2" },
        { label: "Classic 4.0.2", value: "classic-4.0.2" },
        { label: qsTr("KTF BREW"), value: "ktf" },
        { label: qsTr("EZ BREW"), value: "ez" }
    ]

    readonly property string launchPlatform: {
        var token = root.platformToken
        if (!root.pack || sizeKey === "")
            return "auto"
        var stored = String(sizePrefs.value("platform/" + sizeKey, ""))
        return stored === "" ? "auto" : stored
    }

    function platformLabels() {
        var out = []
        for (var i = 0; i < platformChoices.length; ++i)
            out.push(platformChoices[i].label)
        return out
    }

    function platformIndex() {
        for (var i = 0; i < platformChoices.length; ++i) {
            if (platformChoices[i].value === launchPlatform)
                return i
        }
        return 0
    }

    function setPlatform(value) {
        if (sizeKey === "")
            return
        if (value === "auto")
            sizePrefs.setValue("platform/" + sizeKey, "")
        else
            sizePrefs.setValue("platform/" + sizeKey, value)
        root.platformToken = root.platformToken + 1
    }

    /// EZ BREW is the one preset that has a middleware question behind it.
    readonly property bool ezBrew: launchPlatform === "ez"

    /// Whether the host's own provider answers the paid-content class, a middleware image is loaded
    /// with the pack, or neither. Only meaningful under EZ BREW; `none` is the reference machine.
    readonly property var premiumChoices: [
        { label: qsTr("None"), value: "none" },
        { label: qsTr("Built-in"), value: "builtin" },
        { label: qsTr("File…"), value: "file" }
    ]

    readonly property string launchPremium: {
        var token = root.platformToken
        if (!root.pack || sizeKey === "")
            return "none"
        var stored = String(sizePrefs.value("premium/" + sizeKey, ""))
        return stored === "" ? "none" : stored
    }

    readonly property string premiumFile: {
        var token = root.platformToken
        if (!root.pack || sizeKey === "")
            return ""
        return String(sizePrefs.value("premiumPath/" + sizeKey, ""))
    }

    function premiumLabels() {
        var out = []
        for (var i = 0; i < premiumChoices.length; ++i)
            out.push(premiumChoices[i].label)
        return out
    }

    function premiumIndex() {
        for (var i = 0; i < premiumChoices.length; ++i) {
            if (premiumChoices[i].value === launchPremium)
                return i
        }
        return 0
    }

    function premiumFileName() {
        if (premiumFile === "")
            return qsTr("No file chosen")
        var parts = premiumFile.split("/")
        return parts[parts.length - 1]
    }

    function setPremium(value) {
        if (sizeKey === "")
            return
        if (value === "none")
            sizePrefs.setValue("premium/" + sizeKey, "")
        else
            sizePrefs.setValue("premium/" + sizeKey, value)
        if (value === "builtin")
            sizePrefs.setValue("premiumPath/" + sizeKey, "")
        root.platformToken = root.platformToken + 1
    }

    function setPremiumPath(path) {
        if (sizeKey === "")
            return
        sizePrefs.setValue("premiumPath/" + sizeKey, path)
        sizePrefs.setValue("premium/" + sizeKey, "file")
        root.platformToken = root.platformToken + 1
    }

    /// Bumped whenever a size is chosen. `Settings.value` is not a notifying property, so the
    /// binding below is re-run by this counter instead — a drawer that kept showing the old size
    /// after a choice would be right about the store and wrong about what it displayed.
    property int sizeToken: 0

    readonly property var launchSize: {
        var token = root.sizeToken
        if (!root.pack)
            return { w: 0, h: 0, custom: false }
        var stored = sizeKey !== "" ? sizePrefs.value(sizeKey, "") : ""
        if (stored) {
            var parts = String(stored).split("x")
            var w = parseInt(parts[0])
            var h = parseInt(parts[1])
            if (w > 0 && h > 0)
                return { w: w, h: h, custom: true }
        }
        return { w: root.pack.width || 0, h: root.pack.height || 0, custom: false }
    }

    /// The presets a person can pick, in the order the menu shows them. The first is the pack's own
    /// answer, so "leave it alone" is a choice rather than an absence.
    /// What the pack itself asks for, as text. Shown beside the label and named in the first entry of
    /// the list, because "default" alone leaves the question this control exists to answer unanswered:
    /// a person cannot tell 320×240 that came from the pack from one they picked two windows ago.
    readonly property string nativeSize: root.pack && root.pack.width
        ? (root.pack.width + "×" + root.pack.height)
        : "—"

    readonly property var sizePresets: [
        { label: qsTr("Follow the pack") + "  ·  " + root.nativeSize, w: 0, h: 0 },
        { label: "176×220", w: 176, h: 220 },
        { label: "240×320", w: 240, h: 320 },
        { label: "320×240", w: 320, h: 240 },
        { label: "240×400", w: 240, h: 400 },
        { label: "320×480", w: 320, h: 480 },
        { label: "360×640", w: 360, h: 640 },
        { label: "480×800", w: 480, h: 800 }
    ]

    function presetLabels() {
        var out = []
        for (var i = 0; i < sizePresets.length; i++)
            out.push(sizePresets[i].label)
        return out
    }

    /// Which preset the stored choice is, or -1 for a size no preset covers.
    function presetIndex() {
        var size = launchSize
        var token = root.sizeToken
        if (!size.custom)
            return 0
        for (var i = 0; i < sizePresets.length; i++) {
            if (sizePresets[i].w === size.w && sizePresets[i].h === size.h)
                return i
        }
        return -1
    }

    function setSize(w, h) {
        if (!sizeKey)
            return
        if (w > 0 && h > 0)
            sizePrefs.setValue(sizeKey, w + "x" + h)
        else
            sizePrefs.setValue(sizeKey, "")
        root.sizeToken = root.sizeToken + 1
        root.sizeChanged()
    }

    signal sizeChanged()


    Column {
        anchors.fill: parent

        Rectangle {
            id: plate
            width: parent.width
            height: 150
            color: "#0b0d11"
            clip: true

            // The same picture the card shows, at the same whole-number scale: the drawer is the card
            // opened, so its art must not change size or crispness on the way in.
            Image {
                id: art
                anchors.centerIn: parent
                visible: root.iconUrl !== "" && status === Image.Ready
                source: root.iconUrl
                readonly property real fitScale: Math.min((plate.width - 40) / Math.max(1, root.iconWidth),
                                                          (plate.height - 24) / Math.max(1, root.iconHeight))
                readonly property real scaleFactor: fitScale >= 1 ? Math.floor(fitScale) : fitScale
                width: Math.max(1, Math.round(root.iconWidth * scaleFactor))
                height: Math.max(1, Math.round(root.iconHeight * scaleFactor))
                fillMode: Image.PreserveAspectFit
                smooth: fitScale < 1
                mipmap: false
            }

            Text {
                anchors.centerIn: parent
                visible: !art.visible
                text: String(root.pack ? root.pack.title : "").slice(0, 1).toUpperCase()
                color: "#2c3546"
                font.pixelSize: 54
                font.weight: Font.Bold
                font.family: Theme.sans
            }
        }

        Flickable {
            width: parent.width
            height: parent.height - plate.height - 68
            contentWidth: width
            contentHeight: body.height
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {}

            Column {
                id: body
                x: 20
                y: 18
                width: parent.width - 40
                spacing: 0

                Text {
                    width: parent.width
                    text: root.pack ? root.pack.title : ""
                    color: "#eaf0fb"
                    font.pixelSize: 19
                    font.weight: Font.DemiBold
                    font.family: Theme.sans
                    wrapMode: Text.Wrap
                }

                Item { width: parent.width; height: 14 }

                Text {
                    width: parent.width
                    visible: root.detailLine !== ""
                    text: root.detailLine
                    color: "#a8b2c2"
                    font.pixelSize: 13
                    font.family: Theme.sans
                    wrapMode: Text.Wrap
                    lineHeight: 1.75
                }

                Text {
                    width: parent.width
                    visible: root.detailLine === ""
                    text: qsTr("Local BREW app")
                    color: "#a8b2c2"
                    font.pixelSize: 13
                    font.family: Theme.sans
                    wrapMode: Text.Wrap
                    lineHeight: 1.75
                }

                Item { width: parent.width; height: 18 }

                SectionHead {
                    title: qsTr("Run settings")
                }

                Item { width: parent.width; height: 8 }

                // One setting is one label and one control, stacked. The row layout this replaced put
                // the label and the control side by side, which in a 396-pixel drawer left the
                // description no width of its own: it ran under the control, wrapped to three lines,
                // and made the panel look like it had been dropped. A column cannot collide with
                // itself, and a label that needs no explanation carries none.
                Column {
                    width: parent.width
                    spacing: 16

                    Column {
                        width: parent.width
                        spacing: 7

                        Item {
                            width: parent.width
                            height: sizeLabel.implicitHeight

                            Text {
                                id: sizeLabel
                                text: qsTr("Screen size")
                                color: "#d7dee9"
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                font.family: Theme.sans
                            }
                            // The size that will actually be used. Without it the only place the
                            // number appears is inside the control, where it is indistinguishable
                            // from the pack's own answer — which is the confusion this line exists
                            // to remove. The pack's own size is named in the list's first entry.
                            Text {
                                anchors.right: parent.right
                                anchors.baseline: sizeLabel.baseline
                                text: root.launchSize.w + "×" + root.launchSize.h
                                visible: root.launchSize.w > 0
                                color: "#b9c6dc"
                                font.pixelSize: 12
                                font.family: Theme.mono
                            }
                        }
                        PickCombo {
                            id: sizeBox
                            model: root.presetLabels()
                            currentIndex: Math.max(0, root.presetIndex())
                            onActivated: root.setSize(root.sizePresets[index].w, root.sizePresets[index].h)
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: 7

                        Text {
                            text: qsTr("Handset")
                            color: "#d7dee9"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            font.family: Theme.sans
                        }
                        PickCombo {
                            id: deviceBox
                            model: root.deviceLabels()
                            currentIndex: Math.max(0, root.deviceIndex())
                            onActivated: root.setDevice(root.deviceOptions[index].path)
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: 7

                        Text {
                            text: qsTr("Platform")
                            color: "#d7dee9"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            font.family: Theme.sans
                        }
                        PickCombo {
                            id: platformBox
                            model: root.platformLabels()
                            currentIndex: Math.max(0, root.platformIndex())
                            onActivated: {
                                root.setPlatform(root.platformChoices[index].value)
                                // Choosing writes `currentIndex`, which drops the binding above —
                                // and with it the drawer's ability to show the *next* pack's choice.
                                // Re-arm it so the control follows the pack, not the last click.
                                currentIndex = Qt.binding(function () {
                                    return Math.max(0, root.platformIndex())
                                })
                            }
                        }
                        // The middleware question only exists under EZ BREW: every other preset
                        // either has none (the classic firmware answers the class itself or refuses
                        // it) or was never seen to ask. Showing it always would suggest a choice that
                        // does nothing on the machines above.
                        Column {
                            width: parent.width
                            spacing: 5
                            visible: root.ezBrew

                            Text {
                                text: qsTr("Load iPremium")
                                color: "#8e9bb0"
                                font.pixelSize: 10
                                font.family: Theme.sans
                            }
                            PickCombo {
                                id: premiumBox
                                model: root.premiumLabels()
                                currentIndex: Math.max(0, root.premiumIndex())
                                onActivated: {
                                    root.setPremium(root.premiumChoices[index].value)
                                    currentIndex = Qt.binding(function () {
                                        return Math.max(0, root.premiumIndex())
                                    })
                                }
                            }
                            Row {
                                width: parent.width
                                height: choosePremium.height
                                spacing: 8
                                visible: root.launchPremium === "file"

                                Text {
                                    width: parent.width - choosePremium.width - 8
                                    height: parent.height
                                    text: root.premiumFileName()
                                    color: root.premiumFile === "" ? "#6f7a8c" : "#b9c6dc"
                                    font.pixelSize: 10
                                    font.family: Theme.mono
                                    elide: Text.ElideMiddle
                                    verticalAlignment: Text.AlignVCenter
                                }
                                MiniButton {
                                    id: choosePremium
                                    text: qsTr("Choose file…")
                                    onClicked: premiumDialog.open()
                                }
                            }
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: 7

                        Text {
                            text: qsTr("Font sizes")
                            color: "#d7dee9"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            font.family: Theme.sans
                        }
                        Row {
                            width: parent.width
                            spacing: 10

                            Column {
                                width: (parent.width - 10) / 2
                                spacing: 4
                                Text {
                                    text: qsTr("Normal px")
                                    color: "#8e9bb0"
                                    font.pixelSize: 10
                                    font.family: Theme.sans
                                }
                                Rectangle {
                                    width: parent.width
                                    height: 28
                                    radius: 4
                                    color: "#0d1117"
                                    border.color: "#2a3342"
                                    TextInput {
                                        id: normalPxInput
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        verticalAlignment: TextInput.AlignVCenter
                                        color: "#d7dee9"
                                        font.pixelSize: 12
                                        font.family: Theme.mono
                                        selectByMouse: true
                                        validator: IntValidator { bottom: 4; top: 128 }
                                        onEditingFinished: root.setFontCell("normal", text)
                                    }
                                }
                            }
                            Column {
                                width: (parent.width - 10) / 2
                                spacing: 4
                                Text {
                                    text: qsTr("Large px")
                                    color: "#8e9bb0"
                                    font.pixelSize: 10
                                    font.family: Theme.sans
                                }
                                Rectangle {
                                    width: parent.width
                                    height: 28
                                    radius: 4
                                    color: "#0d1117"
                                    border.color: "#2a3342"
                                    TextInput {
                                        id: largePxInput
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        verticalAlignment: TextInput.AlignVCenter
                                        color: "#d7dee9"
                                        font.pixelSize: 12
                                        font.family: Theme.mono
                                        selectByMouse: true
                                        validator: IntValidator { bottom: 4; top: 128 }
                                        onEditingFinished: root.setFontCell("large", text)
                                    }
                                }
                            }
                        }
                        Column {
                            width: parent.width
                            spacing: 4
                            Text {
                                text: qsTr("Advance px")
                                color: "#8e9bb0"
                                font.pixelSize: 10
                                font.family: Theme.sans
                            }
                            Rectangle {
                                width: parent.width
                                height: 28
                                radius: 4
                                color: "#0d1117"
                                border.color: "#2a3342"
                                TextInput {
                                    id: advancePxInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 8
                                    verticalAlignment: TextInput.AlignVCenter
                                    color: "#d7dee9"
                                    font.pixelSize: 12
                                    font.family: Theme.mono
                                    selectByMouse: true
                                    validator: IntValidator { bottom: 4; top: 128 }
                                    onEditingFinished: root.setFontCell("advance", text)
                                }
                            }
                        }
                        Text {
                            width: parent.width
                            text: qsTr("Cell height in pixels; empty follows the handset")
                            color: "#6f7b90"
                            font.pixelSize: 10
                            font.family: Theme.sans
                            wrapMode: Text.WordWrap
                        }
                        Text {
                            text: qsTr("BREWFONTS px (11, comma-separated)")
                            color: "#8e9bb0"
                            font.pixelSize: 10
                            font.family: Theme.sans
                        }
                        Rectangle {
                            width: parent.width
                            height: 28
                            radius: 4
                            color: "#0d1117"
                            border.color: "#2a3342"
                            TextInput {
                                id: brewfontsInput
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                verticalAlignment: TextInput.AlignVCenter
                                color: "#d7dee9"
                                font.pixelSize: 12
                                font.family: Theme.mono
                                selectByMouse: true
                                onEditingFinished: root.setBrewfonts(text)
                            }
                        }
                        Row {
                            spacing: 14
                            Text {
                                text: qsTr("Import…")
                                color: "#7fb3ff"
                                font.pixelSize: 10
                                font.family: Theme.sans
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: fontSizeDialog.open()
                                }
                            }
                            Text {
                                text: qsTr("Reset")
                                color: "#7fb3ff"
                                font.pixelSize: 10
                                font.family: Theme.sans
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.clearFontSizes()
                                }
                            }
                        }
                        Text {
                            width: parent.width
                            text: root.fontStatus
                            color: "#e0a070"
                            font.pixelSize: 10
                            font.family: Theme.sans
                            elide: Text.ElideRight
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: 7

                        Text {
                            text: qsTr("Colour depth")
                            color: "#d7dee9"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            font.family: Theme.sans
                        }
                        Segmented {
                            options: ["32 bpp", "16 bpp", "8 bpp"]
                            currentIndex: bridge ? [32, 16, 8].indexOf(bridge.colorDepth) : 0
                            onChanged: if (bridge)
                                           bridge.colorDepth = [32, 16, 8][index]
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: 7

                        Text {
                            text: qsTr("Upscale")
                            color: "#d7dee9"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            font.family: Theme.sans
                        }
                        Segmented {
                            options: [qsTr("Nearest"), qsTr("Linear"), qsTr("Enhanced"), qsTr("Pixel art")]
                            currentIndex: bridge ? bridge.scaleFilter : 0
                            onChanged: if (bridge)
                                           bridge.scaleFilter = index
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: 7

                        Text {
                            text: qsTr("Rotation")
                            color: "#d7dee9"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            font.family: Theme.sans
                        }
                        Segmented {
                            options: ["0°", "90°", "180°", "270°"]
                            currentIndex: bridge ? Math.round(bridge.rotation / 90) % 4 : 0
                            onChanged: if (bridge)
                                           bridge.rotation = index * 90
                        }
                    }
                }

                Item { width: parent.width; height: 10 }

                Text {
                    width: parent.width
                    text: qsTr("Source") + " · " + qsTr("Local library")
                    color: "#525c6f"
                    font.pixelSize: 10
                    font.family: Theme.mono
                }

                Item { width: parent.width; height: 18 }

                // A library is named as one where a person decides whether to launch it, not only on
                // the card: the launch button keeps working, because a declaration is not a verdict.
                Item {
                    width: parent.width
                    height: root.pack && root.pack.library === true ? note.implicitHeight + 14 : 0
                    visible: height > 0

                    Text {
                        id: note
                        width: parent.width
                        text: qsTr("Its manifest declares no applet: this is a library module, not a game")
                        color: Theme.dim
                        font.pixelSize: 11
                        font.family: Theme.sans
                        wrapMode: Text.Wrap
                        lineHeight: 1.5
                    }
                }

                Text {
                    width: parent.width
                    text: root.pack ? root.pack.path : ""
                    color: "#525c6f"
                    font.pixelSize: 10
                    font.family: Theme.mono
                    wrapMode: Text.WrapAnywhere
                }


                Item { width: parent.width; height: 18 }

                Text {
                    width: parent.width
                    text: qsTr("Clone spaces")
                    color: "#d7dee9"
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    font.family: Theme.sans
                }

                Item { width: parent.width; height: 6 }

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: qsTr("Each space keeps this game's own saves; start one to play alongside the other window.")
                    color: Theme.mute
                    font.pixelSize: 10
                    font.family: Theme.sans
                }

                Button {
                    width: parent.width
                    visible: root.legacyClonePath !== ""
                    text: qsTr("Open previous clone storage")
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Old spaces are preserved and are not merged automatically.")
                    onClicked: bridge.openPath(root.legacyClonePath)
                }

                Item { width: parent.width; height: 8 }

                Repeater {
                    model: root.cloneRows
                    delegate: Rectangle {
                        width: parent.width
                        height: 34
                        radius: 3
                        color: "#10181c"
                        border.color: Theme.line

                        Text {
                            x: 10
                            anchors.verticalCenter: parent.verticalCenter
                            width: 120
                            text: modelData.name
                            color: "#d5dceb"
                            font.pixelSize: 11
                            font.family: Theme.mono
                            elide: Text.ElideRight
                        }
                        Text {
                            x: 138
                            width: 130
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.updated
                            color: "#5a6478"
                            font.pixelSize: 9
                            font.family: Theme.mono
                            elide: Text.ElideRight
                        }
                        MiniButton {
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            text: qsTr("Continue")
                            onClicked: root.continueClone(modelData.name)
                        }
                        MiniButton {
                            anchors.right: parent.right
                            anchors.rightMargin: 92
                            anchors.verticalCenter: parent.verticalCenter
                            text: qsTr("Delete")
                            onClicked: root.deleteClone(modelData.name)
                        }
                    }
                }

                Text {
                    width: parent.width
                    visible: root.cloneRows.length === 0
                    text: qsTr("No clone yet")
                    color: Theme.mute
                    font.pixelSize: 10
                    font.family: Theme.sans
                }

                Item { width: parent.width; height: 8 }

                MiniButton {
                    text: qsTr("New clone")
                    onClicked: root.newClone()
                }

                Item { width: parent.width; height: 18 }
            }
        }

        Rectangle {
            width: parent.width
            height: 68
            color: "#101319"
            border.color: Theme.line

            Row {
                anchors.fill: parent
                anchors.margins: 14
                spacing: 9

                Rectangle {
                    width: parent.width - 184
                    height: 36
                    radius: 3
                    gradient: Gradient {
                        GradientStop { position: 0; color: "#5b86ff" }
                        GradientStop { position: 1; color: "#3f6ae8" }
                    }
                    border.color: "#6a91ff"
                    Text {
                        anchors.centerIn: parent
                        text: qsTr("▶ Launch")
                        color: "white"
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        font.family: Theme.sans
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.launch()
                    }
                }

                // A clone opens the same pack in a new window with its own save space.
                Rectangle {
                    width: 86
                    height: 36
                    radius: 3
                    color: cloneBtn.containsMouse ? "#1a2030" : Theme.cardHi
                    border.color: cloneBtn.containsMouse ? "#3a4459" : "#2a3140"
                    Text {
                        anchors.centerIn: parent
                        text: qsTr("Clone")
                        color: "#9aa6ba"
                        font.pixelSize: 13
                        font.family: Theme.sans
                    }
                    MouseArea {
                        id: cloneBtn
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.newClone()
                    }
                }

                // A pack's keys are edited on the mapping page, scoped to this pack; the drawer is where
                // a player looks for "this game's settings", so the door belongs here.
                Rectangle {
                    width: 76
                    height: 36
                    radius: 3
                    color: keysBtn.containsMouse ? "#1a2030" : Theme.cardHi
                    border.color: keysBtn.containsMouse ? "#3a4459" : "#2a3140"
                    Text {
                        anchors.centerIn: parent
                        text: qsTr("Keys")
                        color: "#9aa6ba"
                        font.pixelSize: 13
                        font.family: Theme.sans
                    }
                    MouseArea {
                        id: keysBtn
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.configureKeys()
                    }
                }

                Rectangle {
                    width: 90
                    height: 36
                    radius: 3
                    color: Theme.cardHi
                    border.color: "#2a3140"
                    Text {
                        anchors.centerIn: parent
                        text: qsTr("Close")
                        color: Theme.dim
                        font.pixelSize: 13
                        font.family: Theme.sans
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.close()
                    }
                }
            }
        }
    }
    /// One labelled value in the metadata grid: the small grey caption above the value, on a panel
    /// that is one shade lighter than the drawer.
    /// A combo box that can be read. The stock one draws its text in `palette.buttonText`, which in
    /// this panel came out a grey barely lighter than the field — legible in a screenshot and not on
    /// a screen. The value and the arrow are stated here instead of inherited, and the field is
    /// raised far enough off the drawer's background to be seen as a control.
    component PickCombo: ComboBox {
        id: pick
        width: parent ? parent.width : 200
        height: 36
        leftPadding: 12
        rightPadding: 12
        font.pixelSize: 13
        font.family: Theme.sans

        background: Rectangle {
            radius: 3
            color: pick.hovered || pick.down ? "#222b3d" : "#1a2130"
            border.width: 1
            border.color: pick.activeFocus ? Theme.brand : "#333d50"
            Behavior on color { ColorAnimation { duration: 120 } }
        }
        contentItem: Text {
            leftPadding: 12
            rightPadding: pick.indicator.width + 8
            text: pick.displayText
            color: "#f4f8ff"
            font: pick.font
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }
        indicator: Text {
            x: pick.width - width - 12
            y: (pick.height - height) / 2
            text: "▾"
            color: "#b7c3d8"
            font.pixelSize: 13
        }
    }

    component MiniButton: Rectangle {
        id: mini
        property string text: ""
        signal clicked()
        width: caption.width + 22
        height: 24
        radius: 3
        color: miniArea.containsMouse ? "#242a37" : "#1a1f29"
        border.color: Theme.line
        Text {
            id: caption
            anchors.centerIn: parent
            text: mini.text
            color: Theme.text
            font.pixelSize: 10
            font.family: Theme.sans
        }
        MouseArea {
            id: miniArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: mini.clicked()
        }
    }

    FileDialog {
        id: fontSizeDialog
        title: qsTr("Import font sizes")
        nameFilters: [qsTr("Font size profiles (*.json)")]
        onAccepted: root.importFontSizes(bridge.localFilePath(selectedFile))
    }

    FileDialog {
        id: premiumDialog
        title: qsTr("Choose iPremium middleware")
        nameFilters: [qsTr("BREW modules (*.mod)")]
        onAccepted: root.setPremiumPath(bridge.localFilePath(selectedFile))
    }

}
