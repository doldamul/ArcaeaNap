import QtQuick
import QtQuick.Shapes
import "flagGeometry.js" as FlagGeometry
import "uiIconSet.js" as IconSet

/**
 * UiIcon — OS-agnostic vector icon engine.
 *
 * Names resolve in two tables:
 *  - flag_* (Consultant Sheet flags): fixed Theme flag colors, rules below.
 *  - uiIconSet.js (Lucide, generated): style "line" strokes the path in `color`, "fill" fills and
 *    strokes it. Strokes are 2 units of the 24-unit box, never thinner than 1 device pixel.
 *
 * Flags: normal sizes draw a 24-unit SVG design scaled to `size`, both layers on CurveRenderer.
 * Small sizes (device pixels N = round(size * renderScale * dpr) < SMALL_THRESHOLD) redraw the icon
 * on the integer device-pixel grid: the body stays antialiased (CurveRenderer) while the inner glyph
 * uses the non-antialiased GeometryRenderer, which the GPU rasterizes onto whole pixels regardless of
 * the item's fractional position — no position snapping needed.
 */
Item {
    id: root

    property string name: ""
    property real size: 16
    // Extra scale applied by an ancestor's `scale` (e.g. Grid card zoom), so N counts real pixels.
    property real renderScale: 1
    // Shared screen DPR (published by main.qml); a per-icon `Screen` attached object made bulk
    // icon creation ~2x slower.
    property real dpr: Theme.screenDpr
    // Line/fill icon color (flags keep their own Theme colors).
    property color color: Theme.textPrimary

    implicitWidth: size
    implicitHeight: size
    // Exact centering when placed with anchors.centerIn: snapping an odd-sized icon in an even box
    // to whole pixels shifts it 0.5px up-left, which reads as off-center at icon sizes.
    anchors.alignWhenCentered: false

    // Everything derived from the inputs is computed in ONE binding: icons are created in bulk
    // (list rows, grid cards), and per-instance binding count dominated their creation cost.
    // A single object also means paths/scale/mode can never be read mid-update from separate bindings.
    readonly property var _s: {
        var flag = FlagGeometry.FLAG_ICONS[name]
        var icon = flag ? null : IconSet.ICONS[name]
        var dev = Math.max(0.01, dpr * renderScale)
        var n = Math.max(1, Math.round(size * dev))
        if (flag) {
            var small = n < FlagGeometry.SMALL_THRESHOLD
            var g = small ? FlagGeometry.flagGeometry(flag.key, n) : null
            return { known: true, style: "flag", n: n, small: small, flag: flag,
                     body: small ? g.body : flag.body24, glyph: small ? g.glyph : flag.glyph24,
                     drawScale: small ? 1 / dev : size / 24, offset: 0, box: small ? n : 24, stroke: 2 }
        }
        if (icon) {
            // Per-icon visual size compensation (e.g. hearts); the layout box stays `size`.
            var k = icon.scale ? icon.scale : 1
            return { known: true, style: icon.style, n: n, small: false, flag: null,
                     body: icon.path, glyph: "", drawScale: size / 24 * k, offset: size * (1 - k) / 2,
                     box: 24, stroke: Math.max(2, 24 / Math.max(0.01, size * dev * k)) }
        }
        return { known: false, style: "", n: n, small: false, flag: null, body: "", glyph: "",
                 drawScale: size / 24, offset: 0, box: 24, stroke: 2 }
    }
    readonly property bool known: _s.known
    readonly property string style: _s.style
    readonly property int pixelCount: _s.n
    readonly property bool smallMode: _s.small
    // Line width in 24-unit space: 2 units, but at least 1 device pixel.
    readonly property real strokeWidth24: _s.stroke
    readonly property string bodyPath: _s.body
    readonly property string glyphPath: _s.glyph
    readonly property real _drawScale: _s.drawScale

    // Fires for the initial assignment too, so one warning per bad name.
    onNameChanged: if (name !== "" && !known) console.warn("UiIcon: unknown icon name '" + name + "'")

    Shape {
        objectName: "uiIconBody"
        x: root._s.offset; y: root._s.offset
        width: root._s.box; height: root._s.box
        preferredRendererType: Shape.CurveRenderer
        transform: Scale { xScale: root._s.drawScale; yScale: root._s.drawScale }
        // Fill and stroke are separate ShapePaths on purpose. Qt's CurveRenderer (Metal/D3D) drops a
        // strokeColor change made together with a fill/path change in the same ShapePath: toggling a
        // heart from filled to outline kept the old accent-colored outline. Split this way, a
        // filled<->outline toggle only clears the fill path and recolors an unchanged stroke path.
        ShapePath {
            objectName: "uiIconBodyPath"
            fillColor: root._s.flag ? Theme[root._s.flag.bodyColor]
                     : (root._s.style === "fill" ? root.color : "transparent")
            strokeColor: "transparent"
            strokeWidth: -1
            PathSvg { path: (root._s.style === "flag" || root._s.style === "fill") ? root.bodyPath : "" }
        }
        ShapePath {
            objectName: "uiIconStrokePath"
            fillColor: "transparent"
            strokeColor: (root._s.style === "line" || root._s.style === "fill") ? root.color : "transparent"
            strokeWidth: (root._s.style === "line" || root._s.style === "fill") ? root._s.stroke : -1
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            PathSvg { path: (root._s.style === "line" || root._s.style === "fill") ? root.bodyPath : "" }
        }
    }

    Shape {
        objectName: "uiIconGlyph"
        visible: root._s.style === "flag"
        x: root._s.offset; y: root._s.offset
        width: root._s.box; height: root._s.box
        preferredRendererType: root._s.small ? Shape.GeometryRenderer : Shape.CurveRenderer
        transform: Scale { xScale: root._s.drawScale; yScale: root._s.drawScale }
        ShapePath {
            objectName: "uiIconGlyphPath"
            fillColor: root._s.flag ? Theme[root._s.flag.glyphColor] : "transparent"
            strokeColor: "transparent"
            strokeWidth: -1
            PathSvg { path: root.glyphPath }
        }
    }
}
