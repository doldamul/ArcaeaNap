import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import QtQuick.Window

// Title-bar Recap capsule button (Recap_Spec section 8, M3): the winter-night medal stretched
// into a capsule carrying the icy app icon, periodic sparkle, falling dot snow, and "<year> Recap"
// label. Dark mode keeps the deep winter-night gradient; light mode lifts it to twilight
// indigo-violet so it harmonizes with the app accent while staying high-contrast on a white bar.
//
// Hover is a two-state transition (a <-> b): the capsule grows x1.05 and the logo rises 9 % of
// its own size and grows x1.1. Behaviors carry the transition, so reversing mid-way continues
// from the current value.
//
// Sharpness: everything is vector (Shape, CurveRenderer) or an Image decoded at the largest shown
// size x DPR with smooth + mipmap. No layer caching anywhere in this item.
Item {
    id: root

    signal clicked()
    property bool hovered: hoverArea.containsMouse
    property int year: new Date().getFullYear()

    readonly property real capsuleHeight: 34
    readonly property real logoSize: 22
    readonly property real hoverScale: 1.05
    // Sparkle centre in logo-box ratios.
    readonly property point sparkleAt: Qt.point(0.5, 0.285)
    readonly property int sparklePeriod: 3600

    readonly property real _dpr: Screen.devicePixelRatio > 0 ? Screen.devicePixelRatio : 1
    // Largest logo size on screen is ~25.5 px (22 x 1.05 x 1.1); 36 keeps headroom (spec).
    readonly property int _logoSourcePx: Math.ceil(36 * _dpr)
    readonly property bool _live: root.visible
                                  && root.Window.window !== null
                                  && root.Window.visibility !== Window.Hidden
                                  && root.Window.visibility !== Window.Minimized

    width: medal.width + 8
    height: 44

    function _rgba(hex, a) {
        const c = Qt.color(hex)
        return Qt.rgba(c.r, c.g, c.b, a)
    }
    function _circle(cx, cy, r) {
        return "M " + (cx - r) + " " + cy
             + " A " + r + " " + r + " 0 1 0 " + (cx + r) + " " + cy
             + " A " + r + " " + r + " 0 1 0 " + (cx - r) + " " + cy + " Z"
    }
    function _capsule(x, y, w, h) {
        const r = Math.min(w, h) / 2
        const left = x + r
        const right = x + w - r
        return "M " + left + " " + y
             + " H " + right
             + " A " + r + " " + r + " 0 0 1 " + right + " " + (y + h)
             + " H " + left
             + " A " + r + " " + r + " 0 0 1 " + left + " " + y + " Z"
    }
    function _chev(k) {
        const y = [58.1, 65.6, 73.1][k]
        const t = 5.7
        return "M30.6 " + y + " L47.8 " + (y + 17.3) + " L47.8 " + (y + 17.3 + t) + " L30.6 " + (y + t) + " Z"
             + " M69.4 " + y + " L52.2 " + (y + 17.3) + " L52.2 " + (y + 17.3 + t) + " L69.4 " + (y + t) + " Z"
    }

    onHoveredChanged: {
        // Entering b fires the sparkle once right away.
        if (hovered && sparkleAnim.running) sparkleAnim.restart()
    }

    Item {
        id: medal
        objectName: "recapMedal"
        readonly property real w: Math.max(root.capsuleHeight, width)
        readonly property real h: Math.max(1, height)
        width: Math.ceil(9 + root.logoSize + 7 + labelRow.implicitWidth + 14)
        height: root.capsuleHeight
        anchors.centerIn: parent
        scale: root.hovered ? root.hoverScale : 1.0
        Behavior on scale {
            NumberAnimation { duration: 380; easing.type: Easing.OutBack; easing.overshoot: 1.7 }
        }

        // Soft drop shadow lifting the capsule off the title bar.
        RectangularShadow {
            objectName: "recapMedalShadow"
            anchors.fill: parent
            z: -1
            radius: parent.height / 2
            offset: Qt.vector2d(0, 2)
            blur: Theme.isDarkMode ? 10 : 9
            spread: 0
            color: Theme.recapMedalShadow
        }

        // --- Medal capsule: night sky, dawn glow, frost rim, star dots ---
        Shape {
            objectName: "recapMedalShape"
            width: medal.w
            height: medal.h
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                objectName: "recapMedalBgPath"
                strokeColor: "transparent"
                strokeWidth: -1
                fillGradient: LinearGradient {
                    x1: 0; y1: 0
                    x2: Theme.isDarkMode ? 0 : medal.w
                    y2: medal.h
                    GradientStop { position: 0.0; color: Theme.recapMedalBg0 }
                    GradientStop { position: 0.58; color: Theme.recapMedalBgMid }
                    GradientStop { position: 1.0; color: Theme.recapMedalBgEnd }
                }
                PathSvg { path: root._capsule(0, 0, medal.w, medal.h) }
            }
            ShapePath {
                strokeColor: "transparent"
                strokeWidth: -1
                fillGradient: RadialGradient {
                    centerX: medal.w * 0.32; centerY: medal.h * 1.08
                    centerRadius: Math.max(medal.w * 0.65, medal.h * 1.5)
                    focalX: medal.w * 0.32; focalY: medal.h * 1.08; focalRadius: 0
                    GradientStop { position: 0.0; color: Theme.recapMedalDawn }
                    GradientStop { position: 1.0; color: Theme.recapMedalDawnClear }
                }
                PathSvg { path: root._capsule(0, 0, medal.w, medal.h) }
            }
            // Frost rim: 1.4 px filled annulus so it can carry the diagonal gradient.
            ShapePath {
                strokeColor: "transparent"
                strokeWidth: -1
                fillRule: ShapePath.OddEvenFill
                fillGradient: LinearGradient {
                    x1: 0; y1: 0; x2: medal.w; y2: medal.h
                    GradientStop { position: 0.0; color: Theme.recapMedalRimStart }
                    GradientStop { position: 1.0; color: Theme.recapMedalRimEnd }
                }
                PathSvg {
                    path: root._capsule(0.2, 0.2, medal.w - 0.4, medal.h - 0.4)
                        + " " + root._capsule(1.6, 1.6, medal.w - 3.2, medal.h - 3.2)
                }
            }
            ShapePath {
                strokeColor: "transparent"; strokeWidth: -1
                fillColor: Qt.rgba(1, 1, 1, 0.75)
                PathSvg { path: root._circle(medal.w * 0.07, medal.h * 0.30, 1.1) }
            }
            ShapePath {
                strokeColor: "transparent"; strokeWidth: -1
                fillColor: Qt.rgba(1, 1, 1, 0.68)
                PathSvg {
                    path: root._circle(medal.w * 0.58, medal.h * 0.20, 0.95)
                        + " " + root._circle(medal.w * 0.86, medal.h * 0.26, 1.05)
                }
            }
            ShapePath {
                strokeColor: "transparent"; strokeWidth: -1
                fillColor: Qt.rgba(1, 1, 1, 0.55)
                PathSvg {
                    path: root._circle(medal.w * 0.29, medal.h * 0.19, 0.85)
                        + " " + root._circle(medal.w * 0.91, medal.h * 0.68, 0.95)
                }
            }
            ShapePath {
                strokeColor: "transparent"; strokeWidth: -1
                fillColor: Qt.rgba(1, 1, 1, 0.50)
                PathSvg { path: root._circle(medal.w * 0.46, medal.h * 0.78, 0.8) }
            }
        }

        // Falling dot snow inside the capsule; inset past the rounded ends to stay within the rim
        // without needing a layer mask.
        IconSnow {
            objectName: "recapSnow"
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            anchors.topMargin: 2
            anchors.bottomMargin: 2
            z: 2
            count: 6
            flakeSize: 2.0
            flakeColor: "#FFFFFF"
            running: root._live
        }

        // --- Logo: the real app icon plus icy overlays ---
        Item {
            id: logo
            objectName: "recapLogo"
            z: 3
            width: root.logoSize
            height: root.logoSize
            x: 9
            y: (medal.height - height) / 2 - (root.hovered ? 0.09 * width : 0)
            scale: root.hovered ? 1.1 : 1.0
            Behavior on y {
                NumberAnimation { duration: 450; easing.type: Easing.OutBack; easing.overshoot: 1.7 }
            }
            Behavior on scale {
                NumberAnimation { duration: 450; easing.type: Easing.OutBack; easing.overshoot: 1.7 }
            }

            Image {
                objectName: "recapLogoImage"
                anchors.fill: parent
                source: (typeof appLogoSource === "string") ? appLogoSource : ""
                sourceSize: Qt.size(root._logoSourcePx, root._logoSourcePx)
                fillMode: Image.PreserveAspectFit
                smooth: true
                mipmap: true
                asynchronous: false
            }

            Item {
                width: 100
                height: 100
                transform: Scale { xScale: logo.width / 100; yScale: logo.height / 100 }

                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer

                    // Cooled top: icy light over the pink glow inside the diamond.
                    ShapePath {
                        strokeColor: "transparent"; strokeWidth: -1
                        fillGradient: LinearGradient {
                            x1: 0; y1: 0; x2: 0; y2: 100
                            GradientStop { position: 0.0; color: root._rgba("#E9F6FF", 0.95) }
                            GradientStop { position: 0.35; color: root._rgba("#9CC7EE", 0.45) }
                            GradientStop { position: 0.6; color: root._rgba("#9CC7EE", 0.0) }
                        }
                        PathSvg { path: "M50 0 L100 50 L50 100 L0 50 Z" }
                    }
                    // Ice ring.
                    ShapePath {
                        strokeColor: "transparent"; strokeWidth: -1
                        fillRule: ShapePath.OddEvenFill
                        fillGradient: LinearGradient {
                            x1: 28.5; y1: 28.5; x2: 71.5; y2: 71.5
                            GradientStop { position: 0.0; color: "#FFFFFF" }
                            GradientStop { position: 0.45; color: "#E4F3FF" }
                            GradientStop { position: 1.0; color: "#A8D2F5" }
                        }
                        PathSvg { path: "M50 28.5 L71.5 50 L50 71.5 L28.5 50 Z M50 39.7 L39.7 50 L50 60.3 L60.3 50 Z" }
                    }
                    // Soft chevrons: icy wash over the 6 chevron bands, fading downwards.
                    ShapePath {
                        strokeColor: "transparent"; strokeWidth: -1
                        fillGradient: LinearGradient {
                            x1: 0; y1: 58.1; x2: 0; y2: 81.1
                            GradientStop { position: 0.0; color: root._rgba("#CFE8FF", 0.55) }
                            GradientStop { position: 1.0; color: root._rgba("#7FB2E8", 0.55) }
                        }
                        PathSvg { path: root._chev(0) }
                    }
                    ShapePath {
                        strokeColor: "transparent"; strokeWidth: -1
                        fillGradient: LinearGradient {
                            x1: 0; y1: 65.6; x2: 0; y2: 88.6
                            GradientStop { position: 0.0; color: root._rgba("#CFE8FF", 0.4) }
                            GradientStop { position: 1.0; color: root._rgba("#7FB2E8", 0.4) }
                        }
                        PathSvg { path: root._chev(1) }
                    }
                    ShapePath {
                        strokeColor: "transparent"; strokeWidth: -1
                        fillGradient: LinearGradient {
                            x1: 0; y1: 73.1; x2: 0; y2: 96.1
                            GradientStop { position: 0.0; color: root._rgba("#CFE8FF", 0.25) }
                            GradientStop { position: 1.0; color: root._rgba("#7FB2E8", 0.25) }
                        }
                        PathSvg { path: root._chev(2) }
                    }
                }

                // Strokes live in their own Shape (CurveRenderer drops stroke changes made together
                // with fill changes in one ShapePath; see UiIcon).
                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer

                    // Light line along the ring's upper edges.
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: Qt.rgba(1, 1, 1, 0.9)
                        strokeWidth: 0.9
                        capStyle: ShapePath.FlatCap
                        PathSvg { path: "M50 30.4 L69.6 50" }
                    }
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: Qt.rgba(1, 1, 1, 0.6)
                        strokeWidth: 0.6
                        capStyle: ShapePath.FlatCap
                        PathSvg { path: "M50 30.4 L30.4 50" }
                    }
                    // Ice rim: pale sky line on the outer diamond plus a soft glow just inside.
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: root._rgba("#BFE0FA", 0.12)
                        strokeWidth: 4.5
                        joinStyle: ShapePath.MiterJoin
                        PathSvg { path: "M50 3.5 L96.5 50 L50 96.5 L3.5 50 Z" }
                    }
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: root._rgba("#BFE0FA", 0.2)
                        strokeWidth: 2.5
                        joinStyle: ShapePath.MiterJoin
                        PathSvg { path: "M50 3.5 L96.5 50 L50 96.5 L3.5 50 Z" }
                    }
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: root._rgba("#DDF0FF", 0.9)
                        strokeWidth: 1.6
                        joinStyle: ShapePath.MiterJoin
                        PathSvg { path: "M50 1.2 L98.8 50 L50 98.8 L1.2 50 Z" }
                    }
                }

                // Sparkle: a small four-point star, every 3.6 s.
                Item {
                    id: sparkle
                    objectName: "recapSparkle"
                    readonly property real r: 7
                    x: root.sparkleAt.x * 100 - r
                    y: root.sparkleAt.y * 100 - r
                    width: 2 * r
                    height: 2 * r
                    opacity: 0
                    scale: 0.4

                    Shape {
                        anchors.fill: parent
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            strokeColor: "transparent"; strokeWidth: -1
                            fillColor: "#FFFFFF"
                            // Star of radius r centred at (r, r); waist at 0.18 r.
                            PathSvg {
                                path: {
                                    const r = sparkle.r, w = sparkle.r * 0.18
                                    return "M" + r + " 0 L" + (r + w) + " " + (r - w) + " L" + (2 * r) + " " + r
                                         + " L" + (r + w) + " " + (r + w) + " L" + r + " " + (2 * r)
                                         + " L" + (r - w) + " " + (r + w) + " L0 " + r
                                         + " L" + (r - w) + " " + (r - w) + " Z"
                                }
                            }
                        }
                    }

                    // Keyframes over 3.6 s: hidden until 60 %, full at 75 %, gone at 100 %.
                    // The cycle starts at the fade-in so restart() fires the sparkle at once.
                    SequentialAnimation {
                        id: sparkleAnim
                        loops: Animation.Infinite
                        running: root._live
                        onRunningChanged: {
                            if (!running) {
                                sparkle.opacity = 0
                                sparkle.scale = 0.4
                            }
                        }
                        ParallelAnimation {
                            NumberAnimation { target: sparkle; property: "opacity"; from: 0; to: 1; duration: root.sparklePeriod * 0.15; easing.type: Easing.InOutSine }
                            NumberAnimation { target: sparkle; property: "scale"; from: 0.4; to: 1; duration: root.sparklePeriod * 0.15; easing.type: Easing.InOutSine }
                        }
                        ParallelAnimation {
                            NumberAnimation { target: sparkle; property: "opacity"; from: 1; to: 0; duration: root.sparklePeriod * 0.25; easing.type: Easing.InOutSine }
                            NumberAnimation { target: sparkle; property: "scale"; from: 1; to: 0.4; duration: root.sparklePeriod * 0.25; easing.type: Easing.InOutSine }
                        }
                        PauseAnimation { duration: root.sparklePeriod * 0.6 }
                    }
                }
            }
        }

        // --- Label: "<year> Recap" ---
        Row {
            id: labelRow
            objectName: "recapLabelRow"
            z: 3
            anchors.left: logo.right
            anchors.leftMargin: 7
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4

            Text {
                objectName: "recapYearText"
                text: String(root.year)
                font.pixelSize: 13
                font.weight: Font.Bold
                color: Theme.recapMedalYearText
                anchors.verticalCenter: parent.verticalCenter
            }

            Text {
                objectName: "recapLabelText"
                text: "Recap"
                font.pixelSize: 13
                font.weight: Font.ExtraBold
                color: Theme.recapMedalLabelText
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }

    MouseArea {
        id: hoverArea
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
