import QtQuick

// A small trend line for one pair's daily rates. Values are laid out across the
// width and scaled to their own range, so a flat pair draws a flat line instead
// of nothing.
Canvas {
    id: chart
    property var points: []
    property color ink: theme.accent
    property color grid: theme.colors.selection

    onPointsChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onInkChanged: requestPaint()
    onGridChanged: requestPaint()

    onPaint: {
        const ctx = getContext("2d");
        ctx.reset();
        const pad = 4;
        ctx.strokeStyle = grid;
        ctx.lineWidth = 1;
        for (let g = 0; g < 4; g++) {
            const y = pad + (height - 2 * pad) * g / 3;
            ctx.beginPath();
            ctx.moveTo(0, y);
            ctx.lineTo(width, y);
            ctx.stroke();
        }
        if (points.length < 2)
            return;

        let lo = Infinity, hi = -Infinity;
        for (let i = 0; i < points.length; i++) {
            lo = Math.min(lo, points[i].rate);
            hi = Math.max(hi, points[i].rate);
        }
        if (hi === lo) {
            hi += 1;
            lo -= 1;
        }
        const x = index => width * index / (points.length - 1);
        const y = value => height - pad - (value - lo) / (hi - lo) * (height - 2 * pad);

        ctx.strokeStyle = ink;
        ctx.lineWidth = 2;
        ctx.lineJoin = "round";
        ctx.beginPath();
        for (let i = 0; i < points.length; i++) {
            if (i === 0)
                ctx.moveTo(x(i), y(points[i].rate));
            else
                ctx.lineTo(x(i), y(points[i].rate));
        }
        ctx.stroke();

        const last = points.length - 1;
        ctx.fillStyle = ink;
        ctx.beginPath();
        ctx.arc(x(last), y(points[last].rate), 3, 0, Math.PI * 2);
        ctx.fill();
    }
}
