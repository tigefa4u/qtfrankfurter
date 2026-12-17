import QtQuick

Canvas {
    id: chart
    property var points: []
    property color ink: "#8cb4fa"
    property color fill: "#1f2a3a"
    property color grid: "#2b3240"

    onPointsChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onInkChanged: requestPaint()
    onGridChanged: requestPaint()

    function valueOf(point) {
        return point && typeof point.rate === "number" ? point.rate : NaN;
    }

    onPaint: {
        var ctx = getContext("2d");
        ctx.reset();
        var pad = 6;
        var top = pad, bottom = height - pad;
        ctx.strokeStyle = grid;
        ctx.lineWidth = 1;
        for (var g = 0; g < 5; g++) {
            var gy = top + (bottom - top) * g / 4;
            ctx.beginPath();
            ctx.moveTo(0, gy);
            ctx.lineTo(width, gy);
            ctx.stroke();
        }
        if (!points || points.length < 2)
            return;
        var lo = Infinity, hi = -Infinity, count = 0;
        for (var i = 0; i < points.length; i++) {
            var v = valueOf(points[i]);
            if (!isFinite(v))
                continue;
            lo = Math.min(lo, v);
            hi = Math.max(hi, v);
            count++;
        }
        if (count < 2)
            return;
        if (hi === lo) { hi += 1; lo -= 1; }
        var xAt = function (index) { return width * index / (points.length - 1); };
        var yAt = function (value) { return bottom - (value - lo) / (hi - lo) * (bottom - top); };

        ctx.beginPath();
        var started = false, lastX = 0, lastY = 0;
        for (var p = 0; p < points.length; p++) {
            var rate = valueOf(points[p]);
            if (!isFinite(rate))
                continue;
            var x = xAt(p), y = yAt(rate);
            if (!started) { ctx.moveTo(x, y); started = true; }
            else ctx.lineTo(x, y);
            lastX = x; lastY = y;
        }
        ctx.strokeStyle = ink;
        ctx.lineWidth = 2;
        ctx.lineJoin = "round";
        ctx.stroke();

        if (started) {
            ctx.fillStyle = ink;
            ctx.beginPath();
            ctx.arc(lastX, lastY, 3, 0, Math.PI * 2);
            ctx.fill();
        }
    }
}
