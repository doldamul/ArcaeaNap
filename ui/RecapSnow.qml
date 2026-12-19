import QtQuick

// Dot snow behind the Recap slide content (Recap_Spec section 4, recap_mock5): about 70 dots,
// radius 0.75-2, opacity 0.25-0.75, falling slowly with a small sideways sway.
//
// The flakes have no clock of their own: `time` (seconds) comes from the Recap window, which
// stops it while the window is hidden or minimised and while an image is being saved. Flake
// parameters come from a fixed seed, so the two crossfading slides draw the same snow.
Item {
    id: root
    property int count: 70
    property real time: 0
    property int seed: 1234
    property color flakeColor: Theme.recapSnow

    clip: true

    // Deterministic 0..1 value for flake i, parameter k.
    function _rand(i, k) {
        var v = Math.sin((i + 1) * 12.9898 + (k + 1) * 78.233 + root.seed * 0.1) * 43758.5453
        return v - Math.floor(v)
    }

    Repeater {
        model: root.count
        delegate: Rectangle {
            objectName: "snowFlake"
            readonly property real baseX: root._rand(index, 0)
            readonly property real baseY: root._rand(index, 1)
            readonly property real speed: 8 + root._rand(index, 2) * 16       // px/s
            readonly property real phase: root._rand(index, 3) * 6.283
            readonly property real sway: 4 + root._rand(index, 4) * 8         // px
            readonly property real span: root.height + 10

            width: 2 * (0.75 + root._rand(index, 5) * 1.25)
            height: width
            radius: width / 2
            color: root.flakeColor
            opacity: 0.25 + root._rand(index, 6) * 0.5
            x: baseX * root.width + Math.sin(root.time * 0.6 + phase) * sway - width / 2
            y: span > 10 ? ((baseY * span + speed * root.time) % span) - 5 - height / 2 : 0
        }
    }
}
