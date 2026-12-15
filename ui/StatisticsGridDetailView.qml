import QtQuick
import QtQml.Models
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Controls.Basic as Basic
import QtQuick.Effects

Item {
    id: gridDetailRoot

    property var gridTiers: []
    property var tierMetrics: ({ columns: 4, dPositions: [], totalContentHeight: 0 })
    property real topCoverHeight: 74
    property bool canZoomIn: false
    property bool canZoomOut: false
    signal zoomInRequested()
    signal zoomOutRequested()
    // Set by statistics_ui.qml: runs in-group sort changes through detailTransition.
    property var requestChange: null
    property real sharedScrollY: 0
    signal scrollSynced(real newY)

    property var favOverrides: ({})
    property int favVersion: 0

    // Selected-song highlight key (difficulty -1 = any card of the song)
    property int highlightSongDbId: -1
    property int highlightDifficulty: -1
    signal cardHoverObserved(point scenePos)
    // Height of the area where cards are actually visible (below the top cover); 0 while hidden so inactive slots do not churn layout height
    readonly property real cardViewportHeight: visible ? detailGridFlickable.height : 0

    readonly property int currentThumbnailVersion: (typeof statsHandler !== "undefined" && statsHandler && statsHandler.thumbnailVersion !== undefined && statsHandler.thumbnailVersion !== null)
        ? Number(statsHandler.thumbnailVersion)
        : ((typeof statisticsHandler !== "undefined" && statisticsHandler && statisticsHandler.thumbnailVersion !== undefined && statisticsHandler.thumbnailVersion !== null)
            ? Number(statisticsHandler.thumbnailVersion)
            : 0)

    readonly property bool hasValidMetrics: Boolean(
        gridTiers && gridTiers.length > 0
        && tierMetrics && tierMetrics.dPositions
        && tierMetrics.dPositions.length === gridTiers.length + 1
    )

    property bool _poolActive: false

    readonly property var rowTable: {
        if (!hasValidMetrics) {
            return { count: 0, tierIndices: [], rowIndices: [], rowYs: [] }
        }
        var tiers = gridTiers
        var dArr = tierMetrics.dPositions
        var cols = mColumns
        var topPad = mTopPad
        var pitch = mCardH + mRowSpacing
        var tierIndices = []
        var rowIndices = []
        var rowYs = []
        for (var t = 0; t < tiers.length; ++t) {
            var td = tiers[t]
            var charts = (td && td.charts) ? td.charts : null
            var chartCnt = charts ? charts.length : 0
            if (chartCnt <= 0) continue
            var rows = Math.ceil(chartCnt / cols)
            var dStart = Number(dArr[t])
            for (var r = 0; r < rows; ++r) {
                tierIndices.push(t)
                rowIndices.push(r)
                rowYs.push(Math.round(dStart + topPad + r * pitch))
            }
        }
        return {
            count: rowYs.length,
            tierIndices: tierIndices,
            rowIndices: rowIndices,
            rowYs: rowYs
        }
    }

    // Every chart of every tier in one sequence (global index g), so a pooled card can hold on to the same
    // chart while the column count (and so its row/column) changes. tier[g] / idx[g]: tier and index of chart g
    // inside it; start[t] / end[t]: first and last g of tier t.
    readonly property var _flat: {
        var tiers = gridTiers || []
        var charts = []
        var tier = []
        var idx = []
        var start = []
        var end = []
        for (var t = 0; t < tiers.length; ++t) {
            var td = tiers[t]
            var cs = (td && td.charts) ? td.charts : []
            start.push(charts.length)
            for (var i = 0; i < cs.length; ++i) {
                charts.push(cs[i])
                tier.push(t)
                idx.push(i)
            }
            end.push(charts.length - 1)
        }
        return { charts: charts, tier: tier, idx: idx, start: start, end: end }
    }

    readonly property int totalRows: rowTable.count
    readonly property real mViewportBuffer: 400

    // Updated imperatively so a large jump can raise _deferThumbnails before pool slots rebind.
    property int firstRow: 0
    property bool _deferThumbnails: false
    // True while a transition snapshot covers this pane (statistics_ui.qml detailPaneCovered). A jump made under
    // the snapshot binds its rows in the same frame instead of deferring them: the deferred batch would
    // otherwise land in the middle of the fade (a 30-60ms frame).
    property bool jumpCovered: false
    // Set by the page while a resize changes the column count (statistics_ui.qml gridResizeHold).
    // Every row in view rebinds in the same frame: splitting them across frames left the waiting rows
    // blank (or stale on the old layout) for a frame, which shows as row flicker while resizing.
    property bool holdOffscreenRows: false

    function _computeFirstRow() {
        var rt = rowTable
        var ys = rt ? rt.rowYs : null
        var n = ys ? ys.length : 0
        if (n <= 0) return 0
        var threshold = detailGridFlickable.contentY - mViewportBuffer - mCardH
        var lo = 0
        var hi = n
        while (lo < hi) {
            var mid = (lo + hi) >> 1
            if (ys[mid] < threshold) {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    function _updateFirstRow() {
        var next = _computeFirstRow()
        if (next !== firstRow) {
            if (Math.abs(next - firstRow) >= 3 && !jumpCovered) {
                _deferThumbnails = true
                thumbnailSettleTimer.restart()
            }
            firstRow = next
        }
        _reassign()
    }

    function syncViewport() {
        detailGridFlickable.syncToSharedScroll()
        _updateFirstRow()
    }

    function snapWheelTarget(cur, target, points) {
        return detailGridFlickable.snapWheelTarget(cur, target, points)
    }

    function handleWheel(rawDelta, isPixel) {
        detailGridFlickable.handleWheel(rawDelta, isPixel)
    }

    onRowTableChanged: if (visible) {
        syncViewport()
        _reassign(true)
    }
    onTotalRowsChanged: if (visible) _updateFirstRow()
    onHasValidMetricsChanged: {
        if (hasValidMetrics) {
            if (!_poolActive) {
                _poolActive = true
            }
            _syncSlots()
            if (visible) {
                syncViewport()
            }
        }
    }
    on_FlatChanged: {
        // Every card holds an index into the old table. A card whose chart is still in the new table keeps it
        // under its new index: a score display or favorite change rebuilds the tiers with the same charts, and
        // a card handed another chart reloads its thumbnail (the whole grid flickers). The rest start over.
        slotG = _carrySlots(_prevFlatCharts, _flat.charts)
        _prevFlatCharts = _flat.charts
        if (visible) _reassign(true)
    }
    onHoldOffscreenRowsChanged: _reassign()
    on_DeferThumbnailsChanged: _reassign()
    onVisibleChanged: {
        if (!visible) _lastWindowKey = ""
        if (visible) {
            prewarmPoolTimer.stop()
            _syncSlots()
            syncViewport()
        }
    }

    // Staggered idle pool prewarm: grows empty pooled cards (one row's worth per tick) while parked off-screen
    // so the very first List -> Grid click binds existing GridChartCard instances instead of creating ~40 synchronously.
    property int _prewarmTargetSlots: 0
    property int _prewarmStep: 1
    function prewarmPool(targetCols) {
        if (visible) return
        var cols = Math.max(1, Number(targetCols || mColumns || 4))
        if (cols > _poolCols) _poolCols = cols
        _poolActive = true
        var pitch = Math.max(1, mCardH + mRowSpacing)
        var h = Math.max(400, detailGridFlickable.height > 0 ? detailGridFlickable.height : gridDetailRoot.height)
        _prewarmTargetSlots = Math.min(10, Math.ceil((h + 2 * mViewportBuffer) / pitch) + 1) * Math.max(_poolCols, cols)
        _prewarmStep = Math.max(_poolCols, cols)
        if (_slotCount < _prewarmTargetSlots) {
            prewarmPoolTimer.start()
        }
    }
    Timer {
        id: prewarmPoolTimer
        interval: 25
        repeat: true
        onTriggered: {
            if (gridDetailRoot.visible || gridDetailRoot._slotCount >= gridDetailRoot._prewarmTargetSlots) {
                stop()
                return
            }
            gridDetailRoot._setSlotCount(Math.min(gridDetailRoot._prewarmTargetSlots, gridDetailRoot._slotCount + gridDetailRoot._prewarmStep))
        }
    }

    Connections {
        target: detailGridFlickable
        function onContentYChanged() {
            gridDetailRoot._updateFirstRow()
        }
    }

    Timer {
        id: thumbnailSettleTimer
        interval: 70
        onTriggered: gridDetailRoot._deferThumbnails = false
    }

    // Pool of cards, not of rows. A card holds on to one chart (slotG[card] = global chart index) until that
    // chart leaves the window of charts around the viewport, and takes its x/y from the chart's index and the
    // current column count. A column-count change during a window resize therefore moves the cards instead of
    // rebinding every one of them to a different chart: only the charts that newly enter the window take a
    // card from one that left it.
    property int _poolCols: 0
    onMColumnsChanged: {
        if (mColumns > _poolCols) {
            _poolCols = mColumns
            _syncSlots()
        }
        if (visible) slotTrimTimer.restart()
    }
    Component.onCompleted: {
        if (mColumns > _poolCols) _poolCols = mColumns
        _syncSlots()
    }

    readonly property int poolRows: {
        if (!_poolActive && !hasValidMetrics) return 0
        var pitch = Math.max(1, mCardH + mRowSpacing)
        var h = Math.max(0, detailGridFlickable.height)
        return Math.ceil((h + 2 * mViewportBuffer) / pitch) + 1
    }

    property int _slotCount: 0
    // The card delegates' model. A ListModel, not the integer _slotCount: a Repeater given an integer model
    // that changes count rebuilds every delegate, a ListModel only appends the new ones.
    ListModel { id: slotListModel }
    property var slotG: []
    // First and last chart of the current window: a card holding a chart outside it keeps the chart (so it can
    // be handed back for free when the window moves back) but leaves the item tree (see the card delegate).
    property int _winG0: 0
    property int _winG1: -1
    // Charts whose cards stay in the item tree. Normally the window; during a jump it only widens, so a
    // scroll-bar drag does not take cards out and put them back every tick (they keep showing their own
    // chart at its own place, off screen). A column change narrows it at once: cards left in the tree are
    // what a resize step pays for.
    property int _keepG0: 0
    property int _keepG1: -1
    property string _lastWindowKey: ""

    property var _prevFlatCharts: []

    function _chartKey(c) {
        return c ? String(c.songDbId) + "|" + String(c.arcaeaId) + "|" + String(c.difficulty) : ""
    }

    function _carrySlots(oldCharts, newCharts) {
        var next = _filledSlots(_slotCount, -1)
        if (!oldCharts || oldCharts.length <= 0 || !newCharts || newCharts.length <= 0) return next
        var byKey = ({})
        for (var g = 0; g < newCharts.length; ++g) {
            var key = _chartKey(newCharts[g])
            if (byKey[key] === undefined) byKey[key] = g
        }
        var cur = slotG
        var taken = ({})
        for (var k = 0; k < next.length && k < cur.length; ++k) {
            var og = cur[k]
            if (og < 0 || og >= oldCharts.length) continue
            var ng = byKey[_chartKey(oldCharts[og])]
            if (ng === undefined || taken[ng]) continue
            taken[ng] = true
            next[k] = ng
        }
        return next
    }

    function _filledSlots(n, v) {
        var a = new Array(n)
        for (var i = 0; i < n; ++i) a[i] = v
        return a
    }

    // Slots only ever grow (high-water mark of rows x columns), so existing cards survive intact.
    function _setSlotCount(n) {
        if (n <= _slotCount) return
        var a = slotG.slice()
        while (a.length < n) a.push(-1)
        slotG = a
        while (slotListModel.count < n) slotListModel.append({})
        _slotCount = n
    }

    function _syncSlots() {
        if (!visible) return
        _setSlotCount(poolRows * Math.max(_poolCols, mColumns))
        _reassign()
        slotTrimTimer.restart()
    }
    onPoolRowsChanged: _syncSlots()

    // Slots left over from a wider layout only hold memory, so they are given up once the size has been steady
    // for a while (never while the window is being dragged: the next widening would have to create them again).
    Timer {
        id: slotTrimTimer
        interval: 1500
        onTriggered: gridDetailRoot._trimSlots()
    }

    function _trimSlots() {
        if (!visible) return  // becoming visible runs _syncSlots, which restarts the timer
        if (gridResizeBusy()) {
            slotTrimTimer.restart()
            return
        }
        var target = poolRows * mColumns
        if (_slotCount <= target) {
            _poolCols = mColumns
            return
        }
        var drop = _slotCount - target
        var a = slotG.slice()
        for (var k = a.length - 1; k >= 0 && drop > 0; --k) {
            var g = a[k]
            if (g >= _winG0 && g <= _winG1) continue
            slotListModel.remove(k)
            a.splice(k, 1)
            --drop
        }
        slotG = a
        _slotCount = slotListModel.count
        _poolCols = mColumns
    }

    function gridResizeBusy() {
        return holdOffscreenRows || _deferThumbnails
    }

    // First index in ascending `a` that is >= v (a.length when none).
    function _lowerBound(a, v) {
        var lo = 0
        var hi = a.length
        while (lo < hi) {
            var mid = (lo + hi) >> 1
            if (a[mid] < v) lo = mid + 1
            else hi = mid
        }
        return lo
    }

    // Gives every chart of the window a card. The window is the pool's rows (viewport plus buffer); while a
    // jump or a column change is settling it is only the rows in the viewport, and the buffer catches up
    // afterwards (rebinding a card is the whole cost of both). A card whose chart is still inside the
    // window keeps it. Cards left over keep their old chart, which is still shown at its own position.
    function _reassign(force) {
        if (!visible || !hasValidMetrics || _slotCount <= 0) return
        var rt = rowTable
        var ys = rt.rowYs
        var nrows = ys ? ys.length : 0
        var fl = _flat
        if (nrows <= 0 || fl.charts.length <= 0) return
        var cols = mColumns
        var r0
        var r1
        if (_deferThumbnails || holdOffscreenRows) {
            var top = detailGridFlickable.contentY
            r0 = _lowerBound(ys, top - mCardH + 0.001)
            r1 = _lowerBound(ys, top + detailGridFlickable.height) - 1
        } else {
            r0 = firstRow
            r1 = firstRow + poolRows - 1
        }
        r0 = Math.max(0, r0)
        r1 = Math.min(nrows - 1, r1)
        if (r1 < r0) return
        var g0 = fl.start[rt.tierIndices[r0]] + rt.rowIndices[r0] * cols
        var g1 = Math.min(fl.start[rt.tierIndices[r1]] + (rt.rowIndices[r1] + 1) * cols - 1, fl.end[rt.tierIndices[r1]])
        if (g1 - g0 + 1 > _slotCount) g1 = g0 + _slotCount - 1
        if (_deferThumbnails && !holdOffscreenRows && _keepG1 >= _keepG0) {
            _keepG0 = Math.min(_keepG0, g0)
            _keepG1 = Math.max(_keepG1, g1)
        } else {
            _keepG0 = g0
            _keepG1 = g1
        }
        var key = g0 + "," + g1
        if (!force && key === _lastWindowKey) return
        _lastWindowKey = key
        _winG0 = g0
        _winG1 = g1
        var cur = slotG
        var have = ({})
        var free = []
        for (var k = 0; k < cur.length; ++k) {
            var g = cur[k]
            if (g >= g0 && g <= g1) have[g] = true
            else free.push(k)
        }
        var next = null
        var fi = 0
        for (var want = g0; want <= g1; ++want) {
            if (have[want]) continue
            if (fi >= free.length) break
            if (next === null) next = cur.slice()
            next[free[fi++]] = want
        }
        if (next !== null) slotG = next
    }

    function _computeSnapPoints() {
        if (!gridDetailRoot.hasValidMetrics) return []
        var tiers = gridDetailRoot.gridTiers || []
        var n = tiers.length
        var dArr = (gridDetailRoot.tierMetrics && gridDetailRoot.tierMetrics.dPositions)
            ? gridDetailRoot.tierMetrics.dPositions
            : []
        var out = []
        for (var k = 0; k < n && k < dArr.length; ++k) {
            var v = Number(dArr[k])
            if (!isNaN(v)) out.push(v)
        }
        return out
    }

    property string _fallbackScoreDisplayOption: "score"
    property string _fallbackBarMode: "clear"
    property string _fallbackInnerSortMode: "bp"
    property bool _fallbackInnerSortAscending: false

    readonly property string currentScoreDisplayOption: (typeof statisticsHandler !== "undefined" && statisticsHandler && statisticsHandler.gridScoreDisplayOption !== undefined && statisticsHandler.gridScoreDisplayOption !== null && String(statisticsHandler.gridScoreDisplayOption) !== "")
        ? String(statisticsHandler.gridScoreDisplayOption)
        : _fallbackScoreDisplayOption

    readonly property string currentBarMode: (typeof statisticsHandler !== "undefined" && statisticsHandler && statisticsHandler.gridBarMode !== undefined && statisticsHandler.gridBarMode !== null && String(statisticsHandler.gridBarMode) !== "")
        ? String(statisticsHandler.gridBarMode)
        : _fallbackBarMode

    readonly property string currentInnerSortMode: (typeof statisticsHandler !== "undefined" && statisticsHandler && statisticsHandler.gridInnerSortMode !== undefined && statisticsHandler.gridInnerSortMode !== null && String(statisticsHandler.gridInnerSortMode) !== "")
        ? String(statisticsHandler.gridInnerSortMode)
        : _fallbackInnerSortMode

    readonly property bool currentInnerSortAscending: (typeof statisticsHandler !== "undefined" && statisticsHandler && statisticsHandler.gridInnerSortAscending !== undefined && statisticsHandler.gridInnerSortAscending !== null)
        ? Boolean(statisticsHandler.gridInnerSortAscending)
        : _fallbackInnerSortAscending

    readonly property var _defaultInnerSortOptions: [
        { text: "BP", value: "bp" },
        { text: qsTr("Level"), value: "level" },
        { text: qsTr("S-BP"), value: "s_bp" },
        { text: qsTr("P-BP"), value: "perceived_bp" },
        { text: qsTr("Version"), value: "version" },
        { text: qsTr("Score"), value: "score" },
        { text: qsTr("Potential"), value: "potential" },
        { text: qsTr("Recent"), value: "recent_played" },
        { text: qsTr("Title"), value: "title" }
    ]

    readonly property var currentInnerSortOptions: {
        if (typeof statisticsHandler !== "undefined" && statisticsHandler
                && statisticsHandler.gridInnerSortOptions !== undefined
                && statisticsHandler.gridInnerSortOptions !== null
                && statisticsHandler.gridInnerSortOptions.length > 0) {
            return statisticsHandler.gridInnerSortOptions
        }
        return _defaultInnerSortOptions
    }

    readonly property var currentInnerSortLabels: {
        var opts = currentInnerSortOptions || []
        var out = []
        for (var i = 0; i < opts.length; ++i) {
            out.push(String(opts[i].text))
        }
        return out
    }

    readonly property var currentInnerSortValues: {
        var opts = currentInnerSortOptions || []
        var out = []
        for (var i = 0; i < opts.length; ++i) {
            out.push(String(opts[i].value))
        }
        return out
    }

    readonly property var legendItems: (currentBarMode === "grade")
        ? [
            { label: "PM", bg: Theme.getGridGradeBarBg("pm") },
            { label: "EX+", bg: Theme.getGridGradeBarBg("exp") },
            { label: "EX", bg: Theme.getGridGradeBarBg("ex") },
            { label: "AA/A", bg: Theme.getGridGradeBarBg("aa") },
            { label: qsTr("B and below"), bg: Theme.getGridGradeBarBg("b") }
        ]
        : [
            { label: qsTr("Pure Memory"), bg: Theme.gridScoreBarBgPm },
            { label: qsTr("Full Recall"), bg: Theme.gridScoreBarBgFr },
            { label: qsTr("Clear"), bg: Theme.gridScoreBarBgClear },
            { label: qsTr("Not cleared"), bg: Theme.gridScoreBarBgMuted }
        ]

    readonly property int mColumns: Math.max(1, tierMetrics && tierMetrics.columns ? tierMetrics.columns : 4)
    readonly property real mScale: (tierMetrics && tierMetrics.scale !== undefined) ? tierMetrics.scale : 1
    readonly property real mCardW: (tierMetrics && tierMetrics.cardW !== undefined) ? tierMetrics.cardW : 112
    readonly property real mCardH: (tierMetrics && tierMetrics.cardH !== undefined) ? tierMetrics.cardH : 176
    // Fixed gap (left-aligned rows): resizing only changes the column count; leftover width stays on the right.
    readonly property real mColSpacing: (tierMetrics && tierMetrics.colSpacing !== undefined) ? tierMetrics.colSpacing : 12
    readonly property real mRowSpacing: (tierMetrics && tierMetrics.rowSpacing !== undefined) ? tierMetrics.rowSpacing : 14
    readonly property real mTopPad: (tierMetrics && tierMetrics.topPad !== undefined) ? tierMetrics.topPad : 14
    readonly property real mLeftPad: (tierMetrics && tierMetrics.leftPad !== undefined) ? tierMetrics.leftPad : 16
    readonly property real mTailGap: (tierMetrics && tierMetrics.tailGap !== undefined) ? tierMetrics.tailGap : 18
    readonly property real mHeaderH: (tierMetrics && tierMetrics.headerH !== undefined) ? tierMetrics.headerH : 36
    readonly property real mMinSection: (tierMetrics && tierMetrics.minSection !== undefined) ? tierMetrics.minSection : 230
    readonly property real mMinSectionSpan: 206
    readonly property real mStickyFadeStartOffset: 98
    readonly property real mStickyFadeEndOffset: 54
    readonly property real mStickyFadeSpan: 44

    Connections {
        target: (typeof statisticsHandler !== "undefined" && statisticsHandler) ? statisticsHandler : null
        ignoreUnknownSignals: true
        function onGridFavoriteUpdated(aid, diff, isFav) {
            var ov = gridDetailRoot.favOverrides || ({})
            ov[String(aid) + ":" + Number(diff)] = Boolean(isFav)
            gridDetailRoot.favOverrides = ov
            gridDetailRoot.favVersion += 1
        }
        function onGridSongFavoriteUpdated(songDbId, isFav) {
            var ov = gridDetailRoot.favOverrides || ({})
            ov["song:" + Number(songDbId)] = Boolean(isFav)
            gridDetailRoot.favOverrides = ov
            gridDetailRoot.favVersion += 1
        }
        function onGridTiersChanged() {
            gridDetailRoot.favOverrides = ({})
            gridDetailRoot.favVersion += 1
        }
    }

    component GridHeaderCombo: Basic.ComboBox {
        id: comboRoot
        property var optionLabels: []
        property var optionValues: []
        property string selectedValue: ""
        property bool showDirectionToggle: false
        property bool sortAscending: false
        signal optionSelected(string value)
        signal directionToggled()

        model: optionLabels
        height: 30
        implicitHeight: 30

        TextMetrics {
            id: selectedTextMetrics
            font.pixelSize: 12
            font.weight: Font.DemiBold
            text: comboRoot.displayText || (comboRoot.optionLabels && comboRoot.optionLabels.length > 0 ? String(comboRoot.optionLabels[0]) : "")
        }

        property real maxOptionTextWidth: 0

        TextMetrics {
            id: longestTextMetrics
            font.pixelSize: 12
            font.weight: Font.DemiBold
        }

        function updateMaxOptionTextWidth() {
            var labels = comboRoot.optionLabels || []
            var maxW = 0
            for (var i = 0; i < labels.length; ++i) {
                longestTextMetrics.text = String(labels[i] || "")
                var w = Math.ceil(Math.max(longestTextMetrics.advanceWidth, longestTextMetrics.boundingRect.width))
                if (w > maxW) {
                    maxW = w
                }
            }
            comboRoot.maxOptionTextWidth = maxW
        }

        onOptionLabelsChanged: updateMaxOptionTextWidth()
        onModelChanged: updateMaxOptionTextWidth()
        Component.onCompleted: updateMaxOptionTextWidth()

        // 항목 좌우 패딩(20) + 텍스트-✓ 간격(8) + ✓ 폭(12) + 팝업 패딩(8) + 여유(4) = 52
        readonly property real popupMinWidth: comboRoot.maxOptionTextWidth + 52

        implicitWidth: comboRoot.showDirectionToggle
            ? Math.max(76, Math.ceil(selectedTextMetrics.advanceWidth) + 42)
            : Math.max(58, Math.ceil(selectedTextMetrics.advanceWidth) + 32)
        width: implicitWidth

        Binding {
            target: comboRoot
            property: "currentIndex"
            value: {
                var vals = comboRoot.optionValues || []
                var idx = vals.indexOf(comboRoot.selectedValue)
                return idx >= 0 ? idx : 0
            }
        }

        onActivated: function(index) {
            var vals = comboRoot.optionValues || []
            if (index >= 0 && index < vals.length) {
                comboRoot.optionSelected(String(vals[index]))
            }
        }

        background: Rectangle {
            color: comboRoot.hovered ? Theme.dropdownFieldBgHover : Theme.dropdownFieldBg
            border.width: 1
            border.color: comboRoot.popup.visible ? Theme.dropdownFieldBorderOpen : Theme.dropdownFieldBorder
            radius: 8
        }

        contentItem: Text {
            text: comboRoot.displayText
            font.pixelSize: 12
            font.weight: Font.DemiBold
            color: Theme.dropdownText
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideNone
            leftPadding: 10
            rightPadding: comboRoot.showDirectionToggle ? 32 : 22
        }

        indicator: Item {
            x: comboRoot.showDirectionToggle ? (comboRoot.width - width - 4) : (comboRoot.width - width - 8)
            y: (comboRoot.height - height) / 2
            width: comboRoot.showDirectionToggle ? 24 : chevronText.implicitWidth
            height: comboRoot.showDirectionToggle ? 24 : chevronText.implicitHeight

            UiIcon {
                id: chevronText
                visible: !comboRoot.showDirectionToggle
                anchors.centerIn: parent
                name: "chevron_down"
                size: 10
                color: Theme.dropdownChevron
                rotation: comboRoot.popup.visible ? 180 : 0
                Behavior on rotation {
                    NumberAnimation { duration: 120; easing.type: Easing.OutQuad }
                }
            }

            Rectangle {
                id: innerSortDirButton
                objectName: "gridInnerSortDirButton"
                visible: comboRoot.showDirectionToggle
                anchors.fill: parent
                radius: 6
                color: innerSortDirMouse.containsMouse ? Theme.bgSelected : "transparent"

                UiIcon {
                    anchors.centerIn: parent
                    name: comboRoot.sortAscending ? "sort_asc" : "sort_desc"
                    color: Theme.accent
                    size: 14
                }

                MouseArea {
                    id: innerSortDirMouse
                    anchors.fill: parent
                    enabled: comboRoot.showDirectionToggle
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (comboRoot.popup.visible) {
                            comboRoot.popup.close()
                        }
                        comboRoot.directionToggled()
                    }
                }
            }
        }

        delegate: ItemDelegate {
            id: comboDelegateItem
            width: ListView.view ? ListView.view.width : (Math.max(comboRoot.width, comboRoot.popupMinWidth) - 8)
            height: 30
            leftPadding: 10
            rightPadding: 10
            topPadding: 0
            bottomPadding: 0
            highlighted: comboRoot.highlightedIndex === index

            readonly property bool isSelected: index === comboRoot.currentIndex

            contentItem: RowLayout {
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    text: modelData
                    color: comboDelegateItem.isSelected ? Theme.dropdownItemSelectedText : Theme.dropdownText
                    font.pixelSize: 12
                    font.weight: comboDelegateItem.isSelected ? Font.DemiBold : Font.Normal
                    elide: Text.ElideRight
                    verticalAlignment: Text.AlignVCenter
                }

                UiIcon {
                    visible: comboDelegateItem.isSelected
                    name: "check"
                    color: Theme.dropdownItemSelectedText
                    size: 12
                }
            }

            background: Rectangle {
                radius: 6
                color: comboDelegateItem.isSelected
                    ? Theme.dropdownItemSelectedBg
                    : ((comboDelegateItem.hovered || comboDelegateItem.highlighted) ? Theme.dropdownItemHoverBg : "transparent")
            }
        }

        popup: Popup {
            y: comboRoot.height + 4
            width: Math.max(comboRoot.width, comboRoot.popupMinWidth)
            implicitHeight: contentItem.implicitHeight + 8
            padding: 4

            function updatePopupX() {
                var pw = Math.max(comboRoot.width, comboRoot.popupMinWidth)
                var shiftLeft = false
                var overlay = comboRoot.Overlay.overlay
                if (overlay) {
                    var posInOverlay = comboRoot.mapToItem(overlay, 0, 0)
                    if (posInOverlay.x + pw > overlay.width) {
                        shiftLeft = true
                    }
                }
                if (!shiftLeft && typeof gridDetailRoot !== "undefined" && gridDetailRoot) {
                    var posInPanel = comboRoot.mapToItem(gridDetailRoot, 0, 0)
                    if (posInPanel.x + pw > gridDetailRoot.width) {
                        shiftLeft = true
                    }
                }
                x = shiftLeft ? (comboRoot.width - pw) : 0
            }

            onAboutToShow: updatePopupX()

            enter: Transition {
                NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: 120; easing.type: Easing.OutQuad }
                NumberAnimation { property: "y"; from: comboRoot.height; to: comboRoot.height + 4; duration: 120; easing.type: Easing.OutQuad }
            }
            exit: Transition {
                NumberAnimation { property: "opacity"; from: 1.0; to: 0.0; duration: 80 }
            }

            contentItem: ListView {
                clip: true
                implicitHeight: contentHeight
                model: comboRoot.popup.visible ? comboRoot.delegateModel : null
                currentIndex: comboRoot.highlightedIndex
                interactive: false
            }

            background: Item {
                Rectangle {
                    id: comboPopupBgRect
                    anchors.fill: parent
                    color: Theme.dropdownPopupBg
                    border.color: Theme.dropdownPopupBorder
                    border.width: 1
                    radius: 10
                    visible: false
                }

                MultiEffect {
                    source: comboPopupBgRect
                    anchors.fill: comboPopupBgRect
                    shadowEnabled: true
                    shadowHorizontalOffset: 0
                    shadowVerticalOffset: 4
                    blurMax: 32
                    shadowBlur: 0.375
                    shadowColor: Theme.dropdownShadow
                }
            }
        }
    }

    component GridTierHeaderRow: RowLayout {
        id: tierHeaderRow
        property var tierData: ({})
        // true for the sticky (current) header: it sits on the selected-dashboard band, so the label
        // takes the accent (or Pack-Grid packColor) and the chips switch to bgCard like the active dashboard's chips
        property bool current: false
        readonly property string packColor: (current && tierData && tierData.itemKind === "pack" && tierData.pack && tierData.pack.packColor)
            ? String(tierData.pack.packColor)
            : ""

        anchors.fill: parent
        anchors.leftMargin: gridDetailRoot.mLeftPad
        anchors.rightMargin: gridDetailRoot.mLeftPad
        spacing: 8

        Text {
            objectName: "detailTierGroupLabel"
            text: tierHeaderRow.tierData && (tierHeaderRow.tierData.tierLabel || tierHeaderRow.tierData.title)
                ? Theme.packDisplayName(String(tierHeaderRow.tierData.tierLabel || tierHeaderRow.tierData.title))
                : ""
            font.pixelSize: 16
            font.bold: true
            color: tierHeaderRow.current
                ? (tierHeaderRow.packColor ? Theme.packHeaderInk(tierHeaderRow.packColor) : Theme.accent)
                : Theme.textPrimary
            elide: Text.ElideRight
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: Math.ceil(implicitWidth)
            Layout.maximumWidth: Math.ceil(implicitWidth)
            Layout.alignment: Qt.AlignBaseline
        }

        Rectangle {
            id: tierChartCountChip
            objectName: "detailChartCountChip"
            radius: 10
            color: tierHeaderRow.packColor
                ? Theme.packSelectedVersionBg(tierHeaderRow.packColor)
                : (tierHeaderRow.current ? Theme.bgCard : Theme.bgButton)
            implicitWidth: tierChartCountText.implicitWidth + 16
            implicitHeight: tierChartCountText.implicitHeight + 4
            Layout.leftMargin: 2
            Layout.alignment: Qt.AlignVCenter

            Text {
                id: tierChartCountText
                objectName: "detailTierCountText"
                anchors.centerIn: parent
                anchors.verticalCenterOffset: -0.5
                text: {
                    var td = tierHeaderRow.tierData
                    var kind = (td && td.itemKind) ? String(td.itemKind) : "chart"
                    if (kind === "song" || kind === "pack") {
                        var sCnt = td && td.songCount !== undefined ? Number(td.songCount) : 0
                        return sCnt === 1 ? qsTr("%1 song").arg(sCnt) : qsTr("%1 songs").arg(sCnt)
                    }
                    var cnt = td && td.chartCount !== undefined ? td.chartCount : 0
                    return cnt === 1 ? qsTr("%1 chart").arg(cnt) : qsTr("%1 charts").arg(cnt)
                }
                font.pixelSize: 11
                font.weight: Font.DemiBold
                color: tierHeaderRow.packColor
                    ? Theme.packHeaderInk(tierHeaderRow.packColor)
                    : Theme.textSecondary
            }
        }

        Rectangle {
            id: detailB50CutPill
            objectName: "detailB50CutPill"
            readonly property string cutStr: (tierHeaderRow.tierData && tierHeaderRow.tierData.b50CutText)
                ? String(tierHeaderRow.tierData.b50CutText)
                : ""
            visible: cutStr !== ""
            radius: 10
            color: tierHeaderRow.current ? Theme.bgCard : Theme.bgButton
            implicitWidth: detailB50CutRow.implicitWidth + 16
            implicitHeight: tierChartCountChip.implicitHeight
            Layout.fillWidth: false
            Layout.minimumWidth: visible ? implicitWidth : 0
            Layout.alignment: Qt.AlignVCenter

            Row {
                id: detailB50CutRow
                anchors.centerIn: parent
                spacing: 3

                UiIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "flag"
                    size: 11
                    color: Theme.textSecondary
                }

                Text {
                    id: detailB50CutLabel
                    objectName: "detailB50CutText"
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.verticalCenterOffset: -0.5
                    text: detailB50CutPill.cutStr
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    color: Theme.textSecondary
                }
            }
        }

        Item { Layout.fillWidth: true }
    }

    Text {
        id: emptyGridText
        objectName: "emptyGridText"
        text: {
            var mode = (typeof statisticsHandler !== "undefined" && statisticsHandler && statisticsHandler.displayMode)
                ? String(statisticsHandler.displayMode)
                : ""
            if (mode === "pack") return qsTr("No packs found")
            if (mode === "song") return qsTr("No songs found")
            return qsTr("No charts found")
        }
        anchors.horizontalCenter: parent.horizontalCenter
        y: detailStickyCover.height + (parent.height - detailStickyCover.height - implicitHeight) / 2
        color: Theme.textLight
        font.pixelSize: 14
        z: 30
        visible: Boolean(typeof statisticsHandler !== "undefined" && statisticsHandler && statisticsHandler.gridChartCount === 0)
    }

    // Compute 3-phase interpolation state for detailStickyCover
    readonly property var stickyState: {
        var tiers = gridDetailRoot.gridTiers || []
        var dArr = (gridDetailRoot.tierMetrics && gridDetailRoot.tierMetrics.dPositions)
            ? gridDetailRoot.tierMetrics.dPositions
            : []
        var s = detailGridFlickable.contentY
        if (!gridDetailRoot.hasValidMetrics || tiers.length === 0 || dArr.length < 2) {
            return { visible: false, opacity: 0.0, translateY: 0.0, tierIndex: -1, tierData: ({}) }
        }

        var k = 0
        for (var i = 0; i < tiers.length; ++i) {
            if (s < dArr[i + 1]) {
                k = i
                break
            }
            if (i === tiers.length - 1) {
                k = i
            }
        }

        var dNext = dArr[k + 1]
        var hasNextTier = (k + 1 < tiers.length)
        var currentTier = tiers[k] || ({})

        if (!hasNextTier || s < dNext - 98) {
            // Pinned state
            return {
                visible: true,
                opacity: 1.0,
                translateY: 0.0,
                tierIndex: k,
                tierData: currentTier
            }
        } else if (s < dNext - 54) {
            // Phase 1: Outgoing Fade-Out over Last Row Song Title (44px)
            var tOut = Math.max(0.0, Math.min(1.0, (s - (dNext - 98)) / 44.0))
            return {
                visible: true,
                opacity: 1.0 - tOut,
                translateY: -22.0 * tOut,
                tierIndex: k,
                tierData: currentTier
            }
        } else if (s < dNext - 36) {
            // Phase 2: Blank Interval (공백 구간, 18px)
            return {
                visible: false,
                opacity: 0.0,
                translateY: 0.0,
                tierIndex: k,
                tierData: currentTier
            }
        } else {
            // Phase 3: Incoming Next Header Entry (36px)
            var tIn = Math.max(0.0, Math.min(1.0, (s - (dNext - 36)) / 36.0))
            var nextIdx = (k + 1 < tiers.length) ? (k + 1) : k
            var nextTier = tiers[nextIdx] || currentTier
            return {
                visible: true,
                opacity: tIn,
                translateY: 36.0 * (1.0 - tIn),
                tierIndex: nextIdx,
                tierData: nextTier
            }
        }
    }

    // 1. Top Sticky Cover Area (matches Left Panel header height for 1:1 viewport symmetry)
    Rectangle {
        id: detailStickyCover
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: Math.max(gridDetailRoot.mHeaderH, gridDetailRoot.topCoverHeight)
        topLeftRadius: 20
        topRightRadius: 20
        color: Theme.bgCard
        clip: true
        z: 20

        // Left Header: Overline (item count, or songs/charts sum in pack mode) + H1 group count with sort mode
        Column {
            id: coverHeaderCol
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.leftMargin: 24
            anchors.topMargin: 22
            spacing: 6

            function _formatHeaderCount(val) {
                var n = Math.max(0, Math.round(Number(val || 0)))
                return n.toString().replace(/\B(?=(\d{3})+(?!\d))/g, ",")
            }

            readonly property var _packHeaderTotals: {
                var tiers = gridDetailRoot.gridTiers
                if (!tiers || tiers.length === 0) return ({ songs: 0, charts: 0 })
                var firstKind = (tiers[0] && tiers[0].itemKind) ? String(tiers[0].itemKind) : ""
                if (firstKind === "chart" || firstKind === "song") return ({ songs: 0, charts: 0 })
                var songs = 0
                var charts = 0
                for (var i = 0; i < tiers.length; ++i) {
                    var t = tiers[i]
                    if (!t) continue
                    var rawSongs = (t.pack && t.pack.songCount !== undefined)
                        ? t.pack.songCount
                        : (t.songCount !== undefined ? t.songCount : 0)
                    var rawCharts = (t.chartCount !== undefined) ? t.chartCount : 0
                    songs += Math.max(0, Math.round(Number(rawSongs || 0)))
                    charts += Math.max(0, Math.round(Number(rawCharts || 0)))
                }
                return ({ songs: songs, charts: charts })
            }

            Text {
                id: coverOverlineText
                objectName: "coverOverlineText"
                text: {
                    var mode = (typeof statisticsHandler !== "undefined" && statisticsHandler && statisticsHandler.displayMode)
                        ? String(statisticsHandler.displayMode)
                        : ((gridDetailRoot.gridTiers && gridDetailRoot.gridTiers.length > 0 && gridDetailRoot.gridTiers[0].itemKind)
                            ? String(gridDetailRoot.gridTiers[0].itemKind)
                            : "chart")
                    if (mode === "pack") {
                        var totals = coverHeaderCol._packHeaderTotals
                        var sCnt = totals ? Number(totals.songs || 0) : 0
                        var cCnt = totals ? Number(totals.charts || 0) : 0
                        var songPart = (sCnt === 1 ? qsTr("%1 SONG") : qsTr("%1 SONGS")).arg(coverHeaderCol._formatHeaderCount(sCnt))
                        var chartPart = (cCnt === 1 ? qsTr("%1 CHART") : qsTr("%1 CHARTS")).arg(coverHeaderCol._formatHeaderCount(cCnt))
                        return songPart + " · " + chartPart
                    }
                    var cnt = (typeof statisticsHandler !== "undefined" && statisticsHandler && statisticsHandler.gridItemCount !== undefined)
                        ? Number(statisticsHandler.gridItemCount)
                        : 0
                    if (mode === "song") return (cnt === 1 ? qsTr("%1 SONG") : qsTr("%1 SONGS")).arg(cnt)
                    return (cnt === 1 ? qsTr("%1 CHART") : qsTr("%1 CHARTS")).arg(cnt)
                }
                font.pixelSize: 11
                font.weight: Font.DemiBold
                font.letterSpacing: 0.6
                color: Theme.textSecondary
            }

            Text {
                id: coverGroupCountText
                objectName: "coverGroupCountText"
                text: {
                    var groups = gridDetailRoot.gridTiers ? gridDetailRoot.gridTiers.length : 0
                    var dispMode = (typeof statisticsHandler !== "undefined" && statisticsHandler && statisticsHandler.displayMode)
                        ? String(statisticsHandler.displayMode)
                        : ((gridDetailRoot.gridTiers && gridDetailRoot.gridTiers.length > 0 && gridDetailRoot.gridTiers[0].itemKind)
                            ? String(gridDetailRoot.gridTiers[0].itemKind)
                            : "chart")
                    if (dispMode === "pack") {
                        return groups === 1 ? qsTr("%1 pack").arg(groups) : qsTr("%1 packs").arg(groups)
                    }
                    var mode = (typeof statisticsHandler !== "undefined" && statisticsHandler && statisticsHandler.sortMode)
                        ? String(statisticsHandler.sortMode)
                        : ""
                    var sortLabel = ""
                    switch (mode) {
                        case "level": sortLabel = qsTr("Level"); break
                        case "bp": sortLabel = "BP"; break
                        case "s_bp": sortLabel = qsTr("S-BP"); break
                        case "perceived_bp": sortLabel = qsTr("P-BP"); break
                        case "version": sortLabel = qsTr("Version"); break
                        case "score": sortLabel = qsTr("Score"); break
                        case "potential": sortLabel = qsTr("Potential"); break
                        case "recent_played": sortLabel = qsTr("Recent"); break
                        case "title": sortLabel = qsTr("Title"); break
                        default: sortLabel = ""; break
                    }
                    if (sortLabel)
                        return (groups === 1 ? qsTr("%1 %2 group") : qsTr("%1 %2 groups")).arg(groups).arg(sortLabel)
                    return groups === 1 ? qsTr("%1 group").arg(groups) : qsTr("%1 groups").arg(groups)
                }
                font.pixelSize: 22
                font.bold: true
                color: (typeof Theme.textTitle !== "undefined" ? Theme.textTitle : Theme.textPrimary)
            }
        }

        // Right Top corner, after the legend: Grid Size (− / +) steps the card size
        Row {
            id: zoomControlRow
            objectName: "gridZoomControl"
            anchors.right: parent.right
            anchors.rightMargin: 24
            anchors.verticalCenter: legendRow.verticalCenter
            spacing: gridDetailRoot.width < 880 ? 8 : 12

            Rectangle {
                width: 1
                height: 14
                color: Theme.borderDivider
                anchors.verticalCenter: parent.verticalCenter
            }

            Text {
                text: qsTr("Grid Size")
                font.pixelSize: 11
                color: Theme.textSecondary
                anchors.verticalCenter: parent.verticalCenter
            }

            Row {
                spacing: 2
                anchors.verticalCenter: parent.verticalCenter

                Repeater {
                    model: [ { zoomIn: false }, { zoomIn: true } ]
                    Rectangle {
                        id: zoomBtn
                        required property var modelData
                        objectName: modelData.zoomIn ? "gridZoomInButton" : "gridZoomOutButton"
                        readonly property bool btnEnabled: modelData.zoomIn ? gridDetailRoot.canZoomIn : gridDetailRoot.canZoomOut
                        width: 18
                        height: 18
                        radius: 5
                        color: (zoomBtnMouse.containsMouse && btnEnabled) ? Theme.dropdownFieldBgHover : Theme.dropdownFieldBg
                        border.width: 1
                        border.color: Theme.dropdownFieldBorder
                        opacity: btnEnabled ? 1.0 : 0.4

                        // Glyph drawn with bars instead of text so it sits exactly on the button's center.
                        Rectangle {
                            anchors.centerIn: parent
                            width: 8
                            height: 2
                            radius: 1
                            color: Theme.dropdownText
                        }
                        Rectangle {
                            visible: zoomBtn.modelData.zoomIn
                            anchors.centerIn: parent
                            width: 2
                            height: 8
                            radius: 1
                            color: Theme.dropdownText
                        }

                        MouseArea {
                            id: zoomBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: zoomBtn.btnEnabled
                            cursorShape: Qt.PointingHandCursor
                            onClicked: zoomBtn.modelData.zoomIn ? gridDetailRoot.zoomInRequested() : gridDetailRoot.zoomOutRequested()
                        }
                    }
                }
            }
        }

        // Right Top Row: Dynamic Legend (Clear or Grade mode)
        Row {
            id: legendRow
            anchors.right: zoomControlRow.left
            anchors.top: parent.top
            anchors.rightMargin: zoomControlRow.spacing
            anchors.topMargin: 22
            spacing: gridDetailRoot.width < 880 ? 10 : 14

            Repeater {
                model: gridDetailRoot.legendItems

                Row {
                    spacing: 6
                    anchors.verticalCenter: parent.verticalCenter

                    Rectangle {
                        width: 18
                        height: 10
                        radius: 3
                        color: modelData.bg
                        border.width: modelData.borderColor ? 1 : 0
                        border.color: modelData.borderColor || "transparent"
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    Text {
                        text: modelData.label
                        font.pixelSize: 11
                        color: Theme.textSecondary
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
            }
        }

        // Right Bottom Row: Options (Show · Bar · In group + sort direction button)
        Row {
            id: optionsRow
            anchors.right: parent.right
            anchors.rightMargin: 24
            anchors.top: legendRow.bottom
            anchors.topMargin: 12
            height: 30
            spacing: 8

            Text {
                text: qsTr("Show")
                font.pixelSize: 11
                color: Theme.textSecondary
                anchors.verticalCenter: parent.verticalCenter
            }

            GridHeaderCombo {
                id: showOptionCombo
                objectName: "gridShowOptionCombo"
                anchors.verticalCenter: parent.verticalCenter
                optionLabels: [qsTr("Score"), qsTr("Percent"), qsTr("Percent + PM detail")]
                optionValues: ["score", "percent", "percent_pm"]
                selectedValue: gridDetailRoot.currentScoreDisplayOption
                onOptionSelected: function(val) {
                    gridDetailRoot._fallbackScoreDisplayOption = val
                    if (typeof statisticsHandler !== "undefined" && statisticsHandler && typeof statisticsHandler.setGridScoreDisplayOption === "function") {
                        statisticsHandler.setGridScoreDisplayOption(val)
                    }
                }
            }

            Item {
                width: 9
                height: 30
                anchors.verticalCenter: parent.verticalCenter
                Rectangle {
                    anchors.centerIn: parent
                    width: 1
                    height: 18
                    color: Theme.borderDivider
                }
            }

            Text {
                text: qsTr("Bar")
                font.pixelSize: 11
                color: Theme.textSecondary
                anchors.verticalCenter: parent.verticalCenter
            }

            GridHeaderCombo {
                id: barModeCombo
                objectName: "gridBarModeCombo"
                anchors.verticalCenter: parent.verticalCenter
                optionLabels: [qsTr("Clear"), qsTr("Grade")]
                optionValues: ["clear", "grade"]
                selectedValue: gridDetailRoot.currentBarMode
                onOptionSelected: function(val) {
                    gridDetailRoot._fallbackBarMode = val
                    if (typeof statisticsHandler !== "undefined" && statisticsHandler && typeof statisticsHandler.setGridBarMode === "function") {
                        statisticsHandler.setGridBarMode(val)
                    }
                }
            }

            Item {
                width: 9
                height: 30
                anchors.verticalCenter: parent.verticalCenter
                Rectangle {
                    anchors.centerIn: parent
                    width: 1
                    height: 18
                    color: Theme.borderDivider
                }
            }

            Text {
                text: qsTr("In group")
                font.pixelSize: 11
                color: Theme.textSecondary
                anchors.verticalCenter: parent.verticalCenter
            }

            GridHeaderCombo {
                id: innerSortCombo
                objectName: "gridInnerSortCombo"
                anchors.verticalCenter: parent.verticalCenter
                optionLabels: gridDetailRoot.currentInnerSortLabels
                optionValues: gridDetailRoot.currentInnerSortValues
                selectedValue: gridDetailRoot.currentInnerSortMode
                showDirectionToggle: true
                sortAscending: gridDetailRoot.currentInnerSortAscending
                onOptionSelected: function(val) {
                    if (val === gridDetailRoot.currentInnerSortMode) return
                    var apply = function() {
                        gridDetailRoot._fallbackInnerSortMode = val
                        if (typeof statisticsHandler !== "undefined" && statisticsHandler && typeof statisticsHandler.setGridInnerSortMode === "function") {
                            statisticsHandler.setGridInnerSortMode(val)
                        }
                    }
                    if (gridDetailRoot.requestChange) gridDetailRoot.requestChange(apply)
                    else apply()
                }
                onDirectionToggled: {
                    var nextAsc = !gridDetailRoot.currentInnerSortAscending
                    var apply = function() {
                        gridDetailRoot._fallbackInnerSortAscending = nextAsc
                        if (typeof statisticsHandler !== "undefined" && statisticsHandler && typeof statisticsHandler.setGridInnerSortAscending === "function") {
                            statisticsHandler.setGridInnerSortAscending(nextAsc)
                        }
                    }
                    if (gridDetailRoot.requestChange) gridDetailRoot.requestChange(apply)
                    else apply()
                }
            }
        }

        Item {
            id: stickyHeaderSlot
            objectName: "stickyHeaderSlot"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: gridDetailRoot.mHeaderH
            opacity: gridDetailRoot.stickyState.opacity
            visible: (gridDetailRoot.stickyState.opacity > 0.001) && !Boolean(typeof statisticsHandler !== "undefined" && statisticsHandler && statisticsHandler.gridChartCount === 0)

            readonly property int stickyIdx: (gridDetailRoot.stickyState.tierIndex !== undefined)
                ? gridDetailRoot.stickyState.tierIndex
                : -1
            readonly property var stickyTierData: (stickyIdx >= 0 && gridDetailRoot.gridTiers && stickyIdx < gridDetailRoot.gridTiers.length)
                ? gridDetailRoot.gridTiers[stickyIdx]
                : ({})
            readonly property string stickyPackColor: (stickyTierData && stickyTierData.itemKind === "pack" && stickyTierData.pack && stickyTierData.pack.packColor)
                ? String(stickyTierData.pack.packColor)
                : ""
            readonly property color stickyTintColor: stickyPackColor
                ? Theme.packHeaderTint(stickyPackColor)
                : Theme.bgSelected
            readonly property color stickyLineColor: stickyPackColor
                ? Theme.packHeaderLine(stickyPackColor)
                : Theme.accent

            transform: Translate {
                y: gridDetailRoot.stickyState.translateY
            }

            // Selected-dashboard band behind the sticky header; the 2px divider below is its bottom edge.
            // It reaches 24px above the header and fades out upward so the tint has no hard top edge.
            Rectangle {
                objectName: "stickyHeaderBand"
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: parent.height + 24
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Theme.alpha(stickyHeaderSlot.stickyTintColor, 0.0) }
                    GradientStop { position: 0.6; color: stickyHeaderSlot.stickyTintColor }
                    GradientStop { position: 1.0; color: stickyHeaderSlot.stickyTintColor }
                }
            }

            GridTierHeaderRow {
                current: true
                tierData: stickyHeaderSlot.stickyTierData
            }

            // Bottom 2px Divider aligned 1:1 with Left ListView top 2px divider (D_k)
            Rectangle {
                objectName: "stickyHeaderDivider"
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: 2
                color: stickyHeaderSlot.stickyLineColor
            }
        }
    }

    // 2. Main Scrollable Grid Area (exact same top y and height as Left StatisticsGridListView)
    GridSyncedFlickable {
        id: detailGridFlickable
        objectName: "detailGridFlickable"
        anchors.top: detailStickyCover.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        contentHeight: {
            var tiers = gridDetailRoot.gridTiers || []
            var n = tiers.length
            var dArr = (gridDetailRoot.tierMetrics && gridDetailRoot.tierMetrics.dPositions)
                ? gridDetailRoot.tierMetrics.dPositions
                : []
            var totalH = (gridDetailRoot.tierMetrics && gridDetailRoot.tierMetrics.totalContentHeight !== undefined)
                ? Number(gridDetailRoot.tierMetrics.totalContentHeight)
                : 0
            var lastD = (n > 0 && n - 1 < dArr.length) ? Number(dArr[n - 1]) : 0
            return Math.max(height, totalH, n > 0 ? (lastD + height) : 0)
        }
        snapPointsProvider: gridDetailRoot._computeSnapPoints
        sharedScrollY: gridDetailRoot.sharedScrollY
        syncEnabled: gridDetailRoot.visible && gridDetailRoot.hasValidMetrics
        onScrollSynced: function(newY) {
            gridDetailRoot.scrollSynced(newY)
        }

        Repeater {
            id: detailTierRepeater
            objectName: "detailTierRepeater"
            model: (gridDetailRoot.hasValidMetrics && gridDetailRoot.gridTiers) ? gridDetailRoot.gridTiers.length : 0

            delegate: Item {
                id: detailTierSection
                readonly property var tierData: (gridDetailRoot.gridTiers && index < gridDetailRoot.gridTiers.length)
                    ? gridDetailRoot.gridTiers[index]
                    : ({})
                readonly property var dArr: (gridDetailRoot.tierMetrics && gridDetailRoot.tierMetrics.dPositions)
                    ? gridDetailRoot.tierMetrics.dPositions
                    : []
                readonly property real dStart: (index < dArr.length) ? dArr[index] : 0
                readonly property real dEnd: (index + 1 < dArr.length) ? dArr[index + 1] : (dStart + gridDetailRoot.mMinSection)
                readonly property bool inViewport: index > 0
                    && (detailGridFlickable.contentY < dStart - gridDetailRoot.mHeaderH)
                    && (dStart - gridDetailRoot.mHeaderH <= detailGridFlickable.contentY + Math.max(400, detailGridFlickable.height) + 600)

                x: 0
                y: dStart
                width: detailGridFlickable.width
                height: Math.max(gridDetailRoot.mMinSectionSpan, dEnd - dStart)

                // Inline Tier Header (positioned at y: -36 so its bottom 2px divider sits at y: 0 == D_k;
                // for index > 0, hidden once it enters detailStickyCover at contentY >= dStart - 36)
                Item {
                    id: inlineTierHeader
                    x: 0
                    y: -gridDetailRoot.mHeaderH
                    width: parent.width
                    height: gridDetailRoot.mHeaderH
                    visible: detailTierSection.inViewport

                    // Header content is only instantiated for tiers whose inline header is near the viewport
                    Loader {
                        anchors.fill: parent
                        active: detailTierSection.inViewport
                        sourceComponent: Component {
                            Item {
                                GridTierHeaderRow {
                                    tierData: detailTierSection.tierData
                                }

                                Rectangle {
                                    anchors.bottom: parent.bottom
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    height: 2
                                    color: Theme.borderDivider
                                }
                            }
                        }
                    }
                }
            }
        }

        // Pool of cards (see "Pool of cards" above). A card's x/y follow from its chart's index inside its tier and the
        // column count (same coordinates as Grid: x = leftPad + c*(cardW+colSpacing), y = dStart + topPad + r*(cardH+rowSpacing)).
        // An Instantiator, not a Repeater: each card sets its own parent (null while outside the window), and a
        // Repeater would try to stack a new card after a parked one ("stackAfter ... must be a sibling").
        Instantiator {
            id: detailCardPool
            objectName: "detailCardPool"
            model: slotListModel

            // Zoom: the card keeps its 112x176 layout and is uniformly scaled (vector re-render, no bitmap),
            // so text wrapping, badges and bars keep exact proportions at every size.
            delegate: GridChartCard {
                id: gridChartCardDelegate
                // A removed card (slot trim) sees index -1 before it is destroyed.
                readonly property int slotChart: {
                    var g = index >= 0 ? gridDetailRoot.slotG[index] : undefined
                    return g === undefined ? -1 : g
                }
                readonly property bool hasChart: slotChart >= 0 && slotChart < gridDetailRoot._flat.charts.length
                readonly property int chartIndexInTier: hasChart ? gridDetailRoot._flat.idx[slotChart] : 0
                readonly property int tierOfChart: hasChart ? gridDetailRoot._flat.tier[slotChart] : 0
                readonly property int colOfChart: chartIndexInTier % gridDetailRoot.mColumns
                readonly property int rowOfChart: Math.floor(chartIndexInTier / gridDetailRoot.mColumns)
                x: hasChart ? gridDetailRoot.mLeftPad + Math.round(colOfChart * (gridDetailRoot.mCardW + gridDetailRoot.mColSpacing)) : 0
                y: hasChart ? Math.round(Number(gridDetailRoot.tierMetrics.dPositions[tierOfChart]) + gridDetailRoot.mTopPad + rowOfChart * (gridDetailRoot.mCardH + gridDetailRoot.mRowSpacing)) : 0
                transformOrigin: Item.TopLeft
                scale: gridDetailRoot.mScale
                // A card outside the window leaves the item tree (parent null) instead of only hiding: Qt walks
                // every descendant, hidden or not, on each size change above it (transformChanged), so ~100
                // hidden cards doubled the cost of a window resize step. Coming back only rebuilds its nodes.
                readonly property bool placed: hasChart && gridDetailRoot.hasValidMetrics && slotChart >= gridDetailRoot._keepG0 && slotChart <= gridDetailRoot._keepG1
                visible: placed
                onPlacedChanged: parent = placed ? detailGridFlickable.contentItem : null
                Component.onCompleted: parent = placed ? detailGridFlickable.contentItem : null
                chartData: hasChart ? gridDetailRoot._flat.charts[slotChart] : null
                barMode: gridDetailRoot.currentBarMode
                thumbnailVersion: gridDetailRoot.currentThumbnailVersion
                deferThumbnail: gridDetailRoot._deferThumbnails
                favOverrides: gridDetailRoot.favOverrides
                favVersion: gridDetailRoot.favVersion
                forcedHover: Boolean(
                    hasChart
                    && gridDetailRoot.highlightSongDbId >= 0
                    && chartData
                    && gridChartCardDelegate.songDbId === gridDetailRoot.highlightSongDbId
                    && (gridDetailRoot.highlightDifficulty < 0 || Number(chartData.difficulty) === gridDetailRoot.highlightDifficulty)
                )
                onHoverObserved: function(scenePos) {
                    gridDetailRoot.cardHoverObserved(scenePos)
                }
                onCardClicked: function(songDbId, difficulty) {
                    if (typeof statisticsHandler !== "undefined" && statisticsHandler) {
                        statisticsHandler.selectGridChart(songDbId, difficulty)
                    }
                }
            }
        }
    }

    Basic.ScrollBar {
        id: detailVerticalBar
        objectName: "detailVerticalBar"
        z: 10
        anchors.top: detailGridFlickable.top
        anchors.bottom: detailGridFlickable.bottom
        anchors.right: parent.right
        anchors.rightMargin: 4
        width: 10

        policy: ScrollBar.AlwaysOn
        size: detailGridFlickable.contentHeight > 0 ? detailGridFlickable.visibleArea.heightRatio : 1

        Binding {
            target: detailVerticalBar
            property: "position"
            value: detailGridFlickable.contentHeight > 0 ? detailGridFlickable.visibleArea.yPosition : 0
            when: !detailVerticalBar.pressed
        }

        onPositionChanged: {
            if (pressed && detailGridFlickable.contentHeight > 0) {
                detailGridFlickable.cancelAnimations()
                detailGridFlickable.contentY = Math.max(
                    0,
                    Math.min(
                        Math.max(0, detailGridFlickable.contentHeight - detailGridFlickable.height),
                        position * detailGridFlickable.contentHeight
                    )
                )
            }
        }

        property bool showScrollbar: detailGridFlickable.moving || detailHideTimer.running || detailVerticalBar.hovered || detailVerticalBar.pressed
        hoverEnabled: true
        active: true

        Timer { id: detailHideTimer; interval: 1000 }
        Connections {
            target: detailGridFlickable
            function onContentYChanged() {
                detailHideTimer.restart()
            }
        }
        onPressedChanged: {
            if (pressed) {
                detailGridFlickable.cancelAnimations()
            } else if (!detailGridFlickable.moving) {
                detailHideTimer.restart()
            }
        }

        opacity: showScrollbar ? 1.0 : 0.0
        Behavior on opacity { NumberAnimation { duration: 200 } }

        background: Rectangle { color: "transparent" }
        contentItem: Rectangle {
            implicitWidth: 6; implicitHeight: 100; radius: 3
            color: Theme.scrollbar
            opacity: detailVerticalBar.pressed ? 1.0 : (detailVerticalBar.hovered ? 1.0 : 0.6)
        }
    }
}
