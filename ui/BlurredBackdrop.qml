import QtQuick
import QtQuick.Effects

// Blurs its content (a background Image or CrossfadeImage that fills this item).
//
// QML 원칙 8: the blur layer follows `active` only. Bind `active` to stable state —
// never to the image's status/visible/opacity, which flip while the image reloads
// after a DPR change. While loading, the content image hides itself with
// `opacity: status === Image.Ready ? 1 : 0` and the caller's fallback shows through.
//
// Live resize (as MaskedImageLayer): while the size keeps changing, the layered item
// holds a size rounded up to 128px so a step does not reallocate the blur passes; the
// content keeps the exact size, and 250ms after the last change the layer returns to
// the exact size. Callers clip this item (the margin beyond it is transparent).
Item {
    id: root

    property bool active: true
    property real blur: 0.3
    property real saturation: 0.8
    default property alias content: blurContentHolder.data

    property bool _resizing: false
    property bool _sized: false
    readonly property real _layerW: _resizing ? Math.ceil(width / 128) * 128 : width
    readonly property real _layerH: _resizing ? Math.ceil(height / 128) * 128 : height

    function _noteSizeChange() {
        if (_sized) {
            _resizing = true
            _settleTimer.restart()
        }
        _sized = width > 0 && height > 0
    }
    onWidthChanged: _noteSizeChange()
    onHeightChanged: _noteSizeChange()

    Timer {
        id: _settleTimer
        interval: 250
        onTriggered: root._resizing = false
    }

    Item {
        id: blurSource
        width: root._layerW
        height: root._layerH
        layer.enabled: root.active
        layer.effect: MultiEffect {
            blurEnabled: true
            blur: root.blur
            saturation: root.saturation
        }

        Item {
            id: blurContentHolder
            width: root.width
            height: root.height
        }
    }
}
