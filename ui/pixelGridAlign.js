.pragma library

// Physical-pixel grid alignment for ViewTransitionController snapshots (ShaderEffectSource).
//
// On fractional DPRs (1.25, 1.5, 1.75, ...), an item positioned at an integer logical coordinate
// often lands on a fractional device pixel (e.g. 490 * 1.75 = 857.5). Furthermore, when a window's
// logical width or height is not a multiple of `logicalGridStep(dpr)` (e.g. 1281x901 after moving a
// default 1280x900 window from DPR 1.25 to DPR 1.75 via WM_DPICHANGED, or any non-mod-4 resize /
// maximized 4K window), the swapchain's effective scale `k = round(winSize * dpr) / winSize` differs
// slightly from `dpr`.
//
// Qt 6 snaps fractional x/y/width/height of ShaderEffectSource/Item.layer items to integer logical
// pixels, while honoring fractional `sourceRect` inside the FBO projection. We therefore:
//   1. Pick integer scene bounds (w0, w1) expanding outward by 0..step-1 logical px so the drawn
//      quad has exact integer scene coordinates and integer width/height (never snapped by Qt 6) AND
//      lands as close as possible to integer swapchain pixels (p0 = round(w0 * k), p1 = round(w1 * k)).
//      On an exact swap chain (k == dpr) that is the nearest multiple of the step: one path for both.
//   2. Set textureSize to exact swapchain pixel span (p1 - p0) and `sourceRect` to the exact fractional
//      logical range [p0 / k, p1 / k] so every FBO texel maps 1:1 to its swapchain pixel with zero drift.

// Smallest positive integer logical step q where q * dpr is an integer
// (1.0/2.0 -> 1, 1.5/2.5 -> 2, 1.25/1.75/2.25 -> 4, 1.2 -> 5, 1.333 -> 3).
function logicalGridStep(dpr) {
    var scale = (dpr && dpr > 0) ? dpr : 1.0;
    for (var q = 1; q <= 20; q++) {
        var prod = q * scale;
        if (Math.abs(prod - Math.round(prod)) < 1e-3)
            return q;
    }
    return 1;
}

// Real swap-chain pixels per logical px along one axis. Qt rounds the window size once into platform
// units (logical * dpr / nativeDpr, qRound) and the platform multiplies by its own integer backing scale
// (nativeDpr). On Windows/X11 nativeDpr is 1 and this is round(winSize * dpr). On macOS nativeDpr is the
// Cocoa backing scale (2 on Retina), so with QT_SCALE_FACTOR=0.875 a 861 px tall window is
// round(861 * 0.875) * 2 = 1506 px, not round(861 * 1.75) = 1507.
function _effectiveScale(dpr, winSize, nativeDpr) {
    var scale = (dpr && dpr > 0) ? dpr : 1.0;
    if (!(winSize && isFinite(winSize) && winSize > 0))
        return scale;
    var nat = (nativeDpr && nativeDpr > 1) ? Math.round(nativeDpr) : 1;
    var phys = Math.max(1, Math.floor(winSize * scale / nat + 0.5)) * nat;
    return phys / winSize;
}

// The platform's integer backing scale for a window at `dpr`. Only macOS (Cocoa) scales natively, and
// there `dpr` = QT_SCALE_FACTOR * backing scale (Qt's own factor is QT_SCALE_FACTOR alone). Windows/X11
// do all scaling in Qt (native unit = device pixel), so 1.
function nativeBackingScale(dpr, isMac, qtScaleFactor) {
    if (!isMac)
        return 1;
    var scale = (dpr && dpr > 0) ? dpr : 1.0;
    var f = (qtScaleFactor && qtScaleFactor > 0) ? qtScaleFactor : 1.0;
    return Math.max(1, Math.round(scale / f));
}

// Integer scene coordinate within `step` logical px of `from` (searching in `dir`) that lands closest to a
// whole swap-chain pixel under scale k. On an exact swap chain (k == dpr) this is the nearest multiple of
// `step`, i.e. outward alignment to the logical grid step.
function _gridEdge(from, dir, step, k) {
    var best = from;
    var bestErr = Infinity;
    for (var i = 0; i < step; i++) {
        var c = from + dir * i;
        var err = Math.abs(c * k - Math.round(c * k));
        if (err + 1e-9 < bestErr) {
            bestErr = err;
            best = c;
        }
    }
    return best;
}

// One axis: integer scene bounds [w0, w1] padded outward by 0..step-1 logical px, and sourceRect /
// texture span covering exactly the swap-chain pixels [p0, p1) of the effective scale k.
function _alignAxis(s, length, dpr, winSize, nativeDpr) {
    var scale = (dpr && dpr > 0) ? dpr : 1.0;
    var step = logicalGridStep(scale);
    var k = _effectiveScale(scale, winSize, nativeDpr);
    var eps = 1e-6;
    var w0 = _gridEdge(Math.floor(s + eps), -1, step, k);
    var w1 = _gridEdge(Math.max(w0 + 1, Math.ceil(s + length - eps)), 1, step, k);
    var p0 = Math.round(w0 * k);
    var p1 = Math.max(p0 + 1, Math.round(w1 * k));
    return {
        d: w0 - s,
        len: w1 - w0,
        srcD: p0 / k - s,
        srcLen: (p1 - p0) / k,
        tex: p1 - p0
    };
}

// Aligns a window-space rect (sx, sy, sw, sh) to the swapchain pixel grid.
// Returns quad geometry (dx, dy, width, height — integer scene bounds), exact FBO sourceRect
// (srcX, srcY, srcW, srcH in local coords relative to (sx, sy)), and physical texture size (texW, texH).
// nativeDpr: the platform's own integer backing scale (macOS: 2 on Retina; elsewhere 1 / omitted).
function computeAlignedGrid(sx, sy, sw, sh, dpr, winW, winH, nativeDpr) {
    var ax = _alignAxis(sx, sw, dpr, winW, nativeDpr);
    var ay = _alignAxis(sy, sh, dpr, winH, nativeDpr);
    return {
        dx: ax.d,
        dy: ay.d,
        width: ax.len,
        height: ay.len,
        srcX: ax.srcD,
        srcY: ay.srcD,
        srcW: ax.srcLen,
        srcH: ay.srcLen,
        texW: ax.tex,
        texH: ay.tex
    };
}
