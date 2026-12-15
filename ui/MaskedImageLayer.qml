import QtQuick
import QtQuick.Effects

// Masks its content with the shape put in `maskData` (hidden source + MultiEffect mask).
//
// QML 원칙 8: both layers follow `active` only. Bind `active` to stable state (the
// selected pack/song, whether a profile image is configured) — never to an async
// Image's status/visible/opacity. Those flip during a DPR change (moving to another
// monitor); tearing a layer down there crashes Qt 6.11 (QQuickItem::childItems UAF).
// Hide a still-loading image with `opacity`, inside the content.
//
// Live resize: while the size keeps changing, the two layered items hold a size rounded
// up to 128px, so a resize step re-renders the layers without reallocating their
// textures or re-running MultiEffect's size bindings. Content and mask shapes keep the
// exact size inside them (the margin is transparent and masked out); 250ms after the
// last change the layers return to the exact size, so a settled frame is unchanged.
Item {
    id: root

    property bool active: true
    // Mask shape items, laid out inside the (hidden) mask source at this item's size.
    property alias maskData: maskShapeHolder.data
    property alias maskObjectName: maskShapeHolder.objectName
    property real maskThresholdMin: 0.5
    property real maskSpreadAtMin: 1.0
    property int layerSamples: 4
    default property alias content: contentHolder.data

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
        id: maskSourceItem
        width: root._layerW
        height: root._layerH
        visible: false
        layer.enabled: root.active
        layer.smooth: true
        layer.samples: root.layerSamples

        Item {
            id: maskShapeHolder
            width: root.width
            height: root.height
        }
    }

    Item {
        id: contentWrapper
        width: root._layerW
        height: root._layerH
        layer.enabled: root.active
        layer.smooth: true
        layer.samples: root.layerSamples
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: maskSourceItem
            maskThresholdMin: root.maskThresholdMin
            maskSpreadAtMin: root.maskSpreadAtMin
        }

        Item {
            id: contentHolder
            width: root.width
            height: root.height
        }
    }
}
