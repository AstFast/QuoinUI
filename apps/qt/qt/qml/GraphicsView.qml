import QtQuick
import Quoin 1.0
import QtQuick.Controls

/// The picture settings a player can actually change: what depth a title is told the handset has,
/// how the upscale is sampled, and whether a run shows its frame rate. The two windows' backends
/// (Qt Quick's scene graph, the guest's RGBA surface) are fixed by the build; a control that only
/// wrote a log line for them would be a lie, so there is none here.
Flickable {
    id: root
    // The window's settings object, for the controls stored rather than cosmetic.
    property var bridge: null
    signal logMessage(string level, string text)

    /// Every picture control back to the build's defaults; the game sees the same device it did
    /// before any of them were touched.
    function resetPicture() {
        if (!bridge)
            return
        bridge.colorDepth = 32
        bridge.scaleFilter = 0
        bridge.sharpen = 35
        bridge.saturation = 100
        bridge.contrast = 100
        bridge.gamma = 100
        bridge.processing = 1
        bridge.crtFilter = false
        bridge.crtStrength = 50
        bridge.crtVignette = true
        bridge.fpsOverlay = true
        root.logMessage("INFO", "Picture settings reset")
    }

    contentWidth: width
    contentHeight: column.height + 44
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar {}

    Column {
        id: column
        x: 22
        y: 22
        width: root.width - 44
        spacing: 16

        QPanel {
            width: parent.width
            title: qsTr("Picture")
            hint: "PICTURE"

            QRow {
                title: qsTr("Device bit depth")
                description: qsTr("32 avoids magenta in keyed art; 16 and 8 suit older titles")
                Segmented {
                    options: ["32-bit", "16-bit", "8-bit"]
                    currentIndex: {
                        if (!root.bridge)
                            return 0
                        if (root.bridge.colorDepth === 16)
                            return 1
                        if (root.bridge.colorDepth === 8)
                            return 2
                        return 0
                    }
                    onChanged: if (root.bridge)
                                   root.bridge.colorDepth = [32, 16, 8][index]
                }
            }

        }

        // What a host can do to the picture without the guest's help. It is a spatial pass: the
        // frame is sharpened at the game's own resolution, then enlarged. Temporal upscalers and
        // frame generation need depth and motion vectors a BREW title never provides, so they are
        // not offered as switches here.
        QPanel {
            width: parent.width
            title: qsTr("Enhancement")
            hint: "ENHANCE"

            QRow {
                title: qsTr("Upscale")
                description: qsTr("Nearest keeps pixels, linear smooths, enhanced sharpens, pixel art rounds diagonals")
                Segmented {
                    options: [qsTr("Nearest neighbour"), qsTr("Linear"), qsTr("Enhanced"), qsTr("Pixel art")]
                    currentIndex: root.bridge ? root.bridge.scaleFilter : 0
                    onChanged: {
                        if (root.bridge)
                            root.bridge.scaleFilter = index
                        root.logMessage("INFO", "Setting changed: filter → " + ["nearest", "linear", "enhanced", "pixel"][index])
                    }
                }
            }


            QRow {
                title: qsTr("Processing")
                description: qsTr("CPU: pass by pass. GPU: one shader")
                Segmented {
                    options: ["CPU", "GPU"]
                    currentIndex: root.bridge ? root.bridge.processing : 0
                    onChanged: {
                        if (root.bridge)
                            root.bridge.processing = index
                        root.logMessage("INFO", "Setting changed: processing → " + (index === 1 ? "gpu" : "cpu"))
                    }
                }
            }

            Text {
                width: parent.width
                visible: root.bridge ? root.bridge.gpuFailed : false
                wrapMode: Text.WordWrap
                text: qsTr("No GPU shader on this machine; drawing on the CPU")
                color: "#d08a6a"
                font.pixelSize: 10
                font.family: Theme.sans
            }

            QRow {
                title: qsTr("Sharpness")
                description: qsTr("Enhanced mode only")
                Segmented {
                    options: [qsTr("Off"), qsTr("Low"), qsTr("Medium"), qsTr("High")]
                    currentIndex: {
                        if (!root.bridge)
                            return 1
                        var amount = root.bridge.sharpen
                        if (amount <= 0)
                            return 0
                        if (amount <= 30)
                            return 1
                        if (amount <= 60)
                            return 2
                        return 3
                    }
                    onChanged: if (root.bridge)
                                   root.bridge.sharpen = [0, 25, 50, 80][index]
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: qsTr("No DLSS or frame interpolation: the game gives no depth or motion data")
                color: Theme.mute
                font.pixelSize: 10
                font.family: Theme.sans
            }
        }

        QPanel {
            width: parent.width
            title: qsTr("Colour")
            hint: "COLOUR"

            QRow {
                title: qsTr("Saturation")
                description: qsTr("Game colours to greyscale")
                Segmented {
                    options: [qsTr("Off"), qsTr("Low"), qsTr("Standard"), qsTr("High")]
                    currentIndex: {
                        if (!root.bridge)
                            return 2
                        var value = root.bridge.saturation
                        if (value <= 20)
                            return 0
                        if (value <= 80)
                            return 1
                        if (value <= 115)
                            return 2
                        return 3
                    }
                    onChanged: if (root.bridge)
                                   root.bridge.saturation = [0, 60, 100, 150][index]
                }
            }

            QRow {
                title: qsTr("Contrast")
                description: qsTr("Separation of dark and light")
                Segmented {
                    options: [qsTr("Low"), qsTr("Standard"), qsTr("High")]
                    currentIndex: {
                        if (!root.bridge)
                            return 1
                        var value = root.bridge.contrast
                        return value < 95 ? 0 : (value <= 110 ? 1 : 2)
                    }
                    onChanged: if (root.bridge)
                                   root.bridge.contrast = [85, 100, 120][index]
                }
            }

            QRow {
                title: qsTr("Gamma")
                description: qsTr("Dark, game curve, or bright")
                Segmented {
                    options: [qsTr("Dark"), qsTr("Standard"), qsTr("Bright")]
                    currentIndex: {
                        if (!root.bridge)
                            return 1
                        var value = root.bridge.gamma
                        return value < 95 ? 0 : (value <= 105 ? 1 : 2)
                    }
                    onChanged: if (root.bridge)
                                   root.bridge.gamma = [90, 100, 110][index]
                }
            }
        }

        QPanel {
            width: parent.width
            title: qsTr("Filters")
            hint: "FILTERS"

            QRow {
                title: "CRT"
                description: qsTr("Handheld-on-TV scanlines")
                ToggleSwitch {
                    checked: root.bridge ? root.bridge.crtFilter : false
                    onToggled: (on) => {
                        if (root.bridge)
                            root.bridge.crtFilter = on
                        root.logMessage("INFO", "Setting changed: crt → " + (on ? "on" : "off"))
                    }
                }
            }

            QRow {
                title: qsTr("Scanline strength")
                description: qsTr("How deep the lines go")
                visible: root.bridge ? root.bridge.crtFilter : false
                Segmented {
                    options: [qsTr("Low"), qsTr("Medium"), qsTr("High")]
                    currentIndex: {
                        if (!root.bridge)
                            return 1
                        var value = root.bridge.crtStrength
                        return value <= 35 ? 0 : (value <= 65 ? 1 : 2)
                    }
                    onChanged: if (root.bridge)
                                   root.bridge.crtStrength = [25, 50, 80][index]
                }
            }

            QRow {
                title: qsTr("Vignette")
                description: qsTr("Darkens the four edges")
                visible: root.bridge ? root.bridge.crtFilter : false
                ToggleSwitch {
                    checked: root.bridge ? root.bridge.crtVignette : true
                    onToggled: (on) => {
                        if (root.bridge)
                            root.bridge.crtVignette = on
                    }
                }
            }
        }

        QPanel {
            width: parent.width
            title: qsTr("Frame overlay")
            hint: "OVERLAY"

            QRow {
                title: qsTr("Show frame rate")
                description: qsTr("Live FPS, top right corner")
                ToggleSwitch {
                    checked: root.bridge ? root.bridge.fpsOverlay : true
                    onToggled: (on) => {
                        if (root.bridge)
                            root.bridge.fpsOverlay = on
                        root.logMessage("INFO", "Setting changed: fps overlay → " + (on ? "on" : "off"))
                    }
                }
            }
        }

        Row {
            spacing: 10

            SmallButton {
                text: qsTr("Reset picture settings")
                onClicked: root.resetPicture()
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Everything above returns to defaults")
                color: Theme.mute
                font.pixelSize: 10
                font.family: Theme.sans
            }
        }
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
