import QtQuick
import "GridTrackpadSnap.js" as TrackpadSnap

Flickable {
    id: syncedFlickable
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    contentWidth: width

    property real sharedScrollY: 0
    property bool syncEnabled: true
    property var snapPoints: null
    property var snapPointsProvider: null
    property bool trackpadSnapEnabled: Qt.platform.os === "osx"
    // Detail groups are tall and trackpad flicks travel far, so the right pane snaps from twice as far
    property real trackpadSnapDistance: TrackpadSnap.SNAP_DISTANCE * 2
    signal scrollSynced(real newY)

    property bool _internalSync: false
    property double _lastWheelTime: 0
    property var _trackpad: TrackpadSnap.createTracker(trackpadSnapDistance)

    function snapWheelTarget(cur, target, points) {
        var c = Number(cur)
        var t = Number(target)
        var d = t - c
        var absD = Math.abs(d)
        if (absD < 1e-9 || !points || points.length === 0) {
            return t
        }
        var bestS = null
        var bestDist = Infinity
        for (var i = 0; i < points.length; ++i) {
            var s = Number(points[i])
            if (isNaN(s)) continue
            // Reach up to 1.5x the tick: a tick that falls just short of the next group start is extended to it
            var reach = c + d * 1.5
            var inRange = (d > 0)
                ? (s > c + 1e-9 && s <= reach + 1e-9)
                : (s < c - 1e-9 && s >= reach - 1e-9)
            if (!inRange) continue
            var dist = Math.abs(s - c)
            if (dist < bestDist - 1e-9) {
                bestDist = dist
                bestS = s
            }
        }
        return (bestS !== null) ? bestS : t
    }

    function effectiveSnapPoints() {
        var maxY = Math.max(0, syncedFlickable.contentHeight - syncedFlickable.height)
        return _effectiveSnapPoints(maxY)
    }

    function _effectiveSnapPoints(maxY) {
        var src = (syncedFlickable.snapPoints !== null && syncedFlickable.snapPoints !== undefined)
            ? syncedFlickable.snapPoints
            : (typeof syncedFlickable.snapPointsProvider === "function" ? syncedFlickable.snapPointsProvider() : [])
        if (!src || src.length === 0) return []
        var out = []
        for (var i = 0; i < src.length; ++i) {
            var v = Math.max(0, Math.min(maxY, Number(src[i])))
            if (isNaN(v)) continue
            if (out.length === 0 || Math.abs(v - out[out.length - 1]) > 1e-6) {
                out.push(v)
            }
        }
        return out
    }

    function cancelAnimations() {
        smoothScrollAnim.stop()
        trackpadSnapAnim.stop()
        trackpadSettleTimer.stop()
        if (_trackpad && typeof _trackpad.reset === "function") {
            _trackpad.reset()
        }
    }

    function syncToSharedScroll() {
        var maxY = Math.max(0, contentHeight - height)
        var clamped = Math.max(0, Math.min(maxY, sharedScrollY))
        if (Math.abs(contentY - clamped) > 0.5) {
            _internalSync = true
            contentY = clamped
            _internalSync = false
        }
    }

    onSharedScrollYChanged: {
        if (_internalSync) return
        cancelAnimations()
        syncToSharedScroll()
    }

    onContentHeightChanged: {
        if (syncEnabled) {
            syncToSharedScroll()
        }
    }

    onHeightChanged: {
        if (syncEnabled) {
            syncToSharedScroll()
        }
    }

    onSyncEnabledChanged: {
        if (syncEnabled) {
            syncToSharedScroll()
        }
    }

    onContentYChanged: {
        if (_internalSync || !syncEnabled) return
        _internalSync = true
        scrollSynced(contentY)
        _internalSync = false
    }

    function scrollToY(y) {
        var maxY = Math.max(0, contentHeight - height)
        var targetY = Math.max(0, Math.min(maxY, y))
        cancelAnimations()
        smoothScrollAnim.from = contentY
        smoothScrollAnim.to = targetY
        smoothScrollAnim.start()
    }

    NumberAnimation {
        id: smoothScrollAnim
        target: syncedFlickable
        property: "contentY"
        duration: 120
        easing.type: Easing.OutQuad
    }

    NumberAnimation {
        id: trackpadSnapAnim
        objectName: "trackpadSnapAnim"
        target: syncedFlickable
        property: "contentY"
        easing.type: Easing.OutCubic
    }

    Timer {
        id: trackpadSettleTimer
        objectName: "trackpadSettleTimer"
        interval: TrackpadSnap.LIFT_SETTLE_MS
        onTriggered: {
            var maxY = Math.max(0, syncedFlickable.contentHeight - syncedFlickable.height)
            var points = syncedFlickable._effectiveSnapPoints(maxY)
            var res = syncedFlickable._trackpad.settleTimeout(syncedFlickable.contentY, points)
            if (res.action === "snap") {
                syncedFlickable._startTrackpadSnap(res.target, res.velocity, maxY)
            }
        }
    }

    function _startTrackpadSnap(target, velocity, maxY) {
        trackpadSettleTimer.stop()
        var clampedTarget = Math.max(0, Math.min(maxY, target))
        var curY = syncedFlickable.contentY
        trackpadSnapAnim.stop()
        if (Math.abs(clampedTarget - curY) < 1e-6) {
            syncedFlickable.contentY = clampedTarget
            return
        }
        trackpadSnapAnim.duration = TrackpadSnap.snapDuration(clampedTarget - curY, velocity)
        trackpadSnapAnim.from = curY
        trackpadSnapAnim.to = clampedTarget
        trackpadSnapAnim.start()
    }

    // Two-argument entry kept for existing callers (QML functions cannot take optional arguments from Python)
    function handleWheel(rawDelta, isPixel) {
        handleWheelPhase(rawDelta, isPixel, 0)
    }

    function handleWheelPhase(rawDelta, isPixel, phase) {
        var maxY = Math.max(0, syncedFlickable.contentHeight - syncedFlickable.height)
        if (syncedFlickable.trackpadSnapEnabled && phase !== undefined && phase !== 0) {
            smoothScrollAnim.stop()
            var points = syncedFlickable._effectiveSnapPoints(maxY)
            var res = syncedFlickable._trackpad.feed(phase, -rawDelta, syncedFlickable.contentY, points)
            if (res.action === "apply") {
                trackpadSettleTimer.stop()
                trackpadSnapAnim.stop()
                syncedFlickable.contentY = Math.max(0, Math.min(maxY, syncedFlickable.contentY + res.delta))
            } else if (res.action === "settle") {
                trackpadSettleTimer.restart()
            } else if (res.action === "snap") {
                syncedFlickable._startTrackpadSnap(res.target, res.velocity, maxY)
            } else if (res.action === "stop") {
                trackpadSettleTimer.stop()
                trackpadSnapAnim.stop()
            }
            return
        }
        if (rawDelta === 0) return
        var now = Date.now()
        var withinBurst = (syncedFlickable._lastWheelTime > 0 && (now - syncedFlickable._lastWheelTime) < 180)
        syncedFlickable._lastWheelTime = now
        var delta = isPixel ? rawDelta : (rawDelta * 0.6)
        if (isPixel) {
            smoothScrollAnim.stop()
            syncedFlickable.contentY = Math.max(0, Math.min(maxY, syncedFlickable.contentY - delta))
        } else {
            var animRunning = smoothScrollAnim.running
            var curY = animRunning ? smoothScrollAnim.to : syncedFlickable.contentY
            var rawTargetY = curY - delta
            var targetY = rawTargetY
            if (!withinBurst && !animRunning) {
                var pts = syncedFlickable._effectiveSnapPoints(maxY)
                if (pts.length > 0) {
                    targetY = syncedFlickable.snapWheelTarget(curY, rawTargetY, pts)
                }
            }
            var nextY = Math.max(0, Math.min(maxY, targetY))
            smoothScrollAnim.stop()
            if (Math.abs(nextY - syncedFlickable.contentY) < 1e-6) {
                syncedFlickable.contentY = nextY
            } else {
                smoothScrollAnim.from = syncedFlickable.contentY
                smoothScrollAnim.to = nextY
                smoothScrollAnim.start()
            }
        }
    }

    WheelHandler {
        target: syncedFlickable
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: function(event) {
            var phase = (event.phase !== undefined) ? event.phase : 0
            // Trackpad path reads pixelDelta only: momentum streams interleave zero-pixel events
            var trackpadPath = syncedFlickable.trackpadSnapEnabled && phase !== 0
            var isPixel = trackpadPath || (event.pixelDelta.y !== 0)
            var rawDelta = trackpadPath ? event.pixelDelta.y
                : (isPixel ? event.pixelDelta.y : event.angleDelta.y)
            if (rawDelta === 0 && !trackpadPath) return
            syncedFlickable.handleWheelPhase(rawDelta, isPixel, phase)
            event.accepted = true
        }
    }
}
