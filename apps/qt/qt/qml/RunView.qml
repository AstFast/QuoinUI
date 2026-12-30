import QtQuick
import Quoin 1.0
import QtQuick.Controls
import QuoinNative 1.0

Rectangle {
    id: root
    property var pack: null
    property var frame: null
    property int filterIndex: 0
    /// 0..100, the enhanced upscale's local-contrast pass.
    property int sharpen: 0
    /// Colour, in percent; 100 is the game's own picture.
    property int saturation: 100
    property int contrast: 100
    property int gamma: 100
    property bool crtFilter: false
    property int crtStrength: 50
    property bool crtVignette: true
    /// The enhancement pass time, polled from the item so the render thread is never signalling QML.
    property double passMs: 0
    property double gpuFps: 0
    property double gpuFrameMs: 0
    /// 0 keeps the upscale on the host; 1 hands it to the GPU item.
    property int processing: 0
    /// 0/90/180/270, from the picture settings.
    property int rotation: 0

    /// Whichever of the two frame items is drawing: pointer mapping and the overlay read it.
    function activeView() {
        return processing === 1 ? gpuView : view
    }
    property bool paused: false
    property int fps: 60
    property real seconds: 0
    property bool showFps: true
    property bool guest: false
    property var bridge: null
    property string lastInput: ""
    property string lastChar: ""
    property bool imeActive: false
    property bool preeditWasActive: false
    property bool devImeTest: Qt.application.arguments.indexOf("--ime-test") >= 0
    property bool devImeLive: Qt.application.arguments.indexOf("--ime-live") >= 0
    property var heldMods: ({})
    property var heldKeyCodes: ({})
    property bool pointerHeld: false
    property string lastPointer: ""
    property int pointerEventCount: 0
    property bool devPointerTest: Qt.application.arguments.indexOf("--pointer-test") >= 0
    property bool devKeyTest: Qt.application.arguments.indexOf("--key-test") >= 0
    property bool devFocusTest: Qt.application.arguments.indexOf("--focus-test") >= 0
    property bool devFrameInfo: Qt.application.arguments.indexOf("--frame-info") >= 0
    signal exit()
    signal togglePause()
    signal screenshot()

    color: "#000000"
    onFrameChanged: {
        if (!frame)
            return
        view.setImage(frame)
        gpuView.setImage(frame)
    }

    /// Drop the picture the view is holding. Called when a session ends or a new one is about to start:
    /// the item keeps drawing the last frame it was given, so a stale image is what "the previous game is
    /// still on screen" is made of.
    function clearFrame() {
        frame = null
        view.clear()
        gpuView.clear()
    }
    onActiveFocusChanged: if (!activeFocus) releaseAllKeys()
    onPausedChanged: if (paused) {
        releaseAllKeys();imeCancel.stop();preeditWasActive=false;imeInput.text="";imeActive=false;Qt.inputMethod.hide();Qt.callLater(forceActiveFocus)
    }
    onVisibleChanged: {
        if (visible) {
            lastInput = ""
            lastChar = ""
            lastPointer = ""
            imeActive = false
            preeditWasActive = false
            imeCancel.stop()
            imeInput.text = ""
            heldMods = ({}); heldKeyCodes = ({})
            // A session that ended while this view was hidden was cleared without a repaint: an item
            // that is not visible is not asked for a node, so the picture it had would still be there
            // the moment the view is shown again — the previous game, under the new one's title.
            if (frame === null) {
                view.clear()
                gpuView.clear()
            }
            Qt.callLater(forceActiveFocus)
        } else {
            imeActive = false
            releaseAllKeys()
        }
    }
    Component.onCompleted: if (visible) forceActiveFocus()

    // The window can lose the keyboard between a press and its release — Alt+Tab, a dialog, or the
    // input method taking focus. No key-up arrives then, so the guest would keep the key down (a
    // character walking into a wall) and the next press would be dropped as an already-held key.
    function releaseAllKeys() {
        heldMods = ({}); heldKeyCodes = ({})
        if (pointerHeld) {
            pointerHeld = false
            if (root.bridge && pointerArea.lastGuestX >= 0)
                root.bridge.pointerUp(pointerArea.lastGuestX, pointerArea.lastGuestY)
        }
        if (root.bridge)
            root.bridge.releaseAllKeys()
    }

    // Item coordinates -> guest pixels, clamped to the screen: the letterbox around the frame belongs to
    // the window, not to the handset, and a contact outside it is the nearest edge rather than a fault.
    function toGuest(x, y) {
        var v = root.activeView()
        var point = v.mapToSource(Qt.point(x, y))
        var sourceW = v.sourceWidth
        var sourceH = v.sourceHeight
        if (sourceW <= 0 || sourceH <= 0)
            return Qt.point(0, 0)
        return Qt.point(Math.max(0, Math.min(sourceW - 1, Math.round(point.x))),
                        Math.max(0, Math.min(sourceH - 1, Math.round(point.y))))
    }

    function clock(value) {
        var total = Math.floor(value)
        return ("0" + Math.floor(total / 60)).slice(-2) + ":" + ("0" + (total % 60)).slice(-2)
    }

    function score(value) {
        var text = String(Math.floor(value * 37))
        while (text.length < 6)
            text = "0" + text
        return text
    }

    function toggleIme() {
        if (root.paused) return
        if (!imeActive)
            releaseAllKeys()    // the hidden field is about to take the keyboard; see releaseAllKeys
        imeActive = !imeActive
        imeInput.text = ""
        preeditWasActive = false
        imeCancel.stop()
        if (imeActive)
            Qt.callLater(function () { imeInput.forceActiveFocus() })
        else
            Qt.callLater(forceActiveFocus)
    }

    Connections {
        target: root.bridge
        function onKeyInputEvent(avk, key, modifiers, down, external) {
            // key 0 means the AVK was asked for by name rather than mapped from a key; there is nothing
            // honest to print beside it.
            root.lastInput = (down ? "▼ " : "▲ ") + avk
                    + (key > 0 ? "   " + KeyLabels.chord(key, modifiers) : "")
        }
        function onCharInputEvent(text, modifiers, external) {
            root.lastChar = "CHAR '" + text + "'"
        }
        function onCharUpdateEvent(text, modifiers, external) {
            root.lastChar = "IME " + text
        }
        function onPointerEvent(x, y, up) {
            root.lastPointer = (up ? "TOUCH " + x + "," + y + "  ↑" : "TOUCH " + x + "," + y)
            if (root.devPointerTest)
                root.pointerEventCount += 1
        }
    }

    Timer {
        interval: 900
        running: root.visible && root.devKeyTest
        onTriggered: {
            if (root.bridge) {
                root.bridge.keyEvent(Qt.Key_Z, 0, true, true)
                root.bridge.keyEvent(Qt.Key_Z, 0, false, true)
            }
        }
    }

    // `--focus-test` presses a key and then takes the window's side of it away without sending the
    // matching release, which is what losing the keyboard looks like from the guest's end. The HUD
    // has to show ▲ afterwards; a ▼ that stays is the bug this flag exists to catch.
    // `--pointer-test` checks the mapping a pointer is drawn through before anything else uses it: the
    // centre of the drawn frame has to be the centre of the guest screen, and the right edge of the
    // frame the last guest column — whatever the scale and the letterboxing are. Then it taps that
    // centre through the same code path the mouse uses, so the HUD shows what reached the bridge.
    Timer {
        interval: 1800
        repeat: false
        running: root.visible && root.devPointerTest && view.sourceWidth > 0
        onTriggered: {
            var v = root.activeView()
            var centre = v.mapToSource(Qt.point(v.width / 2, v.height / 2))
            var edge = v.mapToSource(Qt.point(v.width / 2 + v.drawWidth / 2, v.height / 2))
            var ok = v.rotationDeg === 0
                    && Math.abs(centre.x - v.sourceWidth / 2) <= 0.5
                    && Math.abs(centre.y - v.sourceHeight / 2) <= 0.5
                    && Math.abs(edge.x - v.sourceWidth) <= 1.0
                    && Math.abs(edge.y - v.sourceHeight / 2) <= 1.0
            console.log((ok ? "POINTER-TEST ok" : "POINTER-TEST failed")
                        + " centre=" + centre.x + "," + centre.y
                        + " edge=" + edge.x + "," + edge.y)
            if (!ok) {
                Qt.exit(1)
                return
            }

            // A burst of moves has to leave the guest with a handful of contacts, not one per report,
            // and the release has to be the last thing it hears about the gesture.
            root.pointerEventCount = 0
            if (root.bridge) {
                root.bridge.pointerDown(10, 10)
                for (var i = 0; i < 40; ++i)
                    root.bridge.pointerMove(10 + i, 12)
                root.bridge.pointerUp(60, 12)
            }
            pointerCheck.start()
        }
    }

    Timer {
        id: pointerCheck
        interval: 250
        repeat: false
        onTriggered: {
            var failures = []
            if (root.pointerEventCount > 8)
                failures.push("throttle: " + root.pointerEventCount + " contacts for 40 moves")
            if (root.lastPointer.indexOf("60,12") < 0)
                failures.push("last contact was \"" + root.lastPointer + "\"")
            var ok = failures.length === 0
            console.log(ok ? "POINTER-MOVE-TEST ok" : "POINTER-MOVE-TEST failed: " + failures.join(", "))
            if (!ok) {
                Qt.exit(1)
                return
            }
            // Leave the HUD on a tap at the centre of the frame, which is the readable part of the
            // screenshot: 120,160 is the middle of the 240x320 demo screen.
            var p = root.toGuest(view.width / 2, view.height / 2)
            if (root.bridge) {
                root.bridge.pointerDown(p.x, p.y)
                root.bridge.pointerUp(p.x, p.y)
            }
        }
    }

    Timer {
        interval: 2200
        repeat: false
        running: root.visible && root.devFocusTest
        onTriggered: {
            if (root.bridge) {
                root.bridge.keyEvent(Qt.Key_Z, 0, true, true)
                root.releaseAllKeys()
            }
        }
    }

    Column {
        anchors.fill: parent

        Rectangle {
            width: parent.width
            height: 48
            color: "#0b0d11"
            border.color: "#233238"

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 1
                color: "#233238"
            }

            Row {
                anchors.left: parent.left
                anchors.leftMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12

                Text {
                    text: root.pack ? root.pack.title : "Demo"
                    color: "#e6ecf6"
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    font.family: Theme.sans
                }

                Text {
                    // `--frame-info` prints the size of the picture actually on screen: a stale frame
                    // from the previous game is visible here as the previous game's size.
                    text: "HLE · " + (root.guest ? "GUEST" : "DEMO") + " · "
                          + (["NEAREST", "LINEAR", "ENHANCED", "PIXEL"][root.filterIndex] || "LINEAR")
                          + (root.devFrameInfo ? " · " + Math.round(root.activeView().sourceWidth) + "×" + Math.round(root.activeView().sourceHeight) : "")
                    color: "#7b919b"
                    font.pixelSize: 10
                    font.family: Theme.mono
                }
            }

            Row {
                anchors.right: parent.right
                anchors.rightMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12

                Rectangle {
                    width: 6
                    height: 6
                    radius: 3
                    color: Theme.ok
                }

                Text {
                    text: root.fps + " FPS" + (root.processing === 1 ? (root.gpuFrameMs > 0 ? " · GPU " + root.gpuFrameMs.toFixed(1) + " ms" : (root.gpuFps > 0 ? " · GPU " + Math.round(root.gpuFps) + " fps" : " · GPU")) : (root.filterIndex >= 2 && root.passMs > 0.0 ? " · " + root.passMs.toFixed(1) + " ms" : ""))
                    color: "#7e8b9f"
                    font.pixelSize: 10
                    font.family: Theme.mono
                }

                Text {
                    text: root.clock(root.seconds)
                    color: "#7e8b9f"
                    font.pixelSize: 10
                    font.family: Theme.mono
                }

                RunButton {
                    text: root.rotation + "°"
                    onClicked: {
                        if (root.bridge)
                            root.bridge.rotation = (root.rotation + 90) % 360
                    }
                }

                RunButton {
                    text: root.imeActive ? qsTr("Typing") : qsTr("Input")
                    visible: root.guest
                    onClicked: root.toggleIme()
                }

                RunButton {
                    text: root.paused ? qsTr("Resume") : qsTr("Pause")
                    onClicked: root.togglePause()
                }

                RunButton {
                    text: qsTr("Screenshot")
                    onClicked: root.screenshot()
                }

                RunButton {
                    text: qsTr("Exit")
                    onClicked: root.exit()
                }
            }
        }

        Item {
            width: parent.width
            height: parent.height - 48

            GameItem {
                id: view
                anchors.fill: parent
                visible: root.processing === 0 || gpuView.failed
                filterMode: root.filterIndex
                sharpen: root.sharpen
                saturation: root.saturation
                contrast: root.contrast
                gamma: root.gamma
                rotationDeg: root.rotation
            }

            GameRhiItem {
                id: gpuView
                anchors.fill: parent
                visible: root.processing === 1 && !gpuView.failed
                filterMode: root.filterIndex
                sharpen: root.sharpen
                saturation: root.saturation
                contrast: root.contrast
                gamma: root.gamma
                crtFilter: root.crtFilter
                crtStrength: root.crtStrength
                crtVignette: root.crtVignette
                rotationDeg: root.rotation
            }

            Connections {
                target: gpuView
                function onFailedChanged() {
                    if (gpuView.failed && root.bridge)
                        root.bridge.gpuFailed = true
                }
            }

            Timer {
                interval: 500
                repeat: true
                running: root.filterIndex >= 2
                onTriggered: root.passMs = root.activeView().enhanceMs()
            }

            Timer {
                interval: 1000
                repeat: true
                running: root.processing === 1
                onTriggered: {
                    root.gpuFps = gpuView.renderFps()
                    root.gpuFrameMs = gpuView.gpuFrameMs()
                }
            }

            // The CRT filter is a screen-space overlay: it does not touch the frame the guest drew,
            // so it can be turned off without changing anything the game sees. Scanlines and the
            // vignette are drawn once into a cached canvas; only settings changes repaint it.
            Canvas {
                id: crtOverlay
                anchors.fill: parent
                visible: root.crtFilter && root.processing === 0
                opacity: Math.max(0.15, Math.min(1.0, root.crtStrength / 100.0)) * 0.85
                onPaint: {
                    var ctx = getContext("2d")
                    ctx.reset()
                    // The CPU path's scanlines follow the guest's rows like the GPU shader's do:
                    // one dark line per two guest rows, only inside the frame, not across the
                    // letterbox.
                    var frame = root.activeView()
                    var scale = (frame.sourceHeight > 0 && frame.drawHeight > 0)
                              ? frame.drawHeight / frame.sourceHeight : 0
                    if (scale >= 2) {
                        var x0 = (width - frame.drawWidth) / 2
                        var y0 = (height - frame.drawHeight) / 2
                        ctx.fillStyle = "rgba(0, 0, 0, 0.6)"
                        for (var y = 0; y < frame.drawHeight; y += scale * 2)
                            ctx.fillRect(x0, y0 + y, frame.drawWidth, scale)
                    }
                    if (root.crtVignette) {
                        var radius = Math.min(width, height) * 0.35
                        var reach = Math.max(width, height) * 0.78
                        var shade = ctx.createRadialGradient(width / 2, height / 2, radius,
                                                             width / 2, height / 2, reach)
                        shade.addColorStop(0.0, "rgba(0, 0, 0, 0)")
                        shade.addColorStop(0.65, "rgba(0, 0, 0, 0.18)")
                        shade.addColorStop(1.0, "rgba(0, 0, 0, 0.55)")
                        ctx.fillStyle = shade
                        ctx.fillRect(0, 0, width, height)
                    }
                }
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                Connections {
                    target: root
                    function onCrtStrengthChanged() { crtOverlay.requestPaint() }
                    function onCrtVignetteChanged() { crtOverlay.requestPaint() }
                }
                Connections {
                    target: root.processing === 1 ? gpuView : view
                    function onSourceChanged() { crtOverlay.requestPaint() }
                    function onDrawSizeChanged() { crtOverlay.requestPaint() }
                }
            }

            // The pointer. Coordinates go through GameItem, which is the side that knows the integer
            // scale, the letterboxing and the rotation the frame was drawn with; doing the arithmetic
            // here would be a second copy of that transform, free to disagree with the picture.
            MouseArea {
                id: pointerArea
                enabled: !root.paused
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton
                cursorShape: Qt.CrossCursor

                property int lastGuestX: -1
                property int lastGuestY: -1
                property int sentX: -1
                property int sentY: -1

                function report(x, y) {
                    var p = root.toGuest(x, y)
                    pointerArea.lastGuestX = p.x
                    pointerArea.lastGuestY = p.y
                    return p
                }

                onPressed: (mouse) => {
                    if (!root.bridge)
                        return
                    var p = report(mouse.x, mouse.y)
                    pointerArea.sentX = p.x
                    pointerArea.sentY = p.y
                    root.pointerHeld = true
                    root.bridge.pointerDown(p.x, p.y)
                }
                onPositionChanged: (mouse) => {
                    if (!root.bridge || !pointerArea.pressed)
                        return
                    var p = report(mouse.x, mouse.y)
                    // The mouse moves in screen pixels; a 3x frame means three of those are the same
                    // guest pixel, and the guest has nothing to do with the repeats.
                    if (p.x === pointerArea.sentX && p.y === pointerArea.sentY)
                        return
                    pointerArea.sentX = p.x
                    pointerArea.sentY = p.y
                    root.bridge.pointerMove(p.x, p.y)
                }
                onReleased: (mouse) => {
                    root.pointerHeld = false
                    if (!root.bridge)
                        return
                    var p = report(mouse.x, mouse.y)
                    root.bridge.pointerUp(p.x, p.y)
                }
                // A stolen grab (focus loss, a dialog) never delivers the release. Letting go where the
                // finger last was is what keeps the guest from believing it is still being touched.
                onCanceled: {
                    root.pointerHeld = false
                    if (!root.bridge || pointerArea.lastGuestX < 0)
                        return
                    root.bridge.pointerUp(pointerArea.lastGuestX, pointerArea.lastGuestY)
                }
            }

            TextInput {
                id: imeInput
                enabled: !root.paused
                x: parent.width / 2
                y: parent.height / 2
                width: 1
                height: 1
                visible: root.imeActive
                opacity: 0.01
                focus: root.imeActive
                color: "transparent"
                selectionColor: "transparent"
                selectedTextColor: "transparent"
                inputMethodHints: Qt.ImhNone
                property bool clearing: false

                // The window's Escape shortcut is off while this field has the keyboard, so Escape has
                // to bring the game back itself. A live composition keeps it: there the key belongs to
                // the input method, which cancels the preedit and lets imeCancel clear the guest's copy.
                Keys.onPressed: (event) => {
                    if (event.key !== Qt.Key_Escape)
                        return
                    if (imeInput.preeditText.length === 0) {
                        root.toggleIme()
                        event.accepted = true
                    }
                }

                onTextChanged: {
                    imeCancel.stop()
                    preeditWasActive = false
                    if (clearing)
                        return
                    var committed = text
                    if (committed.length === 0)
                        return
                    if (root.bridge) {
                        for (var i = 0; i < committed.length; ++i) {
                            var code = committed.charCodeAt(i)
                            if (code > 0)
                                root.bridge.keyChar(code, 0, true)
                        }
                    }
                    root.lastChar = "IME '" + committed + "'"
                    clearing = true
                    text = ""
                    clearing = false
                }

                onPreeditTextChanged: {
                    if (!root.bridge)
                        return
                    if (preeditText.length > 0) {
                        imeCancel.stop()
                        root.preeditWasActive = true
                        var code = preeditText.charCodeAt(preeditText.length - 1)
                        root.bridge.keyUpdateChar(code, 0, true)
                        root.lastChar = "IME " + preeditText
                    } else if (root.preeditWasActive) {
                        root.preeditWasActive = false
                        imeCancel.restart()
                    }
                }
            }

            Timer {
                id: imeCancel
                interval: 200
                onTriggered: {
                    if (!root.imeActive || !root.bridge)
                        return
                    if (imeInput.text !== "" || imeInput.preeditText !== "")
                        return
                    root.bridge.keyAvk("AVK_CLR", 0, true)
                    root.bridge.keyAvk("AVK_CLR", 0, false)
                }
            }

            Timer {
                interval: 1200
                running: root.visible && root.devImeLive
                onTriggered: {
                    root.imeActive = true
                    imeInput.forceActiveFocus()
                }
            }

            Timer {
                interval: 1200
                running: root.visible && root.devImeTest
                onTriggered: {
                    root.imeActive = true
                    if (root.bridge)
                        root.bridge.keyUpdateChar('中'.charCodeAt(0), 0, true)
                    imeInput.text = "中文"
                    imeInput.forceActiveFocus()
                }
            }

            Text {
                x: 18
                y: 14
                visible: !root.guest
                text: "SCORE " + root.score(root.seconds)
                color: "#EBE2EEFF"
                font.pixelSize: 13
                font.weight: Font.DemiBold
                font.family: Theme.mono
            }

            Text {
                anchors.right: parent.right
                anchors.rightMargin: 18
                y: 14
                text: root.clock(root.seconds)
                color: "#EBE2EEFF"
                font.pixelSize: 13
                font.weight: Font.DemiBold
                font.family: Theme.mono
            }

            Text {
                x: 18
                y: 34
                visible: root.showFps
                text: root.fps + " FPS" + (root.processing === 1 ? (root.gpuFps > 0 ? " · GPU " + Math.round(root.gpuFps) : " · GPU") : (root.filterIndex >= 2 && root.passMs > 0.0 ? " · " + root.passMs.toFixed(1) + " ms" : ""))
                color: "#D978E6BE"
                font.pixelSize: 9
                font.family: Theme.mono
            }

            Text {
                anchors.right: parent.right
                anchors.rightMargin: 18
                y: 34
                text: "HLE · " + (root.guest ? "GUEST" : "DEMO") + " · " + (["NEAREST", "LINEAR", "ENHANCED", "PIXEL"][root.filterIndex] || "LINEAR")
                color: "#8096AACD"
                font.pixelSize: 9
                font.family: Theme.mono
            }

            Rectangle {
                anchors.centerIn: parent
                visible: root.paused
                width: 160
                height: 52
                radius: 3
                color: "#E00B0D11"
                border.color: "#2a3140"
                Text {
                    anchors.centerIn: parent
                    text: qsTr("Paused")
                    color: "#dbe2ee"
                    font.pixelSize: 15
                    font.family: Theme.sans
                }
            }

            Text {
                x: 18
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 20
                visible: root.lastPointer !== ""
                text: root.lastPointer
                color: "#7fd6c0"
                font.pixelSize: 10
                font.family: Theme.mono
            }

            Text {
                x: 18
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 34
                text: root.lastInput !== "" ? "INPUT  " + root.lastInput : ""
                color: "#8cece2"
                font.pixelSize: 10
                font.family: Theme.mono
            }

            Text {
                x: 18
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 48
                visible: root.lastChar !== ""
                text: root.lastChar
                color: "#e0a94b"
                font.pixelSize: 10
                font.family: Theme.mono
            }

        }
    }

    /// Keys the window uses itself: they must not reach the guest, or a shortcut would also type
    /// into the game.
    function isWindowShortcut(key, mods) {
        if (mods & KeyLabels.modifierMask) return false
        if (root.bridge && root.bridge.hasGameBinding(key, mods)) return false
        if (!root.bridge)
            return key === Qt.Key_Escape || key === Qt.Key_F2 || key === Qt.Key_F12
        return key === root.bridge.shortcutExit || key === root.bridge.shortcutPause
                || key === root.bridge.shortcutScreenshot || key === root.bridge.shortcutRotate
    }

    focus: true
    Keys.onPressed: (event) => {
        var identity = event.nativeScanCode > 0 ? "scan:" + event.nativeScanCode : String(event.key)
        if (heldMods[identity] === undefined && isWindowShortcut(event.key,event.modifiers))
            return
        if (KeyLabels.isModifier(event.key))
            return
        if (root.paused) {event.accepted=true;return}
        // A held key's repeats come from the keyboard we are typing on: forwarding them keeps the
        // rate the player feels, and the device's own slower schedule is pushed back.
        if (event.isAutoRepeat) {
            if (root.bridge && heldMods[identity] !== undefined)
                root.bridge.keyRepeat(heldKeyCodes[identity], heldMods[identity], event.nativeScanCode)
            event.accepted = true
            return
        }
        heldMods[identity] = event.modifiers
        heldKeyCodes[identity] = event.key
        if (root.bridge)
            root.bridge.keyEvent(event.key, event.modifiers, true, true, event.nativeScanCode)
        // A character is what the keyboard typed, so Ctrl, Alt and Win all disqualify it; Shift is part
        // of what was typed and stays.
        if (root.bridge && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
            var text = event.text
            for (var i = 0; i < text.length; ++i) {
                var code = text.charCodeAt(i)
                if (code >= 0x20 && code !== 0x7f)
                    root.bridge.keyChar(code, event.modifiers, true)
            }
        }
        event.accepted = true
    }

    Keys.onReleased: (event) => {
        var identity = event.nativeScanCode > 0 ? "scan:" + event.nativeScanCode : String(event.key)
        // A synthetic release in an auto-repeat pair is not the finger coming off the key.
        // Dropping heldMods here would turn the next repeat into an orphan and break the hold.
        if (event.isAutoRepeat) {
            event.accepted = true
            return
        }
        if (heldMods[identity] === undefined && isWindowShortcut(event.key,event.modifiers))
            return
        if (KeyLabels.isModifier(event.key))
            return
        // The press and its release must resolve to the same binding; the modifiers that count are the
        // ones it went down with, since the player may let go of Ctrl before the letter.
        var pressedWith = heldMods[identity]
        var pressedKey = heldKeyCodes[identity]
        delete heldMods[identity]
        delete heldKeyCodes[identity]
        if (root.bridge)
            root.bridge.keyEvent(pressedKey !== undefined ? pressedKey : event.key, pressedWith !== undefined ? pressedWith : event.modifiers,
                                 false, true, event.nativeScanCode)
        event.accepted = true
    }

    component RunButton: Rectangle {
        id: button
        property string text: ""
        signal clicked()
        width: Math.max(48, label.implicitWidth + 22)
        height: 28
        radius: 3
        color: hover.containsMouse ? "#1a2030" : "#141821"
        border.color: hover.containsMouse ? "#3a4459" : "#262d3a"
        Behavior on color { ColorAnimation { duration: 150 } }

        Text {
            id: label
            anchors.centerIn: parent
            text: button.text
            color: hover.containsMouse ? "#dfe6f2" : "#93a0b6"
            font.pixelSize: 12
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
