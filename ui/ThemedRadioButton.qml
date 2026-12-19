import QtQuick
import QtQuick.Controls.Basic as Basic

// Drawn entirely in-app: the native styles render their indicators badly on high-DPI Windows monitors.
Basic.RadioButton {
    id: control

    // Label cap-height center in control coordinates. The visible text center is
    // baseline - capHeight/2, not the line-box middle.
    readonly property real labelCapCenterY: contentItem
        ? contentItem.y - Theme.capCenterYFor(contentItem.font, contentItem.baselineOffset, 0)
        : height / 2
    // A call site that fades the control or its row already shows it as disabled; do not dim twice.
    readonly property bool _dimmed: !enabled && opacity === 1 && (!parent || parent.opacity === 1)

    padding: 1
    spacing: 6

    indicator: Rectangle {
        x: control.leftPadding
        y: Math.round(control.labelCapCenterY - height / 2)
        implicitWidth: 16
        implicitHeight: 16
        radius: height / 2
        color: control.checked ? Theme.accent : Theme.bgInput
        border.width: control.visualFocus ? 2 : 1.5
        border.color: control.visualFocus ? Theme.accentHover
                    : control.checked ? Theme.accent : Theme.toggleBorderOff
        opacity: control._dimmed ? 0.4 : 1

        Rectangle {
            objectName: "radioDot"
            anchors.centerIn: parent
            width: 6
            height: 6
            radius: 3
            color: Theme.bgCard
            visible: control.checked
        }
    }

    contentItem: Text {
        leftPadding: control.indicator.width + control.spacing
        text: control.text
        font: control.font
        color: control._dimmed ? Theme.textDisabled : Theme.textPrimary
        verticalAlignment: Text.AlignVCenter
    }
}
