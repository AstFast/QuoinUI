pragma Singleton
import QtQuick

QtObject {
    property var appearance: ({ theme: "modern", decoration: "auto", intensity: 35, motion: false, accent: "" })
    readonly property string themeId: appearance.theme || "modern"
    readonly property var palettes: ({
        modern: ["#0b0f12", "#101619", "#141c20", "#1b272c", "#27373e", "#40565f", "#e2ecee", "#a1b3ba", "#7b919b", "#54d8cb", "#8cece2", "#173732"],
        retro: ["#12140f", "#191c14", "#20251a", "#2b3221", "#3d4930", "#62734c", "#eee7c7", "#c0b991", "#969879", "#d8b56b", "#f2d996", "#3b3420"],
        christmas: ["#0b1514", "#101f1b", "#172923", "#20382e", "#304d3e", "#57705a", "#f3eee1", "#c4cbbb", "#91a895", "#e0b66c", "#f7dba0", "#45321d"]
    })
    readonly property var palette: palettes[themeId] || palettes.modern
    readonly property color bg: palette[0]
    readonly property color side: palette[1]
    readonly property color card: palette[2]
    readonly property color cardHi: palette[3]
    readonly property color line: palette[4]
    readonly property color line2: palette[5]
    readonly property color text: palette[6]
    readonly property color dim: palette[7]
    readonly property color mute: palette[8]
    readonly property color brand: appearance.accent || palette[9]
    readonly property color brandHi: appearance.accent || palette[10]
    readonly property color brandSoft: palette[11]
    readonly property string decoration: appearance.decoration === "auto" ? (themeId === "christmas" ? "snow" : "grid") : appearance.decoration
    readonly property color ok: "#35d39a"
    readonly property color warn: "#e0a94b"
    readonly property color err: "#ff6b74"
    readonly property color rowLine: Qt.darker(cardHi, 1.12)
    readonly property string sans: Qt.application.font.family
    readonly property string mono: Qt.platform.os === "windows" ? "Consolas" : "monospace"
    readonly property int baseSize: 13
}
