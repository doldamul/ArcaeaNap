import QtQuick
import "viewTransitionState.js" as VT
import "pixelGridAlign.js" as PixelGrid

// Snapshot crossfade for a view whose content is replaced by an action (roadmap 6 decision 1·3).
//
// request(action) freezes the current look of `target` into a snapshot laid over it, waits one
// frame for the snapshot to render, runs the action under the snapshot (the new content is
// built completely, never shown half done or blank) and then fades the snapshot out.
// The state machine lives in viewTransitionState.js; the snapshot exists only while phase is
// not "idle" (rendering principle 8: tie snapshots to stable phases only).
//
// `target` may switch to another view while an action runs (e.g. pack list -> pack detail), so
// the view being captured is frozen into `_source` at capture time: the snapshot and this item's
// geometry follow `_source` until the transition is released, then fall back to `target`.
//
// Place it as a sibling of `target` (same parent coordinates), or - when the target's parent is a
// Layout (a sibling would become a layout item) - as a child of any non-layout ancestor: the
// position is then mapped from the target into this item's parent once per capture. z defaults to
// target.z + 1; set it explicitly when the target can switch between views of different z.
Item {
    id: controller

    property Item target: null
    // false: requests run right away (the view is hidden or not driven by this controller).
    property bool active: true
    property int duration: 60
    property int easingType: Easing.Linear

    readonly property string phase: _state.phase
    readonly property bool applying: _applying

    // Emitted right after the queued actions ran, before the fade starts: place the new content
    // (e.g. scroll position) synchronously here so the first visible frame is final.
    signal applied()
    // Emitted after the last queued action while `applying` is still true: work that several actions'
    // side effects may each request (e.g. one detail-pane sync per handler signal) can run once here,
    // with the final state and with everything that keys on `applying` still suppressed.
    signal actionsFinished()

    property var _state: VT.initial()
    property bool _applying: false
    // Defers fadeOut.restart() until the first post-apply frame finishes Scene Graph sync/upload
    // so heavy first-time creations (e.g. cold Grid) do not eat the opening frames of the fade.
    property bool _waitingFadeStart: false
    // The view frozen at capture time; null while idle (geometry then follows `target`).
    property Item _source: null
    readonly property Item _geo: _source ? _source : target
    // Used instead of _geo.x/y/width/height when `_geo` is not a sibling: its rect in this item's
    // parent, mapped at capture time (frozen while the snapshot exists, so a resize mid-fade does
    // not stretch it).
    property rect _frozen: Qt.rect(0, 0, 0, 0)
    // Physical-pixel-aligned snapshot quad rect (integer scene bounds) and FBO sourceRect/textureSize,
    // frozen at capture time so the FBO texture and drawn quad stay 1:1 on fractional DPRs & stretched swapchains.
    property rect _snapRect: Qt.rect(0, 0, 0, 0)
    property rect _snapSourceRect: Qt.rect(0, 0, 0, 0)
    property size _snapTextureSize: Qt.size(0, 0)
    readonly property bool _sibling: _geo && _geo.parent === controller.parent
    // Exposed for tests: the item the snapshot shows.
    readonly property Item snapshotSource: snapshot.sourceItem

    x: _geo ? (_sibling ? _geo.x : _frozen.x) : 0
    y: _geo ? (_sibling ? _geo.y : _frozen.y) : 0
    width: _geo ? (_sibling ? _geo.width : _frozen.width) : 0
    height: _geo ? (_sibling ? _geo.height : _frozen.height) : 0
    z: target ? target.z + 1 : 1
    // Match the captured source's clipping so expanded grid padding never leaks clipped-out
    // delegates (e.g. scrolled ListView items) outside the target bounds.
    clip: _source ? _source.clip : false

    function request(action) {
        var capturable = active && target && target.visible && target.width > 0 && target.height > 0
        if (!capturable && phase !== "capturing") {
            // Nothing to capture (e.g. the view was hidden while the last snapshot was fading):
            // drop the fading snapshot and run now instead of capturing an empty target.
            if (phase === "fading") {
                fadeOut.stop()
                _state = VT.initial()
                _run({ type: "release" })
            }
            action()
            return
        }
        _dispatch({ type: "request", action: action })
    }

    // Ends the transition right now without a fade: capturing -> the queued actions run (applying
    // true, applied() emitted) and the snapshot is dropped; fading -> the fade stops and the
    // snapshot is dropped; idle -> nothing. Used when another transition takes over the screen.
    // Drops the transition without running queued actions: the view is being destroyed, so they
    // would only touch items that are already going away.
    function cancel() {
        captureFallback.stop()
        fadeStartFallback.stop()
        _waitingFadeStart = false
        fadeOut.stop()
        if (phase === "idle")
            return
        _state = VT.initial()
        _run({ type: "release" })
    }

    function flush() {
        if (phase === "idle")
            return
        if (phase === "capturing") {
            captureFallback.stop()
            _dispatch({ type: "captured" })
        }
        fadeStartFallback.stop()
        _waitingFadeStart = false
        fadeOut.stop()
        _state = VT.initial()
        _run({ type: "release" })
    }

    function _dispatch(event) {
        var r = VT.reduce(_state, event)
        _state = r.state
        for (var i = 0; i < r.effects.length; i++)
            _run(r.effects[i])
    }

    // Smallest positive integer logical step q where q * dpr is an integer (shared in pixelGridAlign.js).
    function _logicalGridStep(dpr) {
        return PixelGrid.logicalGridStep(dpr)
    }

    // Snapshot geometry on the device pixel grid (pixelGridAlign.js): an integer item rect, plus the
    // sourceRect / textureSize that map texels 1:1 to the window's real pixels (also when the window
    // size * dpr is fractional and the swap chain is stretched).
    // qtScaleFactor (root context, main.py) is QT_SCALE_FACTOR: on macOS it tells Qt's share of the dpr apart
    // from the Cocoa backing scale, which sets the real swap-chain size. Absent (tests) means 1.
    function _computeSnapshotGrid(sx, sy, sw, sh, dpr, winW, winH) {
        var qtScale = (typeof qtScaleFactor !== "undefined" && qtScaleFactor > 0) ? qtScaleFactor : 1.0
        var nativeDpr = PixelGrid.nativeBackingScale(dpr, Qt.platform.os === "osx", qtScale)
        var g = PixelGrid.computeAlignedGrid(sx, sy, sw, sh, dpr, winW, winH, nativeDpr)
        return {
            rect: Qt.rect(g.dx, g.dy, g.width, g.height),
            sourceRect: Qt.rect(g.srcX, g.srcY, g.srcW, g.srcH),
            textureSize: Qt.size(g.texW, g.texH)
        }
    }

    function _run(effect) {
        switch (effect.type) {
        case "capture":
            _source = target
            if (_source) {
                if (_source.parent !== controller.parent && controller.parent) {
                    var p = _source.mapToItem(controller.parent, 0, 0)
                    _frozen = Qt.rect(p.x, p.y, _source.width, _source.height)
                }
                var win = controller.Window.window
                var dpr = (win && win.devicePixelRatio > 0) ? win.devicePixelRatio : 1.0
                var winW = win ? win.width : 0
                var winH = win ? win.height : 0
                var sp = _source.mapToItem(null, 0, 0)
                var grid = _computeSnapshotGrid(sp.x, sp.y, _source.width, _source.height, dpr, winW, winH)
                _snapRect = grid.rect
                _snapSourceRect = grid.sourceRect
                _snapTextureSize = grid.textureSize
            } else {
                _snapRect = Qt.rect(0, 0, 0, 0)
                _snapSourceRect = Qt.rect(0, 0, 0, 0)
                _snapTextureSize = Qt.size(0, 0)
            }
            snapshot.opacity = 1.0
            snapshot.scheduleUpdate()
            captureFallback.restart()
            if (controller.Window.window)
                controller.Window.window.update()
            break
        case "apply":
            captureFallback.stop()
            _applying = true
            try {
                for (var i = 0; i < effect.actions.length; i++) {
                    try {
                        effect.actions[i]()
                    } catch (e) {
                        console.warn("ViewTransitionController: action failed:", e)
                    }
                }
                try {
                    actionsFinished()
                } catch (e2) {
                    console.warn("ViewTransitionController: actionsFinished handler failed:", e2)
                }
            } finally {
                _applying = false
            }
            applied()
            break
        case "fade":
            if (controller.Window.window) {
                _waitingFadeStart = true
                fadeStartFallback.restart()
                controller.Window.window.update()
            } else {
                fadeOut.restart()
            }
            break
        case "stopFade":
            fadeStartFallback.stop()
            _waitingFadeStart = false
            fadeOut.stop()
            break
        case "release":
            fadeStartFallback.stop()
            _waitingFadeStart = false
            snapshot.opacity = 1.0
            _source = null
            _snapRect = Qt.rect(0, 0, 0, 0)
            _snapSourceRect = Qt.rect(0, 0, 0, 0)
            _snapTextureSize = Qt.size(0, 0)
            break
        }
    }

    // The frame after request() renders the snapshot during its sync. afterAnimating (GUI thread)
    // runs just before that sync, so the next event-loop turn sees the texture captured.
    Connections {
        target: controller.phase === "capturing" ? controller.Window.window : null
        function onAfterAnimating() {
            Qt.callLater(controller._onCaptured)
        }
    }

    function _onCaptured() {
        _dispatch({ type: "captured" })
    }

    // No frame came (window hidden or minimized): never leave the actions waiting.
    Timer {
        id: captureFallback
        interval: 250
        onTriggered: controller._dispatch({ type: "captured" })
    }

    // Start fadeOut right after the first post-apply frame swaps (sync + GPU upload done).
    Connections {
        target: controller._waitingFadeStart ? controller.Window.window : null
        function onFrameSwapped() {
            controller._startDeferredFade()
        }
    }

    function _startDeferredFade() {
        if (!_waitingFadeStart) return
        _waitingFadeStart = false
        fadeStartFallback.stop()
        if (phase === "fading") {
            fadeOut.restart()
        }
    }

    Timer {
        id: fadeStartFallback
        interval: 250
        onTriggered: controller._startDeferredFade()
    }

    ShaderEffectSource {
        id: snapshot
        x: controller._snapRect.x
        y: controller._snapRect.y
        width: controller._snapRect.width
        height: controller._snapRect.height
        visible: controller.phase !== "idle"
        sourceItem: controller.phase !== "idle" ? controller._source : null
        sourceRect: controller._snapSourceRect
        textureSize: controller._snapTextureSize
        smooth: false
        live: false
        hideSource: false

        NumberAnimation on opacity {
            id: fadeOut
            running: false
            from: 1.0
            to: 0.0
            duration: controller.duration
            easing.type: controller.easingType
            onFinished: controller._dispatch({ type: "fadeFinished" })
        }
    }
}
