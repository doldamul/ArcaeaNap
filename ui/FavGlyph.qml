import QtQuick

// Favorite heart centered in its parent: filled (heart_filled) or outline (heart) UiIcon.
// The API (filled / pixelSize / glyphColor, fills the parent) predates the vector icons and is kept
// so existing call sites stay unchanged.
Item {
    id: root
    property bool filled: false
    property int pixelSize: 9
    property color glyphColor: "black"

    anchors.fill: parent

    UiIcon {
        objectName: "favGlyphIcon"
        anchors.centerIn: parent
        name: root.filled ? "heart_filled" : "heart"
        size: root.pixelSize
        color: root.glyphColor
    }
}
