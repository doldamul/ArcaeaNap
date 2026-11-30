.pragma library

// Device-pixel grid-fit geometry for the Consultant Sheet flag icons at small sizes.
// All coordinates are integer DEVICE pixels inside an n x n box; UiIcon draws them with
// Scale(1 / (dpr * renderScale)) so every edge lands on a pixel boundary.

var SMALL_THRESHOLD = 12        // n below this uses this geometry instead of the 24-unit design

// Flag icons for UiIcon: geometry key, Theme color token names, 24-unit normal-size design.
// Bodies fill the whole 24-unit box: Windows emoji ink spans ~1.0-1.1x the pixel size, so a
// padded design looked smaller and left wider gaps between neighbouring flags.
var FLAG_ICONS = {
    "flag_trap": {
        key: "trap", bodyColor: "flagTrap", glyphColor: "flagTrapGlyph",
        body24: "M 0 12 A 12 12 0 1 1 24 12 A 12 12 0 1 1 0 12 Z",
        glyph24: "M 4.9 9.6 H 19.1 V 14.4 H 4.9 Z"
    },
    "flag_individual": {
        key: "individual", bodyColor: "flagIndividual", glyphColor: "flagIndividualGlyph",
        body24: "M 12 1.5 L 24 22.5 H 0 Z",
        glyph24: "M 10.6 8 H 13.4 L 12.9 16 H 11.1 Z M 10.6 17.5 H 13.4 V 20.3 H 10.6 Z"
    },
    "flag_hard_bpm": {
        key: "hard_bpm", bodyColor: "flagHardBpm", glyphColor: "flagHardBpmGlyph",
        body24: "M 3 0 H 21 Q 24 0 24 3 V 21 Q 24 24 21 24 H 3 Q 0 24 0 21 V 3 Q 0 0 3 0 Z",
        glyph24: "M 11.5 5.5 V 18.5 L 2.8 12 Z M 20.7 5.5 V 18.5 L 12 12 Z"
    }
}

// Integer >= 1 with the same parity as n (so it centers on whole pixels), nearest to v, not above cap.
function nearestParity(v, n, cap) {
    var best = (n % 2) ? 1 : 2
    for (var k = best; k <= n; k += 2) {
        if (k > cap && k > best)
            break
        if (Math.abs(k - v) < Math.abs(best - v))
            best = k
    }
    return best
}

function rectPath(x, y, w, h) {
    return "M " + x + " " + y + " H " + (x + w) + " V " + (y + h) + " H " + x + " Z "
}

function circlePath(n) {
    var r = n / 2
    return "M 0 " + r + " A " + r + " " + r + " 0 1 1 " + n + " " + r
         + " A " + r + " " + r + " 0 1 1 0 " + r + " Z"
}

// Left-pointing triangle filling the (x, y, w, h) box.
function leftTrianglePath(x, y, w, h) {
    return "M " + (x + w) + " " + y + " V " + (y + h) + " L " + x + " " + (y + h / 2) + " Z "
}

function rectsToPath(rects) {
    var s = ""
    for (var i = 0; i < rects.length; i++)
        s += rectPath(rects[i][0], rects[i][1], rects[i][2], rects[i][3])
    return s
}

function flagGeometry(name, n) {
    var g = { body: "", glyph: "", glyphRects: [], arrowsOnly: false }
    if (name === "trap") {
        var hb = nearestParity(n * 0.24, n, n * 0.34)
        var m = Math.max(1, Math.round(n * 0.2))
        g.body = circlePath(n)
        g.glyphRects = [[m, (n - hb) / 2, n - 2 * m, hb]]
    } else if (name === "individual") {
        // Near-equilateral (h ≈ 0.87 w) with an odd width, so a 1px stem sits on one whole pixel
        // column: even n → width n+1, height n; odd n → width n, height n-1 (bottom-aligned).
        var w = (n % 2) ? n : n + 1
        var h = (n % 2) ? n - 1 : n
        var top = n - h
        g.body = "M " + (w / 2) + " " + top + " L " + w + " " + n + " H 0 Z"
        var sw = nearestParity(n * 0.13, w, n * 0.2)
        var x0 = (w - sw) / 2
        var ys = top + Math.round(h * 0.32)
        var dotY = n - 1 - sw
        var stemEnd = dotY - 1
        if (stemEnd - ys >= 2)
            g.glyphRects = [[x0, ys, sw, stemEnd - ys], [x0, dotY, sw, sw]]
        else
            g.glyphRects = [[x0, ys, sw, n - 1 - ys]]
    } else if (name === "hard_bpm") {
        // Too few pixels for the box to read: two blue arrows only.
        var tw = Math.floor(n / 2)
        g.arrowsOnly = true
        g.body = leftTrianglePath(0, 0, tw, n) + leftTrianglePath(n - tw, 0, tw, n)
        return g
    } else {
        return null
    }
    g.glyph = rectsToPath(g.glyphRects)
    return g
}
