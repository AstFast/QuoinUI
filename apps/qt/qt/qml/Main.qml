import QtQuick
import Quoin 1.0
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import QtQuick.Dialogs
import QuoinNative 1.0
import Qt.labs.settings 1.1

ApplicationWindow {
    id: window
    width: 1140
    height: 640
    minimumWidth: 1024
    minimumHeight: 600
    visible: true
    color: Theme.bg
    title: bridge ? bridge.windowTitle : "QuoinHLE"
    font.family: Theme.sans
    font.pixelSize: Theme.baseSize
    Material.theme: Material.Dark
    Material.accent: Theme.brand
    Material.primary: Theme.side

    // `--root <folder>` wins, then whatever folder a person picked last, then the build's own
    // answer: `data/` beside the executable. That is the layout the library reads; a `Game/`
    // folder is no longer consulted, so a corpus has to be installed into the device tree or
    // chosen once through the picker.
    property string sessionRoot: {
        var args = Qt.application.arguments
        var index = args.indexOf("--root")
        if (index >= 0 && index + 1 < args.length)
            return args[index + 1]
        return ""
    }
    readonly property string rootPath: sessionRoot !== "" ? sessionRoot : (bridge ? (bridge.libraryRoot || bridge.defaultLibraryRoot()) : "")
    property bool workspaceReady: false
    onRootPathChanged: if (workspaceReady && !libraryGuide.visible) libraryScanTimer.restart()
    Binding { target: Theme; property: "appearance"; value: bridge.appearance }
    readonly property string activeTheme: Theme.themeId
    Timer { id: libraryScanTimer; interval: 0; onTriggered: bridge.scan(window.rootPath) }
    LibraryGuide {
        id: libraryGuide
        bridge: bridge
        onBrowse: folderDialog.open()
        onCompleted: {
            window.sessionRoot = ""
            libraryScanTimer.restart()
        }
    }
    property string view: "library"
    ReleaseNotice { id: releaseNotice; backend: bridge }
    property var allPacks: []
    property var filteredPacks: []
    property var recentPacks: []
    // The library is read one pack at a time, so the page can paint the ones already read and show a
    // progress bar for the rest instead of freezing until the last manifest has been opened.
    property bool scanning: false
    property int scanTotal: 0
    property int scanDone: 0
    property var selectedPack: null
    readonly property string selectedPackKey: selectedPack ? profileKeyOf(selectedPack) : ""
    // The profiles the current library can still claim. Anything else in the file is a leftover.
    readonly property var libraryProfileKeys: allPacks.map(function (pack) {
        return profileKeyOf(pack)
    })
    property var launchPack: null
    property bool drawerOpen: false
    property bool launchOpen: false
    property bool runOpen: false
    property bool runIsGuest: false
    property bool paused: false
    property bool splashDone: true
    property bool showSplash: false
    property real splashProgress: 0
    // True between "start was asked for" and "the module finished loading": the overlay stays up and
    // its clock keeps running while the load happens on the bridge's own thread.
    property bool launchStarting: false
    property int launchWidth: 240
    property int launchHeight: 320
    property string searchText: ""
    property bool sortByName: false
    // Workers finish while Qt is alive; the normal window teardown can then proceed.
    onClosing: (close) => {
        if (bridge)
            bridge.shutdown()
        close.accepted = true
    }

    readonly property var platformOptions: ["auto", "classic-1.1", "classic-1.2.3",
                                            "classic-2.0", "classic-3.1.2", "classic-4.0.2",
                                            "mp-7.12.5"]
    readonly property var carrierOptions: ["auto", "generic", "kddi", "ktf", "zeebo"]
    property string coreStatus: "HLE CORE READY"
    property int fps: 60
    property real runSeconds: 0
    property int frameCounter: 0
    property bool devDemo: Qt.application.arguments.indexOf("--demo") >= 0
    property bool devDrawer: Qt.application.arguments.indexOf("--drawer") >= 0
    property bool devBottom: Qt.application.arguments.indexOf("--bottom") >= 0
    property int devScroll: {
        var index = Qt.application.arguments.indexOf("--scroll")
        if (index < 0 || index + 1 >= Qt.application.arguments.length)
            return -1
        var value = parseInt(Qt.application.arguments[index + 1], 10)
        return isNaN(value) ? -1 : value
    }
    property bool devPlayFirst: Qt.application.arguments.indexOf("--play-first") >= 0
    /// A second window (opened with "New window") is a game window: its session ending takes the
    /// process with it, so exiting a game cannot leave an orphan manager behind.
    readonly property bool secondaryWindow: {
        for (var i = 0; i + 1 < Qt.application.arguments.length; ++i) {
            if (Qt.application.arguments[i] === "--instance"
                    && Qt.application.arguments[i + 1].indexOf("#") >= 0)
                return true
        }
        return false
    }
    // Which row of the library a dev launch starts: the library is alphabetical, so a screenshot of
    // "another game" has to name the one it means.
    property int devPackIndex: {
        var index = Qt.application.arguments.indexOf("--pack")
        if (index < 0 || index + 1 >= Qt.application.arguments.length)
            return 0
        var value = parseInt(Qt.application.arguments[index + 1], 10)
        return isNaN(value) ? 0 : Math.max(0, value)
    }
    property bool devLogTest: Qt.application.arguments.indexOf("--log-test") >= 0
    property bool devLogDemo: Qt.application.arguments.indexOf("--log-demo") >= 0
    // Drives the launch overlay itself (progress, then a synthetic session), because the overlay is the
    // step a start has to survive and `--demo` skips it.
    property bool devLaunchDemo: Qt.application.arguments.indexOf("--launch-demo") >= 0
    // The same overlay, but with a real pack from the library — the path the launch button takes.
    property bool devLaunchFirst: Qt.application.arguments.indexOf("--launch-first") >= 0
    // Launch, let it run, then launch it again: the second start is what left the first one's launch
    // screen behind.
    property bool devRelaunch: Qt.application.arguments.indexOf("--relaunch") >= 0
    property bool relaunched: false
    // `--switch-count N`: play, leave, play the next one, N times. A window that keeps the previous
    // game's picture shows it here after the second switch, not after the first.
    property int devSwitchCount: {
        var index = Qt.application.arguments.indexOf("--switch-count")
        if (index < 0 || index + 1 >= Qt.application.arguments.length)
            return 0
        var value = parseInt(Qt.application.arguments[index + 1], 10)
        return isNaN(value) ? 0 : Math.max(0, value)
    }
    property int switchesDone: 0
    property bool devPlayStarted: false
    // `--frame-dump <prefix>` writes the guest's own frame to `<prefix><time>.png` while the run is
    // open. Compared with `--shots`, it says whether a picture that looks composited is the frame
    // itself or something the window did on top of it.
    property string devFrameDumpPrefix: {
        var index = Qt.application.arguments.indexOf("--frame-dump")
        if (index >= 0 && index + 1 < Qt.application.arguments.length)
            return Qt.application.arguments[index + 1]
        return ""
    }

    function pad2(value) {
        return (value < 10 ? "0" : "") + value
    }

    property double logStartedAt: Date.now()
    property int logBytes: 0
    function clearLogs() {
        logModel.clear()
        logBytes = 0
        logStartedAt = Date.now()
        bridge.resetLogFilter()
    }
    Connections { target: bridge; function onLogPrivacyChanged() { window.clearLogs() } }
    function pushLog(level, message) {
        var now = new Date()
        var stamp = pad2(now.getHours()) + ":" + pad2(now.getMinutes()) + ":" + pad2(now.getSeconds())
        var safe = bridge.filterLogText(String(message))
        var size = bridge.logTextBytes(safe) + 128
        logModel.append({ t: bridge.logPrivacy ? "+" + ((Date.now() - logStartedAt) / 1000).toFixed(3) + "s" : stamp, lvl: level, msg: safe, bytes: size })
        logBytes += size
        // Deep enough to hold a whole session's worth of a talkative pack; the view filters and
        // exports whatever is here.
        while (logModel.count > 1000 || logBytes > 256 * 1024) {
            logBytes -= logModel.get(0).bytes
            logModel.remove(0)
        }
    }

    function hashOf(text) {
        var h = 2166136261
        var s = String(text || "")
        for (var i = 0; i < s.length; ++i) {
            h ^= s.charCodeAt(i)
            h = Math.imul(h, 16777619)
        }
        return h >>> 0
    }

    // A pack's profile identity: its directory name, its build, and the module file's own name. Enough to
    // tell two builds of one game apart, and not a full path — a profile must survive the library being
    // re-rooted or a pack being copied to another folder, which a path hash would not.
    function profileKeyOf(pack) {
        if (!pack || !pack.path)
            return ""
        var file = String(pack.path).split("/").pop()
        file = file.split("\\").pop()
        return hashOf((pack.title || "") + "|" + (pack.build || "") + "|" + file).toString(16)
    }

    function paletteOf(pack) {
        var palettes = [
            ["#1f5dff", "#12d3ff"],
            ["#5b2bd9", "#b06bff"],
            ["#0f8f6f", "#4ce0b0"],
            ["#c2410c", "#fb923c"],
            ["#7a5cff", "#c9b8ff"],
            ["#e11d48", "#fb7185"],
            ["#0ea5e9", "#7dd3fc"],
            ["#b45309", "#fbbf24"]
        ]
        return palettes[hashOf(pack ? pack.path : "") % palettes.length]
    }

    function motifOf(pack) {
        var motifs = ["waves", "mountains", "grid", "circles", "shards"]
        return motifs[hashOf(pack ? pack.path : "") % motifs.length]
    }

    // A small library is handed to the grid on every pack, so a card appears as soon as it has been
    // read. A big one is handed over a few times a second: the grid rebuilds every card it is given,
    // and a thousand packs must not become a thousand rebuilds.
    property double lastGridFlush: 0

    function notePackAdded() {
        if (window.allPacks.length <= 48) {
            window.applyFilter()
            return
        }
        var now = Date.now()
        if (now - window.lastGridFlush < 100)
            return
        window.lastGridFlush = now
        window.applyFilter()
    }

    function applyFilter() {
        var query = window.searchText.trim().toLowerCase()
        var list = window.allPacks
        if (query !== "") {
            list = list.filter(function (pack) {
                var haystack = (String(pack.title || "") + " " + String(pack.build || "") + " " + String(pack.path || "")).toLowerCase()
                return haystack.indexOf(query) >= 0
            })
        }
        if (window.sortByName) {
            list = list.slice().sort(function (a, b) {
                return String(a.title || "").localeCompare(String(b.title || ""))
            })
        }
        window.filteredPacks = list
        window.refreshRecent()
    }

    // The picture a pack carries for itself, as the scan wrote it out. Empty when the pack has no
    // picture this host can read — which the card shows as a blank plate, not as art made up for it.
    function iconOf(pack) {
        if (!pack || !pack.icon)
            return ""
        return String(pack.icon.url || "")
    }

    function iconWidthOf(pack) {
        return pack && pack.icon ? Number(pack.icon.width || 0) : 0
    }

    function iconHeightOf(pack) {
        return pack && pack.icon ? Number(pack.icon.height || 0) : 0
    }

    // "Continue playing" is the games this player actually started, most recent first — not the first
    // three names the scan happened to find, which is what kept showing the same picture after playing
    // something else. The saved list holds paths; each one is answered from the library that is loaded
    // now, so a game removed from the folder simply drops out of the row.
    function refreshRecent() {
        var saved = bridge.recentPacks()
        var list = []
        var seen = {}
        for (var i = 0; i < saved.length && list.length < 3; ++i) {
            var pack = window.packForRecent(saved[i])
            if (!pack || seen[pack.path])
                continue
            seen[pack.path] = true
            list.push(pack)
        }
        window.recentPacks = list
    }

    // A saved entry names a file, but a library can be re-rooted or moved and the game is still the
    // same game. The path is the first answer; the title and build it was played under are the second.
    function packForRecent(entry) {
        var byPath = window.packForPath(entry.path)
        if (byPath)
            return byPath
        for (var i = 0; i < window.allPacks.length; ++i) {
            var pack = window.allPacks[i]
            if (pack.title === entry.title
                    && String(pack.build || "") === String(entry.build || ""))
                return pack
        }
        return null
    }

    function packForPath(path) {
        for (var i = 0; i < window.allPacks.length; ++i) {
            if (window.allPacks[i].path === path)
                return window.allPacks[i]
        }
        return null
    }

    function openPack(pack) {
        if (!pack)
            return
        window.selectedPack = pack
        if (bridge)
            drawer.cloneRows = bridge.cloneSpaces(pack.path)
        window.drawerOpen = true
    }

    function refreshCloneRows() {
        if (bridge && window.selectedPack)
            drawer.cloneRows = bridge.cloneSpaces(window.selectedPack.path)
    }

    function chooseRoot() {
        libraryGuide.initial = !bridge.librarySetupComplete
        libraryGuide.open()
    }

    function startLaunch() {
        if (!window.selectedPack || window.launchStarting)
            return
        // A frame from the previous session must not outlive it: the run view shows the last picture it
        // was handed, and a launch that fails before the first frame would otherwise leave the old
        // game on screen under the new title.
        bridge.stop()
        runView.clearFrame()
        window.runOpen = false
        window.runIsGuest = false
        window.paused = false
        window.launchPack = window.selectedPack
        window.drawerOpen = false
        window.launchOpen = true
        window.launchStarting = true
        pushLog("INFO", "Starting " + window.launchPack.title)
        Qt.callLater(window.enterRun)
    }

    /// The size a pack was last launched at from its drawer, or nothing.
    ///
    /// The drawer writes `packSize/<path>`; this reads the same store with the same category. It has
    /// to be a separate `Settings` object rather than a shared singleton because QML objects are
    /// owned by the component that declares them, and the drawer is created and destroyed with each
    /// pack a person opens.
    Settings {
        id: packSizePrefs
        category: "packSize"
    }

    function sizeOverrideFor(pack) {
        if (!pack || !pack.path)
            return null
        var stored = packSizePrefs.value(pack.path, "")
        if (!stored)
            return null
        var parts = String(stored).split("x")
        var w = parseInt(parts[0])
        var h = parseInt(parts[1])
        return (w > 0 && h > 0) ? { w: w, h: h } : null
    }

    /// The handset this pack was last launched as, when that was chosen in its drawer.
    ///
    /// Three answers, three spellings: absent or `"follow"` means the setting (no override),
    /// `"builtin"` is the reference machine — which is also "no profile file", so it cannot be spelled
    /// as an empty key — and anything else is a profile path.
    function deviceOverrideFor(pack) {
        if (!pack || !pack.path)
            return null
        var stored = String(packSizePrefs.value("device/" + pack.path, ""))
        if (stored === "" || stored === "follow")
            return null
        return stored === "builtin" ? "" : stored
    }

    function enterRun() {
        var pack = window.launchPack
        var chosen = window.sizeOverrideFor(pack)
        var w = chosen ? chosen.w : (pack && pack.width ? pack.width : 240)
        var h = chosen ? chosen.h : (pack && pack.height ? pack.height : 320)
        window.launchWidth = w
        window.launchHeight = h
        // The profile the run resolves its keys against. Set before the session starts so the first key
        // the player presses already uses this pack's table; a demo has no pack, so it gets the default.
        bridge.selectPack(window.devDemo || !pack ? "" : window.profileKeyOf(pack))
        if (window.devDemo || !pack || !pack.path) {
            if (!bridge.startDemo(w, h)) {
                window.sessionFailed("Could not create the demo session")
                return
            }
            window.sessionStarted()
            return
        }
        // The module's load phase is the guest's own code and can take seconds. It runs on the bridge's
        // worker now, so the overlay keeps drawing and the window keeps answering until the session is
        // live — that hang on "initialising" was this thread being inside `AEEMod_Load`.
        window.launchStarting = true
        // One launch, one handset: the drawer's choice reaches `startPackAt` and stops there, so a
        // title tried on three machines in a row leaves the setting exactly as it was.
        var device = window.deviceOverrideFor(pack)
        if (device === null)
            device = bridge ? bridge.deviceFile : ""
        if (!bridge.startPackAt(pack.path, w, h, device))
            window.sessionFailed("Cannot start " + pack.title)
    }

    // The bridge's answer: the module is loaded and frames will follow.
    function sessionStarted() {
        var pack = window.launchPack
        window.launchStarting = false
        window.launchOpen = false
        window.runOpen = true
        window.runIsGuest = !(window.devDemo || !pack || !pack.path)
        window.paused = false
        window.runSeconds = 0
        window.frameCounter = 0
        window.fps = 60
        window.coreStatus = "HLE CORE RUNNING"
        // "Played" means the game actually started, not that its launch was asked for: a pack that
        // fails to load leaves the row alone. A demo has no path and is not a game in the library.
        if (pack && pack.path)
            bridge.notePlayed(pack)
        pushLog("OK", "HLE core took over: " + (pack ? pack.title : "demo")
                        + " · " + window.launchWidth + "×" + window.launchHeight)
    }

    // The loader said no: back to the library with its own words, not a status code.
    function sessionFailed(why) {
        window.launchStarting = false
        window.launchOpen = false
        window.runOpen = false
        window.runIsGuest = false
        window.paused = false
        window.coreStatus = "HLE CORE READY"
        window.pushLog("ERR", String(why))
    }

    function exitRun() {
        if (!window.runOpen)
            return
        bridge.stop()
        runView.clearFrame()
        window.runOpen = false
        window.runIsGuest = false
        window.paused = false
        window.coreStatus = "HLE CORE READY"
        pushLog("OK", window.launchPack ? "Game exited: " + window.launchPack.title : "Game exited")
    }

    function togglePause() {
        if (!window.runOpen)
            return
        window.paused = !window.paused
        bridge.pause(window.paused)
        pushLog(window.paused ? "WARN" : "INFO", window.paused ? "Simulation paused" : "Simulation resumed")
    }

    function takeScreenshot() {
        var path = bridge.saveScreenshot()
        if (path === "")
            pushLog("ERR", "Screenshot failed: no frame yet")
        else
            pushLog("OK", "Screenshot saved: " + path)
    }

    function navTo(name) {
        window.view = name
        if (name !== "library")
            window.searchText = ""
    }

    function titleFor(name) {
        switch (name) {
        case "library": return qsTr("Library")
        case "input": return qsTr("Key mapping")
        case "graphics": return qsTr("Graphics")
        case "settings": return qsTr("Settings")
        case "handset": return qsTr("Handset")
        case "device": return qsTr("Device profile")
        case "log": return qsTr("Log")
        default: return qsTr("About")
        }
    }

    function subtitleFor(name) {
        switch (name) {
        case "library": return qsTr("%1 games").arg(window.allPacks.length)
        case "input": return "KEYBOARD"
        case "graphics": return "RENDERER"
        case "settings": return "PREFERENCES"
        case "handset": return "HANDSET"
        case "device": return "PROFILE"
        case "log": return "CONSOLE"
        default: return "ABOUT"
        }
    }

    function launchStage() {
        return window.launchStarting ? qsTr("Loading the module…") : qsTr("Preparing session…")
    }

    Bridge {
        id: bridge
        onLog: (text) => window.pushLog("INFO", text)
        onSessionReady: window.sessionStarted()
        onSessionFailed: (why) => window.sessionFailed(why)
    }

    ListModel { id: logModel }

    Connections {
        target: bridge
        function onScanStarted(total) {
            window.lastGridFlush = 0
            window.scanning = true
            window.scanTotal = total
            window.scanDone = 0
            window.allPacks = []
            window.applyFilter()
            window.pushLog("INFO", "Reading the library: " + total + " game(s)")
        }
        function onScanPack(pack) {
            window.allPacks = window.allPacks.concat([pack])
            window.scanDone = window.allPacks.length
            window.notePackAdded()
        }
        function onScanProgress(done, total) {
            window.scanDone = done
            window.scanTotal = total
        }
        function onScanFinished(count) {
            window.scanning = false
            window.scanDone = count
            window.applyFilter()
            window.pushLog("OK", "Scan finished: " + count + " games")
            // A test or a screenshot asks for a run before the library exists; the end of the scan is
            // the first moment there is something to launch.
            if (window.devLaunchFirst && !window.devPlayStarted && count > 0) {
                window.devPlayStarted = true
                window.selectedPack = window.allPacks[Math.min(count - 1, window.devPackIndex)]
                window.startLaunch()
            }
            if (window.devPlayFirst && !window.devPlayStarted && count > 0) {
                window.devPlayStarted = true
                window.launchPack = window.allPacks[0]
                window.enterRun()
            }
        }
        function onScanFailed(root) {
            window.scanning = false
            window.allPacks = []
            window.applyFilter()
            window.pushLog("ERR", qsTr("The library folder could not be read: %1").arg(root))
            if (!window.runOpen) {
                window.chooseRoot()
                libraryGuide.errorText = qsTr("The saved folder is unavailable. Reconnect its drive or choose another folder. Your previous library has not been deleted.")
            }
        }
        function onRecentChanged() {
            window.refreshRecent()
        }
        function onFrameReady(image, presentations) {
            if (window.runOpen) {
                runView.frame = image
                window.frameCounter += 1
            }
        }
        function onSessionEnded(reason) {
            if (!window.runOpen)
                return
            // The picture goes with the session that drew it. Leaving it behind is what a player sees
            // as "the game I closed is still on screen" behind the next launch.
            runView.clearFrame()
            window.runOpen = false
            window.runIsGuest = false
            window.paused = false
            window.coreStatus = "HLE CORE READY"
            if (reason === "")
                window.pushLog("OK", "The game has ended")
            else
                window.pushLog("ERR", "Session ended: " + reason)
            if (window.secondaryWindow)
                bridge.quitApp()
        }
    }

    Timer {
        id: splashTicker
        interval: 55
        repeat: true
        running: window.showSplash
        onTriggered: {
            window.splashProgress = Math.min(1, window.splashProgress + 0.075)
            if (window.splashProgress >= 1) {
                splashTicker.stop()
                window.splashDone = true
                fadeSplash.start()
            }
        }
    }

    NumberAnimation {
        id: fadeSplash
        target: splash
        property: "opacity"
        to: 0
        duration: 420
        onFinished: {
            window.showSplash = false
            // The library is read once the splash is gone: the progress bar belongs on the page it
            // fills, not behind a cover that would hide it for the first second of the read.
            window.pushLog("INFO", "Scanning the library: " + window.rootPath)
            if (!libraryGuide.visible) libraryScanTimer.restart()
        }
    }

    // `--frame-dump <prefix>`: the guest frame itself, next to the window grab `--shots` takes.
    Timer {
        interval: 300
        repeat: true
        running: window.runOpen && window.devFrameDumpPrefix !== ""
        onTriggered: bridge.saveFrameTo(window.devFrameDumpPrefix + Date.now() + ".png")
    }

    Timer {
        interval: 4000
        repeat: true
        running: window.devSwitchCount > 0 && window.runOpen
                 && window.switchesDone < window.devSwitchCount
        onTriggered: {
            window.switchesDone += 1
            window.exitRun()
            var current = window.launchPack
            var index = 0
            for (var i = 0; i < window.allPacks.length; ++i) {
                if (window.allPacks[i].path === (current ? current.path : "")) {
                    index = i
                    break
                }
            }
            if (window.allPacks.length > 0)
                window.selectedPack = window.allPacks[(index + 1) % window.allPacks.length]
            window.startLaunch()
        }
    }

    Timer {
        id: relaunchTicker
        interval: 5000
        repeat: false
        running: window.devRelaunch && window.runOpen && !window.relaunched
        onTriggered: {
            window.relaunched = true
            window.exitRun()
            // A different title, when the library has one: relaunching the same pack would not show
            // whether the previous game's launch screen is what lingers.
            var other = null
            for (var i = 0; i < window.allPacks.length; ++i) {
                if (window.allPacks[i].title !== window.launchPack.title) {
                    other = window.allPacks[i]
                    break
                }
            }
            window.selectedPack = other || window.allPacks[0]
            window.startLaunch()
        }
    }

    // --pause-after N: freeze the guest N seconds after the run view opens, so the CPU and GPU
    // paths can be captured on the same frame.
    Timer {
        id: pauseAfter
        property int after: {
            var at = Qt.application.arguments.indexOf("--pause-after")
            return at >= 0 ? parseInt(Qt.application.arguments[at + 1]) : -1
        }
        interval: Math.max(100, after * 1000)
        repeat: false
        running: after > 0 && window.runOpen
        onTriggered: if (!window.paused) window.togglePause()
    }

    Timer {
        id: runClock
        interval: 1000
        repeat: true
        running: window.runOpen && !window.paused
        onTriggered: window.runSeconds += 1
    }

    Timer {
        id: fpsClock
        interval: 500
        repeat: true
        running: window.runOpen
        onTriggered: {
            window.fps = Math.round(window.frameCounter * 2)
            window.frameCounter = 0
        }
    }

    property var gameImportSources: []
    Dialog {
        id: gameImportQueue
        title: "批量导入游戏"
        modal: true
        width: Math.min(700, window.width - 48)
        anchors.centerIn: parent
        contentItem: Column {
            spacing: 12
            Text { width: parent.width; color: Theme.dim; wrapMode: Text.Wrap; text: "添加多个 ZIP 或完整游戏文件夹。推荐 fs/mif/<ID>.mif 与 fs/mod/<ID>/；资源目录结构将完整保留。" }
            Row {
                spacing: 10
                Button { text: "添加 ZIP（多选）"; onClicked: gameImportDialog.open() }
                Button { text: "添加文件夹"; onClicked: gameFolderImportDialog.open() }
                Button { text: "清空列表"; onClicked: window.gameImportSources = [] }
            }
            ScrollView {
                width: parent.width; height: 220
                TextArea { text: window.gameImportSources.join("\n"); readOnly: true; wrapMode: TextEdit.Wrap; textFormat: TextEdit.PlainText }
            }
            Button {
                text: "开始批量导入"
                enabled: window.gameImportSources.length > 0 && !window.importingGames
                onClicked: {
                    window.importingGames = bridge.importGames(window.gameImportSources, window.rootPath)
                    if (window.importingGames) { gameImportQueue.close(); window.gameImportSources = [] }
                }
            }
        }
    }
    FolderDialog {
        id: gameFolderImportDialog
        title: "添加完整游戏文件夹或 fs 根目录（可连续添加多个）"
        onAccepted: window.gameImportSources = window.gameImportSources.concat([bridge.localFilePath(selectedFolder)])
    }

    property bool importingGames: false
    FileDialog {
        id: gameImportDialog
        title: "选择 ZIP 游戏包（可多选）"
        fileMode: FileDialog.OpenFiles
        nameFilters: ["ZIP 游戏包 (*.zip)"]
        onAccepted: {
            var paths = []
            for (var i = 0; i < selectedFiles.length; ++i) paths.push(bridge.localFilePath(selectedFiles[i]))
            window.gameImportSources = window.gameImportSources.concat(paths)
        }
    }
    Dialog {
        id: gameImportReport
        property string text: ""
        title: "游戏导入结果"
        modal: true
        standardButtons: Dialog.Ok
        width: Math.min(650, window.width - 48)
        anchors.centerIn: parent
        contentItem: ScrollView { implicitHeight: 300; TextArea { text: gameImportReport.text; readOnly: true; wrapMode: TextEdit.Wrap; textFormat: TextEdit.PlainText } }
    }
    Connections {
        target: bridge
        function onGameImportFinished(report) {
            window.importingGames = false
            var data = JSON.parse(report)
            gameImportReport.text = data.error || (data.results || []).map(function(item) {
                return (item.installed ? "已导入" + (item.skipped ? "（部分资源未复制）" : "") : "未导入") + " · " + item.path + (item.error ? "\n" + item.error : "")
            }).join("\n\n")
            gameImportReport.open()
            libraryScanTimer.restart()
        }
    }

    FolderDialog {
        id: folderDialog
        title: qsTr("Choose a library folder")
        onAccepted: {
            var path = bridge.localFilePath(selectedFolder)
            libraryGuide.chooseFolder(path)
        }
    }

    // Three keys are the window's, not the guest's. They step aside while the hidden input field has
    // the keyboard: Escape there belongs to the input method (cancel a composition), not to quitting,
    // and pausing or screenshotting mid-word would be a surprise. RunView returns Escape to the game
    // when nothing is being composed.
    Shortcut {
        sequence: bridge ? bridge.shortcutName(bridge.shortcutExit) : "Escape"
        enabled: window.runOpen && !runView.imeActive && (!bridge || !bridge.hasGameBinding(bridge.shortcutExit,0))
        autoRepeat: false
        onActivated: window.exitRun()
    }
    Shortcut {
        sequence: bridge ? bridge.shortcutName(bridge.shortcutPause) : "F2"
        enabled: window.runOpen && !runView.imeActive && (!bridge || !bridge.hasGameBinding(bridge.shortcutPause,0))
        autoRepeat: false
        onActivated: window.togglePause()
    }
    Shortcut {
        sequence: bridge ? bridge.shortcutName(bridge.shortcutScreenshot) : "F12"
        enabled: window.runOpen && !runView.imeActive && (!bridge || !bridge.hasGameBinding(bridge.shortcutScreenshot,0))
        autoRepeat: false
        onActivated: window.takeScreenshot()
    }
    Shortcut {
        sequence: bridge ? bridge.shortcutName(bridge.shortcutRotate) : "R"
        enabled: window.runOpen && !runView.imeActive && (!bridge || !bridge.hasGameBinding(bridge.shortcutRotate,0))
        autoRepeat: false
        onActivated: if (bridge) bridge.rotation = (bridge.rotation + 90) % 360
    }

    // A window that loses the keyboard never sees the matching key-up events, so anything held at that
    // moment would stay down in the guest until the player tapped it again.
    onActiveChanged: {
        if (!active)
            runView.releaseAllKeys()
    }

    Component.onCompleted: {
        window.pushLog("OK", "Quoin core " + bridge.version + " loaded")
        window.workspaceReady = true
        if (window.sessionRoot === "" && !window.devDemo && Qt.application.arguments.indexOf("--play") < 0 && !bridge.librarySetupComplete) {
            libraryGuide.initial = true
            libraryGuide.open()
        } else if (window.sessionRoot !== "" || (!window.devDemo && Qt.application.arguments.indexOf("--play") < 0 && bridge.scanOnStart)) {
            libraryScanTimer.restart()
        }

        // `--window-size W H` (development): the window's own size for a screenshot, because the
        // screen grab and `PrintWindow` both disagree with Qt about a scaled window's pixels.
        var sizeIndex = Qt.application.arguments.indexOf("--window-size")
        if (sizeIndex >= 0 && sizeIndex + 2 < Qt.application.arguments.length) {
            window.width = Math.max(minimumWidth, Number(Qt.application.arguments[sizeIndex + 1]) || width)
            window.height = Math.max(minimumHeight, Number(Qt.application.arguments[sizeIndex + 2]) || height)
        }

        var viewIndex = Qt.application.arguments.indexOf("--view")
        if (viewIndex >= 0 && viewIndex + 1 < Qt.application.arguments.length) {
            var requested = Qt.application.arguments[viewIndex + 1]
            if (["library", "input", "graphics", "settings", "handset", "log", "about"].indexOf(requested) >= 0)
                window.view = requested
        }

        // `--open-handset` (development): land on the handset page, so a screenshot of it is one
        // command away instead of a scripted click on the sidebar's bottom row.
        if (Qt.application.arguments.indexOf("--open-handset") >= 0)
            window.view = "handset"
        // `--handset-filter TEXT` and `--handset-edit` (development): the two states a screenshot
        // cannot reach by clicking — "nothing matches" and the document editor.
        var hsFilter = Qt.application.arguments.indexOf("--handset-filter")
        if (hsFilter >= 0 && hsFilter + 1 < Qt.application.arguments.length) {
            window.view = "handset"
            Qt.callLater(() => { handsetView.filter = Qt.application.arguments[hsFilter + 1] })
        }
        if (Qt.application.arguments.indexOf("--handset-edit") >= 0) {
            window.view = "handset"
            Qt.callLater(() => handsetView.beginEdit(handsetView.selectedPath))
        }

        // `--play PATH [--size W H]`: a clone window starts the pack it was opened for.
        var playIndex = Qt.application.arguments.indexOf("--play")
        if (playIndex >= 0 && playIndex + 1 < Qt.application.arguments.length) {
            var playPath = Qt.application.arguments[playIndex + 1]
            var playWidth = 240
            var playHeight = 320
            var sizeIndex = Qt.application.arguments.indexOf("--size")
            if (sizeIndex >= 0 && sizeIndex + 2 < Qt.application.arguments.length) {
                playWidth = parseInt(Qt.application.arguments[sizeIndex + 1]) || playWidth
                playHeight = parseInt(Qt.application.arguments[sizeIndex + 2]) || playHeight
            }
            var parts = playPath.replace(/\\\\/g, "/").split("/")
            window.selectedPack = {
                title: parts[parts.length - 1],
                build: "",
                path: playPath,
                width: playWidth,
                height: playHeight
            }
            window.startLaunch()
        }

        if (window.devDemo) {
            window.launchPack = { title: "QuoinHLE Demo", build: "", path: "", width: 240, height: 320 }
            window.enterRun()
        }

        if (window.devLogDemo) {
            window.pushLog("INFO", "Scanning the library: Game")
            window.pushLog("OK", "Scan finished: 35 games")
            window.pushLog("INFO", "HLE core took over: chuzzle · 176×220")
            window.pushLog("WARN", "Frame budget exceeded: 22.4 ms of 16.7 ms")
            window.pushLog("ERR", "Session ended: the guest called AEE_Exit")
            window.pushLog("INFO", "Screenshot saved: D:/shots/chuzzle.png")
        }

        if (window.devLogTest) {
            // Synthetic view fixtures bypass runtime filtering; no game data is used.
            window.clearLogs()
            for (var fixture of [
                {lvl: "INFO", msg: "log-test needle one"},
                {lvl: "WARN", msg: "log-test warning"},
                {lvl: "ERR", msg: "log-test error"},
                {lvl: "OK", msg: "log-test needle two"}
            ]) {
                var fixtureBytes = bridge.logTextBytes(fixture.msg) + 128
                logModel.append({t: "+0.0s", lvl: fixture.lvl, msg: fixture.msg, bytes: fixtureBytes})
                logBytes += fixtureBytes
            }
        }

        if (window.devLaunchDemo) {
            window.devDemo = true
            window.selectedPack = { title: "QuoinHLE Demo", build: "", path: "", width: 240, height: 320 }
            window.startLaunch()
        }
    }

    Timer {
        interval: 300
        repeat: true
        running: window.devDrawer
        // The library arrives after the splash now, so this waits for a pack instead of firing once
        // at a fixed moment and finding nothing to open.
        onTriggered: {
            if (window.allPacks.length > 0) {
                stop()
                window.openPack(window.allPacks[0])
            }
        }
    }

    Rectangle {
        id: shell
        anchors.fill: parent
        color: Theme.bg
        opacity: window.splashDone ? 1 : 0
        scale: window.splashDone ? 1 : 0.988
        Behavior on opacity { NumberAnimation { duration: 580; easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: 780; easing.type: Easing.OutCubic } }

        Row {
            anchors.fill: parent

            Rectangle {
                id: sidebar
                width: 192
                height: parent.height
                color: Theme.side
                border.color: Theme.line

                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: 1
                    color: Theme.line
                }

                Column {
                    id: sideTop
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top

                    Item {
                        width: parent.width
                        height: 72

                        // The window's own icon, at the top of the rail: one artwork for the task bar,
                        // the title bar and the product mark, so there is no second logo to keep in
                        // step. The picture carries its own transparent margin, so it needs no plate
                        // behind it — the rail's colour shows through the corners.
                        Image {
                            id: brandLogo
                            x: 16
                            y: 17
                            width: 38
                            height: 38
                            source: "qrc:/app-icon.png"
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            mipmap: true
                        }

                        Column {
                            anchors.left: brandLogo.right
                            anchors.leftMargin: 10
                            anchors.verticalCenter: brandLogo.verticalCenter
                            spacing: 3

                            Row {
                                spacing: 0
                                Text {
                                    text: "Quoin"
                                    color: Theme.text
                                    font.pixelSize: 15
                                    font.weight: Font.Bold
                                    font.family: Theme.sans
                                }
                                Text {
                                    text: "HLE"
                                    color: Theme.brandHi
                                    font.pixelSize: 15
                                    font.weight: Font.Bold
                                    font.family: Theme.sans
                                }
                            }
                        }
                    }

                    Column {
                        x: 10
                        width: parent.width - 20
                        spacing: 2

                        NavItem {
                            glyph: "01"
                            label: qsTr("Library")
                            badge: String(window.allPacks.length)
                            active: window.view === "library"
                            onClicked: window.navTo("library")
                        }
                        NavItem {
                            glyph: "02"
                            label: qsTr("Key mapping")
                            active: window.view === "input"
                            onClicked: window.navTo("input")
                        }
                        NavItem {
                            glyph: "03"
                            label: qsTr("Graphics")
                            active: window.view === "graphics"
                            onClicked: window.navTo("graphics")
                        }
                        NavItem {
                            glyph: "04"
                            label: qsTr("Settings")
                            active: window.view === "settings"
                            onClicked: window.navTo("settings")
                        }
                        NavItem {
                            glyph: "05"
                            label: qsTr("Handset")
                            active: window.view === "handset"
                            onClicked: window.navTo("handset")
                        }
                        NavItem {
                            glyph: "06"
                            label: qsTr("Log")
                            active: window.view === "log"
                            onClicked: window.navTo("log")
                        }
                        NavItem {
                            glyph: "07"
                            label: qsTr("About")
                            active: window.view === "about"
                            onClicked: window.navTo("about")
                        }
                    }
                }

                Column {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.margins: 14
                    spacing: 10

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: "#233238"
                    }

                    Row {
                        spacing: 7
                        Rectangle {
                            width: 6
                            height: 6
                            radius: 3
                            color: Theme.ok
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            text: window.coreStatus
                            color: Theme.dim
                            font.pixelSize: 10
                            font.letterSpacing: 0.5
                            font.family: Theme.mono
                        }
                    }

                    // The handset this window plays as. The account block that used to sit here had
                    // nothing behind it; a device profile does: it decides the screen, the fonts, the
                    // private classes and, through the preset in `setDeviceFile`, the generation.
                    Rectangle {
                        width: parent.width
                        height: 46
                        radius: 3
                        color: deviceHover.containsMouse ? "#12161e" : "transparent"
                        border.color: deviceHover.containsMouse ? Theme.line2 : "transparent"

                        Row {
                            anchors.fill: parent
                            anchors.leftMargin: 6
                            anchors.rightMargin: 6
                            spacing: 9

                            Rectangle {
                                width: 26
                                height: 26
                                radius: 3
                                color: "#10181c"
                                border.color: Theme.line
                                anchors.verticalCenter: parent.verticalCenter
                                Text {
                                    anchors.centerIn: parent
                                    text: "▣"
                                    color: "#8892a4"
                                    font.pixelSize: 12
                                }
                            }

                            Column {
                                width: parent.width - 26 - 9 - 14
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 2
                                Text {
                                    width: parent.width
                                    text: bridge ? bridge.deviceTitle(bridge.deviceFile) : qsTr("Built-in handset")
                                    color: "#c3cad6"
                                    font.pixelSize: 12
                                    font.family: Theme.sans
                                    elide: Text.ElideRight
                                }
                                Text {
                                    width: parent.width
                                    text: bridge ? bridge.deviceSummary(bridge.deviceFile) : ""
                                    color: Theme.mute
                                    font.pixelSize: 9
                                    font.family: Theme.mono
                                    elide: Text.ElideRight
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "v"
                                color: Theme.mute
                                font.pixelSize: 11
                            }
                        }

                        MouseArea {
                            id: deviceHover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: window.navTo("handset")
                        }
                    }
                }
            }

            Column {
                width: parent.width - sidebar.width
                height: parent.height

                Rectangle {
                    id: topbar
                    width: parent.width
                    height: 60
                    color: "#0d1316"

                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 1
                        color: Theme.line
                    }

                    Item {
                        anchors.left: parent.left
                        anchors.leftMargin: 22
                        anchors.verticalCenter: parent.verticalCenter
                        width: topTitle.implicitWidth + 10 + topSub.implicitWidth
                        height: topTitle.implicitHeight

                        Text {
                            id: topTitle
                            text: window.titleFor(window.view)
                            color: Theme.text
                            font.pixelSize: 16
                            font.weight: Font.DemiBold
                            font.family: Theme.sans
                        }

                        Text {
                            id: topSub
                            anchors.left: topTitle.right
                            anchors.leftMargin: 10
                            anchors.baseline: topTitle.baseline
                            text: window.subtitleFor(window.view)
                            color: Theme.mute
                            font.pixelSize: 10
                            font.family: Theme.mono
                        }
                    }

                    Row {
                        anchors.right: parent.right
                        anchors.rightMargin: 22
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 10

                        Rectangle {
                            visible: window.view === "library"
                            width: 238
                            height: 32
                            radius: 3
                            color: "#10181c"
                            border.color: searchField.activeFocus ? Theme.brand : Theme.line

                            Row {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                spacing: 8

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "/"
                                    color: "#5e6879"
                                    font.pixelSize: 14
                                    font.family: Theme.sans
                                }

                                // A TextInput rather than a TextField: with the style's background
                                // removed the placeholder keeps the padding that background used to
                                // provide, and it ends up drawn against the field's top edge.
                                Item {
                                    width: parent.width - 22
                                    height: parent.height

                                    TextInput {
                                        id: searchField
                                        anchors.fill: parent
                                        verticalAlignment: TextInput.AlignVCenter
                                        color: Theme.text
                                        font.pixelSize: 13
                                        font.family: Theme.sans
                                        selectByMouse: true
                                        clip: true
                                        onTextChanged: {
                                            window.searchText = text
                                            window.applyFilter()
                                        }
                                        Keys.onEscapePressed: {
                                            text = ""
                                            window.searchText = ""
                                            window.applyFilter()
                                        }
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: searchField.text === ""
                                        text: qsTr("Search games…")
                                        color: Theme.mute
                                        font.pixelSize: 13
                                        font.family: Theme.sans
                                    }
                                }
                            }
                        }

                        Rectangle {
                            width: 32
                            height: 32
                            radius: 3
                            color: menuBtn.containsMouse ? "#181c25" : "#10181c"
                            border.color: menuBtn.containsMouse ? Theme.line2 : Theme.line

                            Text {
                                anchors.centerIn: parent
                                text: "⋯"
                                color: menuBtn.containsMouse ? "#d5dceb" : "#8892a4"
                                font.pixelSize: 16
                            }

                            MouseArea {
                                id: menuBtn
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: appMenu.open()
                            }

                            Menu {
                                id: appMenu
                                y: 36

                                MenuItem {
                                    // The library keeps its sort toggle here: it is the only
                                    // page where the order of cards matters.
                                    visible: window.view === "library"
                                    text: window.sortByName ? qsTr("Sort by recency") : qsTr("Sort by name")
                                    onTriggered: {
                                        window.sortByName = !window.sortByName
                                        window.applyFilter()
                                        window.pushLog("INFO", "Library sorted by "
                                                       + (window.sortByName ? "name" : "recency"))
                                    }
                                }

                                MenuItem {
                                    text: qsTr("Restart")
                                    onTriggered: bridge.restartApp()
                                }

                                MenuItem {
                                    text: qsTr("Exit")
                                    onTriggered: bridge.quitApp()
                                }
                            }
                        }
                    }
                }

                Item {
                    width: parent.width
                    height: parent.height - 60

                    LibraryView {
                        id: libraryView
                        anchors.fill: parent
                        visible: window.view === "library"
                        packs: window.filteredPacks
                        recent: window.recentPacks
                        allPacks: window.allPacks
                        scanning: window.scanning
                        scanTotal: window.scanTotal
                        scanDone: window.scanDone
                        onOpenPack: (pack) => window.openPack(pack)
                        onLaunchRequested: (pack) => { window.selectedPack = pack; window.startLaunch() }
                        onRefresh: bridge.scan(window.rootPath)
                        onNewWindow: bridge.openNewWindow()
                        importingGames: window.importingGames
                        onImportGames: gameImportQueue.open()
                    }

                    InputView {
                        id: inputView
                        anchors.fill: parent
                        visible: window.view === "input"
                        startAtBottom: window.devBottom
                        bridge: bridge
                        profileKey: window.selectedPackKey
                        profileName: window.selectedPack ? window.selectedPack.title : ""
                        knownProfileKeys: window.libraryProfileKeys
                    }

                    GraphicsView {
                        anchors.fill: parent
                        visible: window.view === "graphics"
                        bridge: bridge
                        onLogMessage: (level, text) => window.pushLog(level, text)
                    }

                    SettingsView {
                        anchors.fill: parent
                        visible: window.view === "settings"
                        bridge: bridge
                        activeRoot: window.rootPath
                        onChooseRoot: window.chooseRoot()
                        onUseBuiltinRoot: {
                            var error = bridge.configureLibrary(bridge.defaultLibraryRoot(), true)
                            if (error !== "") { libraryGuide.errorText = error; window.chooseRoot(); return }
                            window.sessionRoot = ""
                            libraryScanTimer.restart()
                        }
                    }

                    HandsetView {
                        id: handsetView
                        anchors.fill: parent
                        visible: window.view === "handset"
                        bridge: bridge
                    }

                    LogView {
                        anchors.fill: parent
                        visible: window.view === "log"
                        sourceModel: logModel
                        onClear: {
                            window.clearLogs()
                            window.pushLog("INFO", "Log cleared")
                        }
                    }

                    AboutView {
                        anchors.fill: parent
                        visible: window.view === "about"
                        version: bridge.version
                        dataDir: bridge.dataDir
                        inputMapPath: bridge.inputMapPath
                        noticeAvailable: !!releaseNotice.notice
                        noticeEnabled: releaseNotice.automaticEnabled
                        noticePreferenceError: releaseNotice.preferenceError
                        onShowNotice: releaseNotice.showNotes()
                        onNoticeEnabledChangedByUser: function(enabled) { releaseNotice.setAutomatic(enabled) }
                    }
                }
            }
        }
    }

    Rectangle {
        id: scrim
        anchors.fill: parent
        z: 20
        color: "#04060a"
        opacity: window.drawerOpen ? 0.62 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 220 } }
        MouseArea {
            anchors.fill: parent
            onClicked: window.drawerOpen = false
        }
    }

    // `--drawer`: open the first pack's drawer once the library has one, so the clone-space section
    // can be photographed without a hand on the mouse.
    Timer {
        interval: 400
        repeat: true
        running: Qt.application.arguments.indexOf("--drawer") >= 0 && !window.drawerOpen
        onTriggered: {
            if (window.allPacks.length > 0) {
                window.openPack(window.allPacks[0])
                running = false
            }
        }
    }

    PackDrawer {
        id: drawer
        legacyClonePath: window.selectedPack ? bridge.legacyCloneDirectory(window.selectedPack.path) : ""
        z: 25
        y: 0
        height: parent.height
        open: window.drawerOpen
        pack: window.selectedPack
        iconUrl: window.iconOf(window.selectedPack)
        iconWidth: window.iconWidthOf(window.selectedPack)
        iconHeight: window.iconHeightOf(window.selectedPack)
        onClose: window.drawerOpen = false
        onLaunch: window.startLaunch()
        onNewClone: if (bridge && window.selectedPack)
                        bridge.startClone(window.selectedPack.path, window.selectedPack.width,
                                          window.selectedPack.height)
        onContinueClone: (space) => {
            if (bridge && window.selectedPack)
                bridge.startCloneIn(window.selectedPack.path, window.selectedPack.width,
                                    window.selectedPack.height, space)
        }
        onDeleteClone: (space) => {
            if (bridge && window.selectedPack) {
                bridge.deleteCloneSpace(window.selectedPack.path, space)
                window.refreshCloneRows()
            }
        }
        onConfigureKeys: {
            window.drawerOpen = false
            window.navTo("input")
            // The page reads profileKey from the selection, so the scope switch has to wait for that
            // binding to land.
            Qt.callLater(inputView.editPackScope)
        }
    }

    Rectangle {
        id: launch
        anchors.fill: parent
        // Above RunView (45): a launch is a step that owns the screen. Under it, the overlay of a pack
        // started while another one was still running would be painted behind the old picture, which is
        // what "the first game's launch screen is still there" looked like.
        z: 50
        color: "#07090d"
        opacity: window.launchOpen ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 320 } }

        Rectangle {
            anchors.fill: parent
            color: "#07090d"
            opacity: 0.62
        }

        // The launch screen carries the same mark as the rail and the task bar: it is the one frame a
        // player sees between choosing a game and the game itself, so it should say whose emulator is
        // working rather than wearing a bare wordmark.
        Row {
            x: 34
            y: 22
            spacing: 9

            Image {
                width: 26
                height: 26
                anchors.verticalCenter: parent.verticalCenter
                source: "qrc:/app-icon.png"
                fillMode: Image.PreserveAspectFit
                smooth: true
                mipmap: true
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "QUOINHLE"
                color: "#8b96ad"
                font.pixelSize: 11
                font.letterSpacing: 1.6
                font.family: Theme.mono
            }
        }

        Column {
            anchors.centerIn: parent
            width: 380
            spacing: 0

            // The pack's own picture: the one thing on this screen that came out of the game rather
            // than out of the window. Absent for a pack that carries none, which is a blank, not art.
            Image {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 96
                height: 96
                visible: window.iconOf(window.launchPack) !== ""
                source: window.iconOf(window.launchPack)
                fillMode: Image.PreserveAspectFit
                smooth: true
                mipmap: true
            }

            Item { width: 1; height: window.iconOf(window.launchPack) !== "" ? 18 : 0 }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: "BREW"
                color: "#8590a6"
                font.pixelSize: 10
                font.letterSpacing: 3
                font.family: Theme.mono
            }

            Item { width: 1; height: 10 }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: window.launchPack ? window.launchPack.title : ""
                color: "#f2f6ff"
                font.pixelSize: 34
                font.weight: Font.Bold
                font.family: Theme.sans
                elide: Text.ElideRight
            }

            Item { width: 1; height: 28 }

            ProgressBar {
                width: 380
                indeterminate: window.launchStarting
            }

            Item { width: 1; height: 12 }

            Item {
                width: 380
                height: 16

                Text {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: window.launchStage()
                    color: "#7d879e"
                    font.pixelSize: 10
                    font.family: Theme.mono
                }

                Text {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: "BREW HLE"
                    color: Theme.dim
                    font.pixelSize: 10
                    font.family: Theme.mono
                }
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 26
            text: "CORE " + bridge.version + " · HLE · 60 FPS LOCK"
            color: "#5a6478"
            font.pixelSize: 10
            font.letterSpacing: 2
            font.family: Theme.mono
        }
    }

    WorkspaceDecoration { anchors.fill: parent; z: 2; active: !window.runOpen && !window.showSplash }

    RunView {
        id: runView
        objectName: "gameRunView"
        anchors.fill: parent
        z: 45
        visible: window.runOpen
        bridge: bridge
        guest: window.runIsGuest
        pack: window.launchPack
        filterIndex: bridge ? bridge.scaleFilter : 0
        sharpen: bridge ? bridge.sharpen : 0
        saturation: bridge ? bridge.saturation : 100
        contrast: bridge ? bridge.contrast : 100
        gamma: bridge ? bridge.gamma : 100
        crtFilter: bridge ? bridge.crtFilter : false
        processing: bridge ? bridge.processing : 0
        rotation: bridge ? bridge.rotation : 0
        crtStrength: bridge ? bridge.crtStrength : 50
        crtVignette: bridge ? bridge.crtVignette : true
        showFps: bridge ? bridge.fpsOverlay : true
        paused: window.paused
        fps: window.fps
        seconds: window.runSeconds
        onExit: window.exitRun()
        onTogglePause: window.togglePause()
        onScreenshot: window.takeScreenshot()
    }

    Rectangle {
        id: splash
        anchors.fill: parent
        z: 55
        color: "#080a0e"
        visible: window.showSplash

        Column {
            anchors.centerIn: parent
            spacing: 0

            Image {
                width: 76
                height: 76
                anchors.horizontalCenter: parent.horizontalCenter
                source: "qrc:/app-icon.png"
                fillMode: Image.PreserveAspectFit
                smooth: true
                mipmap: true
            }

            Item { width: 1; height: 20 }

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 0
                Text {
                    text: "Quoin"
                    color: "#eaf0fb"
                    font.pixelSize: 22
                    font.weight: Font.Bold
                    font.family: Theme.sans
                }
                Text {
                    text: "HLE"
                    color: Theme.brandHi
                    font.pixelSize: 22
                    font.weight: Font.Bold
                    font.family: Theme.sans
                }
            }

            Item { width: 1; height: 9 }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "HIGH LEVEL EMULATOR"
                color: "#556179"
                font.pixelSize: 10
                font.letterSpacing: 2.2
                font.family: Theme.mono
            }

            Item { width: 1; height: 26 }

            Rectangle {
                width: 180
                height: 2
                radius: 1
                anchors.horizontalCenter: parent.horizontalCenter
                color: "#151a23"
                Rectangle {
                    width: 180 * window.splashProgress
                    height: 2
                    radius: 1
                    color: "#5b86ff"
                }
            }
        }
    }

}
