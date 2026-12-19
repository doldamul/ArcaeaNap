import QtQuick

// A few dot snowflakes falling inside a small area (title-bar Recap icon, Recap_Spec section 8).
// They keep falling regardless of hover. The owner sets `running: false` while the window is hidden.
Item {
    id: root
    property bool running: true
    property int count: 5
    property real flakeSize: 2
    property color flakeColor: Theme.isDarkMode ? "#FFFFFF" : "#AEB8E0"

    clip: true

    Repeater {
        model: root.count
        delegate: Rectangle {
            id: flake
            // Per-flake randomness is fixed at creation (mock: size 0.6-1.3x, 3-5.8 s, drift +-4 px).
            readonly property real baseX: Math.random()
            readonly property real drift: (Math.random() - 0.5) * 8
            readonly property real phase: Math.random()
            readonly property int period: 3000 + Math.round(Math.random() * 2800)
            property real t: 0
            readonly property real p: (t + phase) % 1

            width: root.flakeSize * (0.6 + Math.random() * 0.7)
            height: width
            radius: width / 2
            color: root.flakeColor
            x: baseX * Math.max(0, root.width - width) + drift * p
            y: -4 + p * (root.height + 4)
            // 0 -> 1 over the first 15 %, then fades out to the bottom.
            opacity: p < 0.15 ? p / 0.15 : 1 - (p - 0.15) / 0.85

            NumberAnimation on t {
                from: 0; to: 1
                duration: flake.period
                loops: Animation.Infinite
                running: root.running
            }
        }
    }
}
