import QtQuick
import QtQuick.Controls

RadioButton {
    id: control

    // Label cap-height center in control coordinates. The native style places the label (CheckLabel)
    // at its line-box top, so the visible text center is baseline - capHeight/2, not the box middle.
    readonly property real labelCapCenterY: contentItem
        ? contentItem.y - Theme.capCenterYFor(contentItem.font, contentItem.baselineOffset, 0)
        : height / 2

    // Windows native style: the CheckBox indicator centers on the line box with integer rounding and
    // the RadioButton indicator has no y binding (stuck at top), so Segoe UI labels sat 1-3px below
    // the box. Center the indicator on the label's cap height instead. Other platforms keep the
    // style's own placement (Binding restores it when inactive).
    Binding {
        target: control.indicator
        property: "y"
        when: Qt.platform.os === "windows" && control.indicator !== null
        value: Math.round(control.labelCapCenterY - control.indicator.height / 2)
    }

    palette.windowText: Theme.textPrimary
    palette.text: Theme.textPrimary
    palette.base: Theme.bgInput
    palette.button: Theme.bgButton
    palette.buttonText: Theme.textPrimary
    palette.highlight: Theme.accent
    palette.highlightedText: Theme.bgCard
    palette.mid: Theme.borderCard
    palette.dark: Theme.borderDivider
    palette.light: Theme.bgHover
}
