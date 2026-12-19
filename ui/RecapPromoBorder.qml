import QtQuick
import QtQuick.Window

// December highlight surface (H1: soft winter frost tint + subtle falling dot snow inside),
// shared by the Analyze tab Play Count capsule and the Settings Play Count sub-card row.
Item {
    id: root

    property bool active: false
    property real radius: 23
    property real borderWidth: 1.5
    property color innerColor: Theme.bgCapsule
    property int seed: 73
    property real snowTime: 0
    readonly property int flakeCount: Math.max(6, Math.min(11, Math.round(width / 42)))

    readonly property bool animating: active
                                      && visible
                                      && Window.window !== null
                                      && Window.visibility !== Window.Hidden
                                      && Window.visibility !== Window.Minimized

    FrameAnimation {
        running: root.animating
        onTriggered: root.snowTime += Math.min(frameTime, 0.05)
    }

    function _rand(i, k) {
        var v = Math.sin((i + 1) * 12.9898 + (k + 1) * 78.233 + root.seed * 0.1) * 43758.5453
        return v - Math.floor(v)
    }

    // Soft winter frost gradient background and calm fixed frost border.
    Rectangle {
        objectName: "recapFrostSurface"
        anchors.fill: parent
        radius: root.radius
        border.color: Theme.recapFrostBorder
        border.width: root.borderWidth
        visible: root.active
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: Theme.recapFrostBgStart }
            GradientStop { position: 1.0; color: Theme.recapFrostBgEnd }
        }
    }

    // Subtle falling dot snow clipped inside the frost surface; horizontal padding and vertical
    // edge fade keep dots strictly within the rounded corners without needing a layer mask.
    Item {
        objectName: "recapFrostSnowLayer"
        anchors.fill: parent
        anchors.margins: root.borderWidth
        clip: true
        visible: root.active

        Repeater {
            model: root.active ? root.flakeCount : 0
            delegate: Rectangle {
                objectName: "promoSnowFlake"
                readonly property real baseX: root._rand(index, 0)
                readonly property real baseY: root._rand(index, 1)
                readonly property real speed: 10 + root._rand(index, 2) * 9       // px/s
                readonly property real phase: root._rand(index, 3) * 6.283
                readonly property real sway: 2.5 + root._rand(index, 4) * 3.5     // px
                readonly property real peakAlpha: 0.42 + root._rand(index, 5) * 0.34
                readonly property real padX: Math.min(root.radius * 0.55, parent.width * 0.18)
                readonly property real usableW: Math.max(0, parent.width - padX * 2)
                readonly property real spanY: Math.max(1, parent.height + 6)
                readonly property real rawY: ((baseY * spanY + speed * root.snowTime) % spanY) - 3
                readonly property real normY: parent.height > 0 ? Math.max(0, Math.min(1, rawY / parent.height)) : 0
                readonly property real edgeFade: Math.min(1, Math.min(normY / 0.22, (1 - normY) / 0.22))

                width: 1.8 + root._rand(index, 6) * 1.6
                height: width
                radius: width / 2
                color: Theme.recapFrostSnow
                opacity: peakAlpha * Math.max(0, edgeFade)
                x: padX + baseX * usableW + Math.sin(root.snowTime * 0.9 + phase) * sway - width / 2
                y: rawY - height / 2
            }
        }
    }
}
