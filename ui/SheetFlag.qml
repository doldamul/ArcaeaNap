import QtQuick

/**
 * SheetFlag — one Consultant Sheet flag (trap / individual / hard_bpm).
 *
 * All platforms draw the vector UiIcon: Segoe UI Emoji breaks down at the 6–10px sizes these
 * flags use, and the macOS color-emoji bitmap can land a device pixel off inside view-transition
 * snapshots at fractional scales. useVector: false keeps the emoji Text as a fallback.
 * The layout box is the emoji Text's implicit size (unless fitIcon in vector mode), so swapping
 * modes never shifts surrounding rows, hearts, or tooltip hit areas.
 */
Item {
    id: root

    property string flag: ""
    property real size: 10
    // Scale applied by an ancestor (Grid card zoom), forwarded so small-size detection counts real pixels.
    property real renderScale: 1
    property bool useVector: true
    // Vector mode only: hug the icon (height = size, small side bearing) instead of the emoji's
    // padded text box, so a standalone badge row (DiffCard) sits flush like the macOS emoji does.
    property bool fitIcon: false
    readonly property real _bearing: size * 0.12
    readonly property bool _fitted: useVector && fitIcon

    readonly property var _emojiByFlag: ({ "trap": "⛔", "individual": "⚠️", "hard_bpm": "⏪" })
    readonly property string emoji: _emojiByFlag[flag] || ""

    implicitWidth: _fitted ? size + 2 * _bearing : emojiText.implicitWidth
    implicitHeight: _fitted ? size : emojiText.implicitHeight

    onFlagChanged: if (flag !== "" && emoji === "") console.warn("SheetFlag: unknown flag '" + flag + "'")

    Text {
        id: emojiText
        objectName: "sheetFlagEmoji"
        text: root.emoji
        font.pixelSize: root.size
        visible: !root.useVector
    }

    UiIcon {
        objectName: "sheetFlagIcon"
        x: root._fitted ? root._bearing : (root.width - width) / 2
        y: root._fitted ? 0 : (root.height - height) / 2
        visible: root.useVector
        // Empty on emoji platforms so the hidden icon builds no geometry.
        name: (root.useVector && root.emoji !== "") ? "flag_" + root.flag : ""
        size: root.size
        renderScale: root.renderScale
    }
}
