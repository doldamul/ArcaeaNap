import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "GridTrackpadSnap.js" as TrackpadSnap

Item {
    id: gridListRoot
    clip: true

    property var gridTiers: []
    property var tierMetrics: ({ dPositions: [], totalContentHeight: 0 })
    property real sharedScrollY: 0
    signal scrollSynced(real newY)
    // A Grid song detail page is open: user scrolling of the list is ignored so the song's card stays where it was.
    property bool scrollLocked: false
    // A group item was clicked (emitted before its scroll starts).
    signal groupActivated(int index)

    readonly property int tierCount: gridTiers ? gridTiers.length : 0
    property real dashboardHeight: 206
    property bool packCompactBand: false
    readonly property real mDashboardHeight: dashboardHeight
    readonly property real mDashboardGap: 12
    readonly property real mPitch: dashboardHeight + mDashboardGap
    readonly property real mTopInset: 8
    readonly property real mBottomPad: 8

    readonly property real naturalHeight: tierCount > 0
        ? (mTopInset + tierCount * mDashboardHeight + (tierCount - 1) * mDashboardGap + mBottomPad)
        : 0
    readonly property real leftMaxOffset: tierCount > 0
        ? Math.max(0, naturalHeight - height, (tierCount - 1) * mPitch)
        : 0
    readonly property real leftContentHeight: tierCount > 0
        ? Math.max(naturalHeight, leftMaxOffset + height)
        : 0
    readonly property real rightMaxScrollY: {
        var dArr = (tierMetrics && tierMetrics.dPositions) ? tierMetrics.dPositions : []
        var lastD = (tierCount > 0 && tierCount - 1 < dArr.length) ? Number(dArr[tierCount - 1]) : 0
        var totalH = (tierMetrics && tierMetrics.totalContentHeight !== undefined) ? Number(tierMetrics.totalContentHeight) : 0
        return Math.max(0, totalH - height, lastD)
    }

    property bool _leftDriving: false
    property real _leftY: 0
    property real _lastEmittedY: 0
    property real _chaseY: 0
    property bool _suppressChaseEmit: false
    property bool _suppressLeftYChase: false
    property bool trackpadSnapEnabled: Qt.platform.os === "osx"
    // Scale the trackpad snap distance with the dashboard height (206 = Chart/Song baseline), so Pack Grid's taller items snap at the same proportion
    readonly property real trackpadSnapDistance: TrackpadSnap.SNAP_DISTANCE * (mDashboardHeight / 206)
    property var _trackpad: TrackpadSnap.createTracker(trackpadSnapDistance)
    property double _lastWheelTime: 0

    function _computeSnapPoints() {
        var n = tierCount
        if (n <= 0) return []
        var maxL = leftMaxOffset
        var out = []
        for (var k = 0; k < n; ++k) {
            var v = Math.max(0, Math.min(maxL, k * mPitch))
            if (out.length === 0 || Math.abs(v - out[out.length - 1]) > 1e-6) {
                out.push(v)
            }
        }
        return out
    }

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

    readonly property int activeGroupIndex: {
        var n = tierCount
        if (n <= 0) return 0
        if (_leftDriving) {
            var L = Math.max(0, Math.min(leftMaxOffset, _leftY))
            return Math.max(0, Math.min(n - 1, Math.floor(L / mPitch)))
        }
        var dArr = (tierMetrics && tierMetrics.dPositions) ? tierMetrics.dPositions : []
        var maxK = Math.min(n - 1, dArr.length - 1)
        if (maxK < 0) return 0
        var y = sharedScrollY
        var k = 0
        for (var i = 0; i <= maxK; ++i) {
            if (Number(dArr[i]) <= y) {
                k = i
            } else {
                break
            }
        }
        return Math.max(0, Math.min(n - 1, k))
    }

    readonly property real leftOffset: {
        var n = tierCount
        if (n <= 0) return 0
        if (_leftDriving) {
            return Math.max(0, Math.min(leftMaxOffset, _leftY))
        }
        var dArr = (tierMetrics && tierMetrics.dPositions) ? tierMetrics.dPositions : []
        var k = activeGroupIndex
        var base = k * mPitch
        if (k + 1 < n && k + 1 < dArr.length && k < dArr.length) {
            var dCur = Number(dArr[k])
            var dNext = Number(dArr[k + 1])
            var span = dNext - dCur
            if (span > 0) {
                var R = Math.min(mPitch, span)
                var start = dNext - R
                if (sharedScrollY > start) {
                    base += (sharedScrollY - start) * (mPitch / R)
                }
            }
        }
        return Math.max(0, Math.min(leftMaxOffset, base))
    }

    onScrollLockedChanged: {
        if (scrollLocked) {
            leftWheelAnim.stop()
            leftTrackpadSnapAnim.stop()
            leftTrackpadSettleTimer.stop()
            chaseDebounceTimer.stop()
            chaseAnim.stop()
            driveAnim.stop()
            if (_trackpad && typeof _trackpad.reset === "function") {
                _trackpad.reset()
            }
            _leftDriving = false
        }
    }

    onGridTiersChanged: {
        if (_leftDriving) {
            leftWheelAnim.stop()
            leftTrackpadSnapAnim.stop()
            leftTrackpadSettleTimer.stop()
            chaseDebounceTimer.stop()
            chaseAnim.stop()
            _leftDriving = false
        }
        driveAnim.stop()
    }

    onLeftMaxOffsetChanged: {
        if (_leftDriving && _leftY > leftMaxOffset) {
            leftWheelAnim.stop()
            leftTrackpadSnapAnim.stop()
            leftTrackpadSettleTimer.stop()
            _suppressLeftYChase = true
            _leftY = leftMaxOffset
            _suppressLeftYChase = false
        }
    }

    onSharedScrollYChanged: {
        if (_leftDriving && Math.abs(sharedScrollY - _lastEmittedY) > 0.5) {
            leftWheelAnim.stop()
            leftTrackpadSnapAnim.stop()
            leftTrackpadSettleTimer.stop()
            chaseDebounceTimer.stop()
            chaseAnim.stop()
            _leftDriving = false
        }
    }

    function _rightTargetForLeft(leftVal) {
        var n = tierCount
        if (n <= 0) return 0
        var dArr = (tierMetrics && tierMetrics.dPositions) ? tierMetrics.dPositions : []
        if (dArr.length === 0) return 0
        var L = Math.max(0, Math.min(leftMaxOffset, Number(leftVal || 0)))
        var k = Math.max(0, Math.min(n - 1, Math.floor(L / mPitch)))
        var f = L - k * mPitch
        var dCur = (k < dArr.length) ? Number(dArr[k]) : 0
        var yTarget = dCur
        if (f > 0.5 && k < n - 1 && (k + 1) < dArr.length) {
            var dNext = Number(dArr[k + 1])
            var span = dNext - dCur
            if (span > 0) {
                var R = Math.min(mPitch, span)
                yTarget = dNext - R + f * (R / mPitch)
            }
        }
        return Math.max(0, Math.min(rightMaxScrollY, yTarget))
    }

    function _startChaseTo(targetY) {
        var clampedTarget = Math.max(0, Math.min(rightMaxScrollY, Number(targetY || 0)))
        chaseAnim.stop()
        if (Math.abs(clampedTarget - _chaseY) < 0.001) {
            _suppressChaseEmit = true
            _chaseY = clampedTarget
            _suppressChaseEmit = false
            _lastEmittedY = clampedTarget
            scrollSynced(clampedTarget)
            return
        }
        var dist = Math.abs(clampedTarget - _chaseY)
        chaseAnim.duration = (height > 0 && dist > height) ? 220 : 150
        chaseAnim.from = _chaseY
        chaseAnim.to = clampedTarget
        chaseAnim.start()
    }

    function _scheduleChase() {
        if (!_leftDriving || _suppressLeftYChase) return
        chaseAnim.stop()
        chaseDebounceTimer.restart()
    }

    on_LeftYChanged: {
        if (!_leftDriving || _suppressLeftYChase) return
        _scheduleChase()
    }

    on_ChaseYChanged: {
        if (_suppressChaseEmit) return
        var clamped = Math.max(0, Math.min(rightMaxScrollY, _chaseY))
        _lastEmittedY = clamped
        scrollSynced(clamped)
    }

    Timer {
        id: chaseDebounceTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (!gridListRoot._leftDriving) return
            var targetL = leftWheelAnim.running
                ? leftWheelAnim.to
                : (leftTrackpadSnapAnim.running ? leftTrackpadSnapAnim.to : gridListRoot._leftY)
            gridListRoot._startChaseTo(gridListRoot._rightTargetForLeft(targetL))
        }
    }

    Timer {
        id: leftTrackpadSettleTimer
        objectName: "leftTrackpadSettleTimer"
        interval: TrackpadSnap.LIFT_SETTLE_MS
        repeat: false
        onTriggered: {
            if (!gridListRoot._leftDriving) return
            var res = gridListRoot._trackpad.settleTimeout(gridListRoot._leftY, gridListRoot._computeSnapPoints())
            if (res.action === "snap") {
                gridListRoot._startLeftTrackpadSnap(res.target, res.velocity)
            }
        }
    }

    NumberAnimation {
        id: leftWheelAnim
        target: gridListRoot
        property: "_leftY"
        duration: 120
        easing.type: Easing.OutQuad
    }

    NumberAnimation {
        id: leftTrackpadSnapAnim
        objectName: "leftTrackpadSnapAnim"
        target: gridListRoot
        property: "_leftY"
        easing.type: Easing.OutCubic
    }

    function _startLeftTrackpadSnap(target, velocity) {
        var maxL = gridListRoot.leftMaxOffset
        var clampedTarget = Math.max(0, Math.min(maxL, Number(target || 0)))
        leftWheelAnim.stop()
        leftTrackpadSnapAnim.stop()
        if (Math.abs(clampedTarget - gridListRoot._leftY) < 1e-6) {
            gridListRoot._scheduleChase()
            return
        }
        gridListRoot._scheduleChase()
        leftTrackpadSnapAnim.duration = TrackpadSnap.snapDuration(clampedTarget - gridListRoot._leftY, velocity)
        leftTrackpadSnapAnim.from = gridListRoot._leftY
        leftTrackpadSnapAnim.to = clampedTarget
        leftTrackpadSnapAnim.start()
    }

    NumberAnimation {
        id: chaseAnim
        target: gridListRoot
        property: "_chaseY"
        duration: 150
        easing.type: Easing.OutQuad
    }

    property real _driveY: 0
    property bool _suppressDriveEmit: false

    on_DriveYChanged: {
        if (_suppressDriveEmit) return
        var clamped = Math.max(0, Math.min(rightMaxScrollY, _driveY))
        _lastEmittedY = clamped
        scrollSynced(clamped)
    }

    NumberAnimation {
        id: driveAnim
        target: gridListRoot
        property: "_driveY"
        duration: 120
        easing.type: Easing.OutQuad
    }

    function dragLeftTo(offset) {
        if (scrollLocked) return
        var clamped = Math.max(0, Math.min(leftMaxOffset, Number(offset || 0)))
        leftWheelAnim.stop()
        leftTrackpadSnapAnim.stop()
        leftTrackpadSettleTimer.stop()
        driveAnim.stop()
        if (!_leftDriving) {
            _suppressLeftYChase = true
            _leftY = leftOffset
            _suppressLeftYChase = false
            _suppressChaseEmit = true
            _chaseY = sharedScrollY
            _suppressChaseEmit = false
            _lastEmittedY = sharedScrollY
            _leftDriving = true
        }
        if (Math.abs(_leftY - clamped) < 1e-6) {
            _scheduleChase()
        } else {
            _leftY = clamped
        }
    }

    function scrollToY(rawY) {
        var maxY = rightMaxScrollY
        var targetY = Math.max(0, Math.min(maxY, Number(rawY || 0)))
        leftWheelAnim.stop()
        leftTrackpadSnapAnim.stop()
        leftTrackpadSettleTimer.stop()
        chaseDebounceTimer.stop()
        chaseAnim.stop()
        driveAnim.stop()
        _leftDriving = false
        _suppressDriveEmit = true
        _driveY = sharedScrollY
        _suppressDriveEmit = false
        if (Math.abs(targetY - sharedScrollY) < 0.5) {
            _suppressDriveEmit = true
            _driveY = targetY
            _suppressDriveEmit = false
            _lastEmittedY = targetY
            scrollSynced(targetY)
            return
        }
        driveAnim.duration = 220
        driveAnim.from = sharedScrollY
        driveAnim.to = targetY
        driveAnim.start()
    }

    function scrollToGroup(k) {
        var dArr = (tierMetrics && tierMetrics.dPositions) ? tierMetrics.dPositions : []
        var rawY = (k >= 0 && k < dArr.length) ? Number(dArr[k]) : 0
        scrollToY(rawY)
    }

    function formatAvgScore(val) {
        var n = Math.round(Number(val || 0))
        if (n <= 0) return "-"
        return n.toString().replace(/\B(?=(\d{3})+(?!\d))/g, ",")
    }

    function buildSegments(stages, total) {
        if (!stages || stages.length === 0) return []
        var active = stages.filter(function(s) { return Number(s.count || 0) > 0 })
        var tot = 0
        for (var i = 0; i < active.length; i++) {
            tot += Number(active[i].count || 0)
        }
        if (tot <= 0) {
            tot = (Number(total || 0) > 0) ? Number(total) : 1
        }
        var result = []
        for (var j = 0; j < active.length; j++) {
            var s = active[j]
            var cnt = Number(s.count || 0)
            result.push({
                name: s.name,
                count: s.count,
                col: s.col,
                widthFrac: cnt / tot
            })
        }
        return result
    }

    function handleWheel(rawDelta, isPixel) {
        handleWheelPhase(rawDelta, isPixel, 0)
    }

    function handleWheelPhase(rawDelta, isPixel, phase) {
        if (scrollLocked) return
        var useTrackpad = gridListRoot.trackpadSnapEnabled && phase !== undefined && phase !== 0
        if (rawDelta === 0) {
            if (!useTrackpad) return
            var curPos = gridListRoot._leftDriving ? gridListRoot._leftY : gridListRoot.leftOffset
            var res0 = gridListRoot._trackpad.feed(phase, 0, curPos, gridListRoot._computeSnapPoints())
            if (res0.action === "settle") {
                leftTrackpadSettleTimer.restart()
            } else if (res0.action === "snap") {
                if (gridListRoot._leftDriving) {
                    leftTrackpadSettleTimer.stop()
                    gridListRoot._startLeftTrackpadSnap(res0.target, res0.velocity)
                }
            } else if (res0.action === "stop" || res0.action === "apply") {
                leftTrackpadSettleTimer.stop()
                leftTrackpadSnapAnim.stop()
            }
            return
        }

        var now = Date.now()
        var withinBurst = (gridListRoot._lastWheelTime > 0 && (now - gridListRoot._lastWheelTime) < 180)
        gridListRoot._lastWheelTime = now
        var delta = isPixel ? rawDelta : (rawDelta * 0.6)
        var n = gridListRoot.tierCount
        var dArr = (gridListRoot.tierMetrics && gridListRoot.tierMetrics.dPositions)
            ? gridListRoot.tierMetrics.dPositions
            : []
        var lastD = (n > 0 && n - 1 < dArr.length) ? Number(dArr[n - 1]) : 0
        var maxL = gridListRoot.leftMaxOffset
        var maxY = gridListRoot.rightMaxScrollY

        var effRightY = (!gridListRoot._leftDriving && driveAnim.running)
            ? driveAnim.to
            : gridListRoot.sharedScrollY
        var inLastGroup = (!gridListRoot._leftDriving) && (n > 0) && (effRightY >= lastD - 0.5)
        var curLeftRef = gridListRoot._leftDriving
            ? (leftWheelAnim.running ? leftWheelAnim.to : gridListRoot._leftY)
            : gridListRoot.leftOffset
        var atLeftMax = (curLeftRef >= maxL - 0.5)

        if (delta < 0 && (inLastGroup || atLeftMax)) {
            if (useTrackpad) {
                gridListRoot._trackpad.cancel()
            }
            leftWheelAnim.stop()
            leftTrackpadSnapAnim.stop()
            leftTrackpadSettleTimer.stop()
            chaseDebounceTimer.stop()
            chaseAnim.stop()
            gridListRoot._leftDriving = false
            var baseRightY = Math.max(lastD, gridListRoot.sharedScrollY)
            if (gridListRoot.sharedScrollY < baseRightY) {
                gridListRoot._lastEmittedY = baseRightY
                gridListRoot.scrollSynced(baseRightY)
            }
            if (isPixel) {
                driveAnim.stop()
                var nextPixelY = Math.max(lastD, Math.min(maxY, baseRightY - delta))
                gridListRoot._suppressDriveEmit = true
                gridListRoot._driveY = nextPixelY
                gridListRoot._suppressDriveEmit = false
                gridListRoot._lastEmittedY = nextPixelY
                gridListRoot.scrollSynced(nextPixelY)
            } else {
                var curY = driveAnim.running ? Math.max(lastD, driveAnim.to) : baseRightY
                var nextY = Math.max(lastD, Math.min(maxY, curY - delta))
                driveAnim.stop()
                gridListRoot._suppressDriveEmit = true
                gridListRoot._driveY = baseRightY
                gridListRoot._suppressDriveEmit = false
                if (Math.abs(nextY - baseRightY) < 0.001) {
                    gridListRoot._lastEmittedY = nextY
                    gridListRoot.scrollSynced(nextY)
                } else {
                    driveAnim.duration = 120
                    driveAnim.from = baseRightY
                    driveAnim.to = nextY
                    driveAnim.start()
                }
            }
        } else {
            driveAnim.stop()
            if (!gridListRoot._leftDriving) {
                var startLeft = gridListRoot.leftOffset
                gridListRoot._suppressLeftYChase = true
                gridListRoot._leftY = startLeft
                gridListRoot._suppressLeftYChase = false
                gridListRoot._suppressChaseEmit = true
                gridListRoot._chaseY = gridListRoot.sharedScrollY
                gridListRoot._suppressChaseEmit = false
                gridListRoot._lastEmittedY = gridListRoot.sharedScrollY
                gridListRoot._leftDriving = true
            }
            if (useTrackpad) {
                var res = gridListRoot._trackpad.feed(phase, -rawDelta, gridListRoot._leftY, gridListRoot._computeSnapPoints())
                if (res.action === "apply") {
                    leftTrackpadSettleTimer.stop()
                    leftTrackpadSnapAnim.stop()
                    leftWheelAnim.stop()
                    var nextTrackpadL = Math.max(0, Math.min(maxL, gridListRoot._leftY + res.delta))
                    if (Math.abs(gridListRoot._leftY - nextTrackpadL) < 1e-6) {
                        gridListRoot._scheduleChase()
                    } else {
                        gridListRoot._leftY = nextTrackpadL
                    }
                } else if (res.action === "settle") {
                    leftTrackpadSettleTimer.restart()
                } else if (res.action === "snap") {
                    leftTrackpadSettleTimer.stop()
                    gridListRoot._startLeftTrackpadSnap(res.target, res.velocity)
                } else if (res.action === "stop") {
                    leftTrackpadSettleTimer.stop()
                    leftTrackpadSnapAnim.stop()
                }
            } else if (isPixel) {
                leftTrackpadSettleTimer.stop()
                leftTrackpadSnapAnim.stop()
                leftWheelAnim.stop()
                var nextPixelL = Math.max(0, Math.min(maxL, gridListRoot._leftY - delta))
                if (Math.abs(gridListRoot._leftY - nextPixelL) < 1e-6) {
                    gridListRoot._scheduleChase()
                } else {
                    gridListRoot._leftY = nextPixelL
                }
            } else {
                leftTrackpadSettleTimer.stop()
                leftTrackpadSnapAnim.stop()
                var animRunning = leftWheelAnim.running
                var curL = animRunning ? leftWheelAnim.to : gridListRoot._leftY
                var rawTargetL = curL - delta
                var targetL = (!withinBurst && !animRunning)
                    ? gridListRoot.snapWheelTarget(curL, rawTargetL, gridListRoot._computeSnapPoints())
                    : rawTargetL
                var nextL = Math.max(0, Math.min(maxL, targetL))
                leftWheelAnim.stop()
                if (Math.abs(nextL - gridListRoot._leftY) < 1e-6) {
                    gridListRoot._scheduleChase()
                } else {
                    gridListRoot._scheduleChase()
                    leftWheelAnim.duration = 120
                    leftWheelAnim.from = gridListRoot._leftY
                    leftWheelAnim.to = nextL
                    leftWheelAnim.start()
                }
            }
        }
    }

    WheelHandler {
        target: gridListRoot
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: function(event) {
            if (gridListRoot.scrollLocked) {
                event.accepted = true
                return
            }
            var phase = (event.phase !== undefined) ? event.phase : 0
            // Trackpad path reads pixelDelta only: momentum streams interleave zero-pixel events
            var trackpadPath = gridListRoot.trackpadSnapEnabled && phase !== 0
            var isPixel = trackpadPath || (event.pixelDelta.y !== 0)
            var rawDelta = trackpadPath ? event.pixelDelta.y
                : (isPixel ? event.pixelDelta.y : event.angleDelta.y)
            if (rawDelta === 0 && !trackpadPath) return
            gridListRoot.handleWheelPhase(rawDelta, isPixel, phase)
            event.accepted = true
        }
    }

    readonly property int firstVisibleSlotIdx: tierCount > 0
        ? Math.max(0, Math.floor((leftOffset - mTopInset) / mPitch) - 1)
        : 0
    readonly property int lastVisibleSlotIdx: tierCount > 0
        ? Math.min(tierCount - 1, Math.floor((leftOffset + Math.max(mPitch, height) - mTopInset) / mPitch) + 1)
        : -1

    Component {
        id: packDashboardComponent

        GridPackDashboard {
            id: packDashboard
            readonly property var slotRef: parent ? parent.slotRef : null
            readonly property int slotIndex: parent ? parent.slotIndex : -1
            tierData: slotRef ? slotRef.tierData : ({})
            isActive: slotRef ? slotRef.isActive : false
            compactBand: gridListRoot.packCompactBand
            visible: slotRef ? slotRef.inListViewport : false
            height: gridListRoot.mDashboardHeight

            MouseArea {
                objectName: "packDashboardMouseArea"
                // Below the dashboard's content so the pack favorite heart receives its own clicks
                z: -1
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (packDashboard.slotIndex >= 0) {
                        var wasLocked = gridListRoot.scrollLocked
                        gridListRoot.groupActivated(packDashboard.slotIndex)
                        if (!wasLocked) gridListRoot.scrollToGroup(packDashboard.slotIndex)
                    }
                }
            }
        }
    }

    Component {
        id: dashboardBodyComponent

        Rectangle {
            id: dashboardBody
            objectName: "dashboardBody"
            readonly property var slotRef: parent ? parent.slotRef : null
            readonly property int slotIndex: parent ? parent.slotIndex : -1
            readonly property var tierData: slotRef ? slotRef.tierData : ({})
            readonly property bool isActive: slotRef ? slotRef.isActive : false
            readonly property var lampMap: (tierData && (tierData.lampCounts || tierData.lamp_counts)) ? (tierData.lampCounts || tierData.lamp_counts) : ({})
            readonly property var gradeMap: (tierData && (tierData.gradeCounts || tierData.grade_counts)) ? (tierData.gradeCounts || tierData.grade_counts) : ({})

            readonly property var lampSegments: gridListRoot.buildSegments([
                { name: "pm", count: lampMap.pm || 0, col: Theme.clearPureMemory },
                { name: "fr", count: lampMap.fr || 0, col: Theme.clearFullRecall },
                { name: "hard", count: lampMap.hard || 0, col: Theme.clearHard },
                { name: "complete", count: lampMap.complete || 0, col: Theme.clearComplete },
                { name: "easy", count: lampMap.easy || 0, col: Theme.clearEasy },
                { name: "lost", count: lampMap.lost || 0, col: Theme.clearLost },
                { name: "unplayed", count: lampMap.unplayed || 0, col: Theme.scoreRankNone }
            ], tierData && tierData.allCount ? tierData.allCount : 0)

            readonly property var gradeSegments: gridListRoot.buildSegments([
                { name: "pm", count: gradeMap.pm || 0, col: Theme.scoreRankPm },
                { name: "ex_plus", count: gradeMap.ex_plus || 0, col: Theme.scoreRankExPlus },
                { name: "ex", count: gradeMap.ex || 0, col: Theme.scoreRankEx },
                { name: "aa", count: gradeMap.aa || 0, col: Theme.scoreRankAa },
                { name: "under_aa", count: gradeMap.under_aa || 0, col: Theme.scoreRankA },
                { name: "unplayed", count: gradeMap.unplayed || 0, col: Theme.scoreRankNone }
            ], tierData && tierData.allCount ? tierData.allCount : 0)

            visible: slotRef ? slotRef.inListViewport : false
            height: gridListRoot.mDashboardHeight
            radius: 12
            color: dashboardBody.isActive ? Theme.bgSelected : Theme.bgCard
            border.width: dashboardBody.isActive ? 1.5 : 1
            border.color: dashboardBody.isActive ? Theme.accent : Theme.borderDivider

            Rectangle {
                id: activeOuterRing
                visible: dashboardBody.isActive
                anchors.fill: parent
                anchors.margins: -3
                radius: 15
                color: "transparent"
                border.width: 3
                border.color: Theme.alpha(Theme.accent, Theme.isDarkMode ? 0.16 : 0.08)
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 14
                spacing: 0

                // Block 1: Header Row (Group Label + Spacer + optional B50 Cut Pill + "<chartCount> charts · <totalPlays> plays")
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 0

                    Text {
                        id: listGroupLabelText
                        objectName: "listTierGroupLabel"
                        text: dashboardBody.tierData && (dashboardBody.tierData.tierLabel || dashboardBody.tierData.title)
                            ? Theme.packDisplayName(String(dashboardBody.tierData.tierLabel || dashboardBody.tierData.title))
                            : ""
                        font.pixelSize: 16
                        font.bold: true
                        color: dashboardBody.isActive ? Theme.accent : Theme.textPrimary
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: Math.ceil(implicitWidth)
                        Layout.maximumWidth: Math.ceil(implicitWidth)
                        Layout.alignment: Qt.AlignBaseline
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: 0
                    }

                    Rectangle {
                        id: listB50CutPill
                        objectName: "listB50CutPill"
                        readonly property string cutStr: (dashboardBody.tierData && dashboardBody.tierData.b50CutText)
                            ? String(dashboardBody.tierData.b50CutText)
                            : ""
                        visible: cutStr !== ""
                        radius: 10
                        color: Theme.bgButton
                        implicitWidth: listB50CutRow.implicitWidth + 16
                        implicitHeight: listTierStatsText.implicitHeight + 4
                        Layout.leftMargin: 8
                        Layout.fillWidth: false
                        Layout.minimumWidth: visible ? implicitWidth : 0
                        Layout.alignment: Qt.AlignVCenter

                        Row {
                            id: listB50CutRow
                            anchors.centerIn: parent
                            spacing: 3

                            UiIcon {
                                anchors.verticalCenter: parent.verticalCenter
                                name: "flag"
                                size: 11
                                color: Theme.textSecondary
                            }

                            Text {
                                id: listB50CutLabel
                                objectName: "listB50CutText"
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.verticalCenterOffset: -0.5
                                text: listB50CutPill.cutStr
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                color: Theme.textSecondary
                            }
                        }
                    }

                    Text {
                        id: listTierStatsText
                        objectName: "listTierStatsText"
                        text: {
                            var cCnt = dashboardBody.tierData && dashboardBody.tierData.chartCount !== undefined ? Number(dashboardBody.tierData.chartCount) : 0
                            var pCnt = dashboardBody.tierData && dashboardBody.tierData.totalPlays !== undefined ? Number(dashboardBody.tierData.totalPlays) : 0
                            if (dashboardBody.tierData && dashboardBody.tierData.itemKind === "song") {
                                var sCnt = dashboardBody.tierData.songCount !== undefined ? Number(dashboardBody.tierData.songCount) : 0
                                if (sCnt === 1)
                                    return (pCnt === 1 ? qsTr("%1 song · %2 play") : qsTr("%1 song · %2 plays")).arg(sCnt).arg(pCnt)
                                return (pCnt === 1 ? qsTr("%1 songs · %2 play") : qsTr("%1 songs · %2 plays")).arg(sCnt).arg(pCnt)
                            }
                            if (cCnt === 1)
                                return (pCnt === 1 ? qsTr("%1 chart · %2 play") : qsTr("%1 chart · %2 plays")).arg(cCnt).arg(pCnt)
                            return (pCnt === 1 ? qsTr("%1 charts · %2 play") : qsTr("%1 charts · %2 plays")).arg(cCnt).arg(pCnt)
                        }
                        font.pixelSize: 11
                        color: Theme.textSecondary
                        Layout.leftMargin: listB50CutPill.visible ? 6 : 8
                        Layout.fillWidth: false
                        Layout.minimumWidth: Math.ceil(implicitWidth)
                        Layout.alignment: Qt.AlignBaseline
                    }
                }

                Item { Layout.fillWidth: true; Layout.fillHeight: true }

                // Block 2: 3 Status Capsules (FR/PM, CLR, ALL)
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 6

                    Repeater {
                        model: [
                            {
                                label: qsTr("FR/PM"),
                                cnt: dashboardBody.tierData && dashboardBody.tierData.frpmCount !== undefined ? dashboardBody.tierData.frpmCount : 0,
                                dotColor: Theme.clearFullRecall,
                                tint: Theme.gridDashFrTint,
                                edge: Theme.gridDashFrEdge,
                                ink: Theme.gridDashFrInk,
                                tinted: true
                            },
                            {
                                label: qsTr("CLR"),
                                cnt: dashboardBody.tierData && dashboardBody.tierData.clrCount !== undefined ? dashboardBody.tierData.clrCount : 0,
                                dotColor: Theme.clearComplete,
                                tint: Theme.gridDashClrTint,
                                edge: Theme.gridDashClrEdge,
                                ink: Theme.gridDashClrInk,
                                tinted: true
                            },
                            {
                                label: qsTr("ALL"),
                                cnt: dashboardBody.tierData && dashboardBody.tierData.allCount !== undefined ? dashboardBody.tierData.allCount : 0,
                                dotColor: Theme.textSecondary,
                                tinted: false
                            }
                        ]

                        delegate: Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            Layout.preferredHeight: 26
                            height: 26
                            radius: 13
                            color: modelData.tinted ? modelData.tint : (dashboardBody.isActive ? Theme.bgCard : Theme.bgButton)
                            border.color: modelData.tinted ? modelData.edge : Theme.borderDivider
                            border.width: 1

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                spacing: 6

                                Rectangle {
                                    width: 7
                                    height: 7
                                    Layout.preferredWidth: 7
                                    Layout.preferredHeight: 7
                                    Layout.alignment: Qt.AlignVCenter
                                    radius: 3.5
                                    color: modelData.dotColor
                                }

                                Text {
                                    text: modelData.label
                                    font.pixelSize: 11
                                    font.bold: true
                                    color: modelData.tinted ? modelData.ink : Theme.textSecondary
                                    Layout.alignment: Qt.AlignVCenter
                                }

                                Item { Layout.fillWidth: true }

                                Text {
                                    text: String(modelData.cnt)
                                    font.pixelSize: 11
                                    font.bold: true
                                    color: modelData.tinted ? modelData.ink : Theme.textPrimary
                                    horizontalAlignment: Text.AlignRight
                                    Layout.alignment: Qt.AlignVCenter
                                }
                            }
                        }
                    }
                }

                Item { Layout.fillWidth: true; Layout.fillHeight: true }

                // Block 3: 2 Gauge Rows (Clear & Grade)
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            text: qsTr("Clear")
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                            color: Theme.textSecondary
                            Layout.preferredWidth: 44
                        }

                        Rectangle {
                            id: lampsGaugeBar
                            Layout.fillWidth: true
                            Layout.preferredHeight: 8
                            radius: 4
                            color: Theme.gaugeTrackBg
                            border.width: 1
                            border.color: Theme.borderDivider
                            clip: true
                            readonly property var segments: dashboardBody.lampSegments

                            Row {
                                anchors.fill: parent
                                anchors.margins: 1.5
                                spacing: 1

                                Repeater {
                                    id: lampRepeater
                                    objectName: "lampRepeater"
                                    model: lampsGaugeBar.segments

                                    Rectangle {
                                        height: parent.height
                                        width: Math.max(0, modelData.widthFrac * (parent.width - Math.max(0, lampsGaugeBar.segments.length - 1) * 1))
                                        radius: 2.5
                                        color: modelData.col
                                    }
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            text: qsTr("Grade")
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                            color: Theme.textSecondary
                            Layout.preferredWidth: 44
                        }

                        Rectangle {
                            id: gradesGaugeBar
                            Layout.fillWidth: true
                            Layout.preferredHeight: 8
                            radius: 4
                            color: Theme.gaugeTrackBg
                            border.width: 1
                            border.color: Theme.borderDivider
                            clip: true
                            readonly property var segments: dashboardBody.gradeSegments

                            Row {
                                anchors.fill: parent
                                anchors.margins: 1.5
                                spacing: 1

                                Repeater {
                                    id: gradeRepeater
                                    objectName: "gradeRepeater"
                                    model: gradesGaugeBar.segments

                                    Rectangle {
                                        height: parent.height
                                        width: Math.max(0, modelData.widthFrac * (parent.width - Math.max(0, gradesGaugeBar.segments.length - 1) * 1))
                                        radius: 2.5
                                        color: modelData.col
                                    }
                                }
                            }
                        }
                    }
                }

                Item { Layout.fillWidth: true; Layout.fillHeight: true }

                // Block 4: 4 Metric Tiles (Avg Score, Frame, Play Time, This Year)
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 6

                    Repeater {
                        objectName: "metricTileRepeater"
                        model: [
                            {
                                title: qsTr("Avg Score"),
                                value: gridListRoot.formatAvgScore(dashboardBody.tierData ? dashboardBody.tierData.avgScore : 0)
                            },
                            {
                                title: qsTr("Frame"),
                                value: String(dashboardBody.tierData && dashboardBody.tierData.frameCount !== undefined ? dashboardBody.tierData.frameCount : 0),
                                ink: Theme.frameHighlight
                            },
                            {
                                title: qsTr("Play Time"),
                                value: dashboardBody.tierData && dashboardBody.tierData.playTimeStr ? String(dashboardBody.tierData.playTimeStr) : "0m"
                            },
                            {
                                title: qsTr("This Year"),
                                value: dashboardBody.tierData && dashboardBody.tierData.thisYearPlayTimeStr ? String(dashboardBody.tierData.thisYearPlayTimeStr) : "0m"
                            }
                        ]

                        delegate: Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            Layout.preferredHeight: 46
                            height: 46
                            radius: 8
                            color: "transparent"
                            border.color: Theme.borderDivider
                            border.width: 1

                            ColumnLayout {
                                anchors.centerIn: parent
                                spacing: 2

                                Text {
                                    objectName: "metricTileTitle"
                                    Layout.alignment: Qt.AlignHCenter
                                    text: modelData.title
                                    font.pixelSize: 9
                                    font.bold: true
                                    color: Theme.textSecondary
                                }
                                Text {
                                    objectName: "metricTileValue"
                                    Layout.alignment: Qt.AlignHCenter
                                    text: modelData.value
                                    font.pixelSize: 12
                                    font.bold: true
                                    color: modelData.ink !== undefined ? modelData.ink : Theme.textPrimary
                                }
                            }
                        }
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (dashboardBody.slotIndex >= 0) {
                        var wasLocked = gridListRoot.scrollLocked
                        gridListRoot.groupActivated(dashboardBody.slotIndex)
                        if (!wasLocked) gridListRoot.scrollToGroup(dashboardBody.slotIndex)
                    }
                }
            }
        }
    }

    Item {
        id: listContentItem
        x: 0
        y: -gridListRoot.leftOffset
        width: parent.width
        height: gridListRoot.leftContentHeight

        Repeater {
            id: tierListRepeater
            objectName: "tierListRepeater"
            model: gridListRoot.tierCount

            delegate: Item {
                id: tierSlot
                readonly property var tierData: (gridListRoot.gridTiers && index < gridListRoot.gridTiers.length) ? gridListRoot.gridTiers[index] : ({})
                readonly property real slotTop: gridListRoot.mTopInset + index * gridListRoot.mPitch
                readonly property bool inListViewport: index >= gridListRoot.firstVisibleSlotIdx && index <= gridListRoot.lastVisibleSlotIdx
                readonly property bool isActive: index === gridListRoot.activeGroupIndex
                property bool _hasEnteredViewport: false

                onInListViewportChanged: {
                    if (inListViewport && !_hasEnteredViewport) {
                        _hasEnteredViewport = true
                    }
                }
                Component.onCompleted: {
                    if (inListViewport && !_hasEnteredViewport) {
                        _hasEnteredViewport = true
                    }
                }

                x: 0
                y: slotTop
                width: listContentItem.width
                height: gridListRoot.mDashboardHeight
                z: isActive ? 2 : 1

                Loader {
                    id: dashboardLoader
                    // Line up with the panel header controls; the 3px inset keeps the active ring inside the clip
                    x: 3
                    y: 0
                    width: Math.max(0, parent.width - 6)
                    height: gridListRoot.mDashboardHeight
                    visible: tierSlot.inListViewport
                    active: tierSlot.inListViewport || tierSlot._hasEnteredViewport
                    sourceComponent: (tierSlot.tierData && tierSlot.tierData.pack) ? packDashboardComponent : dashboardBodyComponent
                    readonly property var slotRef: tierSlot
                    readonly property int slotIndex: index
                }
            }
        }
    }
}
