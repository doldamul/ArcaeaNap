.pragma library

// Song-mode List row difficulty line as one StyledText ("5 / 9+ / 10"), drawn the same as the
// per-difficulty Row of Texts it replaces (bold level in its difficulty color, " / " separators in
// the faint color). A fast scroll-bar drag builds a whole screen of rows per frame, and the
// Repeater with a Text pair per difficulty dominated a row's creation cost.

function _escape(s) {
    return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
}

// diffs: filteredDifficulties. bestDiff < 0 highlights every difficulty; otherwise only that one
// keeps its color and the rest use `dimmed`. colorOf(d) gives a difficulty's color.
function markup(diffs, bestDiff, colorOf, faint, dimmed) {
    if (!diffs)
        return ""
    var s = ""
    for (var i = 0; i < diffs.length; i++) {
        var d = diffs[i]
        if (i > 0)
            s += '<font color="' + faint + '"> / </font>'
        var color = (bestDiff < 0 || d.difficulty === bestDiff) ? colorOf(d) : dimmed
        s += '<b><font color="' + color + '">' + _escape(d.level || "") + '</font></b>'
    }
    return s
}

// True when the row shows chart hearts, which the text cannot: the hovered row, or a favorite chart
// on the selected row (the heart also tightens the separator after it). Flag badges are drawn over
// the text instead (badgeSlots).
function needsDetail(diffs, hovered, selected) {
    if (hovered)
        return true
    if (!diffs || !selected)
        return false
    for (var i = 0; i < diffs.length; i++) {
        if (diffs[i].isFavorite)
            return true
    }
    return false
}

function _hasFlag(d) {
    return Boolean(d.ignoreChart || d.skillIssues || d.hardBpm)
}

// Whether any chart of the row carries a flag: the badge overlay (and its font measuring) is built
// only for those rows.
function hasFlags(diffs) {
    if (!diffs)
        return false
    for (var i = 0; i < diffs.length; i++) {
        if (_hasFlag(diffs[i]))
            return true
    }
    return false
}

// SheetFlag ids a chart carries, in badge order. The badge builds only these: each SheetFlag is a
// vector icon, and building all three (two hidden) cost more than the rest of the row.
function flagsOf(d) {
    var flags = []
    if (d.ignoreChart)
        flags.push("trap")
    if (d.skillIssues)
        flags.push("individual")
    if (d.hardBpm)
        flags.push("hard_bpm")
    return flags
}

// Level boxes of the flagged difficulties, in the text's coordinates: where the per-difficulty Row
// would put each level Text (separator widths before it, no hearts). sepWidth is the width of " / "
// and levelWidth(s) the width of a level string, both from the fonts the Row's Texts use
// (FontMetrics.advanceWidth equals Text.implicitWidth). Returns [{x, w, index, d}].
function badgeSlots(diffs, sepWidth, levelWidth) {
    var slots = []
    if (!diffs)
        return slots
    var x = 0
    for (var i = 0; i < diffs.length; i++) {
        var d = diffs[i]
        if (i > 0)
            x += sepWidth
        var w = levelWidth(String(d.level || ""))
        if (_hasFlag(d))
            slots.push({ x: x, w: w, index: i, d: d })
        x += w
    }
    return slots
}
