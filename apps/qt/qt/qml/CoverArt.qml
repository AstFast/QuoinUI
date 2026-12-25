import QtQuick

Canvas {
    id: canvas

    property int seed: 1
    property string toneA: "#1f5dff"
    property string toneB: "#12d3ff"
    property string motif: "waves"

    onSeedChanged: requestPaint()
    onToneAChanged: requestPaint()
    onToneBChanged: requestPaint()
    onMotifChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    function rng(value) {
        var s = value >>> 0
        return function () {
            s = (Math.imul(s, 1664525) + 1013904223) >>> 0
            return s / 4294967296
        }
    }

    onPaint: {
        var ctx = getContext("2d")
        var w = width
        var h = height
        if (w <= 0 || h <= 0)
            return
        ctx.clearRect(0, 0, w, h)
        var r = rng(seed)

        var bg = ctx.createLinearGradient(w * 0.1, 0, w * 0.9, h)
        bg.addColorStop(0, toneA)
        bg.addColorStop(1, toneB)
        ctx.fillStyle = bg
        ctx.fillRect(0, 0, w, h)

        ctx.fillStyle = "rgba(255,255,255,0.045)"
        ctx.beginPath()
        ctx.moveTo(0, h * 0.75)
        ctx.lineTo(w * (0.3 + r() * 0.15), h * (0.36 + r() * 0.14))
        ctx.lineTo(w, h * 0.62)
        ctx.lineTo(w, h)
        ctx.lineTo(0, h)
        ctx.closePath()
        ctx.fill()

        if (motif === "mountains") {
            for (var i = 0; i < 4; ++i) {
                var baseY = h * (0.52 + i * 0.12)
                ctx.beginPath()
                ctx.moveTo(-10, h)
                var x = -10
                while (x < w + 20) {
                    var peak = baseY - 16 - r() * (h * 0.34)
                    ctx.lineTo(x + w * 0.09, peak)
                    x += w * 0.18
                    ctx.lineTo(x, baseY + 6)
                }
                ctx.lineTo(w + 10, h)
                ctx.closePath()
                ctx.fillStyle = "rgba(255,255,255," + (0.05 + i * 0.035) + ")"
                ctx.fill()
            }
        } else if (motif === "circles") {
            var cx = w * (0.62 + r() * 0.16)
            var cy = h * (0.32 + r() * 0.14)
            for (var c = 0; c < 7; ++c) {
                ctx.beginPath()
                ctx.arc(cx, cy, 12 + c * (h * 0.09), 0, 6.2832)
                ctx.strokeStyle = "rgba(255,255,255," + (0.26 - c * 0.026) + ")"
                ctx.lineWidth = 1.4
                ctx.stroke()
            }
            ctx.beginPath()
            ctx.arc(cx, cy, h * 0.055, 0, 6.2832)
            ctx.fillStyle = "rgba(255,255,255,0.55)"
            ctx.fill()
        } else if (motif === "grid") {
            ctx.save()
            ctx.translate(w * 0.5, h * 0.48)
            ctx.rotate(-0.38 + r() * 0.2)
            ctx.strokeStyle = "rgba(255,255,255,0.14)"
            ctx.lineWidth = 1
            for (var gx = -w * 0.9; gx < w * 0.9; gx += 18) {
                ctx.beginPath()
                ctx.moveTo(gx, -h)
                ctx.lineTo(gx, h)
                ctx.stroke()
            }
            for (var gy = -h; gy < h; gy += 18) {
                ctx.beginPath()
                ctx.moveTo(-w, gy)
                ctx.lineTo(w, gy)
                ctx.stroke()
            }
            ctx.restore()
            ctx.fillStyle = "rgba(255,255,255,0.07)"
            ctx.fillRect(0, h * 0.62, w, h * 0.38)
        } else if (motif === "waves") {
            for (var k = 0; k < 5; ++k) {
                var y0 = h * (0.34 + k * 0.12)
                ctx.beginPath()
                ctx.moveTo(0, y0)
                for (var wx = 0; wx <= w; wx += 6)
                    ctx.lineTo(wx, y0 + Math.sin(wx / (26 + k * 7) + k) * (7 + k * 3))
                ctx.strokeStyle = "rgba(255,255,255," + (0.2 - k * 0.025) + ")"
                ctx.lineWidth = 1.5
                ctx.stroke()
            }
        } else {
            for (var s = 0; s < 7; ++s) {
                var x0 = r() * w
                var y1 = r() * h
                var s1 = 20 + r() * w * 0.28
                var s2 = 16 + r() * h * 0.4
                ctx.beginPath()
                ctx.moveTo(x0, y1)
                ctx.lineTo(x0 + s1, y1 - s2 * 0.3)
                ctx.lineTo(x0 + s1 * 0.7, y1 + s2 * 0.5)
                ctx.closePath()
                ctx.fillStyle = "rgba(255,255,255," + (0.05 + r() * 0.11) + ")"
                ctx.fill()
            }
        }

        var vg = ctx.createRadialGradient(w * 0.5, h * 0.42, h * 0.12, w * 0.5, h * 0.5, h * 0.92)
        vg.addColorStop(0, "rgba(0,0,0,0)")
        vg.addColorStop(1, "rgba(0,0,0,0.5)")
        ctx.fillStyle = vg
        ctx.fillRect(0, 0, w, h)

        var bot = ctx.createLinearGradient(0, h * 0.45, 0, h)
        bot.addColorStop(0, "rgba(0,0,0,0)")
        bot.addColorStop(1, "rgba(0,0,0,0.66)")
        ctx.fillStyle = bot
        ctx.fillRect(0, 0, w, h)
    }
}