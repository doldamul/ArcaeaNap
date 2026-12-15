import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Controls.Basic as Basic
import QtQuick.Window
import QtQuick.Effects
import "diffLineMarkup.js" as DiffLineMarkup

Item {
    id: statsRoot
    objectName: "statisticsRoot"
    // Unshadowed handle to this root: inside StatisticsSongDetailView / StatisticsPackDashboardView instances,
    // the name `statsRoot` resolves to their own `statsRoot` property (null), not to this id.
    readonly property Item statisticsRootItem: statsRoot
    // Fonts of the List song rows' difficulty line (separator / level, 11 or 13 px): the compact line
    // places its flag badges from these widths (FontMetrics.advanceWidth equals Text.implicitWidth).
    FontMetrics { id: diffLineSepFm11; font.pixelSize: 11 }
    FontMetrics { id: diffLineSepFm13; font.pixelSize: 13 }
    FontMetrics { id: diffLineLevelFm11; font.pixelSize: 11; font.bold: true }
    FontMetrics { id: diffLineLevelFm13; font.pixelSize: 13; font.bold: true }
    anchors.fill: parent
    // At DPR 1.25/1.75 an integer logical edge can land exactly on a half device pixel
    // (766 * 1.25 = 957.5). The window and a crossfade snapshot round such a clip
    // (scissor) edge from different matrices and may disagree by 1px, so clipped
    // thumbnails jumped when the snapshot was removed. A 1/64 px bias keeps every
    // edge off the .5 tie; snapshots map through this transform, so they follow it.
    transform: Translate { x: 1 / 64; y: 1 / 64 }

    // Perf timeline mark (tools/perf); perfTrace is null outside perf runs.
    function _pm(name) {
        if (typeof perfTrace !== "undefined" && perfTrace) perfTrace.mark(name)
    }

    function parseValidSongDbId(v) {
        if (v === undefined || v === null || typeof v === "boolean") return -1
        if (String(v).trim() === "") return -1
        var n = Number(v)
        return (isFinite(n) && n >= 0) ? n : -1
    }

    // [수정] 반응형 기준점 세분화
    // 1. 완전 모바일 모드 진입 시점 (StackView 전환)
    property bool isNarrow: width < 850
    
    // 2. [신규 요청] 데스크탑 모드이지만, 우측 패널의 난이도 카드 4개가 비좁아지는 중간 시점
    // 이 때는 스플릿 뷰를 유지하되 난이도 패널만 SwipeView로 보여줍니다.
    property bool isDiffCramped: width < 1250

    // Data from statisticsHandler
    property int thumbnailVersion: statsHandler ? statsHandler.thumbnailVersion : (statisticsHandler ? statisticsHandler.thumbnailVersion : 0)
    readonly property bool isGridMode: Boolean(statisticsHandler && statisticsHandler.viewStyle === "grid")
    readonly property bool usesGridSortList: isGridMode && Boolean(statisticsHandler && statisticsHandler.displayMode !== "pack")
    property bool gridViewsLoaded: false
    Item {
        id: parkedViewsHost
        objectName: "parkedViewsHost"
        visible: false
        width: 0
        height: 0
    }
    readonly property Item parkedViewsHostRef: parkedViewsHost
    property Item detailStackRef: null
    property bool _suppressResizeHold: false
    property Item listWrapperRef: null
    // Song/Chart list snapshot crossfade (ViewTransitionController inside listWrapper)
    property Item listTransitionRef: null
    // Display-mode switch snapshot crossfade over the whole content row (list pane + detail pane).
    property Item pageTransitionRef: null
    // Detail-pane snapshot crossfade (ViewTransitionController inside detailPageComponent).
    property Item detailTransitionRef: null
    // listScrollConnections (inside mainContentComponent): placement after a transition applied its actions.
    property var listScrollRef: null
    // The row holding both panes (mainContentComponent); set from its onCompleted.
    property Item pageTransitionTarget: null
    // True while any controller runs its actions (kept for tests / perf probes; UI code uses the
    // per-pane flags below, which say which pane a snapshot actually covers).
    readonly property bool transitionApplying: Boolean(
        (listTransitionRef && listTransitionRef.applying) ||
        (pageTransitionRef && pageTransitionRef.applying) ||
        (detailTransitionRef && detailTransitionRef.applying))
    // Only the page snapshot covers the detail pane externally (kept for tests; see detailPaneCovered).
    readonly property bool pageTransitionApplying: Boolean(pageTransitionRef && pageTransitionRef.applying)
    // Pane coverage while a controller runs its actions. Code that touches a pane asks that pane's flag,
    // never a controller: under a covering snapshot the pane's own fades / deferred scrolls are skipped
    // (the snapshot already hides the change); otherwise they run normally.
    //   list pane   (left):  listTransition (list snapshot) and pageTransition (page snapshot) cover it
    //   detail pane (right): pageTransition and detailTransition cover it; listTransition does not
    //                        (pack open/close, sort, filter keep detail transitions running)
    readonly property bool listPaneCovered: Boolean(
        (listTransitionRef && listTransitionRef.applying) || (pageTransitionRef && pageTransitionRef.applying))
    readonly property bool detailPaneCovered: Boolean(
        (pageTransitionRef && pageTransitionRef.applying) || (detailTransitionRef && detailTransitionRef.applying))
    // True from request to release of any controller (a snapshot may be on screen).
    readonly property bool transitionActive: Boolean(
        (listTransitionRef && listTransitionRef.phase !== "idle") ||
        (pageTransitionRef && pageTransitionRef.phase !== "idle") ||
        (detailTransitionRef && detailTransitionRef.phase !== "idle"))
    // Pack list/detail items live inside mainContentComponent; set from listWrapper.onCompleted.
    property Item packListViewRef: null
    property Item packDetailStackRef: null
    property Item packHeaderCardRef: null

    // Page-level snapshot crossfade over the whole content row (list pane + detail pane).
    function requestPageChange(action) {
        if (!pageTransitionRef) {
            action()
            return
        }
        pageTransitionRef.request(function() {
            // List and detail snapshots must not survive over the new page content.
            if (listTransitionRef) listTransitionRef.flush()
            if (detailTransitionRef) detailTransitionRef.flush()
            action()
        })
    }

    // Detail-pane snapshot crossfade (in-group sort, grid group return, etc.).
    function requestDetailChange(action) {
        if (detailTransitionRef) detailTransitionRef.request(action)
        else action()
    }

    // Sort, filter and search changes go through here. In Grid mode (or when a filter/search may
    // update an open Pack Dashboard on the right pane), both panes change together so pageTransition
    // covers the whole row; otherwise listTransition covers only the left list pane.
    function requestListChange(action, affectDetail) {
        if (statsRoot.isGridMode || (affectDetail && statsRoot.isPackMode && statsRoot.isPackSelected)) {
            requestPageChange(action)
            return
        }
        if (listTransitionRef) listTransitionRef.request(action)
        else action()
    }

    // UI/perf entry point for display-mode switches (pack/song/chart). A real switch runs under the
    // page snapshot (left pane + detail pane keep their look until the new content is final).
    function switchDisplayMode(mode) {
        if (!statisticsHandler) return
        if (!pageTransitionRef) {
            statisticsHandler.setDisplayMode(mode)
            return
        }
        // Same mode while idle: nothing to switch. While a transition is capturing/fading the current
        // mode is about to change, so the click is queued (the last click wins).
        if (pageTransitionRef.phase === "idle" && mode === statisticsHandler.displayMode) return
        requestPageChange(function() {
            statisticsHandler.setDisplayMode(mode)
        })
    }

    // UI/perf entry point for List <-> Grid view-style switches. A real switch runs under the
    // page snapshot (left pane + detail pane keep their look until the new content is final).
    function switchViewStyle(style) {
        if (!statisticsHandler) return
        if (!pageTransitionRef) {
            statisticsHandler.setViewStyle(style)
            return
        }
        // Same style while idle: nothing to switch. While a transition is capturing/fading the current
        // style is about to change, so the click is queued (the last click wins).
        if (pageTransitionRef.phase === "idle" && style === statisticsHandler.viewStyle) return
        requestPageChange(function() {
            statisticsHandler.setViewStyle(style)
        })
    }

    // UI entry point for the pack pill (song detail header, Grid card).
    // - Pack Grid (GRID_VIEW): smooth-scroll to the target pack group.
    // - List Pack (PACK_SUB_SONG of the already-open pack): return to its dashboard via detailTransition.
    // - All other cases (mode switch, switching to a different pack, Pack Grid GRID_SUB_SONG): pageTransition.
    function selectPackByName(packName) {
        if (!statisticsHandler || !packName) return
        var needleLower = String(packName).toLowerCase()
        if (statisticsHandler.viewStyle === "grid" && statisticsHandler.displayMode === "pack" && statisticsHandler.isGridDetailView) {
            var tierIdx = _findPackTierIndex(packName)
            var glv = statsRoot.gridListViewItem
            if (tierIdx >= 0 && glv && typeof glv.scrollToGroup === "function") {
                var matchedPackName = _tierPackName(gridTiersData[tierIdx])
                if (matchedPackName && typeof statisticsHandler.setActiveGridPackName === "function") {
                    statisticsHandler.setActiveGridPackName(matchedPackName)
                }
                glv.scrollToGroup(tierIdx)
                return
            }
        }
        if (statisticsHandler.viewStyle !== "grid" && statisticsHandler.displayMode === "pack" && statsRoot.isPackSelected && !statisticsHandler.isPackDetailView) {
            var curPack = statsRoot.currentPackValue()
            if (curPack) {
                var samePack =
                    (curPack.name && String(curPack.name).toLowerCase() === needleLower) ||
                    (curPack.abbr && String(curPack.abbr).toLowerCase() === needleLower) ||
                    (curPack.id && String(curPack.id).toLowerCase() === needleLower)
                if (samePack) {
                    statisticsHandler.selectPackByName(packName)
                    return
                }
            }
        }
        requestPageChange(function() {
            statisticsHandler.selectPackByName(packName)
        })
    }

    // Pack header click (open) / selected-pack header click (close). Both panes change together,
    // so pageTransition (140ms OutQuad) keeps left list and right detail in sync.
    function openPack(packId) {
        statsRoot.savedPackContentY = packListViewRef.contentY
        requestPageChange(function() {
            if (statisticsHandler) {
                statisticsHandler.togglePackExpansion(packId)
            }
            if (Boolean(statsRoot.isNarrow)) {
                mobileStack.push(detailPageComponent)
            }
        })
    }
    function closePack() {
        if (statisticsHandler) {
            requestPageChange(function() {
                // Read when the action runs: an openPack queued in the same capture may have changed it.
                var currentPackId = packHeaderCardRef.pItem ? packHeaderCardRef.pItem.id : null
                if (currentPackId) {
                    packListViewRef.contentY = packHeaderCardRef.getAnchoredPackContentY(currentPackId)
                }
                statisticsHandler.clearPackSelection()
            })
        }
    }

    // External data refresh (score fetch, DB rebuild, language change): crossfade when Statistics
    // is the active tab, apply immediately when hidden on another tab.
    function refreshDataWithTransition() {
        if (!statisticsHandler) return
        var isActiveTab = (!appWindow || appWindow.currentTab === undefined || appWindow.currentTab === 2)
        if (isActiveTab && pageTransitionRef) {
            requestPageChange(function() {
                statisticsHandler.refreshData()
            })
        } else {
            statisticsHandler.refreshData()
        }
    }

    // Perf scenarios drive the same path as the UI: calls = [[slotName, [args...]], ...]
    function requestHandlerCalls(calls) {
        var affectDetail = false
        for (var j = 0; j < calls.length; j++) {
            var fn = calls[j][0]
            if (fn === "setSearchText" || fn === "toggleFavoriteFilter" || fn === "setFilter") {
                affectDetail = true
                break
            }
        }
        requestListChange(function() {
            for (var i = 0; i < calls.length; i++) {
                statisticsHandler[calls[i][0]].apply(statisticsHandler, calls[i][1])
            }
        }, affectDetail)
    }
    // Idle background prewarm entry point (called by main.qml after 3rd-stage Analyze prewarm).
    // Loaders use asynchronous: !isGridMode so background prewarm builds parked Grid views off the
    // critical path while an immediate user click finishes synchronously.
    function prewarmGridViews() {
        if (!gridViewsLoaded) {
            gridViewsLoaded = true
        }
    }

    readonly property var gridListViewItem: (typeof gridListViewLoader !== "undefined" && gridListViewLoader) ? gridListViewLoader.item : null
    onIsGridModeChanged: {
        if (isGridMode && !gridViewsLoaded) {
            gridViewsLoaded = true
        }
        if (isGridMode) {
            if (detailStackRef && detailStackRef.width > 100 && Math.abs(detailPanelWidth - detailStackRef.width) > 0.5) {
                _suppressResizeHold = true
                detailPanelWidth = detailStackRef.width
                _suppressResizeHold = false
            }
        } else {
            gridResizeHold = false
            gridResizeHoldTimer.stop()
            statsRoot._activeScrollTarget = null
            statsRoot.clearGridHighlight()
        }
    }
    // Pack List only: Pack-Grid (pack + grid view) uses the Grid views instead of the pack list/dashboard.
    readonly property bool isPackMode: Boolean(statisticsHandler && statisticsHandler.displayMode === "pack" && statisticsHandler.viewStyle !== "grid")
    readonly property bool isPackDashboardTarget: isPackMode && Boolean(statisticsHandler.isPackDetailView)
    property real syncGridScrollY: 0
    property string lastGridKind: ""
    // Pack-Grid items: P5-B 56px 2-row band + uniformly spaced body (4 sections, 12px gaps) = 282
    // for both Title sort (compactBand hides right representative) and other sorts. Chart/Song group dashboards stay 206.
    readonly property bool isPackGridView: Boolean(statisticsHandler && statisticsHandler.displayMode === "pack" && statisticsHandler.viewStyle === "grid")
    readonly property real gridDashboardHeight: isPackGridView ? 282 : 206
    onGridDashboardHeightChanged: {
        statsRoot._lastGridColumns = -1
        statsRoot.refreshGridData()
    }
    property real gridTopCoverHeight: 140
    property real detailPanelWidth: Math.max(480, width - 490)
    property var gridTiersData: []
    property int _lastGridTiersRevision: -1
    property int _lastGridColumns: -1
    // A resize that changes the Grid column count re-partitions every card row. While the panel keeps
    // resizing, the card pool rebinds (and grows) only the rows in view; the off-screen buffer rows follow
    // once the width has been still for a moment. Raised before gridLayoutMetrics changes, so the pool
    // sees the hold before it sees the new table.
    property bool gridResizeHold: false
    Timer {
        id: gridResizeHoldTimer
        interval: 250
        onTriggered: statsRoot.gridResizeHold = false
    }
    property int _appliedGridScrollReqId: 0
    property var _activeScrollTarget: null
    property bool _applyingGridScrollTarget: false
    // Grid zoom: the card size is one of a few fixed steps chosen with Size [- | +] (GridChartCard keeps its
    // 112x176 layout and is uniformly scaled). Resizing the window never changes the card size or the gap:
    // the panel width only decides the column count, and rows stay left-aligned.
    readonly property real gridBaseCardW: 112
    readonly property real gridBaseCardH: 176
    readonly property real gridBaseColSpacing: 12   // gap at scale 1.0 (scaled with the card, whole pixels)
    readonly property real gridBaseRowSpacing: 14
    // 0.85x .. 1.3x in even steps; default is index 3 (132px, 4th step).
    readonly property var gridCardWidthSteps: [95.2, 108, 120.4, 132, 145.6]
    readonly property int gridDefaultZoomStep: 3
    function _nearestGridZoomStep(w) {
        var best = gridDefaultZoomStep
        var bestD = Infinity
        for (var i = 0; i < gridCardWidthSteps.length; ++i) {
            var d = Math.abs(gridCardWidthSteps[i] - Number(w))
            if (d < bestD) { bestD = d; best = i }
        }
        return best
    }
    // Restored from settings in Component.onCompleted (the step table is not ready during property init).
    property int gridZoomStep: gridDefaultZoomStep
    property real _lastGridScale: -1
    readonly property bool canGridZoomIn: gridZoomStep < gridCardWidthSteps.length - 1
    readonly property bool canGridZoomOut: gridZoomStep > 0

    function _setGridZoomStep(step) {
        var v = Math.max(0, Math.min(gridCardWidthSteps.length - 1, step))
        if (v === gridZoomStep) return
        var applyZoom = function() {
            gridZoomStep = v
            if (settingsHandler && typeof settingsHandler.setGridCardWidth === "function") {
                settingsHandler.setGridCardWidth(gridCardWidthSteps[v])
            }
            refreshGridData()
        }
        if (statsRoot.isGridMode && pageTransitionRef) {
            requestPageChange(applyZoom)
        } else {
            applyZoom()
        }
    }
    function gridZoomIn() { _setGridZoomStep(gridZoomStep + 1) }
    function gridZoomOut() { _setGridZoomStep(gridZoomStep - 1) }

    property var gridLayoutMetrics: ({
        columns: 4,
        scale: 1,
        dPositions: [0],
        totalContentHeight: 230,
        cardW: 112,
        cardH: 176,
        colSpacing: 12,
        rowSpacing: 14,
        topPad: 14,
        leftPad: 16,
        tailGap: 18,
        headerH: 36,
        minSection: 230
    })

    readonly property int activeGridGroupIndex: {
        if (!isGridMode || !gridTiersData || gridTiersData.length === 0) return -1
        var glv = gridListViewItem
        if (glv && glv.activeGroupIndex !== undefined && glv.tierCount === gridTiersData.length) {
            return Math.max(0, Math.min(gridTiersData.length - 1, Number(glv.activeGroupIndex)))
        }
        var dArr = (gridLayoutMetrics && gridLayoutMetrics.dPositions) ? gridLayoutMetrics.dPositions : []
        var maxK = Math.min(gridTiersData.length - 1, dArr.length - 1)
        if (maxK < 0) return 0
        var y = syncGridScrollY
        var k = 0
        for (var i = 0; i <= maxK; ++i) {
            if (Number(dArr[i]) <= y + 0.5) {
                k = i
            } else {
                break
            }
        }
        return k
    }

    readonly property string activeGridPackName: {
        if (!isPackGridView || !gridTiersData || activeGridGroupIndex < 0 || activeGridGroupIndex >= gridTiersData.length) {
            return ""
        }
        var t = gridTiersData[activeGridGroupIndex]
        if (t && t.pack && t.pack.name) return String(t.pack.name)
        if (t && t.title) return String(t.title)
        return ""
    }

    onActiveGridPackNameChanged: {
        if (isPackGridView && activeGridPackName !== "" && statisticsHandler && typeof statisticsHandler.setActiveGridPackName === "function") {
            statisticsHandler.setActiveGridPackName(activeGridPackName)
        }
    }

    function _tierPackName(td) {
        if (td && td.pack && td.pack.name) return String(td.pack.name)
        return (td && td.title) ? String(td.title) : ""
    }

    function _findPackTierIndex(packName) {
        var tiers = gridTiersData || []
        var needleLower = String(packName || "").toLowerCase()
        for (var i = 0; i < tiers.length; ++i) {
            var pName = _tierPackName(tiers[i])
            if (pName === packName || pName.toLowerCase() === needleLower) return i
        }
        return -1
    }

    // Finds a song's card in the current Grid layout: {tier, card, songDbId, difficulty, cardY} or null.
    // difficulty < 0 matches any card of the song; packName limits the search to that Pack-Grid group;
    // exact=false falls back to the song's first card when the wanted difficulty has no card.
    function locateGridCard(songDbId, difficulty, packName, exact) {
        var tiers = gridTiersData || []
        var m = gridLayoutMetrics
        var dArr = (m && m.dPositions) ? m.dPositions : []
        if (tiers.length === 0 || dArr.length !== tiers.length + 1) return null
        var sid = parseValidSongDbId(songDbId)
        if (sid < 0) return null
        var wantDiff = (difficulty !== undefined && difficulty !== null) ? Number(difficulty) : -1
        var onlyTier = packName ? _findPackTierIndex(packName) : -1
        if (packName && onlyTier < 0) return null
        var found = null
        var fallback = null
        for (var ti = (onlyTier >= 0 ? onlyTier : 0); ti < tiers.length; ++ti) {
            var charts = (tiers[ti] && tiers[ti].charts) ? tiers[ti].charts : []
            for (var ci = 0; ci < charts.length; ++ci) {
                var c = charts[ci]
                if (!c || parseValidSongDbId(c.songDbId) !== sid) continue
                if (!fallback) fallback = { tier: ti, card: ci, difficulty: Number(c.difficulty) }
                if (wantDiff < 0 || Number(c.difficulty) === wantDiff) {
                    found = { tier: ti, card: ci, difficulty: Number(c.difficulty) }
                    break
                }
            }
            if (found || onlyTier >= 0) break
        }
        var hit = found || (exact ? null : fallback)
        if (!hit) return null
        var cols = Math.max(1, Number(m.columns || 4))
        var pitch = Number(m.cardH || 176) + Number(m.rowSpacing || 14)
        hit.songDbId = sid
        hit.cardY = Number(dArr[hit.tier]) + Number(m.topPad || 14) + Math.floor(hit.card / cols) * pitch
        return hit
    }

    // ---- Selected-song highlight (hover look kept on one card until the pointer really moves onto a card) ----
    property int gridHighlightSongDbId: -1
    property int gridHighlightDifficulty: -1
    property var _gridHighlightCursor: null

    function setGridHighlight(songDbId, difficulty) {
        gridHighlightSongDbId = Number(songDbId)
        gridHighlightDifficulty = Number(difficulty)
        _gridHighlightCursor = tabCursorHover.hovered ? Qt.point(tabCursorHover.point.scenePosition.x, tabCursorHover.point.scenePosition.y) : null
    }

    function clearGridHighlight() {
        gridHighlightSongDbId = -1
        gridHighlightDifficulty = -1
        _gridHighlightCursor = null
    }

    // Highlight difficulty key: Chart-Grid cards are per difficulty, Song/Pack-Grid have one card per song.
    function _highlightDiffFor(loc) {
        return (statisticsHandler && statisticsHandler.displayMode === "chart") ? Number(loc.difficulty) : -1
    }

    function onGridCardHover(scenePos) {
        if (gridHighlightSongDbId < 0) return
        var c = _gridHighlightCursor
        if (c && Math.abs(scenePos.x - c.x) <= 0.5 && Math.abs(scenePos.y - c.y) <= 0.5) return
        clearGridHighlight()
    }

    HoverHandler {
        id: tabCursorHover
    }

    // ---- Grid song detail (GRID_SUB_SONG): keep the opened song's card in place behind the page ----
    readonly property bool gridSongDetailOpen: Boolean(isGridMode && statisticsHandler && !statisticsHandler.isGridDetailView && currentSong)
    // {songDbId, difficulty}: the card the detail page stands for (difficulty -1 outside Chart-Grid)
    property var gridTrackedCard: null
    // Real card viewport height reported by StatisticsGridDetailView (0 until it is laid out)
    property real gridViewportHeight: 0
    onGridViewportHeightChanged: {
        if (gridTrackedCard) Qt.callLater(statsRoot.reconcileGridTrackedCard)
    }
    property bool _reconcileAfterCrossfade: false
    onIsDetailedViewCrossfadingChanged: {
        if (!isDetailedViewCrossfading && _reconcileAfterCrossfade) {
            _reconcileAfterCrossfade = false
            reconcileGridTrackedCard()
        }
    }

    // Read the handler directly: selectedItemChanged arrives before isGridDetailViewChanged updates the binding above.
    function _isGridSongDetailNow() {
        return Boolean(statisticsHandler && statisticsHandler.viewStyle === "grid" && !statisticsHandler.isGridDetailView && statisticsHandler.getSelectedItem())
    }

    function syncGridTrackedCard() {
        if (!_isGridSongDetailNow()) {
            gridTrackedCard = null
            return
        }
        var song = statisticsHandler.getSelectedItem()
        var sid = Number(song.songDbId)
        var isChart = statisticsHandler.displayMode === "chart"
        var diff = isChart ? Number(statisticsHandler.selectedDifficulty) : -1
        var t = gridTrackedCard
        if (!t || Number(t.songDbId) !== sid) {
            clearGridHighlight()
            gridTrackedCard = { songDbId: sid, difficulty: diff }
        } else if (isChart && Number(t.difficulty) !== diff) {
            // Difficulty changed inside the page: follow it only when that chart has a card.
            if (locateGridCard(sid, diff, "", true)) {
                gridTrackedCard = { songDbId: sid, difficulty: diff }
            }
        }
        reconcileGridTrackedCard()
    }

    // After any Grid recalculation: close the page if its card is gone, or scroll (instantly, hidden) so the card stays in view.
    function reconcileGridTrackedCard() {
        var t = gridTrackedCard
        if (!t || !_isGridSongDetailNow()) return
        var tiers = gridTiersData || []
        var m = gridLayoutMetrics
        if (!m || !m.dPositions || m.dPositions.length !== tiers.length + 1) return
        var loc = locateGridCard(Number(t.songDbId), Number(t.difficulty), "", true)
        if (!loc) {
            gridTrackedCard = null
            if (statsRoot.detailPaneCovered) {
                statisticsHandler.returnToGridView()
            } else {
                Qt.callLater(function() {
                    if (statsRoot._isGridSongDetailNow()) statisticsHandler.returnToGridView()
                })
            }
            return
        }
        var viewH = gridViewportHeight > 0 ? gridViewportHeight : Math.max(0, statsRoot.height - 150)
        var cardH = Number(m.cardH || 176)
        var y = syncGridScrollY
        if (loc.cardY >= y && loc.cardY + cardH <= y + viewH) return
        // The Grid stays visible while it fades out under the opening page: scroll once the fade is over.
        if (isDetailedViewCrossfading) {
            _reconcileAfterCrossfade = true
            return
        }
        var ny = computeGridScrollYForTarget({ kind: "song", songDbId: loc.songDbId, difficulty: loc.difficulty })
        if (ny < 0) return
        _activeScrollTarget = null
        _applyingGridScrollTarget = true
        syncGridScrollY = ny
        _applyingGridScrollTarget = false
    }

    function onGridBackRequested() {
        var t = gridTrackedCard
        var loc = t ? locateGridCard(Number(t.songDbId), Number(t.difficulty), "", true) : null
        if (loc) setGridHighlight(loc.songDbId, _highlightDiffFor(loc))
        gridTrackedCard = null
    }

    // A list-view group click is a deliberate move elsewhere: leave the detail page without a highlight,
    // and jump the Grid scroll position under the detail snapshot so nothing moves while fading.
    function onGridGroupActivated(index) {
        if (!_isGridSongDetailNow()) return
        gridTrackedCard = null
        var dArr = (gridLayoutMetrics && gridLayoutMetrics.dPositions) ? gridLayoutMetrics.dPositions : []
        var targetY = (index >= 0 && index < dArr.length) ? Number(dArr[index]) : -1
        requestDetailChange(function() {
            if (!statisticsHandler) return
            statisticsHandler.returnToGridView()
            if (targetY >= 0) {
                var tiers = gridTiersData || []
                var lastD = (tiers.length > 0 && dArr.length >= tiers.length) ? Number(dArr[tiers.length - 1]) : 0
                var totalH = (gridLayoutMetrics && gridLayoutMetrics.totalContentHeight !== undefined) ? Number(gridLayoutMetrics.totalContentHeight) : 0
                var viewH = Math.max(0, statsRoot.height - 150)
                var maxScrollY = (tiers.length > 0 && viewH > 0) ? Math.max(0, totalH - viewH, lastD) : Math.max(0, lastD)
                _activeScrollTarget = null
                _applyingGridScrollTarget = true
                statsRoot.syncGridScrollY = Math.max(0, Math.min(maxScrollY, targetY))
                _applyingGridScrollTarget = false
            }
        })
    }

    function computeGridScrollYForTarget(target) {
        if (!target || !statisticsHandler || statisticsHandler.viewStyle !== "grid") {
            return -1
        }
        var tiers = gridTiersData || []
        var m = gridLayoutMetrics
        var dArr = (m && m.dPositions) ? m.dPositions : []
        if (tiers.length === 0 || dArr.length !== tiers.length + 1) {
            return -1
        }
        var rawY = -1
        if (target.kind === "top") {
            rawY = 0
        } else if (target.kind === "pack") {
            var needle = String(target.packName || "")
            var needleLower = needle.toLowerCase()
            for (var i = 0; i < tiers.length; ++i) {
                var td = tiers[i]
                var pName = (td && td.pack && td.pack.name) ? String(td.pack.name) : ((td && td.title) ? String(td.title) : "")
                if (pName === needle || pName.toLowerCase() === needleLower) {
                    rawY = Number(dArr[i])
                    break
                }
            }
        } else if (target.kind === "song") {
            var wantDiff = (target.difficulty !== undefined && target.difficulty !== null) ? Number(target.difficulty) : -1
            var loc = locateGridCard(Number(target.songDbId), wantDiff, String(target.packName || ""), false)
            if (loc) {
                var cols = Math.max(1, Number(m.columns || 4))
                var row = Math.floor(loc.card / cols)
                var dStart = Number(dArr[loc.tier])
                var pitch = Number(m.cardH || 176) + Number(m.rowSpacing || 14)
                rawY = (row === 0) ? dStart : (dStart + row * pitch)
            } else if (target.packName) {
                // Song is not in that pack group: land on the group top like a pack target.
                var packTier = _findPackTierIndex(String(target.packName))
                if (packTier >= 0) rawY = Number(dArr[packTier])
            }
        }
        if (rawY < 0 || isNaN(rawY)) {
            return -1
        }
        var lastD = (tiers.length > 0 && dArr.length >= tiers.length) ? Number(dArr[tiers.length - 1]) : 0
        var totalH = (m && m.totalContentHeight !== undefined) ? Number(m.totalContentHeight) : 0
        var viewH = Math.max(0, statsRoot.height - 150)
        var maxScrollY = (tiers.length > 0 && viewH > 0) ? Math.max(0, totalH - viewH, lastD) : Math.max(0, lastD)
        return Math.max(0, Math.min(maxScrollY, rawY))
    }

    function applyPendingGridScrollTarget(forceReapply) {
        if (!statisticsHandler || statisticsHandler.viewStyle !== "grid") {
            return
        }
        var target = statisticsHandler.pendingGridScrollTarget
        if (!target || !target.reqId) {
            return
        }
        var reqId = Number(target.reqId)
        if (!forceReapply && reqId === statsRoot._appliedGridScrollReqId) {
            return
        }
        var tiers = gridTiersData || []
        var m = gridLayoutMetrics
        if (!m || !m.dPositions || m.dPositions.length !== tiers.length + 1) {
            return
        }
        var y = computeGridScrollYForTarget(target)
        var isNewReq = reqId !== statsRoot._appliedGridScrollReqId
        statsRoot._appliedGridScrollReqId = reqId
        if (isNewReq) {
            var hl = (target.kind === "song" && target.highlight)
                ? locateGridCard(Number(target.songDbId), Number(target.difficulty), String(target.packName || ""), false)
                : null
            if (hl) setGridHighlight(hl.songDbId, _highlightDiffFor(hl))
            else clearGridHighlight()
        }
        if (y < 0) {
            statsRoot._activeScrollTarget = null
            return
        }
        statsRoot._activeScrollTarget = target
        statsRoot._applyingGridScrollTarget = true
        statsRoot.syncGridScrollY = y
        statsRoot._applyingGridScrollTarget = false
    }

    function refreshGridData() {
        _refreshGridDataImpl()
        reconcileGridTrackedCard()
    }

    function _refreshGridDataImpl() {
        if (!statisticsHandler || statisticsHandler.viewStyle !== "grid") {
            return false
        }
        var topPad = 14
        var leftPad = 16
        var tailGap = 18
        var headerH = 36
        var minSection = statsRoot.gridDashboardHeight + 24
        var cardW = gridCardWidthSteps[Math.max(0, Math.min(gridCardWidthSteps.length - 1, gridZoomStep))]
        var scale = cardW / gridBaseCardW
        var cardH = gridBaseCardH * scale
        var colSpacing = Math.round(gridBaseColSpacing * scale)
        var rowSpacing = gridBaseRowSpacing * scale
        var availW = Math.max(cardW, detailPanelWidth - leftPad * 2)
        var cols = Math.max(1, Math.floor((availW + colSpacing) / (cardW + colSpacing)))
        var hasRev = (statisticsHandler.gridTiersRevision !== undefined && statisticsHandler.gridTiersRevision !== null)
        var rev = hasRev ? Number(statisticsHandler.gridTiersRevision) : -1
        if (hasRev && rev >= 0 && rev === _lastGridTiersRevision && cols === _lastGridColumns && Math.abs(scale - _lastGridScale) < 1e-4) {
            statsRoot.applyPendingGridScrollTarget(false)
            return false
        }
        var needFetchTiers = (!hasRev || rev !== _lastGridTiersRevision || _lastGridTiersRevision < 0)
        // Geometry-only change (zoom / resize): keep the viewport on the same group at the same relative offset.
        var anchorK = -1
        var anchorFrac = 0
        if (!needFetchTiers && !statsRoot._activeScrollTarget) {
            var oldD = (gridLayoutMetrics && gridLayoutMetrics.dPositions) ? gridLayoutMetrics.dPositions : []
            var oy = statsRoot.syncGridScrollY
            for (var ai = 0; ai + 1 < oldD.length; ++ai) {
                if (Number(oldD[ai]) <= oy + 0.5) anchorK = ai
                else break
            }
            if (anchorK >= 0) {
                var oSpan = Number(oldD[anchorK + 1]) - Number(oldD[anchorK])
                anchorFrac = oSpan > 0 ? Math.max(0, Math.min(1, (oy - Number(oldD[anchorK])) / oSpan)) : 0
            }
        }
        var tiers = needFetchTiers
            ? statsRoot.fetchGridTiers()
            : (gridTiersData || [])
        if (needFetchTiers && hasRev) {
            rev = Number(statisticsHandler.gridTiersRevision)
        }
        var dPos = []
        var curY = 0
        for (var i = 0; i < tiers.length; ++i) {
            dPos.push(curY)
            var chartsArr = tiers[i] && tiers[i].charts ? tiers[i].charts : []
            var cnt = Math.max(1, chartsArr.length)
            var rows = Math.max(1, Math.ceil(cnt / cols))
            var cardsH = rows * cardH + (rows - 1) * rowSpacing
            var sectionH = Math.round(Math.max(minSection, topPad + cardsH + tailGap + headerH))
            curY += sectionH
        }
        dPos.push(curY)
        if (!statsRoot._suppressResizeHold && !statsRoot.detailPaneCovered && !needFetchTiers && _lastGridColumns > 0 && cols !== _lastGridColumns && Math.abs(scale - _lastGridScale) < 1e-4) {
            gridResizeHold = true
            gridResizeHoldTimer.restart()
        }
        _lastGridTiersRevision = rev
        _lastGridColumns = cols
        _lastGridScale = scale
        gridLayoutMetrics = {
            columns: cols,
            scale: scale,
            dPositions: dPos,
            totalContentHeight: Math.max(minSection, curY),
            cardW: cardW,
            cardH: cardH,
            colSpacing: colSpacing,
            rowSpacing: rowSpacing,
            topPad: topPad,
            leftPad: leftPad,
            tailGap: tailGap,
            headerH: headerH,
            minSection: minSection
        }
        if (needFetchTiers) {
            gridTiersData = tiers
            statsRoot._pm("list_content")
        }
        var lastD = (tiers.length > 0 && dPos.length >= tiers.length) ? Number(dPos[tiers.length - 1]) : 0
        var totalH = Math.max(minSection, curY)
        var viewH = Math.max(0, statsRoot.height - 150)
        var maxScrollY = (tiers.length > 0 && viewH > 0) ? Math.max(0, totalH - viewH, lastD) : 0
        if (anchorK >= 0 && anchorK + 1 < dPos.length) {
            var nSpan = Number(dPos[anchorK + 1]) - Number(dPos[anchorK])
            statsRoot.syncGridScrollY = Math.max(0, Math.min(maxScrollY, Number(dPos[anchorK]) + anchorFrac * nSpan))
        }
        if (viewH > 0 && statsRoot.syncGridScrollY > maxScrollY) {
            statsRoot.syncGridScrollY = maxScrollY
        }
        statsRoot.applyPendingGridScrollTarget(Boolean(statsRoot._activeScrollTarget))
        return true
    }

    // Large nested handler data (grid tiers, pack list, current pack) arrives as JSON so QML reads plain
    // JS objects: a QVariantList/Map stays a lazy wrapper that reconverts the nested maps on every read,
    // and these are read from many bindings per change. null -> undefined keeps what QML saw for Python
    // None before. "" (not JSON-safe) falls back to the QVariant property.
    function parseHandlerJson(s, fallbackFn) {
        if (s) {
            try {
                return JSON.parse(s, function(k, v) { return v === null ? undefined : v })
            } catch (e) {
                console.warn("[Stats] handler JSON parse failed: " + e)
            }
        }
        return fallbackFn()
    }
    function fetchGridTiers() {
        return parseHandlerJson(statisticsHandler.gridTiersJson, function() { return statisticsHandler.gridTiers || [] })
    }
    // Parsed once per JSON change and shared, so bindings and handlers that read the same data within
    // one change get the same object. Reading the JSON property keeps the binding dependency; the cache
    // object itself never notifies.
    property var _handlerJsonCache: ({})
    function _cachedHandlerJson(key, s, fallbackFn) {
        var c = _handlerJsonCache[key]
        if (c && c.s === s) return c.v
        var v = parseHandlerJson(s, fallbackFn)
        _handlerJsonCache[key] = { s: s, v: v }
        return v
    }
    function currentPackValue() {
        if (!statisticsHandler) return null
        return _cachedHandlerJson("currentPack", statisticsHandler.currentPackJson, function() { return statisticsHandler.currentPack })
    }
    function packItemsValue() {
        if (!statisticsHandler) return null
        return _cachedHandlerJson("packItems", statisticsHandler.packItemsJson, function() { return statisticsHandler.packItems })
    }

    // Run synchronously on width changes: during Windows' modal resize loop (WM_ENTERSIZEMOVE),
    // Qt.callLater is deferred to a low-priority WM_TIMER that starves until the pointer stops,
    // leaving the Grid column count frozen mid-drag. _refreshGridDataImpl returns in O(1) unless
    // the column count crosses a threshold, and raises gridResizeHold before updating metrics.
    onDetailPanelWidthChanged: {
        if (gridResizeHold) gridResizeHoldTimer.restart()
        if (statisticsHandler && statisticsHandler.viewStyle === "grid") {
            if (statsRoot._refreshGridDataImpl()) {
                statsRoot.reconcileGridTrackedCard()
            }
        }
    }
    readonly property bool isDetailedViewCrossfading: Boolean(detailTransitionRef && detailTransitionRef.phase !== "idle")
    readonly property bool isPackSelected: Boolean(isPackMode && statisticsHandler && statisticsHandler.expandedPackIds && statisticsHandler.expandedPackIds.length > 0)
    property var currentSong: statisticsHandler ? statisticsHandler.getSelectedItem() : null
    property int currentSongIndex: statisticsHandler ? statisticsHandler.selectedIndex : -1
    property string searchText: ""  // Search text managed at root level
    property real savedPackContentY: 0
    property bool suppressResponsivePopAnimation: false
    property int bestPotentialMarkLimit: {
        if (!settingsHandler) return 0
        var v = settingsHandler.getBestPotentialMark()
        if (v === "none") return 0
        if (v === "all") return 999999
        return parseInt(v) || 0
    }
    readonly property var appWindow: ApplicationWindow.window
    property bool _isBackgroundPrewarm: Boolean(appWindow && appWindow.currentTab !== 2)
    property int _prewarmStep: _isBackgroundPrewarm ? 0 : 6
    property bool songListModelReady: !_isBackgroundPrewarm || _prewarmStep >= 1
    property int songListPrewarmStage: !_isBackgroundPrewarm ? 3 : Math.min(3, Math.max(0, _prewarmStep))
    property bool slotAPrewarmed: !_isBackgroundPrewarm || _prewarmStep >= 4
    property bool slotAPayloadReady: !_isBackgroundPrewarm || _prewarmStep >= 5
    property bool packDashboardPrewarmed: !_isBackgroundPrewarm || _prewarmStep >= 6 || isPackMode

    Timer {
        id: statsPrewarmStepTimer
        interval: 35
        repeat: true
        onTriggered: {
            if (statsRoot._prewarmStep < 6) {
                statsRoot._prewarmStep += 1
            }
            if (statsRoot._prewarmStep >= 6) {
                statsPrewarmStepTimer.stop()
            }
        }
    }

    Connections {
        target: statsRoot.appWindow
        function onCurrentTabChanged() {
            if (statsRoot.appWindow && statsRoot.appWindow.currentTab === 2 && statsRoot._prewarmStep < 6) {
                statsPrewarmStepTimer.stop()
                statsRoot._prewarmStep = 6
            }
        }
    }
    readonly property string titleFontFamily: (appWindow && appWindow.titleFontFamily)
        ? appWindow.titleFontFamily
        : ((typeof embeddedTitleFontFamily === "string" && embeddedTitleFontFamily.length > 0) ? embeddedTitleFontFamily : ((appWindow && appWindow.font && appWindow.font.family) ? appWindow.font.family : ((typeof embeddedBaseUiFontFamily === "string" && embeddedBaseUiFontFamily.length > 0) ? embeddedBaseUiFontFamily : "Segoe UI")))

    // =========================================================================
    // Filter Color Helpers (Root-level for safe sharing between chips & sliders)
    // =========================================================================
    function getColorForLevel(level) {
        var pst = {r: 0x00, g: 0xA0, b: 0xE9}
        var prs = {r: 0x50, g: 0xC0, b: 0x50}
        var prsDark = {r: 0x40, g: 0x9A, b: 0x40}
        var ftrLight = {r: 0xB8, g: 0x88, b: 0xFF}
        var ftr = {r: 0xA0, g: 0x60, b: 0xFF}
        var byd = {r: 0xE0, g: 0x40, b: 0x40}
        var r, g, b, t

        if (level <= 1) {
            return Theme.diffPst
        } else if (level <= 5) {
            t = (level - 1) / 4
            r = Math.round(pst.r + (prs.r - pst.r) * t)
            g = Math.round(pst.g + (prs.g - pst.g) * t)
            b = Math.round(pst.b + (prs.b - pst.b) * t)
        } else if (level <= 7) {
            t = (level - 5) / 2
            r = Math.round(prs.r + (prsDark.r - prs.r) * t)
            g = Math.round(prs.g + (prsDark.g - prs.g) * t)
            b = Math.round(prs.b + (prsDark.b - prs.b) * t)
        } else if (level <= 8) {
            t = (level - 7) / 1
            r = Math.round(prsDark.r + (ftrLight.r - prsDark.r) * t)
            g = Math.round(prsDark.g + (ftrLight.g - prsDark.g) * t)
            b = Math.round(prsDark.b + (ftrLight.b - prsDark.b) * t)
        } else if (level <= 10) {
            t = (level - 8) / 2
            r = Math.round(ftrLight.r + (ftr.r - ftrLight.r) * t)
            g = Math.round(ftrLight.g + (ftr.g - ftrLight.g) * t)
            b = Math.round(ftrLight.b + (ftr.b - ftrLight.b) * t)
        } else if (level <= 12) {
            t = (level - 10) / 2
            r = Math.round(ftr.r + (byd.r - ftr.r) * t)
            g = Math.round(ftr.g + (byd.g - ftr.g) * t)
            b = Math.round(ftr.b + (byd.b - ftr.b) * t)
        } else {
            return Theme.diffByd
        }
        return "#" + r.toString(16).padStart(2, '0') + g.toString(16).padStart(2, '0') + b.toString(16).padStart(2, '0')
    }

    function getColorForScoreIndex(idx) {
        var anchors = [
            {i: 0,  r: 0x80, g: 0x35, b: 0x4A},
            {i: 4,  r: 0x9B, g: 0x6B, b: 0xB5},
            {i: 6,  r: 0x6A, g: 0x8C, b: 0xAA},
            {i: 10, r: 0x4A, g: 0xA8, b: 0xA8},
            {i: 11, r: 0x5A, g: 0xB8, b: 0xE0},
            {i: 12, r: 0x85, g: 0xD5, b: 0xF5}
        ]
        var last = anchors.length - 1
        if (idx <= anchors[0].i) idx = anchors[0].i
        if (idx >= anchors[last].i) idx = anchors[last].i

        for (var k = 0; k < last; k++) {
            var a = anchors[k], b2 = anchors[k + 1]
            if (idx >= a.i && idx <= b2.i) {
                var t = (b2.i === a.i) ? 0 : (idx - a.i) / (b2.i - a.i)
                var r = Math.round(a.r + (b2.r - a.r) * t)
                var g = Math.round(a.g + (b2.g - a.g) * t)
                var b = Math.round(a.b + (b2.b - a.b) * t)
                return "#" + r.toString(16).padStart(2, '0') + g.toString(16).padStart(2, '0') + b.toString(16).padStart(2, '0')
            }
        }
        return Theme.scoreLost
    }

    function getColorForClearIndex(idx) {
        var clearColors = [
            Theme.clearLost,
            Theme.clearEasy,
            Theme.clearComplete,
            Theme.clearHard,
            Theme.clearFullRecall,
            Theme.clearPureMemory
        ]
        var n = clearColors.length
        if (n <= 1) return Theme.rankSilver
        var bounded = Math.max(0, Math.min(idx, n - 1))
        var i0 = Math.floor(bounded)
        var i1 = Math.min(i0 + 1, n - 1)
        var t = bounded - i0
        var c0 = clearColors[i0], c1 = clearColors[i1]
        var r0 = Math.round((c0.r !== undefined ? c0.r : 0) * 255)
        var g0 = Math.round((c0.g !== undefined ? c0.g : 0) * 255)
        var b0 = Math.round((c0.b !== undefined ? c0.b : 0) * 255)
        var r1 = Math.round((c1.r !== undefined ? c1.r : 0) * 255)
        var g1 = Math.round((c1.g !== undefined ? c1.g : 0) * 255)
        var b1 = Math.round((c1.b !== undefined ? c1.b : 0) * 255)
        var r = Math.round(r0 + (r1 - r0) * t)
        var g = Math.round(g0 + (g1 - g0) * t)
        var b = Math.round(b0 + (b1 - b0) * t)
        return "#" + r.toString(16).padStart(2, '0') + g.toString(16).padStart(2, '0') + b.toString(16).padStart(2, '0')
    }

    property bool pendingOpenFilterPopup: false
    property var filterPopup: (typeof filterPopupLoader !== "undefined" && filterPopupLoader) ? filterPopupLoader.item : null

    function openFilterPopup() {
        if (typeof filterPopupLoader !== "undefined" && filterPopupLoader) {
            if (filterPopupLoader.status === Loader.Ready && filterPopupLoader.item) {
                filterPopupLoader.item.open()
            } else {
                pendingOpenFilterPopup = true
                if (!filterPopupLoader.active) {
                    filterPopupLoader.active = true
                }
            }
        }
    }

    onIsNarrowChanged: {
        if (!isNarrow) {
            // 모바일 -> 데스크탑 반응형 전환 시에는 스택 정리를 즉시 수행해 pop 애니메이션 노출을 막습니다.
            suppressResponsivePopAnimation = true
            while (mobileStack.depth > 1) {
                mobileStack.pop()
            }
            Qt.callLater(function() {
                suppressResponsivePopAnimation = false
            })
        }
    }
    
    // Search debounce timer
    Timer {
        id: searchDebounce
        interval: 300
        onTriggered: {
            if (!statisticsHandler) return
            var text = statsRoot.searchText
            statsRoot.requestListChange(function() { statisticsHandler.setSearchText(text) }, true)
        }
    }
    
    // Update list when handler data changes
    Connections {
        target: statisticsHandler
        function onDisplayModeChanged() {
            // A new item kind starts without a highlight; a List -> Grid entry re-arms it from its scroll target below.
            statsRoot.clearGridHighlight()
            if (statisticsHandler && statisticsHandler.viewStyle === "grid") {
                if (!statsRoot.gridViewsLoaded) {
                    statsRoot.gridViewsLoaded = true
                }
                // A different item kind (chart/song/pack) is a different list: start from the top.
                if (statsRoot.lastGridKind !== statisticsHandler.displayMode) {
                    if (statsRoot.lastGridKind !== "") {
                        statsRoot.syncGridScrollY = 0
                    }
                    statsRoot.lastGridKind = statisticsHandler.displayMode
                }
                statsRoot.refreshGridData()
                statsRoot.applyPendingGridScrollTarget(false)
            }
        }
        function onGridTiersChanged() {
            if (statisticsHandler && statisticsHandler.viewStyle === "grid") {
                statsRoot.refreshGridData()
                statsRoot.applyPendingGridScrollTarget(false)
            }
        }
        function onGridScrollTargetChanged() {
            if (statisticsHandler && statisticsHandler.viewStyle === "grid") {
                statsRoot.refreshGridData()
                statsRoot.applyPendingGridScrollTarget(false)
            }
        }
        function onDataChanged() {
            statsRoot.currentSong = statisticsHandler.getSelectedItem()
        }
        function onSelectedItemChanged() {
            statsRoot.currentSong = statisticsHandler.getSelectedItem()
            statsRoot.syncGridTrackedCard()
        }
        function onIsGridDetailViewChanged() {
            statsRoot.syncGridTrackedCard()
        }
    }

    Component.onCompleted: {
        if (settingsHandler && typeof settingsHandler.getGridCardWidth === "function") {
            statsRoot.gridZoomStep = statsRoot._nearestGridZoomStep(Number(settingsHandler.getGridCardWidth()))
        }
        if (statisticsHandler && statisticsHandler.viewStyle === "grid") {
            statsRoot.gridViewsLoaded = true
            statsRoot.refreshGridData()
        }
        if (statsRoot._isBackgroundPrewarm) {
            statsPrewarmStepTimer.start()
        }
    }

    Connections {
        target: settingsHandler
        function onGridCardWidthChanged(width) {
            var step = statsRoot._nearestGridZoomStep(width)
            if (step !== statsRoot.gridZoomStep) {
                statsRoot.gridZoomStep = step
                statsRoot.refreshGridData()
            }
        }
        function onBestPotentialMarkChanged() {
            var v = settingsHandler ? settingsHandler.getBestPotentialMark() : "none"
            if (v === "none") statsRoot.bestPotentialMarkLimit = 0
            else if (v === "all") statsRoot.bestPotentialMarkLimit = 999999
            else statsRoot.bestPotentialMarkLimit = parseInt(v) || 0
        }
    }

    // =========================================================================
    // [2] 메인 뷰 (Root View)
    // =========================================================================
    StackView {
        id: mobileStack
        anchors.fill: parent
        initialItem: mainContentComponent
        pushEnter: Transition { PropertyAnimation { property: "x"; from: mobileStack.width; to: 0; duration: 250; easing.type: Easing.OutQuad } }
        pushExit: Transition { PropertyAnimation { property: "opacity"; from: 1; to: 0; duration: 250 } }
        popEnter: Transition { PropertyAnimation { property: "opacity"; from: 0; to: 1; duration: statsRoot.suppressResponsivePopAnimation ? 0 : 250 } }
        popExit: Transition { PropertyAnimation { property: "x"; from: 0; to: mobileStack.width; duration: statsRoot.suppressResponsivePopAnimation ? 0 : 250; easing.type: Easing.InQuad } }
    }

    // Display-mode switch: snapshot of the whole content row (list pane + detail pane). The row's
    // parent is a Layout, so this controller is a child of statsRoot and maps the row's position
    // at capture time. Not capturable (hidden row, e.g. detail page pushed on narrow): runs at once.
    ViewTransitionController {
        id: pageTransition
        objectName: "pageTransition"
        target: statsRoot.pageTransitionTarget
        z: 20  // above mobileStack
        duration: 140
        easingType: Easing.OutQuad
        Component.onCompleted: statsRoot.pageTransitionRef = pageTransition
        onApplied: {
            statsRoot._pm("vt_applied")
            if (statsRoot.isGridMode) {
                // refreshGridData already ran synchronously inside the action (its list_content mark precedes
                // vt_applied); mark again so the perf scenario finds a list_content after vt_applied.
                if (statsRoot.listScrollRef) statsRoot.listScrollRef.placePending = false
                statsRoot._pm("list_content")
            } else if (statsRoot.listScrollRef) {
                // Place whichever list-area view is visible, once, under the snapshot.
                statsRoot.listScrollRef.placePending = true
                statsRoot.listScrollRef.placeAfterTransition()
            }
        }
    }

    // =========================================================================
    // [3] 메인 컨텐츠 컴포넌트
    // =========================================================================
    Component {
        id: mainContentComponent

        ScrollView {
            id: mainScroll // [1] 높이 참조를 위해 ID 부여
            contentWidth: availableWidth
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ScrollBar.vertical.policy: ScrollBar.AlwaysOff
            clip: true
            padding: isNarrow ? 20 : 40

            // Outer scrolling stays off while the mobile (narrow) view is disabled.
            // Without this, macOS trackpads rubber-band the whole tab even when content fits.
            function _disableScroll() {
                if (contentItem) {
                    contentItem.interactive = false
                    contentItem.boundsBehavior = Flickable.StopAtBounds
                    if (contentItem.contentY !== 0) contentItem.contentY = 0
                }
            }
            Component.onCompleted: _disableScroll()
            onContentItemChanged: _disableScroll()

            ColumnLayout {
                width: parent.width
                // [수정] 높이 계산 로직 복구
                // 내용물 크기(implicitHeight)와 화면 높이(padding 제외) 중 큰 값을 사용
                height: Math.max(implicitHeight, mainScroll.height - (mainScroll.padding * 2))

                spacing: 30



                // (B) 하단 컨텐츠 섹션
                RowLayout {
                    id: mainSplitRow
                    // Snapshot target of pageTransition (a Layout child: the controller lives in statsRoot).
                    Component.onCompleted: statsRoot.pageTransitionTarget = mainSplitRow
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 600
                    spacing: 30

                    // (B-1) 곡 목록
                    Rectangle {
                        id: songListContainer
                        Layout.preferredWidth: isNarrow ? -1 : 420
                        Layout.fillWidth: isNarrow 
                        Layout.fillHeight: true
                        color: Theme.bgCard; radius: 20

                        // Independent Scrollbar in Padding Area
                        Basic.ScrollBar {
                            id: listVerticalBar
                            z: 10
                            anchors.right: parent.right
                            anchors.rightMargin: 4
                            y: songListContentLayout.y + listWrapper.y
                            height: listWrapper.height
                            width: 10

                            readonly property var gridListTarget: statsRoot.gridListViewItem
                            readonly property bool isGridTarget: statsRoot.isGridMode && gridListTarget !== null
                            enabled: !(isGridTarget && statsRoot.gridSongDetailOpen)
                            readonly property var activeListView: {
                                if (statsRoot.isPackMode) {
                                    if (statsRoot.currentPackValue() && typeof packSongListView !== "undefined" && packSongListView.visible) {
                                        return packSongListView
                                    }
                                    return (typeof packListView !== "undefined") ? packListView : songListView
                                }
                                return songListView
                            }

                            policy: ScrollBar.AlwaysOn
                            size: isGridTarget
                                ? (gridListTarget.leftContentHeight > 0 ? Math.min(1.0, gridListTarget.height / gridListTarget.leftContentHeight) : 1.0)
                                : (activeListView ? activeListView.visibleArea.heightRatio : 1)

                            Binding {
                                target: listVerticalBar
                                property: "position"
                                value: listVerticalBar.isGridTarget
                                    ? (listVerticalBar.gridListTarget.leftContentHeight > 0 ? (listVerticalBar.gridListTarget.leftOffset / listVerticalBar.gridListTarget.leftContentHeight) : 0)
                                    : (listVerticalBar.activeListView ? listVerticalBar.activeListView.visibleArea.yPosition : 0)
                                when: !listVerticalBar.pressed
                            }

                            onPositionChanged: {
                                if (!pressed) return
                                if (isGridTarget) {
                                    gridListTarget.dragLeftTo(position * gridListTarget.leftContentHeight)
                                } else if (activeListView) {
                                    activeListView.contentY = position * activeListView.contentHeight
                                }
                            }

                            property bool showScrollbar: (!isGridTarget && activeListView && activeListView.moving) || hideTimer.running || listVerticalBar.hovered || listVerticalBar.pressed
                            hoverEnabled: true
                            active: true

                            Timer { id: hideTimer; interval: 1000 }
                            Connections {
                                target: listVerticalBar.isGridTarget ? null : listVerticalBar.activeListView
                                function onMovingChanged() {
                                    if (listVerticalBar.activeListView && !listVerticalBar.activeListView.moving) hideTimer.restart()
                                }
                            }
                            Connections {
                                target: listVerticalBar.isGridTarget ? listVerticalBar.gridListTarget : null
                                function onLeftOffsetChanged() {
                                    if (listVerticalBar.isGridTarget) hideTimer.restart()
                                }
                            }
                            onPressedChanged: {
                                if (!pressed) {
                                    if (isGridTarget) {
                                        hideTimer.restart()
                                    } else if (listVerticalBar.activeListView && !listVerticalBar.activeListView.moving) {
                                        hideTimer.restart()
                                    }
                                }
                            }

                            opacity: showScrollbar ? 1.0 : 0.0
                            Behavior on opacity { NumberAnimation { duration: 200 } }

                            background: Rectangle { color: "transparent" }
                            contentItem: Rectangle {
                                implicitWidth: 6; implicitHeight: 100; radius: 3
                                color: Theme.scrollbar
                                opacity: listVerticalBar.pressed ? 1.0 : (listVerticalBar.hovered ? 1.0 : 0.6)
                            }
                        }
                        
                        // Floating INS Mark: positioned in the card's right padding area (like listVerticalBar),
                        // centered horizontally in the 20px padding space (width - 20 to width)
                        // and vertically centered on the filterCountRow.
                        Item {
                            id: insMarkArea
                            z: 5
                            anchors.right: parent.right
                            width: 20
                            y: songListContentLayout.y + filterCountRow.y
                            height: filterCountRow.height

                            property var diffInfo: {
                                if (!statisticsHandler || !statisticsHandler.activeFiltersModel) return null
                                var m = statisticsHandler.activeFiltersModel
                                for (var i = 0; i < m.length; i++) {
                                    if (m[i].type === "difficulties") return m[i]
                                }
                                return null
                            }
                            visible: diffInfo ? Boolean(diffInfo.showInsMark) : false

                            DiamondMark {
                                anchors.centerIn: parent
                                size: 8
                                filled: Boolean(insMarkArea.diffInfo && insMarkArea.diffInfo.insActive)
                                color: Theme.diffIns
                            }
                        }
                        
                        ColumnLayout {
                            id: songListContentLayout
                            anchors.fill: parent; anchors.margins: 20; spacing: 12
                            
                            // Search Bar
                            Rectangle {
                                id: searchBarContainer
                                objectName: "searchBarContainer"
                                Layout.fillWidth: true; height: 40; radius: 10; color: Theme.bgInput
                                RowLayout {
                                    anchors.fill: parent; anchors.margins: 10
                                    UiIcon { name: "search"; size: 14; color: Theme.textFaint }
                                    TextInput { 
                                        id: searchInput
                                        objectName: "searchInput"
                                        text: statsRoot.searchText
                                        color: Theme.textPrimary; font.pixelSize: 14
                                        selectByMouse: true; Layout.fillWidth: true
                                        clip: true
                                        onTextChanged: {
                                            statsRoot.searchText = text
                                            searchDebounce.restart()
                                        }
                                        
                                        // Placeholder text
                                        Text {
                                            anchors.fill: parent
                                            text: qsTr("Search songs...")
                                            color: Theme.textLight
                                            font.pixelSize: 14
                                            visible: !searchInput.text && !searchInput.activeFocus
                                        }
                                    }

                                    // Clear ('x') button: visible only while there is text
                                    Item {
                                        id: searchClearButton
                                        objectName: "searchClearButton"
                                        Layout.preferredWidth: 20
                                        Layout.preferredHeight: 20
                                        Layout.alignment: Qt.AlignVCenter
                                        visible: Boolean(searchInput.text)

                                        UiIcon {
                                            anchors.centerIn: parent
                                            name: "close"
                                            size: 14
                                            color: searchClearMouse.containsMouse ? Theme.textPrimary : Theme.textFaint
                                        }

                                        MouseArea {
                                            id: searchClearMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                searchInput.text = ""
                                                // Intentional clear: apply immediately instead of waiting for the debounce
                                                searchDebounce.stop()
                                                if (statisticsHandler) statsRoot.requestListChange(function() { statisticsHandler.setSearchText("") }, true)
                                                searchInput.forceActiveFocus()
                                            }
                                        }
                                    }
                                }
                            }
                            
                            // Controls Row: View Style Toggle + Mode Switcher + Heart + Integrated Sort
                            RowLayout {
                                id: listControlsRow
                                objectName: "listControlsRow"
                                Layout.fillWidth: true
                                spacing: 0
                                
                                // Shared List / Grid view toggle
                                Rectangle {
                                    id: viewStyleToggle
                                    objectName: "viewStyleToggle"
                                    Layout.preferredWidth: 32
                                    Layout.preferredHeight: 32
                                    radius: 6
                                    enabled: Boolean(statisticsHandler && statisticsHandler.isGridAvailable)
                                    opacity: enabled ? 1.0 : 0.4
                                    color: viewStyleMouse.containsMouse ? Theme.bgHover : Theme.bgButton
                                    border.width: 0

                                    UiIcon {
                                        anchors.centerIn: parent
                                        name: statsRoot.isGridMode ? "layout_grid" : "list"
                                        size: statsRoot.isGridMode ? 13 : 15
                                        color: viewStyleMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary
                                    }

                                    MouseArea {
                                        id: viewStyleMouse
                                        objectName: "viewStyleMouse"
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: parent.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                        onClicked: {
                                            if (!statisticsHandler) return
                                            if (statsRoot.isGridMode) {
                                                statsRoot.switchViewStyle("list")
                                            } else {
                                                statsRoot.switchViewStyle("grid")
                                            }
                                        }
                                    }
                                }

                                Item { Layout.fillWidth: true }

                                // Pack / Song / Chart Mode Switcher
                                Rectangle {
                                    objectName: "displayModeSwitcher"
                                    Layout.preferredWidth: 140
                                    Layout.preferredHeight: 32
                                    radius: 6
                                    color: Theme.bgButton
                                    
                                    RowLayout {
                                        anchors.fill: parent
                                        spacing: 0

                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            radius: 6
                                            color: statisticsHandler && statisticsHandler.displayMode === "pack" ? Theme.accent : (packMouse.containsMouse ? Theme.bgHover : "transparent")

                                            Text {
                                                anchors.centerIn: parent
                                                text: qsTr("Pack")
                                                font.pixelSize: 12
                                                font.bold: statisticsHandler && statisticsHandler.displayMode === "pack"
                                                color: statisticsHandler && statisticsHandler.displayMode === "pack" ? "white" : Theme.textSecondary
                                            }

                                            MouseArea {
                                                id: packMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: statsRoot.switchDisplayMode("pack")
                                            }
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            radius: 6
                                            color: statisticsHandler && statisticsHandler.displayMode === "song" ? Theme.accent : (songMouse.containsMouse ? Theme.bgHover : "transparent")
                                            
                                            Text {
                                                anchors.centerIn: parent
                                                text: qsTr("Song")
                                                font.pixelSize: 12
                                                font.bold: statisticsHandler && statisticsHandler.displayMode === "song"
                                                color: statisticsHandler && statisticsHandler.displayMode === "song" ? "white" : Theme.textSecondary
                                            }
                                            
                                            MouseArea {
                                                id: songMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: statsRoot.switchDisplayMode("song")
                                            }
                                        }
                                        
                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            radius: 6
                                            color: statisticsHandler && statisticsHandler.displayMode === "chart" ? Theme.accent : (chartMouse.containsMouse ? Theme.bgHover : "transparent")
                                            
                                            Text {
                                                anchors.centerIn: parent
                                                text: qsTr("Chart")
                                                font.pixelSize: 12
                                                font.bold: statisticsHandler && statisticsHandler.displayMode === "chart"
                                                color: statisticsHandler && statisticsHandler.displayMode === "chart" ? "white" : Theme.textSecondary
                                            }
                                            
                                            MouseArea {
                                                id: chartMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: statsRoot.switchDisplayMode("chart")
                                            }
                                        }
                                    }
                                }

                                Item { Layout.fillWidth: true }
                                
                                // Center: Heart Filter Button (Option A)
                                Rectangle {
                                    id: heartFilterButton
                                    objectName: "heartFilterButton"
                                    Layout.preferredWidth: 32
                                    Layout.preferredHeight: 32
                                    radius: 6
                                    color: heartFilterMouse.containsMouse ? Theme.bgHover : Theme.bgButton
                                    border.width: (statisticsHandler && statisticsHandler.favoriteFilterActive) ? 1 : 0
                                    border.color: (statisticsHandler && statisticsHandler.favoriteFilterActive)
                                                  ? Theme.favoriteActive
                                                  : "transparent"

                                    UiIcon {
                                        anchors.centerIn: parent
                                        name: (statisticsHandler && statisticsHandler.favoriteFilterActive) ? "heart_filled" : "heart"
                                        size: 15
                                        color: (statisticsHandler && statisticsHandler.favoriteFilterActive) || heartFilterMouse.containsMouse
                                               ? Theme.favoriteActive
                                               : Theme.favoriteInactive
                                    }

                                    MouseArea {
                                        id: heartFilterMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: if (statisticsHandler) statsRoot.requestListChange(function() { statisticsHandler.toggleFavoriteFilter() }, true)
                                    }
                                }
                                
                                Item { Layout.fillWidth: true }
                                
                                // Integrated Sort Dropdown & Direction Toggle
                                Basic.ComboBox {
                                    id: sortCombo
                                    objectName: "sortCombo"
                                    Layout.preferredWidth: 120
                                    Layout.preferredHeight: 32
                                    readonly property var standardModel: [qsTr("Title"), qsTr("Score"), qsTr("Potential"), qsTr("MAX", "sort option"), qsTr("Total Play"), qsTr("This Year Play"), qsTr("Recent"), qsTr("Level (BP)"), qsTr("S-BP"), qsTr("P-BP"), qsTr("Notes"), "BPM", qsTr("Length"), qsTr("Version")]
                                    readonly property var standardSortModes: ["title", "score", "potential", "max", "total_play_count", "this_year_play_count", "recent_played", "level", "s_bp", "perceived_bp", "note_count", "bpm", "length", "version"]
                                    readonly property var gridModel: [qsTr("Title"), qsTr("Score"), qsTr("Potential"), qsTr("Recent"), qsTr("Level"), "BP", qsTr("S-BP"), qsTr("P-BP"), qsTr("Version")]
                                    readonly property var gridSortModes: ["title", "score", "potential", "recent_played", "level", "bp", "s_bp", "perceived_bp", "version"]

                                    model: statsRoot.usesGridSortList ? gridModel : standardModel

                                    property var sortModes: statsRoot.usesGridSortList ? gridSortModes : standardSortModes
                                    onModelChanged: {
                                        syncIndexFromHandler()
                                        updateMaxModelTextWidth()
                                    }
                                    
                                    function syncIndexFromHandler() {
                                        if (!statisticsHandler) return
                                        var activeSortModes = statsRoot.usesGridSortList ? gridSortModes : standardSortModes
                                        var idx = activeSortModes.indexOf(statisticsHandler.sortMode)
                                        if (idx !== -1) {
                                            currentIndex = idx
                                        } else {
                                            currentIndex = 0
                                        }
                                    }

                                    Connections {
                                        target: statisticsHandler
                                        function onDataChanged() { sortCombo.syncIndexFromHandler() }
                                        function onDisplayModeChanged() { sortCombo.syncIndexFromHandler() }
                                    }

                                    Component.onCompleted: {
                                        syncIndexFromHandler()
                                        updateMaxModelTextWidth()
                                    }

                                    onActivated: (index) => {
                                        if (!statisticsHandler) return
                                        var activeSortModes = statsRoot.usesGridSortList ? gridSortModes : standardSortModes
                                        if (index >= 0 && index < activeSortModes.length) {
                                            var sortMode = activeSortModes[index]
                                            statsRoot.requestListChange(function() { statisticsHandler.setSortMode(sortMode) })
                                        }
                                    }

                                    property real maxModelTextWidth: 0

                                    TextMetrics {
                                        id: sortLongestTextMetrics
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                    }

                                    function updateMaxModelTextWidth() {
                                        var m = sortCombo.model || []
                                        var maxW = 0
                                        for (var i = 0; i < m.length; ++i) {
                                            sortLongestTextMetrics.text = String(m[i] || "")
                                            var w = Math.ceil(Math.max(sortLongestTextMetrics.advanceWidth, sortLongestTextMetrics.boundingRect.width))
                                            if (w > maxW) {
                                                maxW = w
                                            }
                                        }
                                        sortCombo.maxModelTextWidth = maxW
                                    }

                                    // 항목 좌우 패딩(20) + 텍스트-✓ 간격(8) + ✓ 폭(12) + 팝업 패딩(8) + 여유(4) = 52
                                    readonly property real popupMinWidth: sortCombo.maxModelTextWidth + 52

                                    // Custom Styling
                                    background: Rectangle {
                                        color: sortCombo.hovered ? Theme.dropdownFieldBgHover : Theme.dropdownFieldBg
                                        border.width: 1
                                        border.color: sortCombo.popup.visible ? Theme.dropdownFieldBorderOpen : Theme.dropdownFieldBorder
                                        radius: 8
                                    }
                                    
                                    contentItem: Text {
                                        text: parent.displayText
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                        color: Theme.dropdownText
                                        verticalAlignment: Text.AlignVCenter
                                        elide: Text.ElideNone
                                        leftPadding: 10
                                        rightPadding: 32
                                    }
                                    
                                    indicator: Rectangle {
                                        id: sortArrowContainer
                                        x: sortCombo.width - width - 4
                                        y: (sortCombo.height - height) / 2
                                        width: 24
                                        height: 24
                                        radius: 6
                                        color: sortArrowMouse.containsMouse ? Theme.bgSelected : "transparent"

                                        UiIcon {
                                            anchors.centerIn: parent
                                            name: statisticsHandler && statisticsHandler.sortAscending ? "sort_asc" : "sort_desc"
                                            color: Theme.accent
                                            size: 14
                                        }

                                        MouseArea {
                                            id: sortArrowMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (sortCombo.popup.visible) {
                                                    sortCombo.popup.close()
                                                }
                                                if (statisticsHandler) {
                                                    statsRoot.requestListChange(function() { statisticsHandler.toggleSortOrder() })
                                                }
                                            }
                                        }
                                    }

                                    delegate: ItemDelegate {
                                        id: sortDelegateItem
                                        width: ListView.view ? ListView.view.width : (Math.max(sortCombo.width, sortCombo.popupMinWidth) - 8)
                                        height: 30
                                        leftPadding: 10
                                        rightPadding: 10
                                        topPadding: 0
                                        bottomPadding: 0
                                        highlighted: sortCombo.highlightedIndex === index

                                        readonly property bool isSelected: index === sortCombo.currentIndex

                                        contentItem: RowLayout {
                                            spacing: 8

                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData
                                                color: sortDelegateItem.isSelected ? Theme.dropdownItemSelectedText : Theme.dropdownText
                                                font.pixelSize: 12
                                                font.weight: sortDelegateItem.isSelected ? Font.DemiBold : Font.Normal
                                                elide: Text.ElideRight
                                                verticalAlignment: Text.AlignVCenter
                                            }

                                            UiIcon {
                                                visible: sortDelegateItem.isSelected
                                                name: "check"
                                                color: Theme.dropdownItemSelectedText
                                                size: 12
                                            }
                                        }
                                        
                                        background: Rectangle {
                                            radius: 6
                                            color: sortDelegateItem.isSelected
                                                ? Theme.dropdownItemSelectedBg
                                                : ((sortDelegateItem.hovered || sortDelegateItem.highlighted) ? Theme.dropdownItemHoverBg : "transparent")
                                        }
                                    }
                                    
                                    popup: Popup {
                                        y: sortCombo.height + 4
                                        width: Math.max(sortCombo.width, sortCombo.popupMinWidth)
                                        implicitHeight: contentItem.implicitHeight + 8
                                        padding: 4

                                        function updatePopupX() {
                                            var pw = Math.max(sortCombo.width, sortCombo.popupMinWidth)
                                            var shiftLeft = false
                                            var overlay = sortCombo.Overlay.overlay
                                            if (overlay) {
                                                var posInOverlay = sortCombo.mapToItem(overlay, 0, 0)
                                                if (posInOverlay.x + pw > overlay.width) {
                                                    shiftLeft = true
                                                }
                                            }
                                            if (!shiftLeft && typeof songListContainer !== "undefined" && songListContainer) {
                                                var posInPanel = sortCombo.mapToItem(songListContainer, 0, 0)
                                                if (posInPanel.x + pw > songListContainer.width) {
                                                    shiftLeft = true
                                                }
                                            }
                                            x = shiftLeft ? (sortCombo.width - pw) : 0
                                        }

                                        onAboutToShow: updatePopupX()
                                        
                                        enter: Transition {
                                            NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: 120; easing.type: Easing.OutQuad }
                                            NumberAnimation { property: "y"; from: sortCombo.height; to: sortCombo.height + 4; duration: 120; easing.type: Easing.OutQuad }
                                        }
                                        exit: Transition {
                                            NumberAnimation { property: "opacity"; from: 1.0; to: 0.0; duration: 80 }
                                        }
                                        
                                        contentItem: ListView {
                                            clip: true
                                            implicitHeight: contentHeight
                                            model: sortCombo.popup.visible ? sortCombo.delegateModel : null
                                            currentIndex: sortCombo.highlightedIndex
                                            interactive: false // Disable scrolling
                                        }
                                        
                                        background: Item {
                                            Rectangle {
                                                id: sortPopupBgRect
                                                anchors.fill: parent
                                                color: Theme.dropdownPopupBg
                                                border.color: Theme.dropdownPopupBorder
                                                border.width: 1
                                                radius: 10
                                                visible: false
                                            }

                                            MultiEffect {
                                                source: sortPopupBgRect
                                                anchors.fill: sortPopupBgRect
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
                            }
                            
                            // Item count and Active Filters
                            RowLayout {
                                id: filterCountRow
                                Layout.fillWidth: true

                                Text {
                                    objectName: "filterCountText"
                                    text: {
                                        var mode = statisticsHandler ? statisticsHandler.displayMode : "song"
                                        if (statsRoot.isGridMode) {
                                            var gCnt = statisticsHandler ? statisticsHandler.gridItemCount : 0
                                            if (mode === "pack") return (gCnt === 1 ? qsTr("%1 pack") : qsTr("%1 packs")).arg(gCnt)
                                            if (mode === "song") return (gCnt === 1 ? qsTr("%1 song") : qsTr("%1 songs")).arg(gCnt)
                                            return (gCnt === 1 ? qsTr("%1 chart") : qsTr("%1 charts")).arg(gCnt)
                                        } else if (mode === "pack") {
                                            return (packListView.count === 1 ? qsTr("%1 pack") : qsTr("%1 packs")).arg(packListView.count)
                                        } else if (mode === "chart") {
                                            return (songListView.count === 1 ? qsTr("%1 chart") : qsTr("%1 charts")).arg(songListView.count)
                                        } else {
                                            return (songListView.count === 1 ? qsTr("%1 song") : qsTr("%1 songs")).arg(songListView.count)
                                        }
                                    }
                                    font.pixelSize: 11
                                    color: Theme.textLight
                                    Layout.alignment: Qt.AlignVCenter
                                }

                                Item { Layout.fillWidth: true }

                                // Interactive Active Filters Area (opens filterPopup on click)
                                Rectangle {
                                    id: activeFiltersArea
                                    Layout.alignment: Qt.AlignVCenter
                                    implicitWidth: filterContentRow.implicitWidth + 12
                                    implicitHeight: 22
                                    radius: 4
                                    color: activeFiltersMouse.containsMouse ? Theme.bgHover : "transparent"
                                    border.width: 0

                                    readonly property bool hasActiveFilters: Boolean(statisticsHandler && statisticsHandler.activeFiltersModel && statisticsHandler.activeFiltersModel.length > 0)

                                    Row {
                                        id: filterContentRow
                                        anchors.centerIn: parent
                                        spacing: 6

                                        // Fallback clickable label when no filters are active
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: qsTr("Filters")
                                            font.pixelSize: 11
                                            color: activeFiltersMouse.containsMouse ? Theme.textPrimary : Theme.textLight
                                            visible: !activeFiltersArea.hasActiveFilters
                                        }

                                        Row {
                                            anchors.verticalCenter: parent.verticalCenter
                                            spacing: 6
                                            visible: activeFiltersArea.hasActiveFilters

                                            Repeater {
                                                model: statisticsHandler ? statisticsHandler.activeFiltersModel : null

                                                Row {
                                                    spacing: 6
                                                    
                                                    Text {
                                                        text: "/"
                                                        font.pixelSize: 11
                                                        color: Theme.textLight
                                                        visible: index > 0
                                                        anchors.verticalCenter: parent.verticalCenter
                                                    }
                                                    
                                                    Loader {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        property var filterData: modelData
                                                        sourceComponent: {
                                                            if (!modelData) return null;
                                                            switch(modelData.type) {
                                                                case "difficulties": return diffComp;
                                                                case "level": return levelComp;
                                                                case "bp": return bpComp;
                                                                case "score": return scoreComp;
                                                                case "clear": return clearComp;
                                                                case "flags": return flagsComp;
                                                                default: return null;
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: activeFiltersMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (filterPopup) {
                                                filterPopup.open()
                                            } else {
                                                statsRoot.openFilterPopup()
                                            }
                                        }
                                    }
                                }
                            }
                            
                            // Formatting Components for Filters
                            Component {
                                id: diffComp
                                Item {
                                    implicitWidth: diffRow.implicitWidth
                                    implicitHeight: diffRow.implicitHeight
                                    anchors.verticalCenter: parent.verticalCenter

                                    Row {
                                        id: diffRow
                                        spacing: 1
                                        anchors.verticalCenter: parent.verticalCenter
                                        Repeater {
                                            model: filterData ? filterData.data : []
                                            DiamondMark {
                                                size: 10
                                                filled: modelData.active
                                                color: Theme.getDiffColor(modelData.diff)
                                                anchors.verticalCenter: parent.verticalCenter
                                            }
                                        }
                                    }
                                }
                            }

                            Component {
                                id: levelComp
                                Text {
                                    textFormat: Text.StyledText
                                    font.pixelSize: 11
                                    font.bold: true
                                    text: {
                                        if (!filterData) return "";
                                        function getLevelVal(lstr) {
                                            var str = String(lstr);
                                            if (str.indexOf("⁺") !== -1 || str.indexOf("+") !== -1) return parseFloat(str) + 0.5;
                                            return parseFloat(str);
                                        }
                                        var cMin = statsRoot.getColorForLevel(getLevelVal(filterData.min))
                                        if (filterData.min === filterData.max) {
                                            return "<font color='" + cMin + "'>" + filterData.min + "</font>"
                                        }
                                        var cMax = statsRoot.getColorForLevel(getLevelVal(filterData.max))
                                        return "<font color='" + cMin + "'>" + filterData.min + "</font>" +
                                               "<font color='" + Theme.textLight + "'>-</font>" +
                                               "<font color='" + cMax + "'>" + filterData.max + "</font>"
                                    }
                                }
                            }

                            Component {
                                id: bpComp
                                Text {
                                    textFormat: Text.StyledText
                                    font.pixelSize: 11
                                    font.bold: true
                                    text: {
                                        if (!filterData) return "";
                                        var cMin = statsRoot.getColorForLevel(parseFloat(filterData.min))
                                        var minStr = Number(filterData.min).toFixed(1)
                                        var maxStr = Number(filterData.max).toFixed(1)
                                        if (minStr === maxStr || Math.abs(Number(filterData.min) - Number(filterData.max)) < 1e-4) {
                                            return "<font color='" + cMin + "'>" + minStr + "</font>"
                                        }
                                        var cMax = statsRoot.getColorForLevel(parseFloat(filterData.max))
                                        return "<font color='" + cMin + "'>" + minStr + "</font>" +
                                               "<font color='" + Theme.textLight + "'>-</font>" +
                                               "<font color='" + cMax + "'>" + maxStr + "</font>"
                                    }
                                }
                            }

                            Component {
                                id: scoreComp
                                Text {
                                    textFormat: Text.StyledText
                                    font.pixelSize: 11
                                    font.bold: true
                                    text: {
                                        if (!filterData) return "";
                                        var cMin = statsRoot.getColorForScoreIndex(filterData.minIdx)
                                        if (filterData.minIdx === filterData.maxIdx || filterData.minStr === filterData.maxStr) {
                                            return "<font color='" + cMin + "'>" + filterData.minStr + "</font>"
                                        }
                                        var cMax = statsRoot.getColorForScoreIndex(filterData.maxIdx)
                                        return "<font color='" + cMin + "'>" + filterData.minStr + "</font>" +
                                               "<font color='" + Theme.textLight + "'>-</font>" +
                                               "<font color='" + cMax + "'>" + filterData.maxStr + "</font>"
                                    }
                                }
                            }

                            Component {
                                id: clearComp
                                Text {
                                    textFormat: Text.StyledText
                                    font.pixelSize: 11
                                    font.bold: true
                                    text: {
                                        if (!filterData) return "";
                                        var cMin = statsRoot.getColorForClearIndex(filterData.minIdx)
                                        if (filterData.isSingle || filterData.minIdx === filterData.maxIdx || filterData.minStr === filterData.maxStr) {
                                            return "<font color='" + cMin + "'>" + filterData.minStr + "</font>"
                                        }
                                        var cMax = statsRoot.getColorForClearIndex(filterData.maxIdx)
                                        return "<font color='" + cMin + "'>" + filterData.minStr + "</font>" +
                                               "<font color='" + Theme.textLight + "'>-</font>" +
                                               "<font color='" + cMax + "'>" + filterData.maxStr + "</font>"
                                    }
                                }
                            }

                            Component {
                                id: flagsComp
                                Row {
                                    spacing: 1
                                    anchors.verticalCenter: parent.verticalCenter
                                    Repeater {
                                        model: filterData ? filterData.data : []
                                        SheetFlag {
                                            flag: modelData.flag
                                            size: 10
                                            opacity: modelData.state === "off" ? 0.3 : 1.0
                                            anchors.verticalCenter: parent.verticalCenter
                                        }
                                    }
                                }
                            }
                            
                            // Song/Chart ListView Wrapper
                            Item {
                                id: listWrapper
                                Layout.fillWidth: true; Layout.fillHeight: true
                                onYChanged: statsRoot.gridTopCoverHeight = songListContentLayout.y + listWrapper.y
                                Component.onCompleted: {
                                    statsRoot.listWrapperRef = listWrapper
                                    statsRoot.listTransitionRef = listTransition
                                    statsRoot.listScrollRef = listScrollConnections
                                    statsRoot.packListViewRef = packListView
                                    statsRoot.packDetailStackRef = packDetailStackContainer
                                    statsRoot.packHeaderCardRef = selectedPackHeaderCard
                                    statsRoot.gridTopCoverHeight = songListContentLayout.y + listWrapper.y
                                }

                                ListView {
                                    id: songListView
                                    objectName: "songListView"
                                    // Rows are rebound instead of rebuilt: a scroll-bar drag replaces the whole
                                    // screen of rows every frame (listDelegate resets its hover state on reuse).
                                    reuseItems: true
                                    readonly property bool isActiveList: !(statisticsHandler && (statisticsHandler.displayMode === "pack" || statisticsHandler.viewStyle === "grid"))
                                    x: 0
                                    y: 0
                                    Binding on width {
                                        when: songListView.isActiveList
                                        value: listWrapper.width
                                        restoreMode: Binding.RestoreNone
                                    }
                                    Binding on height {
                                        when: songListView.isActiveList
                                        value: statsRoot.songListPrewarmStage >= 3
                                            ? listWrapper.height
                                            : (statsRoot.songListPrewarmStage === 2 ? Math.min(listWrapper.height, 440) : Math.min(listWrapper.height, 180))
                                        restoreMode: Binding.RestoreNone
                                    }
                                    Component.onCompleted: {
                                        width = listWrapper.width
                                        height = statsRoot.songListPrewarmStage >= 3
                                            ? listWrapper.height
                                            : (statsRoot.songListPrewarmStage === 2 ? Math.min(listWrapper.height, 440) : Math.min(listWrapper.height, 180))
                                    }
                                    // lists items expanded to full width (no margin)
                                    clip: true
                                    visible: !(statisticsHandler && (statisticsHandler.displayMode === "pack" || statisticsHandler.viewStyle === "grid"))
                                    model: (statsRoot.songListModelReady && statisticsHandler) ? statisticsHandler.listModel : null
                                    spacing: 8
                                    
                                    delegate: listDelegate

                                    // Opaque backdrop inside the view (not scrolled): the crossfade snapshot
                                    // must not be transparent, or glyph edges are blended twice (bolder text),
                                    // subpixel AA is distorted and the new list shows through (7.11).
                                    Rectangle {
                                        z: -1
                                        anchors.fill: parent
                                        color: Theme.bgCard
                                        Component.onCompleted: parent = songListView
                                    }

                                    opacity: 1.0
                                    // No attached ScrollBar to avoid layout conflicts
                                }

                                ViewTransitionController {
                                    id: listTransition
                                    objectName: "listTransition"
                                    // The visible list-area view (grid style routes through pageTransition).
                                    target: songListView.visible ? songListView
                                        : (packDetailStackContainer.visible ? packDetailStackContainer
                                        : (packListView.visible ? packListView : null))
                                    active: songListView.visible || packDetailStackContainer.visible || packListView.visible
                                    z: 10  // above packDetailStackContainer (z: 2)
                                    duration: 100
                                    easingType: Easing.OutQuad
                                    onApplied: {
                                        statsRoot._pm("vt_applied")
                                        listScrollConnections.placeAfterTransition()
                                    }
                                }

                                // 1. Pack Mode: Pack List View (hidden & non-interactive when pack is selected to prevent gap bleed-through and scroll jitter)
                                ListView {
                                    id: packListView
                                    objectName: "packListView"
                                    x: 0
                                    y: 0
                                    Binding on width {
                                        when: statsRoot.isPackMode
                                        value: listWrapper.width
                                        restoreMode: Binding.RestoreNone
                                    }
                                    Binding on height {
                                        when: statsRoot.isPackMode
                                        value: listWrapper.height
                                        restoreMode: Binding.RestoreNone
                                    }
                                    Component.onCompleted: {
                                        width = listWrapper.width
                                        height = listWrapper.height
                                    }
                                    clip: true
                                    visible: statsRoot.isPackMode && !statsRoot.isPackSelected
                                    interactive: !statsRoot.isPackSelected
                                    model: statisticsHandler ? statsRoot.packItemsValue() : null
                                    spacing: 8

                                    delegate: packDelegate

                                    // Opaque backdrop for the crossfade snapshot (see songListView).
                                    Rectangle {
                                        z: -1
                                        anchors.fill: parent
                                        color: Theme.bgCard
                                        Component.onCompleted: parent = packListView
                                    }

                                    property real lastSavedContentY: 0
                                        onContentYChanged: {
                                            if (!statisticsHandler || !statisticsHandler.isFavoriteToggling) {
                                                lastSavedContentY = contentY
                                            }
                                        }
                                        onModelChanged: {
                                            if (statisticsHandler && statisticsHandler.isFavoriteToggling) {
                                                contentY = lastSavedContentY
                                            }
                                        }

                                    opacity: 1.0
                                }

                                // 1.1 Pack Mode: Informational notice when songs.db is missing or damaged
                                Item {
                                    id: packListDbMissingNotice
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.topMargin: 120
                                    anchors.bottom: parent.bottom
                                    visible: statsRoot.isPackMode && !statsRoot.isPackSelected && (statisticsHandler ? !statisticsHandler.isSongsDbAvailable : false)
                                    enabled: false

                                    Text {
                                        anchors.centerIn: parent
                                        text: qsTr("Song database is missing or damaged.\nPlease rebuild it in the Settings tab.")
                                        color: Theme.textMuted
                                        font.pixelSize: 12
                                        horizontalAlignment: Text.AlignHCenter
                                        lineHeight: 1.4
                                    }
                                }

                                // 2. Pack Mode: Selected Pack Drill-Down Stack View (Overlays pack list when selected)
                                Item {
                                    id: packDetailStackContainer
                                    objectName: "packDetailStackContainer"
                                    x: 0
                                    y: 0
                                    Binding on width {
                                        when: statsRoot.isPackMode && statsRoot.isPackSelected
                                        value: listWrapper.width
                                        restoreMode: Binding.RestoreNone
                                    }
                                    Binding on height {
                                        when: statsRoot.isPackMode && statsRoot.isPackSelected
                                        value: listWrapper.height
                                        restoreMode: Binding.RestoreNone
                                    }
                                    Component.onCompleted: {
                                        width = listWrapper.width
                                        height = listWrapper.height
                                    }
                                    z: 2
                                    clip: true
                                    visible: statsRoot.isPackMode && statsRoot.isPackSelected

                                    opacity: 1.0

                                    // Opaque background layer matching parent bounds
                                    Rectangle {
                                        anchors.fill: parent
                                        color: Theme.bgCard
                                    }

                                    // Fixed Top Pack Header Card (Click to return to pack list)
                                    Rectangle {
                                        id: selectedPackHeaderCard
                                        objectName: "selectedPackHeaderCard"
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        height: 84
                                        radius: 10
                                        property bool isChildHovered: false
                                        readonly property bool isItemHovered: selectedPackHeaderMouse.containsMouse || isChildHovered
                                        readonly property string pc: (pItem && (pItem.pack_color || pItem.color)) ? String(pItem.pack_color || pItem.color) : ""
                                        color: isItemHovered
                                            ? (pc ? Theme.mixColor(Theme.packSelectedBody(pc), Theme.packSelectedBand(pc), 0.35) : Theme.bgItemHover)
                                            : (pc ? Theme.packSelectedBody(pc) : Theme.bgSelected)
                                        border.width: 1
                                        border.color: pc ? Theme.packHeaderLine(pc) : Theme.borderSelected


                                        property var pItem: {
                                            if (!statisticsHandler) return null
                                            var cur = statsRoot.currentPackValue()
                                            var expIds = statisticsHandler.expandedPackIds
                                            var targetId = (expIds && expIds.length > 0) ? expIds[0] : null
                                            if (cur && cur.id && (!targetId || cur.id === targetId)) {
                                                return cur
                                            }
                                            if (targetId) {
                                                var items = statsRoot.packItemsValue()
                                                if (items) {
                                                    for (var i = 0; i < items.length; i++) {
                                                        if (items[i] && items[i].id === targetId) return items[i]
                                                    }
                                                }
                                            }
                                            return (cur && cur.id) ? cur : null
                                        }

                                        // 1. Bottom Mini 7-stage clear lamp bar (Absolute bottom-pinned)
                                        Item {
                                            id: selectedPackMiniBarItem
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            anchors.leftMargin: 12
                                            anchors.rightMargin: 12
                                            anchors.bottomMargin: 7
                                            height: 5
                                            clip: true

                                            Rectangle {
                                                id: selectedPackMiniBarBg
                                                anchors.fill: parent
                                                radius: 2.5
                                                color: Theme.isDarkMode ? "#35353E" : "#E2E2E8"
                                                clip: true

                                                Row {
                                                    anchors.fill: parent
                                                    spacing: 0

                                                    property var lamps: (selectedPackHeaderCard.pItem && selectedPackHeaderCard.pItem.lamp_counts) ? selectedPackHeaderCard.pItem.lamp_counts : ({})
                                                    property int totalC: (selectedPackHeaderCard.pItem && selectedPackHeaderCard.pItem.all_count && selectedPackHeaderCard.pItem.all_count > 0) ? selectedPackHeaderCard.pItem.all_count : 1
                                                    property real w: selectedPackMiniBarBg.width

                                                    Rectangle {
                                                        height: parent.height
                                                        width: parent.lamps.pm ? (parent.lamps.pm / parent.totalC) * parent.w : 0
                                                        color: Theme.clearPureMemory
                                                    }
                                                    Rectangle {
                                                        height: parent.height
                                                        width: parent.lamps.fr ? (parent.lamps.fr / parent.totalC) * parent.w : 0
                                                        color: Theme.clearFullRecall
                                                    }
                                                    Rectangle {
                                                        height: parent.height
                                                        width: parent.lamps.hard ? (parent.lamps.hard / parent.totalC) * parent.w : 0
                                                        color: Theme.clearHard
                                                    }
                                                    Rectangle {
                                                        height: parent.height
                                                        width: parent.lamps.complete ? (parent.lamps.complete / parent.totalC) * parent.w : 0
                                                        color: Theme.clearComplete
                                                    }
                                                    Rectangle {
                                                        height: parent.height
                                                        width: parent.lamps.easy ? (parent.lamps.easy / parent.totalC) * parent.w : 0
                                                        color: Theme.clearEasy
                                                    }
                                                    Rectangle {
                                                        height: parent.height
                                                        width: parent.lamps.lost ? (parent.lamps.lost / parent.totalC) * parent.w : 0
                                                        color: Theme.clearLost
                                                    }
                                                    Rectangle {
                                                        height: parent.height
                                                        width: parent.lamps.unplayed ? (parent.lamps.unplayed / parent.totalC) * parent.w : 0
                                                        color: Theme.scoreRankNone
                                                    }
                                                }
                                            }
                                        }

                                        // 2. Main Content Area (Independent from mini bar, fills between card top and mini bar)
                                        Item {
                                            id: selectedPackContentArea
                                            z: 1
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.top: parent.top
                                            anchors.bottom: selectedPackMiniBarItem.top
                                            anchors.leftMargin: 12
                                            anchors.rightMargin: 12
                                            anchors.topMargin: 7
                                            anchors.bottomMargin: 6

                                            // Left Area: Pack Name / Songs Count (Independent vertical centering)
                                            RowLayout {
                                                anchors.left: parent.left
                                                anchors.right: selectedPackRightArea.left
                                                anchors.rightMargin: 12
                                                anchors.top: parent.top
                                                anchors.bottom: parent.bottom
                                                spacing: 8

                                                // Expansion indicator / Back action & Pack Favorite Button
                                                Item {
                                                    Layout.preferredWidth: 22
                                                    Layout.fillHeight: true
                                                    z: 2

                                                    property bool isPackFav: Boolean(selectedPackHeaderCard.pItem && selectedPackHeaderCard.pItem.isPackFavorite)
                                                    // Uncategorized (no real pack) cannot be a favorite: no heart at all, not just a hidden one
                                                    property bool canFavoritePack: Boolean(selectedPackHeaderCard.pItem && selectedPackHeaderCard.pItem.isPackFavoritable !== false)
                                                    property bool showPackFav: isPackFav || selectedPackHeaderCard.isItemHovered

                                                    // Center: Expansion indicator ("▼")
                                                    UiIcon {
                                                        id: selectedPackArrowText
                                                        objectName: "selectedPackArrowText"
                                                        anchors.centerIn: parent
                                                        name: "triangle_down_filled"
                                                        size: 11
                                                        color: selectedPackHeaderCard.pc ? Theme.packSelectedSub(selectedPackHeaderCard.pc) : Theme.accent
                                                    }

                                                    // Top: Pack Favorite Button (20x20, anchored above arrow)
                                                    Rectangle {
                                                        id: selectedPackFavBtn
                                                        visible: parent.canFavoritePack
                                                        width: 20
                                                        height: 20
                                                        radius: 10
                                                        anchors.horizontalCenter: parent.horizontalCenter
                                                        anchors.bottom: selectedPackArrowText.top
                                                        anchors.bottomMargin: 2
                                                        opacity: parent.showPackFav ? 1.0 : 0.0
                                                        property bool effectiveFav: selectedPackFavMouse.pressed ? !parent.isPackFav : parent.isPackFav
                                                        color: (selectedPackFavMouse.containsMouse && !selectedPackFavMouse.pressed) ? Theme.favoriteHoverBg : "transparent"

                                                        UiIcon {
                                                            anchors.centerIn: parent
                                                            name: parent.effectiveFav ? "heart_filled" : "heart"
                                                            size: 12
                                                            color: parent.effectiveFav ? Theme.favoriteActive : Theme.favoriteInactive
                                                        }

                                                        MouseArea {
                                                            id: selectedPackFavMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onEntered: selectedPackHeaderCard.isChildHovered = true
                                                            onExited: selectedPackHeaderCard.isChildHovered = false
                                                            onClicked: (mouse) => {
                                                                mouse.accepted = true
                                                                if (statisticsHandler && selectedPackHeaderCard.pItem && selectedPackHeaderCard.pItem.name) {
                                                                    statisticsHandler.togglePackFavorite(selectedPackHeaderCard.pItem.name)
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    Layout.alignment: Qt.AlignVCenter
                                                    spacing: 2

                                                    Text {
                                                        objectName: "selectedPackNameText"
                                                        Layout.fillWidth: true
                                                        text: (selectedPackHeaderCard.pItem && selectedPackHeaderCard.pItem.name) ? Theme.packDisplayName(selectedPackHeaderCard.pItem.name) : ""
                                                        font.family: statsRoot.titleFontFamily
                                                        font.bold: true
                                                        font.pixelSize: 13
                                                        color: selectedPackHeaderCard.pc ? Theme.packHeaderInk(selectedPackHeaderCard.pc) : Theme.textPrimary
                                                        elide: Text.ElideRight
                                                    }

                                                    Text {
                                                        objectName: "selectedPackSubCountText"
                                                        Layout.fillWidth: true
                                                        text: selectedPackHeaderCard.pItem ? qsTr("%1 songs • %2 charts").arg(selectedPackHeaderCard.pItem.song_count || 0).arg(selectedPackHeaderCard.pItem.chart_count || 0) : ""
                                                        font.pixelSize: 11
                                                        color: selectedPackHeaderCard.pc ? Theme.packSelectedSub(selectedPackHeaderCard.pc) : Theme.textMuted
                                                        elide: Text.ElideRight
                                                    }
                                                }
                                            }

                                            // Right Area: 3-Tier Branch Layout (Case 1: Rep Song Option 2, Case 2: Display Value Grid, Case 3: Standalone Counts)
                                            Item {
                                                id: selectedPackRightArea
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.bottom: parent.bottom
                                                width: Math.max(
                                                    hasRepSong ? selectedPackRepCapsule.implicitWidth : (hasDisplayVal ? selectedPackDisplayValCol.implicitWidth : 0),
                                                    hasRepSong ? selectedPackCountsText.implicitWidth : (hasDisplayVal ? 0 : selectedPackStandaloneCountsText.implicitWidth)
                                                )

                                                readonly property bool hasRepSong: Boolean(selectedPackHeaderCard.pItem && selectedPackHeaderCard.pItem.top_representative && selectedPackHeaderCard.pItem.top_representative.has_song)
                                                readonly property bool hasDisplayVal: Boolean(selectedPackHeaderCard.pItem && !hasRepSong && selectedPackHeaderCard.pItem.displayValue && selectedPackHeaderCard.pItem.displayValue !== "")

                                                // ==========================================
                                                // Case 1: Representative Song with Capsule Box (Option 2: 30x30 Thumb, 34px Capsule, ~9.5px Gap)
                                                // ==========================================
                                                Rectangle {
                                                    id: selectedPackRepCapsule
                                                    objectName: "selectedPackRepCapsule"
                                                    visible: selectedPackRightArea.hasRepSong
                                                    anchors.right: parent.right
                                                    anchors.top: parent.top
                                                    anchors.topMargin: 1
                                                    implicitWidth: selectedRepSongRow.implicitWidth + 10
                                                    implicitHeight: selectedRepSongRow.implicitHeight + 4
                                                    radius: 5
                                                    color: selectedPackHeaderCard.pc ? Theme.packSelectedVersionBg(selectedPackHeaderCard.pc) : Theme.bgCapsule
                                                    border.width: selectedPackHeaderCard.pc ? 0 : 1
                                                    border.color: Theme.borderSubtle

                                                    RowLayout {
                                                        id: selectedRepSongRow
                                                        anchors.centerIn: parent
                                                        spacing: 5

                                                        // Song stats (right-aligned, 2 lines without title)
                                                        ColumnLayout {
                                                            spacing: 0
                                                            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter

                                                            Text {
                                                                objectName: "selectedPackRepValueText"
                                                                Layout.alignment: Qt.AlignRight
                                                                text: (selectedPackHeaderCard.pItem && selectedPackHeaderCard.pItem.top_representative) ? (selectedPackHeaderCard.pItem.top_representative.value_str || "") : ""
                                                                font.bold: true
                                                                font.pixelSize: 12
                                                                color: (selectedPackHeaderCard.pItem && selectedPackHeaderCard.pItem.top_representative && selectedPackHeaderCard.pItem.top_representative.is_max)
                                                                    ? Theme.maxHighlight
                                                                    : (selectedPackHeaderCard.pc ? Theme.packHeaderInk(selectedPackHeaderCard.pc) : Theme.listValue)
                                                            }

                                                            Text {
                                                                Layout.alignment: Qt.AlignRight
                                                                visible: text !== ""
                                                                text: (selectedPackHeaderCard.pItem && selectedPackHeaderCard.pItem.top_representative) ? (selectedPackHeaderCard.pItem.top_representative.diff_with_level || "") : ""
                                                                font.bold: true
                                                                font.pixelSize: 10
                                                                color: (selectedPackHeaderCard.pItem && selectedPackHeaderCard.pItem.top_representative) ? Theme.getDiffColor(selectedPackHeaderCard.pItem.top_representative.diff_color_tag) : Theme.textMuted
                                                            }
                                                        }

                                                        // Thumbnail (30x30) on right
                                                        Rectangle {
                                                            width: 30
                                                            height: 30
                                                            radius: 4
                                                            clip: true
                                                            color: "transparent"

                                                            Image {
                                                                id: selectedPackTopThumb
                                                                anchors.fill: parent
                                                                source: {
                                                                    var _v = statsRoot.thumbnailVersion
                                                                    return ((statsHandler || statisticsHandler) && selectedPackHeaderCard.pItem && selectedPackHeaderCard.pItem.top_representative && selectedPackHeaderCard.pItem.top_representative.song_id) ? (statsHandler || statisticsHandler).getThumbnailPathForDifficulty(selectedPackHeaderCard.pItem.top_representative.song_id, selectedPackHeaderCard.pItem.top_representative.diff_index >= 0 ? selectedPackHeaderCard.pItem.top_representative.diff_index : 2) : ""
                                                                }
                                                                fillMode: Image.PreserveAspectCrop
                                                                asynchronous: true
                                                                cache: true
                                                                smooth: true
                                                                antialiasing: true
                                                                visible: status === Image.Ready
                                                            }
                                                        }
                                                    }
                                                }

                                                // Case 1 Counts Container: Vertically centered in remaining space between capsule and mini bar
                                                Item {
                                                    id: selectedPackCountsContainer
                                                    visible: selectedPackRightArea.hasRepSong
                                                    anchors.right: parent.right
                                                    anchors.left: parent.left
                                                    anchors.top: selectedPackRepCapsule.bottom
                                                    anchors.bottom: parent.bottom

                                                    Text {
                                                        id: selectedPackCountsText
                                                        objectName: "selectedPackCountsText"
                                                        anchors.right: parent.right
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        anchors.verticalCenterOffset: 2.5
                                                        textFormat: Text.StyledText
                                                        font.bold: true
                                                        font.pixelSize: 11
                                                        text: selectedPackHeaderCard.pItem ? ("<font color='" + Theme.clearFullRecall + "'>" + (selectedPackHeaderCard.pItem.frpm_count || 0) + "</font><font color='" + (selectedPackHeaderCard.pc ? Theme.packSelectedSub(selectedPackHeaderCard.pc) : Theme.textMuted) + "'> - </font><font color='" + Theme.clearComplete + "'>" + (selectedPackHeaderCard.pItem.clr_count || 0) + "</font><font color='" + (selectedPackHeaderCard.pc ? Theme.packSelectedSub(selectedPackHeaderCard.pc) : Theme.textMuted) + "'> - </font><font color='" + Theme.packAllCountColor(selectedPackHeaderCard.pc) + "'>" + (selectedPackHeaderCard.pItem.all_count || 0) + "</font>") : ""
                                                    }
                                                }

                                                // ==========================================
                                                // Case 2: Other Display Value (Line 1 = displayValue 13px bold, Line 2 = counts 11px bold)
                                                // 1:1 Horizontal Alignment with Left Area (Pack Name & Songs Count)
                                                // ==========================================
                                                ColumnLayout {
                                                    id: selectedPackDisplayValCol
                                                    visible: selectedPackRightArea.hasDisplayVal
                                                    anchors.right: parent.right
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    spacing: 2

                                                    Text {
                                                        objectName: "selectedPackDisplayValueText"
                                                        Layout.alignment: Qt.AlignRight
                                                        text: (selectedPackHeaderCard.pItem && selectedPackHeaderCard.pItem.displayValue) ? selectedPackHeaderCard.pItem.displayValue : ""
                                                        font.bold: true
                                                        font.pixelSize: 13
                                                        color: selectedPackHeaderCard.pc ? Theme.packHeaderInk(selectedPackHeaderCard.pc) : Theme.listValue
                                                    }

                                                    Text {
                                                        objectName: "selectedPackDisplayCountsText"
                                                        Layout.alignment: Qt.AlignRight
                                                        textFormat: Text.StyledText
                                                        font.bold: true
                                                        font.pixelSize: 11
                                                        text: selectedPackHeaderCard.pItem ? ("<font color='" + Theme.clearFullRecall + "'>" + (selectedPackHeaderCard.pItem.frpm_count || 0) + "</font><font color='" + (selectedPackHeaderCard.pc ? Theme.packSelectedSub(selectedPackHeaderCard.pc) : Theme.textMuted) + "'> - </font><font color='" + Theme.clearComplete + "'>" + (selectedPackHeaderCard.pItem.clr_count || 0) + "</font><font color='" + (selectedPackHeaderCard.pc ? Theme.packSelectedSub(selectedPackHeaderCard.pc) : Theme.textMuted) + "'> - </font><font color='" + Theme.packAllCountColor(selectedPackHeaderCard.pc) + "'>" + (selectedPackHeaderCard.pItem.all_count || 0) + "</font>") : ""
                                                    }
                                                }

                                                // ==========================================
                                                // Case 3: Title Mode (Standalone centered counts 13px bold)
                                                // ==========================================
                                                Text {
                                                    id: selectedPackStandaloneCountsText
                                                    objectName: "selectedPackStandaloneCountsText"
                                                    visible: !selectedPackRightArea.hasRepSong && !selectedPackRightArea.hasDisplayVal
                                                    anchors.right: parent.right
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    textFormat: Text.StyledText
                                                    font.bold: true
                                                    font.pixelSize: 13
                                                    text: selectedPackHeaderCard.pItem ? ("<font color='" + Theme.clearFullRecall + "'>" + (selectedPackHeaderCard.pItem.frpm_count || 0) + "</font><font color='" + (selectedPackHeaderCard.pc ? Theme.packSelectedSub(selectedPackHeaderCard.pc) : Theme.textMuted) + "'> - </font><font color='" + Theme.clearComplete + "'>" + (selectedPackHeaderCard.pItem.clr_count || 0) + "</font><font color='" + (selectedPackHeaderCard.pc ? Theme.packSelectedSub(selectedPackHeaderCard.pc) : Theme.textMuted) + "'> - </font><font color='" + Theme.packAllCountColor(selectedPackHeaderCard.pc) + "'>" + (selectedPackHeaderCard.pItem.all_count || 0) + "</font>") : ""
                                                }
                                            }
                                        }

                                        function getAnchoredPackContentY(targetPackId) {
                                            var items = (statisticsHandler ? statsRoot.packItemsValue() : null) || packListView.model || []
                                            var targetIndex = -1
                                            for (var i = 0; i < items.length; i++) {
                                                if (items[i] && items[i].id === targetPackId) {
                                                    targetIndex = i
                                                    break
                                                }
                                            }
                                            if (targetIndex < 0) return 0

                                            var itemPitch = 92 // 84px card + 8px spacing
                                            var desiredY = targetIndex * itemPitch
                                            var totalContentHeight = Math.max(0, items.length * itemPitch - 8)
                                            var maxScrollY = Math.max(0, totalContentHeight - packListView.height)
                                            return Math.max(0, Math.min(desiredY, maxScrollY))
                                        }

                                        MouseArea {
                                            id: selectedPackHeaderMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: statsRoot.closePack()
                                        }
                                    }

                                    // Bottom Scrollable Song List
                                    ListView {
                                        id: packSongListView
                                        anchors.top: selectedPackHeaderCard.bottom
                                        anchors.topMargin: 5
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        clip: true
                                        topMargin: 3
                                        model: (selectedPackHeaderCard.pItem && selectedPackHeaderCard.pItem.songs) ? selectedPackHeaderCard.pItem.songs : []
                                        spacing: 6
                                        delegate: packSongDelegate

                                        property real lastSavedContentY: 0
                                        onContentYChanged: {
                                            if (!statisticsHandler || !statisticsHandler.isFavoriteToggling) {
                                                lastSavedContentY = contentY
                                            }
                                        }

                                        function selectedSongIndex() {
                                            if (!statsRoot.currentSong || !model || model.length === 0) return -1
                                            var targetDbId = statsRoot.currentSong.songDbId
                                            var targetArcaeaId = statsRoot.currentSong.arcaeaId
                                            for (var i = 0; i < model.length; i++) {
                                                var s = model[i]
                                                if ((targetDbId !== undefined && s.songDbId === targetDbId) || (targetArcaeaId && (s.arcaeaId === targetArcaeaId || s.id === targetArcaeaId))) {
                                                    return i
                                                }
                                            }
                                            return -1
                                        }

                                        // Synchronous placement (no callLater): used under the snapshot by placeAfterTransition.
                                        function placeAtSelectedSong() {
                                            if (statisticsHandler && statisticsHandler.isFavoriteToggling) {
                                                contentY = lastSavedContentY
                                                return
                                            }
                                            var idx = selectedSongIndex()
                                            if (idx >= 0 && idx < count) positionViewAtIndex(idx, ListView.Contain)
                                        }

                                        function scrollToSelectedSong() {
                                            if (statisticsHandler && statisticsHandler.isFavoriteToggling) {
                                                contentY = lastSavedContentY
                                                return
                                            }
                                            // Under the list/page snapshot placeAfterTransition places the list once; a
                                            // deferred scroll here could jump to a stale index during the fade.
                                            if ((statsRoot.listTransitionRef && statsRoot.listTransitionRef.phase !== "idle") ||
                                                (statsRoot.pageTransitionRef && statsRoot.pageTransitionRef.phase !== "idle")) return
                                            var songIdx = selectedSongIndex()
                                            if (songIdx < 0) return
                                            Qt.callLater(function() {
                                                if (packSongListView.visible) {
                                                    packSongListView.positionViewAtIndex(songIdx, ListView.Contain)
                                                    Qt.callLater(function() {
                                                        if (packSongListView.visible) {
                                                            packSongListView.positionViewAtIndex(songIdx, ListView.Contain)
                                                        }
                                                    })
                                                }
                                            })
                                        }

                                        onModelChanged: scrollToSelectedSong()
                                    }
                                }
                                
                                Connections {
                                    target: statsRoot

                                    function onIsPackModeChanged() {
                                        if (statsRoot.listPaneCovered) {
                                            listScrollConnections.placePending = true
                                            return
                                        }
                                        if (statsRoot.isPackMode && statsRoot.isPackSelected) {
                                            if (typeof packSongListView !== "undefined") {
                                                packSongListView.scrollToSelectedSong()
                                            }
                                        }
                                    }

                                    function onIsGridModeChanged() {
                                        if (statsRoot.isGridMode && !statsRoot.gridViewsLoaded) {
                                            statsRoot.gridViewsLoaded = true
                                        }
                                    }

                                    function onIsPackSelectedChanged() {
                                        if (statsRoot.listPaneCovered) {
                                            listScrollConnections.placePending = true
                                            if (!statsRoot.isPackSelected) {
                                                var prevPackId = selectedPackHeaderCard.pItem ? selectedPackHeaderCard.pItem.id : null
                                                var prevItems = (statisticsHandler ? statsRoot.packItemsValue() : null) || []
                                                var found = false
                                                for (var k = 0; k < prevItems.length; k++) {
                                                    if (prevItems[k] && prevItems[k].id === prevPackId) { found = true; break }
                                                }
                                                if (!found) packListView.contentY = 0
                                            }
                                            return
                                        }
                                        if (statsRoot.isPackSelected) {
                                            if (typeof packSongListView !== "undefined") {
                                                packSongListView.scrollToSelectedSong()
                                            }
                                        } else {
                                            var currentPackId = selectedPackHeaderCard.pItem ? selectedPackHeaderCard.pItem.id : null
                                            var targetIndex = -1
                                            var items = (statisticsHandler ? statsRoot.packItemsValue() : null) || []
                                            for (var i = 0; i < items.length; i++) {
                                                if (items[i] && items[i].id === currentPackId) {
                                                    targetIndex = i
                                                    break
                                                }
                                            }
                                            if (targetIndex < 0) {
                                                packListView.contentY = 0
                                            }
                                        }
                                    }
                                }
                                
                                // Auto-scroll to selected item when list data changes (sort/filter/mode)
                                Connections {
                                    id: listScrollConnections
                                    target: statisticsHandler
                                    property bool isScrollPending: false

                                    function triggerListTransition(mode, isReset) {
                                        triggerScroll(mode, isReset)
                                    }

                                    // Set while listTransition runs its actions: the list is placed once, synchronously,
                                    // when they finish (placeAfterTransition), under the snapshot.
                                    property bool placePending: false
                                    property int placeMode: ListView.Contain

                                    function placeAfterTransition() {
                                        if (!placePending) return
                                        placePending = false
                                        if (statisticsHandler && songListView.visible) {
                                            // positionViewAtIndex applies the pending reset and builds delegates
                                            // only around the target (delegates are fixed height: one pass is exact).
                                            var idx = statisticsHandler.selectedIndex
                                            if (idx >= 0 && idx < songListView.count) {
                                                songListView.positionViewAtIndex(idx, placeMode)
                                            }
                                        } else if (packDetailStackContainer.visible) {
                                            packSongListView.placeAtSelectedSong()
                                        }
                                        // Pack list: contentY was set by the action itself (closePack / deselect).
                                        statsRoot._pm("list_content")
                                    }

                                    function triggerScroll(mode, isReset) {
                                        if (statsRoot.listPaneCovered) {
                                            placePending = true
                                            placeMode = mode
                                            return
                                        }
                                        if (isScrollPending) return
                                        isScrollPending = true

                                        // Pass 1: 뷰포트 인덱스 1차 이동
                                        Qt.callLater(function() {
                                            if (statisticsHandler && songListView.visible) {
                                                var idx = statisticsHandler.selectedIndex
                                                if (idx >= 0 && idx < songListView.count) {
                                                    songListView.positionViewAtIndex(idx, mode)
                                                }
                                            } else if (packDetailStackContainer.visible) {
                                                if (typeof packSongListView !== "undefined") {
                                                    packSongListView.scrollToSelectedSong()
                                                }
                                            }

                                            // Pass 2: delegate 지오메트리 측정 완료 후 정밀 재포지셔닝
                                            Qt.callLater(function() {
                                                isScrollPending = false
                                                if (statisticsHandler && songListView.visible) {
                                                    var idx2 = statisticsHandler.selectedIndex
                                                    if (idx2 >= 0 && idx2 < songListView.count) {
                                                        songListView.positionViewAtIndex(idx2, mode)
                                                    }
                                                }
                                                if (songListView.visible || packListView.visible || packDetailStackContainer.visible) {
                                                    statsRoot._pm("list_content")
                                                }
                                            })
                                        })
                                    }

                                    function onDataChanged() {
                                        // Song <-> Chart 모드 전환 등 리셋 시 Contain 우선: 뷰포트 흔들림 0% 보장
                                        triggerListTransition(ListView.Contain, true)
                                    }
                                    function onDisplayModeChanged() {
                                        triggerListTransition(ListView.Contain, true)
                                    }
                                    function onExpandedPackIdsChanged() {
                                        triggerListTransition(ListView.Contain, true)
                                    }
                                    function onSelectedItemChanged() {
                                        if (statisticsHandler && statisticsHandler.isFavoriteToggling) return
                                        triggerListTransition(ListView.Contain, false)
                                    }
                                }
                                
                                // Delegate Component for ListView
                                Component {
                                    id: listDelegate
                                    Rectangle {
                                        width: ListView.view.width
                                        height: 70
                                        property bool isChildHovered: false
                                        ListView.onReused: isChildHovered = false
                                        readonly property bool isItemHovered: delegateMouse.containsMouse || isChildHovered
                                        color: (!isNarrow && index === currentSongIndex) ? Theme.bgSelected : (isItemHovered ? Theme.bgItemHover : "transparent")
                                        radius: 10
                                        border.width: (!isNarrow && index === currentSongIndex) ? 1 : 0
                                        border.color: Theme.borderSelected
                                        property var rowModel: model
                                        readonly property bool isRowSelected: (!isNarrow && index === currentSongIndex)
                                        
                                        RowLayout {
                                            z: 1
                                            anchors.fill: parent
                                            anchors.leftMargin: 0
                                            anchors.topMargin: 10
                                            anchors.bottomMargin: 10
                                            anchors.rightMargin: 10
                                            spacing: 10
                                            
                                            // Index / Song Favorite Button (Index centered, Heart anchored top)
                                            Item {
                                                Layout.preferredWidth: 22
                                                Layout.fillHeight: true
                                                z: 2

                                                property bool showSongFav: (statisticsHandler && statisticsHandler.displayMode === "song" && rowModel.isSongFavorite) || (isRowSelected && rowModel.isSongFavorite) || isItemHovered

                                                // Center: Index Number (11px, fixed vertical center position)
                                                Text {
                                                    id: songIndexText
                                                    anchors.centerIn: parent
                                                    horizontalAlignment: Text.AlignHCenter
                                                    verticalAlignment: Text.AlignVCenter
                                                    text: index + 1
                                                    font.pixelSize: 11
                                                    color: Theme.textMuted
                                                }

                                                // Top: Song Favorite Button (20x20, anchored above index)
                                                Rectangle {
                                                    id: songFavBtn
                                                    width: 20
                                                    height: 20
                                                    radius: 10
                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                    anchors.bottom: songIndexText.top
                                                    anchors.bottomMargin: 2
                                                    opacity: parent.showSongFav ? 1.0 : 0.0
                                                    property bool effectiveFav: songFavMouse.pressed ? !Boolean(rowModel.isSongFavorite) : Boolean(rowModel.isSongFavorite)
                                                    color: (songFavMouse.containsMouse && !songFavMouse.pressed) ? Theme.favoriteHoverBg : "transparent"

                                                    UiIcon {
                                                        anchors.centerIn: parent
                                                        name: parent.effectiveFav ? "heart_filled" : "heart"
                                                        size: 12
                                                        color: parent.effectiveFav ? Theme.favoriteActive : Theme.favoriteInactive
                                                    }

                                                    MouseArea {
                                                        id: songFavMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onEntered: isChildHovered = true
                                                        onExited: isChildHovered = false
                                                        onClicked: (mouse) => {
                                                            mouse.accepted = true
                                                            var sid = statsRoot.parseValidSongDbId(rowModel.songDbId)
                                                            if (statisticsHandler && sid >= 0) {
                                                                statisticsHandler.toggleSongFavorite(sid)
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                            
                                            // Thumbnail (uses real image with fallback to colored rectangle)
                                            Rectangle { 
                                                id: thumbRect
                                                width: 48; height: 48; radius: 6
                                                color: "transparent"
                                                clip: true
                                                
                                                Image {
                                                    id: thumbImage
                                                    anchors.fill: parent
                                                    anchors.margins: -1 // Slight negative margin to avoid edge artifacts
                                                    source: {
                                                        var _v = statsRoot.thumbnailVersion
                                                        return statsHandler ? statsHandler.getThumbnailPathForDifficulty(rowModel.arcaeaId || "", rowModel.thumbnailDifficulty !== undefined ? rowModel.thumbnailDifficulty : rowModel.difficulty) : ""
                                                    }
                                                    fillMode: Image.PreserveAspectCrop
                                                    asynchronous: true
                                                    cache: true
                                                    smooth: true
                                                    antialiasing: true
                                                    sourceSize: Qt.size(Math.ceil(50 * Theme.screenDpr), Math.ceil(50 * Theme.screenDpr))
                                                    visible: status === Image.Ready
                                                }
                                                

                                            }
                                            
                                            Column {
                                                Layout.fillWidth: true
                                                spacing: 2
                                                Text { 
                                                    text: rowModel.title || ""
                                                    font.family: statsRoot.titleFontFamily
                                                    font.bold: true
                                                    color: Theme.textPrimary
                                                    elide: Text.ElideRight
                                                    width: parent.width
                                                }
                                                Text { 
                                                    text: rowModel.artist || ""
                                                    font.family: statsRoot.titleFontFamily
                                                    font.pixelSize: 11
                                                    color: Theme.textMuted
                                                    elide: Text.ElideRight
                                                    width: parent.width
                                                }
                                            }
                                            
                                            // Dynamic display value (based on sort mode) with difficulty info
                                            Column {
                                                Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                                                spacing: 2
                                                
                                                // Helper properties for sort mode checks
                                                property bool isTitleSort: statisticsHandler && statisticsHandler.sortMode === "title"
                                                property bool isLevelSort: statisticsHandler && statisticsHandler.sortMode === "level"
                                                // Standalone modes: title and level sort show difficulty as main display
                                                property bool isStandaloneMode: isTitleSort || isLevelSort
                                                
                                                // Display value (score, play count, etc.) - hidden in standalone modes
                                                Text {
                                                    anchors.right: parent.right
                                                    text: rowModel.displayValue || ""
                                                    font.bold: true
                                                    font.pixelSize: 13
                                                    color: Theme.listValue
                                                    visible: !parent.isStandaloneMode && rowModel.displayValue && rowModel.displayValue !== ""
                                                }

                                                // Score of the highlighted difficulty (shown when not in score sort)
                                                Text {
                                                    id: highlightedScoreText
                                                    anchors.right: parent.right
                                                    property bool isLevelSort: statisticsHandler && statisticsHandler.sortMode === "level"
                                                    font.pixelSize: 11
                                                    font.bold: isLevelSort
                                                    color: Theme.listValue

                                                    property bool isSongMode: statisticsHandler && statisticsHandler.displayMode === "song"
                                                    property bool isChartMode: statisticsHandler && statisticsHandler.displayMode === "chart"

                                                    // Highlighted diff computed from rowModel directly (avoids forward ref to difficultyRow)
                                                    property int highlightedDiff: {
                                                        if (!statisticsHandler) return -1
                                                        var mode = statisticsHandler.sortMode
                                                        if (mode === "max") return rowModel.bestDiffForMax >= 0 ? rowModel.bestDiffForMax : -1
                                                        if (mode === "recent_played") return rowModel.bestDiffForRecent >= 0 ? rowModel.bestDiffForRecent : -1
                                                        if (mode === "level") return rowModel.bestDiffForLevel >= 0 ? rowModel.bestDiffForLevel : -1
                                                        if (mode === "s_bp") return rowModel.bestDiffForSBp >= 0 ? rowModel.bestDiffForSBp : -1
                                                        if (mode === "perceived_bp") return rowModel.bestDiffForPerceivedBp >= 0 ? rowModel.bestDiffForPerceivedBp : -1
                                                        if (mode === "potential") return rowModel.bestDiffForPotential >= 0 ? rowModel.bestDiffForPotential : -1
                                                        return -1
                                                    }

                                                    property int songModeScore: {
                                                        if (!isSongMode || highlightedDiff < 0) return 0
                                                        var diffs = rowModel.filteredDifficulties || []
                                                        for (var i = 0; i < diffs.length; i++) {
                                                            if (diffs[i].difficulty === highlightedDiff) return diffs[i].score || 0
                                                        }
                                                        return 0
                                                    }
                                                    property bool songModeHasScore: {
                                                        if (!isSongMode || highlightedDiff < 0) return false
                                                        var diffs = rowModel.filteredDifficulties || []
                                                        for (var i = 0; i < diffs.length; i++) {
                                                            if (diffs[i].difficulty === highlightedDiff) return diffs[i].hasScore || false
                                                        }
                                                        return false
                                                    }

                                                    text: {
                                                        if (isSongMode) return songModeHasScore ? songModeScore.toLocaleString(Qt.locale("en_US"), 'f', 0) : "-"
                                                        if (isChartMode) return rowModel.hasScore ? (rowModel.bestScore || 0).toLocaleString(Qt.locale("en_US"), 'f', 0) : "-"
                                                        return ""
                                                    }

                                                    visible: {
                                                        if (!statisticsHandler || statisticsHandler.sortMode === "score") return false
                                                        if (isSongMode) return highlightedDiff >= 0
                                                        return !!isChartMode
                                                    }
                                                }

                                                // Song mode: show all difficulty levels with colors
                                                // In standalone modes: main display (font 13), otherwise secondary info (font 11)
                                                // In specific sort modes, only highlight the "best" difficulty
                                                Row {
                                                    id: difficultyRow
                                                    anchors.right: parent.right
                                                    spacing: 0
                                                    visible: Boolean(statisticsHandler && statisticsHandler.displayMode === "song" && rowModel && rowModel.filteredDifficulties)
                                                    
                                                    // Helper function to get the best difficulty for current sort mode
                                                    // Returns -1 for modes that should highlight all difficulties
                                                    function getBestDiffForSort() {
                                                        if (!statisticsHandler) return -1
                                                        var mode = statisticsHandler.sortMode
                                                        // Check if value is a valid difficulty (>=0), -1 means no data
                                                        if (mode === "score" && rowModel.bestDiffForScore >= 0) return rowModel.bestDiffForScore
                                                        if (mode === "max" && rowModel.bestDiffForMax >= 0) return rowModel.bestDiffForMax
                                                        if (mode === "recent_played" && rowModel.bestDiffForRecent >= 0) return rowModel.bestDiffForRecent
                                                        if (mode === "level" && rowModel.bestDiffForLevel >= 0) return rowModel.bestDiffForLevel
                                                        if (mode === "s_bp" && rowModel.bestDiffForSBp >= 0) return rowModel.bestDiffForSBp
                                                        if (mode === "perceived_bp" && rowModel.bestDiffForPerceivedBp >= 0) return rowModel.bestDiffForPerceivedBp
                                                        if (mode === "potential" && rowModel.bestDiffForPotential >= 0) return rowModel.bestDiffForPotential
                                                        if ((mode === "notes" || mode === "note_count") && rowModel.bestDiffForNoteCount >= 0) return rowModel.bestDiffForNoteCount
                                                        return -1  // No highlighting for other modes (title, total_play_count, length)
                                                    }
                                                    
                                                    property int bestDiff: getBestDiffForSort()
                                                    property bool isStandaloneMode: statisticsHandler && (statisticsHandler.sortMode === "title" || statisticsHandler.sortMode === "level")
                                                    property bool isLevelSort: statisticsHandler && statisticsHandler.sortMode === "level"
                                                    
                                                    readonly property bool needsDetail: DiffLineMarkup.needsDetail(rowModel.filteredDifficulties, isItemHovered, isRowSelected)

                                                    // Common case: the whole line as one StyledText, drawn the same as the per-difficulty
                                                    // Row below (a fast scroll-bar drag builds a whole screen of rows per frame).
                                                    Text {
                                                        id: songDiffLineText
                                                        objectName: "songDiffLineText"
                                                        visible: !difficultyRow.needsDetail
                                                        textFormat: Text.StyledText
                                                        font.pixelSize: difficultyRow.isStandaloneMode ? 13 : 11
                                                        text: visible ? DiffLineMarkup.markup(rowModel.filteredDifficulties, difficultyRow.bestDiff,
                                                                                              function(d) { return Theme.getDiffColor(d.diffColorTag || d.difficulty) },
                                                                                              Theme.textFaint, Theme.textDimmed) : ""

                                                        // Flag badges over the flagged levels: a level-sized box where the Row would put that level,
                                                        // holding the same badge as the per-difficulty Row below (same anchors, so same pixels).
                                                        // Built only for rows with a flag: measuring the levels costs text shaping per row.
                                                        Loader {
                                                            objectName: "songDiffLineBadges"
                                                            active: !difficultyRow.needsDetail && DiffLineMarkup.hasFlags(rowModel.filteredDifficulties)
                                                            sourceComponent: Item {
                                                                Repeater {
                                                                    model: DiffLineMarkup.badgeSlots(rowModel.filteredDifficulties,
                                                                        (difficultyRow.isStandaloneMode ? diffLineSepFm13 : diffLineSepFm11).advanceWidth(" / "),
                                                                        function(s) { return (difficultyRow.isStandaloneMode ? diffLineLevelFm13 : diffLineLevelFm11).advanceWidth(s) })
                                                                    Item {
                                                                        x: modelData.x
                                                                        width: modelData.w
                                                                        height: songDiffLineText.height
                                                                        Loader {
                                                                            readonly property var chart: modelData.d
                                                                            property bool isValueAbove: Boolean((highlightedScoreText && highlightedScoreText.visible) || (!difficultyRow.isStandaloneMode && rowModel.displayValue && rowModel.displayValue !== ""))
                                                                            property string lvlStr: String(chart.level || "")
                                                                            z: 10
                                                                            anchors.horizontalCenter: parent.horizontalCenter
                                                                            anchors.horizontalCenterOffset: (lvlStr === "10" || lvlStr === "11") ? 1 : 0
                                                                            anchors.top: isValueAbove ? parent.bottom : undefined
                                                                            anchors.bottom: isValueAbove ? undefined : parent.top
                                                                            anchors.topMargin: isValueAbove ? -3 : 0
                                                                            anchors.bottomMargin: isValueAbove ? 0 : -2
                                                                            sourceComponent: Row {
                                                                                spacing: -2
                                                                                readonly property real flagOpacity: (difficultyRow.bestDiff < 0 || modelData.d.difficulty === difficultyRow.bestDiff) ? 1.0 : 0.4
                                                                                Repeater {
                                                                                    model: DiffLineMarkup.flagsOf(modelData.d)
                                                                                    SheetFlag { flag: modelData; size: 6; opacity: parent.flagOpacity }
                                                                                }
                                                                            }
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }

                                                    // Rows with chart hearts (hovered row, favorite chart on the selected row) build one item
                                                    // set per difficulty: the hearts sit between the levels and tighten the separators.
                                                    Loader {
                                                        objectName: "songDiffLineDetail"
                                                        active: difficultyRow.needsDetail
                                                        visible: active
                                                        sourceComponent: Row {
                                                            spacing: 0
                                                            Repeater {
                                                                model: rowModel.filteredDifficulties || []
                                                        
                                                                Row {
                                                                    property bool isHighlighted: {
                                                                        // In title sort or modes without best tracking, highlight all
                                                                        if (difficultyRow.bestDiff < 0) return true
                                                                        // Otherwise, only highlight if this is the best difficulty
                                                                        return modelData.difficulty === difficultyRow.bestDiff
                                                                    }
                                                                    spacing: 0
                                                                    // Separator (before each item except the first)
                                                                    Text {
                                                                        text: (index > 0 && (function() { var l = rowModel.filteredDifficulties || []; var p = l[index - 1]; return Boolean(p && p.isFavorite && isRowSelected) || isItemHovered })()) ? "/ " : " / "
                                                                        font.pixelSize: difficultyRow.isStandaloneMode ? 13 : 11
                                                                        color: Theme.textFaint
                                                                        visible: index > 0
                                                                    }
                                                                    // Level with difficulty color (or gray if not highlighted)
                                                                    Item {
                                                                        width: levelText.width
                                                                        height: levelText.height
                                                                        Text {
                                                                            id: levelText
                                                                            text: String(modelData.level || "")
                                                                            font.bold: true
                                                                            font.pixelSize: difficultyRow.isStandaloneMode ? 13 : 11
                                                                            color: isHighlighted ? Theme.getDiffColor(modelData.diffColorTag || modelData.difficulty) : Theme.textDimmed
                                                                        }
                                                                        // Floating badge overlay. Created only for charts that carry a flag: rows are
                                                                        // built in bulk (a fast scroll-bar drag builds a whole screen per frame) and
                                                                        // three hidden SheetFlag icons per difficulty dominated a row's creation cost.
                                                                        Loader {
                                                                            property bool isValueAbove: Boolean((highlightedScoreText && highlightedScoreText.visible) || (!difficultyRow.isStandaloneMode && rowModel.displayValue && rowModel.displayValue !== ""))
                                                                            property string lvlStr: String(modelData.level || "")
                                                                            z: 10
                                                                            anchors.horizontalCenter: parent.horizontalCenter
                                                                            anchors.horizontalCenterOffset: (lvlStr === "10" || lvlStr === "11") ? 1 : 0
                                                                            anchors.top: isValueAbove ? parent.bottom : undefined
                                                                            anchors.bottom: isValueAbove ? undefined : parent.top
                                                                            anchors.topMargin: isValueAbove ? -3 : 0
                                                                            anchors.bottomMargin: isValueAbove ? 0 : -2
                                                                            active: (modelData.ignoreChart || false) || (modelData.skillIssues || false) || (modelData.hardBpm || false)
                                                                            visible: active
                                                                            sourceComponent: Row {
                                                                                spacing: -2
                                                                                SheetFlag {
                                                                                    flag: "trap"
                                                                                    size: 6
                                                                                    visible: modelData.ignoreChart || false
                                                                                    opacity: isHighlighted ? 1.0 : 0.4
                                                                                }
                                                                                SheetFlag {
                                                                                    flag: "individual"
                                                                                    size: 6
                                                                                    visible: modelData.skillIssues || false
                                                                                    opacity: isHighlighted ? 1.0 : 0.4
                                                                                }
                                                                                SheetFlag {
                                                                                    flag: "hard_bpm"
                                                                                    size: 6
                                                                                    visible: modelData.hardBpm || false
                                                                                    opacity: isHighlighted ? 1.0 : 0.4
                                                                                }
                                                                            }
                                                                        }
                                                                    }

                                                                    // Zero Space Chart Favorite Button (13x13)
                                                                    // Created only while shown (selected favorite or hovered row), for the same
                                                                    // bulk-creation reason as the flag badge above.
                                                                    Loader {
                                                                        z: 2
                                                                        property bool showChartFav: Boolean((isRowSelected && modelData.isFavorite) || isItemHovered)
                                                                        active: showChartFav
                                                                        visible: active
                                                                        width: active ? 13 : 0
                                                                        height: 13
                                                                        anchors.verticalCenter: parent.verticalCenter
                                                                        sourceComponent: Rectangle {
                                                                            id: chartFavBtn
                                                                            width: 13
                                                                            height: 13
                                                                            radius: 6.5
                                                                            clip: true
                                                                            property bool effectiveFav: chartFavMouse.pressed ? !Boolean(modelData.isFavorite) : Boolean(modelData.isFavorite)
                                                                            color: (chartFavMouse.containsMouse && !chartFavMouse.pressed) ? Theme.favoriteHoverBg : "transparent"

                                                                            FavGlyph {
                                                                                filled: parent.effectiveFav
                                                                                pixelSize: 9
                                                                                glyphColor: parent.effectiveFav ? Theme.favoriteActive : Theme.favoriteInactive
                                                                            }

                                                                            MouseArea {
                                                                                id: chartFavMouse
                                                                                anchors.fill: parent
                                                                                hoverEnabled: true
                                                                                cursorShape: Qt.PointingHandCursor
                                                                                onEntered: isChildHovered = true
                                                                                onExited: isChildHovered = false
                                                                                onClicked: (mouse) => {
                                                                                    mouse.accepted = true
                                                                                    if (statisticsHandler && rowModel.arcaeaId) {
                                                                                        statisticsHandler.toggleChartFavorite(rowModel.arcaeaId, modelData.difficulty)
                                                                                    }
                                                                                }
                                                                            }
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }

                                                    // BP value in parentheses for level sort (song mode)
                                                    Text {
                                                        text: " (" + (rowModel.bp ? rowModel.bp.toFixed(1) : "0.0") + ")"
                                                        font.bold: true
                                                        font.pixelSize: 13
                                                        color: Theme.listValue
                                                        visible: Boolean(difficultyRow.isLevelSort && rowModel && Number(rowModel.bp) > 0)
                                                    }
                                                }
                                                
                                                // Chart mode: show "BYD 9+" format with optional BP
                                                // In standalone modes: main display (font 13), otherwise secondary info (font 11)
                                                Row {
                                                    anchors.right: parent.right
                                                    spacing: 0
                                                    visible: statisticsHandler && statisticsHandler.displayMode === "chart"
                                                    
                                                    property bool isStandaloneMode: statisticsHandler && (statisticsHandler.sortMode === "title" || statisticsHandler.sortMode === "level")
                                                    property bool isLevelSort: statisticsHandler && statisticsHandler.sortMode === "level"
                                                    
                                                    // Difficulty name + level with floating badge
                                                    Item {
                                                        property bool isStandaloneMode: parent.isStandaloneMode
                                                        width: chartLevelRow.width
                                                        height: chartLevelRow.height
                                                        
                                                        Row {
                                                            id: chartLevelRow
                                                            spacing: 0
                                                            Text {
                                                                text: (rowModel.difficultyName ? rowModel.difficultyName + " " : "")
                                                                font.bold: true
                                                                font.pixelSize: parent.parent.isStandaloneMode ? 13 : 11
                                                                color: Theme.getDiffColor(rowModel.diffColorTag || rowModel.difficulty)
                                                            }
                                                            Text {
                                                                id: chartLevelNumText
                                                                text: String(rowModel.level || "")
                                                                font.bold: true
                                                                font.pixelSize: parent.parent.isStandaloneMode ? 13 : 11
                                                                color: Theme.getDiffColor(rowModel.diffColorTag || rowModel.difficulty)
                                                            }

                                                            // Chart Favorite Button (Chart Mode, 13x13). Created only while shown: every List row
                                                            // otherwise builds this hidden icon too (rows are built in bulk during a scroll-bar drag).
                                                            Loader {
                                                                z: 2
                                                                property bool showSingleFav: Boolean(rowModel.isChartFavorite || isItemHovered || isRowSelected)
                                                                active: showSingleFav
                                                                visible: active
                                                                width: active ? 13 : 0
                                                                height: 13
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                sourceComponent: Rectangle {
                                                                    id: singleChartFavItem
                                                                    width: 13
                                                                    height: 13
                                                                    radius: 6.5
                                                                    clip: true
                                                                    property bool effectiveFav: singleChartFavMouse.pressed ? !Boolean(rowModel.isChartFavorite) : Boolean(rowModel.isChartFavorite)
                                                                    color: (singleChartFavMouse.containsMouse && !singleChartFavMouse.pressed) ? Theme.favoriteHoverBg : "transparent"

                                                                    FavGlyph {
                                                                        filled: parent.effectiveFav
                                                                        pixelSize: 10
                                                                        glyphColor: parent.effectiveFav ? Theme.favoriteActive : Theme.favoriteInactive
                                                                    }

                                                                    MouseArea {
                                                                        id: singleChartFavMouse
                                                                        anchors.fill: parent
                                                                        hoverEnabled: true
                                                                        cursorShape: Qt.PointingHandCursor
                                                                        onEntered: isChildHovered = true
                                                                        onExited: isChildHovered = false
                                                                        onClicked: (mouse) => {
                                                                            mouse.accepted = true
                                                                            if (statisticsHandler && rowModel.arcaeaId) {
                                                                                statisticsHandler.toggleChartFavorite(rowModel.arcaeaId, rowModel.difficulty)
                                                                            }
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }

                                                        // Floating badge overlay (created only for a flagged chart, like the song-mode badges)
                                                        Loader {
                                                            property bool isValueAbove: Boolean((highlightedScoreText && highlightedScoreText.visible) || (!(statisticsHandler && (statisticsHandler.sortMode === "title" || statisticsHandler.sortMode === "level")) && rowModel.displayValue && rowModel.displayValue !== ""))
                                                            property string lvlStr: String(rowModel.level || "")
                                                            z: 10
                                                            anchors.horizontalCenter: parent.left
                                                            anchors.horizontalCenterOffset: chartLevelRow.x + chartLevelNumText.x + chartLevelNumText.width / 2 + ((lvlStr === "10" || lvlStr === "11") ? 1 : 0)
                                                            anchors.top: isValueAbove ? parent.bottom : undefined
                                                            anchors.bottom: isValueAbove ? undefined : parent.top
                                                            anchors.topMargin: isValueAbove ? -3 : 0
                                                            anchors.bottomMargin: isValueAbove ? 0 : -2
                                                            active: (rowModel.ignoreChart || false) || (rowModel.skillIssues || false) || (rowModel.hardBpm || false)
                                                            visible: active
                                                            sourceComponent: Row {
                                                                spacing: -2
                                                                SheetFlag {
                                                                    flag: "trap"
                                                                    size: 6
                                                                    visible: rowModel.ignoreChart || false
                                                                }
                                                                SheetFlag {
                                                                    flag: "individual"
                                                                    size: 6
                                                                    visible: rowModel.skillIssues || false
                                                                }
                                                                SheetFlag {
                                                                    flag: "hard_bpm"
                                                                    size: 6
                                                                    visible: rowModel.hardBpm || false
                                                                }
                                                            }
                                                        }
                                                    }
                                                    
                                                    // BP value in parentheses for level sort (chart mode)
                                                    Text {
                                                        text: " (" + (rowModel.bp ? rowModel.bp.toFixed(1) : "0.0") + ")"
                                                        font.bold: true
                                                        font.pixelSize: 13
                                                        color: Theme.listValue
                                                        visible: Boolean(parent.isLevelSort && rowModel && Number(rowModel.bp) > 0)
                                                        anchors.bottom: parent.bottom
                                                    }
                                                }
                                            }
                                        }
                                        
                                        MouseArea {
                                            id: delegateMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (statisticsHandler) statisticsHandler.selectItem(index)
                                                // Scroll just enough to fully show the item if partially visible at edges
                                                songListView.positionViewAtIndex(index, ListView.Contain)
                                                if (isNarrow) mobileStack.push(detailPageComponent)
                                            }
                                        }
                                    }
                                }

                                // Delegate Component for Pack ListView
                                Component {
                                    id: packDelegate

                                    Rectangle {
                                        id: packDelegateRoot
                                        width: ListView.view ? ListView.view.width : parent.width
                                        height: 84
                                        Layout.preferredHeight: 84
                                        radius: 10
                                        property bool isChildHovered: false
                                        readonly property bool isItemHovered: packHeaderMouse.containsMouse || isChildHovered
                                        color: isItemHovered ? Theme.bgItemHover : Theme.bgCard
                                        border.width: 0
                                        clip: true
                                        property var packItem: modelData

                                        // 1. Bottom Mini 7-stage clear lamp bar (Absolute bottom-pinned)
                                        Item {
                                            id: packMiniBarItem
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            anchors.leftMargin: 12
                                            anchors.rightMargin: 12
                                            anchors.bottomMargin: 7
                                            height: 5
                                            clip: true

                                            Rectangle {
                                                id: miniBarBg
                                                anchors.fill: parent
                                                radius: 2.5
                                                color: Theme.isDarkMode ? "#35353E" : "#E2E2E8"
                                                clip: true

                                                Row {
                                                    anchors.fill: parent
                                                    spacing: 0

                                                    property var lamps: packItem.lamp_counts || ({})
                                                    property int totalC: (packItem.all_count && packItem.all_count > 0) ? packItem.all_count : 1
                                                    property real w: miniBarBg.width

                                                    Rectangle {
                                                        height: parent.height
                                                        width: parent.lamps.pm ? (parent.lamps.pm / parent.totalC) * parent.w : 0
                                                        color: Theme.clearPureMemory
                                                    }
                                                    Rectangle {
                                                        height: parent.height
                                                        width: parent.lamps.fr ? (parent.lamps.fr / parent.totalC) * parent.w : 0
                                                        color: Theme.clearFullRecall
                                                    }
                                                    Rectangle {
                                                        height: parent.height
                                                        width: parent.lamps.hard ? (parent.lamps.hard / parent.totalC) * parent.w : 0
                                                        color: Theme.clearHard
                                                    }
                                                    Rectangle {
                                                        height: parent.height
                                                        width: parent.lamps.complete ? (parent.lamps.complete / parent.totalC) * parent.w : 0
                                                        color: Theme.clearComplete
                                                    }
                                                    Rectangle {
                                                        height: parent.height
                                                        width: parent.lamps.easy ? (parent.lamps.easy / parent.totalC) * parent.w : 0
                                                        color: Theme.clearEasy
                                                    }
                                                    Rectangle {
                                                        height: parent.height
                                                        width: parent.lamps.lost ? (parent.lamps.lost / parent.totalC) * parent.w : 0
                                                        color: Theme.clearLost
                                                    }
                                                    Rectangle {
                                                        height: parent.height
                                                        width: parent.lamps.unplayed ? (parent.lamps.unplayed / parent.totalC) * parent.w : 0
                                                        color: Theme.scoreRankNone
                                                    }
                                                }
                                            }
                                        }

                                        // 2. Main Content Area (Independent from mini bar, fills between card top and mini bar)
                                        Item {
                                            id: packContentArea
                                            z: 1
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.top: parent.top
                                            anchors.bottom: packMiniBarItem.top
                                            anchors.leftMargin: 12
                                            anchors.rightMargin: 12
                                            anchors.topMargin: 7
                                            anchors.bottomMargin: 6

                                            // Left Area: Pack Name / Songs Count (Independent vertical centering)
                                            RowLayout {
                                                anchors.left: parent.left
                                                anchors.right: packRightArea.left
                                                anchors.rightMargin: 12
                                                anchors.top: parent.top
                                                anchors.bottom: parent.bottom
                                                spacing: 8

                                                // Pack Index / Pack Favorite Button (Index centered, Heart anchored top)
                                                Item {
                                                    Layout.preferredWidth: 22
                                                    Layout.fillHeight: true
                                                    z: 2

                                                    property bool isSelected: statsRoot.isPackSelected && selectedPackHeaderCard.pItem && selectedPackHeaderCard.pItem.id === packItem.id
                                                    property bool showPackFav: packItem.isPackFavorite || isSelected || isItemHovered
                                                    property bool canFavoritePack: packItem.isPackFavoritable !== false

                                                    // Center: Index Number (11px, fixed vertical center position)
                                                    Text {
                                                        id: packIndexText
                                                        anchors.centerIn: parent
                                                        horizontalAlignment: Text.AlignHCenter
                                                        verticalAlignment: Text.AlignVCenter
                                                        text: index + 1
                                                        font.pixelSize: 11
                                                        color: Theme.textMuted
                                                    }

                                                    // Top: Pack Favorite Button (20x20, anchored above index)
                                                    Rectangle {
                                                        id: packFavBtn
                                                        visible: parent.canFavoritePack
                                                        width: 20
                                                        height: 20
                                                        radius: 10
                                                        anchors.horizontalCenter: parent.horizontalCenter
                                                        anchors.bottom: packIndexText.top
                                                        anchors.bottomMargin: 2
                                                        opacity: parent.showPackFav ? 1.0 : 0.0
                                                        property bool effectiveFav: packFavMouse.pressed ? !packItem.isPackFavorite : packItem.isPackFavorite
                                                        color: (packFavMouse.containsMouse && !packFavMouse.pressed) ? Theme.favoriteHoverBg : "transparent"

                                                        UiIcon {
                                                            anchors.centerIn: parent
                                                            name: parent.effectiveFav ? "heart_filled" : "heart"
                                                            size: 12
                                                            color: parent.effectiveFav ? Theme.favoriteActive : Theme.favoriteInactive
                                                        }

                                                        MouseArea {
                                                            id: packFavMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onEntered: isChildHovered = true
                                                            onExited: isChildHovered = false
                                                            onClicked: (mouse) => {
                                                                mouse.accepted = true
                                                                if (statisticsHandler && packItem.name) {
                                                                    statisticsHandler.togglePackFavorite(packItem.name)
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    Layout.alignment: Qt.AlignVCenter
                                                    spacing: 2

                                                    Text {
                                                        Layout.fillWidth: true
                                                        text: Theme.packDisplayName(packItem.name)
                                                        font.family: statsRoot.titleFontFamily
                                                        font.bold: true
                                                        font.pixelSize: 13
                                                        color: Theme.textPrimary
                                                        elide: Text.ElideRight
                                                    }

                                                    Text {
                                                        Layout.fillWidth: true
                                                        text: qsTr("%1 songs • %2 charts").arg(packItem.song_count || 0).arg(packItem.chart_count || 0)
                                                        font.pixelSize: 11
                                                        color: Theme.textMuted
                                                        elide: Text.ElideRight
                                                    }
                                                }
                                            }

                                            // Right Area: 3-Tier Branch Layout (Case 1: Rep Song Option 2, Case 2: Display Value Grid, Case 3: Standalone Counts)
                                            Item {
                                                id: packRightArea
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.bottom: parent.bottom
                                                width: Math.max(
                                                    hasRepSong ? packRepCapsule.implicitWidth : (hasDisplayVal ? packDisplayValCol.implicitWidth : 0),
                                                    hasRepSong ? packCountsText.implicitWidth : (hasDisplayVal ? 0 : packStandaloneCountsText.implicitWidth)
                                                )

                                                readonly property bool hasRepSong: Boolean(packItem.top_representative && packItem.top_representative.has_song)
                                                readonly property bool hasDisplayVal: Boolean(!hasRepSong && packItem.displayValue && packItem.displayValue !== "")

                                                // ==========================================
                                                // Case 1: Representative Song with Capsule Box (Option 2: 30x30 Thumb, 34px Capsule, ~9.5px Gap)
                                                // ==========================================
                                                Rectangle {
                                                    id: packRepCapsule
                                                    visible: packRightArea.hasRepSong
                                                    anchors.right: parent.right
                                                    anchors.top: parent.top
                                                    anchors.topMargin: 1
                                                    implicitWidth: packRepSongRow.implicitWidth + 10
                                                    implicitHeight: packRepSongRow.implicitHeight + 4
                                                    radius: 5
                                                    color: Theme.bgCapsule
                                                    border.width: 1
                                                    border.color: Theme.borderSubtle

                                                    RowLayout {
                                                        id: packRepSongRow
                                                        anchors.centerIn: parent
                                                        spacing: 5

                                                        // Song stats (right-aligned, 2 lines without title)
                                                        ColumnLayout {
                                                            spacing: 0
                                                            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter

                                                            Text {
                                                                Layout.alignment: Qt.AlignRight
                                                                text: packItem.top_representative ? (packItem.top_representative.value_str || "") : ""
                                                                font.bold: true
                                                                font.pixelSize: 12
                                                                color: (packItem.top_representative && packItem.top_representative.is_max) ? Theme.maxHighlight : Theme.listValue
                                                            }

                                                            Text {
                                                                Layout.alignment: Qt.AlignRight
                                                                visible: text !== ""
                                                                text: packItem.top_representative ? (packItem.top_representative.diff_with_level || "") : ""
                                                                font.bold: true
                                                                font.pixelSize: 10
                                                                color: packItem.top_representative ? Theme.getDiffColor(packItem.top_representative.diff_color_tag) : Theme.textMuted
                                                            }
                                                        }

                                                        // Thumbnail (30x30) on right
                                                        Rectangle {
                                                            width: 30
                                                            height: 30
                                                            radius: 4
                                                            clip: true
                                                            color: "transparent"

                                                            Image {
                                                                id: packTopThumb
                                                                anchors.fill: parent
                                                                source: {
                                                                    var _v = statsRoot.thumbnailVersion
                                                                    return ((statsHandler || statisticsHandler) && packItem.top_representative && packItem.top_representative.song_id) ? (statsHandler || statisticsHandler).getThumbnailPathForDifficulty(packItem.top_representative.song_id, packItem.top_representative.diff_index >= 0 ? packItem.top_representative.diff_index : 2) : ""
                                                                }
                                                                fillMode: Image.PreserveAspectCrop
                                                                asynchronous: true
                                                                cache: true
                                                                smooth: true
                                                                antialiasing: true
                                                                visible: status === Image.Ready
                                                            }


                                                        }
                                                    }
                                                }

                                                // Case 1 Counts Container: Vertically centered in remaining space between capsule and mini bar
                                                Item {
                                                    id: packCountsContainer
                                                    visible: packRightArea.hasRepSong
                                                    anchors.right: parent.right
                                                    anchors.left: parent.left
                                                    anchors.top: packRepCapsule.bottom
                                                    anchors.bottom: parent.bottom

                                                    Text {
                                                        id: packCountsText
                                                        anchors.right: parent.right
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        anchors.verticalCenterOffset: 2.5
                                                        textFormat: Text.StyledText
                                                        font.bold: true
                                                        font.pixelSize: 11
                                                        text: "<font color='" + Theme.clearFullRecall + "'>" + (packItem.frpm_count || 0) + "</font><font color='" + Theme.textMuted + "'> - </font><font color='" + Theme.clearComplete + "'>" + (packItem.clr_count || 0) + "</font><font color='" + Theme.textMuted + "'> - </font><font color='" + Theme.textMuted + "'>" + (packItem.all_count || 0) + "</font>"
                                                    }
                                                }

                                                // ==========================================
                                                // Case 2: Other Display Value (Line 1 = displayValue 13px bold, Line 2 = counts 11px bold)
                                                // 1:1 Horizontal Alignment with Left Area (Pack Name & Songs Count)
                                                // ==========================================
                                                ColumnLayout {
                                                    id: packDisplayValCol
                                                    visible: packRightArea.hasDisplayVal
                                                    anchors.right: parent.right
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    spacing: 2

                                                    Text {
                                                        Layout.alignment: Qt.AlignRight
                                                        text: packItem.displayValue || ""
                                                        font.bold: true
                                                        font.pixelSize: 13
                                                        color: Theme.listValue
                                                    }

                                                    Text {
                                                        Layout.alignment: Qt.AlignRight
                                                        textFormat: Text.StyledText
                                                        font.bold: true
                                                        font.pixelSize: 11
                                                        text: "<font color='" + Theme.clearFullRecall + "'>" + (packItem.frpm_count || 0) + "</font><font color='" + Theme.textMuted + "'> - </font><font color='" + Theme.clearComplete + "'>" + (packItem.clr_count || 0) + "</font><font color='" + Theme.textMuted + "'> - </font><font color='" + Theme.textMuted + "'>" + (packItem.all_count || 0) + "</font>"
                                                    }
                                                }

                                                // ==========================================
                                                // Case 3: Title Mode (Standalone centered counts 13px bold)
                                                // ==========================================
                                                Text {
                                                    id: packStandaloneCountsText
                                                    visible: !packRightArea.hasRepSong && !packRightArea.hasDisplayVal
                                                    anchors.right: parent.right
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    textFormat: Text.StyledText
                                                    font.bold: true
                                                    font.pixelSize: 13
                                                    text: "<font color='" + Theme.clearFullRecall + "'>" + (packItem.frpm_count || 0) + "</font><font color='" + Theme.textMuted + "'> - </font><font color='" + Theme.clearComplete + "'>" + (packItem.clr_count || 0) + "</font><font color='" + Theme.textMuted + "'> - </font><font color='" + Theme.textMuted + "'>" + (packItem.all_count || 0) + "</font>"
                                                }
                                            }
                                        }

                                        MouseArea {
                                            id: packHeaderMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: statsRoot.openPack(packItem.id)
                                        }
                                    }
                                }

                                // Delegate Component for Pack's Sub-Songs in Stack View
                                Component {
                                    id: packSongDelegate

                                    Rectangle {
                                        id: songItemRect
                                        width: ListView.view ? ListView.view.width : parent.width
                                        height: 70
                                        radius: 10

                                        property var songItemData: modelData
                                        readonly property bool isSelected: (typeof statsRoot !== "undefined" && !statsRoot.isNarrow) && Boolean(
                                            statisticsHandler && !statisticsHandler.isPackDetailView && statsRoot.currentSong &&
                                            (statsRoot.currentSong.songDbId !== undefined && songItemData.songDbId !== undefined ?
                                                statsRoot.currentSong.songDbId === songItemData.songDbId :
                                                (statsRoot.currentSong.arcaeaId && statsRoot.currentSong.arcaeaId === (songItemData.arcaeaId || songItemData.id)))
                                        )
                                        property bool isChildHovered: false
                                        readonly property bool isItemHovered: songItemHover.containsMouse || isChildHovered

                                        color: isSelected ? Theme.bgSelected : (isItemHovered ? Theme.bgItemHover : "transparent")
                                        border.width: isSelected ? 1 : 0
                                        border.color: Theme.borderSelected

                                        RowLayout {
                                            z: 1
                                            anchors.fill: parent
                                            anchors.leftMargin: 8
                                            anchors.topMargin: 10
                                            anchors.bottomMargin: 10
                                            anchors.rightMargin: 10
                                            spacing: 10

                                            // Index / Song Favorite Button (Index centered, Heart anchored top)
                                            Item {
                                                Layout.preferredWidth: 22
                                                Layout.fillHeight: true
                                                z: 2

                                                property bool showSongFav: Boolean(songItemData && songItemData.isSongFavorite) || isItemHovered || songItemRect.isSelected

                                                // Center: Index Number (11px, fixed vertical center position)
                                                Text {
                                                    id: packSongIndexText
                                                    anchors.centerIn: parent
                                                    horizontalAlignment: Text.AlignHCenter
                                                    verticalAlignment: Text.AlignVCenter
                                                    text: index + 1
                                                    font.pixelSize: 11
                                                    color: Theme.textMuted
                                                }

                                                // Top: Song Favorite Button (20x20, anchored above index)
                                                Rectangle {
                                                    id: packSongFavBtn
                                                    width: 20
                                                    height: 20
                                                    radius: 10
                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                    anchors.bottom: packSongIndexText.top
                                                    anchors.bottomMargin: 2
                                                    opacity: parent.showSongFav ? 1.0 : 0.0
                                                    property bool isSongFav: Boolean(songItemData && songItemData.isSongFavorite)
                                                    property bool effectiveFav: packSongFavMouse.pressed ? !isSongFav : isSongFav
                                                    color: (packSongFavMouse.containsMouse && !packSongFavMouse.pressed) ? Theme.favoriteHoverBg : "transparent"

                                                    UiIcon {
                                                        anchors.centerIn: parent
                                                        name: parent.effectiveFav ? "heart_filled" : "heart"
                                                        size: 12
                                                        color: parent.effectiveFav ? Theme.favoriteActive : Theme.favoriteInactive
                                                    }

                                                    MouseArea {
                                                        id: packSongFavMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onEntered: isChildHovered = true
                                                        onExited: isChildHovered = false
                                                        onClicked: (mouse) => {
                                                            mouse.accepted = true
                                                            var sid = songItemData ? statsRoot.parseValidSongDbId(songItemData.songDbId) : -1
                                                            if (statisticsHandler && sid >= 0) {
                                                                statisticsHandler.toggleSongFavorite(sid)
                                                            }
                                                        }
                                                    }
                                                }
                                            }

                                            // Thumbnail (jacket image with fallback)
                                            Rectangle {
                                                id: thumbRect
                                                width: 48
                                                height: 48
                                                radius: 6
                                                color: "transparent"
                                                clip: true

                                                Image {
                                                    id: thumbImage
                                                    anchors.fill: parent
                                                    anchors.margins: -1
                                                    asynchronous: true
                                                    cache: true
                                                    source: {
                                                        var _v = statsRoot.thumbnailVersion
                                                        return (statsHandler || statisticsHandler) ? (statsHandler || statisticsHandler).getThumbnailPathForDifficulty(songItemData.arcaeaId || songItemData.id || "", songItemData.thumbnailDifficulty !== undefined ? songItemData.thumbnailDifficulty : 2) : ""
                                                    }
                                                    fillMode: Image.PreserveAspectCrop
                                                    smooth: true
                                                    antialiasing: true
                                                    sourceSize: Qt.size(Math.ceil(50 * Theme.screenDpr), Math.ceil(50 * Theme.screenDpr))
                                                    visible: status === Image.Ready
                                                }


                                            }

                                            // Title & Artist
                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 2

                                                Text {
                                                    Layout.fillWidth: true
                                                    text: songItemData.title || ""
                                                    font.family: statsRoot.titleFontFamily
                                                    font.bold: true
                                                    font.pixelSize: 13
                                                    color: Theme.textPrimary
                                                    elide: Text.ElideRight
                                                }

                                                Text {
                                                    Layout.fillWidth: true
                                                    text: songItemData.artist || ""
                                                    font.family: statsRoot.titleFontFamily
                                                    font.pixelSize: 11
                                                    color: Theme.textMuted
                                                    elide: Text.ElideRight
                                                }
                                            }

                                            // Right: Difficulties Slash Bar
                                            ColumnLayout {
                                                Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                                                spacing: 2

                                                readonly property bool isTitleSort: Boolean(statisticsHandler && statisticsHandler.sortMode === "title")
                                                readonly property bool isVersionSort: Boolean(statisticsHandler && statisticsHandler.sortMode === "version")
                                                readonly property bool isLevelSort: Boolean(statisticsHandler && statisticsHandler.sortMode === "level")
                                                readonly property bool isStandaloneMode: isTitleSort || isVersionSort || isLevelSort

                                                // Highlighted diff computed from songItemData
                                                property int highlightedDiff: {
                                                    if (!statisticsHandler) return -1
                                                    var mode = statisticsHandler.sortMode
                                                    if (mode === "max") return songItemData.bestDiffForMax >= 0 ? songItemData.bestDiffForMax : -1
                                                    if (mode === "recent_played") return songItemData.bestDiffForRecent >= 0 ? songItemData.bestDiffForRecent : -1
                                                    if (mode === "level") return songItemData.bestDiffForLevel >= 0 ? songItemData.bestDiffForLevel : -1
                                                    if (mode === "s_bp") return songItemData.bestDiffForSBp >= 0 ? songItemData.bestDiffForSBp : -1
                                                    if (mode === "perceived_bp") return songItemData.bestDiffForPerceivedBp >= 0 ? songItemData.bestDiffForPerceivedBp : -1
                                                    if (mode === "potential") return songItemData.bestDiffForPotential >= 0 ? songItemData.bestDiffForPotential : -1
                                                    if ((mode === "notes" || mode === "note_count") && songItemData.bestDiffForNoteCount >= 0) return songItemData.bestDiffForNoteCount
                                                    return -1
                                                }

                                                // Display Value (score, MAX, play count, BPM, etc.)
                                                Text {
                                                    Layout.alignment: Qt.AlignRight
                                                    text: songItemData.displayValue || ""
                                                    font.bold: true
                                                    font.pixelSize: 13
                                                    color: (text === "MAX") ? Theme.maxHighlight : Theme.listValue
                                                    visible: !parent.isStandaloneMode && text !== ""
                                                }

                                                // Score of the highlighted difficulty (shown when not in score sort)
                                                Text {
                                                    id: packSongHighlightedScoreText
                                                    Layout.alignment: Qt.AlignRight
                                                    property bool isLevelSort: statisticsHandler && statisticsHandler.sortMode === "level"
                                                    font.pixelSize: 11
                                                    font.bold: isLevelSort
                                                    color: Theme.listValue
                                                    property int highlightedDiff: parent.highlightedDiff
                                                    property int songScore: {
                                                        if (highlightedDiff < 0) return 0
                                                        var diffs = songItemData.filteredDifficulties || []
                                                        for (var i = 0; i < diffs.length; i++) {
                                                            if (diffs[i].difficulty === highlightedDiff) return diffs[i].score || 0
                                                        }
                                                        return 0
                                                    }
                                                    property bool songHasScore: {
                                                        if (highlightedDiff < 0) return false
                                                        var diffs = songItemData.filteredDifficulties || []
                                                        for (var i = 0; i < diffs.length; i++) {
                                                            if (diffs[i].difficulty === highlightedDiff) return diffs[i].hasScore || false
                                                        }
                                                        return false
                                                    }
                                                    text: songHasScore ? songScore.toLocaleString(Qt.locale("en_US"), 'f', 0) : "-"
                                                    visible: Boolean(statisticsHandler && statisticsHandler.sortMode !== "score" && statisticsHandler.sortMode !== "notes" && statisticsHandler.sortMode !== "note_count" && !parent.isStandaloneMode && highlightedDiff >= 0)
                                                }

                                                // Difficulties Slash Bar
                                                Row {
                                                    id: packSongDifficultyRow
                                                    Layout.alignment: Qt.AlignRight
                                                    spacing: 0
                                                    visible: Boolean(songItemData.filteredDifficulties && songItemData.filteredDifficulties.length > 0)

                                                    function getBestDiffForSort() {
                                                        if (!statisticsHandler) return -1
                                                        var mode = statisticsHandler.sortMode
                                                        if (mode === "score" && songItemData.bestDiffForScore >= 0) return songItemData.bestDiffForScore
                                                        if (mode === "max" && songItemData.bestDiffForMax >= 0) return songItemData.bestDiffForMax
                                                        if (mode === "recent_played" && songItemData.bestDiffForRecent >= 0) return songItemData.bestDiffForRecent
                                                        if (mode === "level" && songItemData.bestDiffForLevel >= 0) return songItemData.bestDiffForLevel
                                                        if (mode === "s_bp" && songItemData.bestDiffForSBp >= 0) return songItemData.bestDiffForSBp
                                                        if (mode === "perceived_bp" && songItemData.bestDiffForPerceivedBp >= 0) return songItemData.bestDiffForPerceivedBp
                                                        if (mode === "potential" && songItemData.bestDiffForPotential >= 0) return songItemData.bestDiffForPotential
                                                        if ((mode === "notes" || mode === "note_count") && songItemData.bestDiffForNoteCount >= 0) return songItemData.bestDiffForNoteCount
                                                        return -1
                                                    }
                                                    property int bestDiff: getBestDiffForSort()

                                                    Repeater {
                                                        model: songItemData.filteredDifficulties || []

                                                        Row {
                                                            property bool isHighlighted: {
                                                                if (packSongDifficultyRow.bestDiff < 0) return true
                                                                return modelData.difficulty === packSongDifficultyRow.bestDiff
                                                            }
                                                            spacing: 0

                                                            Text {
                                                                // Drop the leading space after a visible chart heart (same as the song list).
                                                                text: (index > 0 && (function() { var l = songItemData.filteredDifficulties || []; var p = l[index - 1]; return Boolean(p && p.isFavorite) || isItemHovered })()) ? "/ " : " / "
                                                                font.pixelSize: parent.parent.parent.isStandaloneMode ? 13 : 11
                                                                color: Theme.textFaint
                                                                visible: index > 0
                                                            }

                                                            Item {
                                                                width: levelText.width
                                                                height: levelText.height

                                                                Text {
                                                                    id: levelText
                                                                    text: String(modelData.level || "")
                                                                    font.bold: true
                                                                    font.pixelSize: parent.parent.parent.parent.isStandaloneMode ? 13 : 11
                                                                    color: isHighlighted ? Theme.getDiffColor(modelData.diffColorTag || modelData.difficulty) : Theme.textDimmed
                                                                }

                                                                Row {
                                                                    property bool isValueAbove: Boolean((packSongHighlightedScoreText && packSongHighlightedScoreText.visible) || (!parent.parent.parent.parent.isStandaloneMode && songItemData.displayValue && songItemData.displayValue !== ""))
                                                                    property string lvlStr: String(modelData.level || "")
                                                                    z: 10
                                                                    spacing: -2
                                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                                    anchors.horizontalCenterOffset: (lvlStr === "10" || lvlStr === "11") ? 1 : 0
                                                                    anchors.top: isValueAbove ? parent.bottom : undefined
                                                                    anchors.bottom: isValueAbove ? undefined : parent.top
                                                                    anchors.topMargin: isValueAbove ? -3 : 0
                                                                    anchors.bottomMargin: isValueAbove ? 0 : -2
                                                                    visible: Boolean((modelData.ignoreChart || false) || (modelData.skillIssues || false) || (modelData.hardBpm || false))

                                                                    SheetFlag {
                                                                        flag: "trap"
                                                                        size: 6
                                                                        visible: Boolean(modelData.ignoreChart)
                                                                    }
                                                                    SheetFlag {
                                                                        flag: "individual"
                                                                        size: 6
                                                                        visible: Boolean(modelData.skillIssues)
                                                                    }
                                                                    SheetFlag {
                                                                        flag: "hard_bpm"
                                                                        size: 6
                                                                        visible: Boolean(modelData.hardBpm)
                                                                    }
                                                                }
                                                            }

                                                            // Zero Space Chart Favorite Button (13x13)
                                                            Rectangle {
                                                                id: packChartFavBtn
                                                                z: 2
                                                                property bool showChartFav: Boolean(modelData.isFavorite) || isItemHovered
                                                                visible: showChartFav
                                                                width: visible ? 13 : 0
                                                                height: 13
                                                                radius: 6.5
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                clip: true
                                                                property bool effectiveFav: packChartFavMouse.pressed ? !Boolean(modelData.isFavorite) : Boolean(modelData.isFavorite)
                                                                color: (packChartFavMouse.containsMouse && !packChartFavMouse.pressed) ? Theme.favoriteHoverBg : "transparent"

                                                                FavGlyph {
                                                                    filled: parent.effectiveFav
                                                                    pixelSize: 9
                                                                    glyphColor: parent.effectiveFav ? Theme.favoriteActive : Theme.favoriteInactive
                                                                }

                                                                MouseArea {
                                                                    id: packChartFavMouse
                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onEntered: isChildHovered = true
                                                                    onExited: isChildHovered = false
                                                                    onClicked: (mouse) => {
                                                                        mouse.accepted = true
                                                                        var aid = songItemData.arcaeaId || songItemData.id
                                                                        if (statisticsHandler && aid) {
                                                                            statisticsHandler.toggleChartFavorite(aid, modelData.difficulty)
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }

                                                    // BP value in parentheses for level sort
                                                    Text {
                                                        text: " (" + (songItemData.bp ? songItemData.bp.toFixed(1) : "0.0") + ")"
                                                        font.bold: true
                                                        font.pixelSize: 13
                                                        color: Theme.listValue
                                                        visible: Boolean(parent.parent.isLevelSort && songItemData && Number(songItemData.bp) > 0)
                                                    }
                                                }
                                            }
                                        }

                                        MouseArea {
                                            id: songItemHover
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (statisticsHandler && statsRoot.currentPackValue()) {
                                                    var sid = songItemData ? statsRoot.parseValidSongDbId(songItemData.songDbId) : -1
                                                    var songRef = sid >= 0 ? sid : (songItemData ? songItemData.id : "")
                                                    if (songRef !== undefined && songRef !== null && songRef !== "") {
                                                        statisticsHandler.selectPackSong(statsRoot.currentPackValue().id, songRef)
                                                    }
                                                }
                                                var narrow = (typeof statsRoot !== "undefined") ? Boolean(statsRoot.isNarrow) : false
                                                if (narrow) {
                                                    mobileStack.push(detailPageComponent)
                                                }
                                            }
                                        }
                                    }
                                }
                                
                                // 3. Grid Mode: Synchronized Sticky M1 Mini-Dashboard List View (lazy loaded via gridListViewLoader at root level)

                                // Empty state
                                Text {
                                    anchors.centerIn: parent
                                    text: qsTr("No songs found")
                                    color: Theme.textLight
                                    font.pixelSize: 14
                                    visible: !statsRoot.isPackMode && !statsRoot.isGridMode && songListView.count === 0
                                }

                                Text {
                                    anchors.centerIn: parent
                                    text: {
                                        var mode = statisticsHandler ? statisticsHandler.displayMode : ""
                                        if (mode === "pack") return qsTr("No packs found")
                                        if (mode === "song") return qsTr("No songs found")
                                        return qsTr("No charts found")
                                    }
                                    color: Theme.textLight
                                    font.pixelSize: 14
                                    visible: statsRoot.isGridMode && (!statisticsHandler || statisticsHandler.gridChartCount === 0)
                                }

                                Text {
                                    anchors.centerIn: parent
                                    text: qsTr("No packs found")
                                    color: Theme.textLight
                                    font.pixelSize: 14
                                    visible: statsRoot.isPackMode && !statsRoot.isPackSelected && packListView.count === 0
                                }

                                Text {
                                    anchors.centerIn: parent
                                    text: qsTr("No songs found in this pack")
                                    color: Theme.textLight
                                    font.pixelSize: 14
                                    visible: statsRoot.isPackMode && statsRoot.isPackSelected && packSongListView.count === 0
                                }
                            }
                        }
                    }

                    // (B-2) 곡 상세 정보
                    Loader {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        active: !isNarrow
                        visible: !isNarrow
                        sourceComponent: detailPageComponent
                    }
                }
            }
        }
    }

    // =========================================================================
    // [3.5] 상세 뷰 정적 슬롯 컴포넌트 (DetailedSlotViewComponent)
    // =========================================================================
    Component {
        id: detailedSlotViewComponent

        Item {
            id: slotRoot
            anchors.fill: parent

            property string viewType: "EMPTY_SONG" // "SONG_DETAIL", "PACK_SUB_SONG", "PACK_DASHBOARD", "GRID_VIEW", "GRID_SUB_SONG", "EMPTY_SONG", "EMPTY_PACK"
            property var payload: null
            // Typed warm caches so packDashboardScrollView / songDetailScrollView never see the
            // other view's payload or drop to null while hidden (avoids Repeater teardown/rebuild).
            property var songData: null
            property var packData: null
            property bool showBackToPack: false
            property bool showBackToGrid: false

            function resetForNewSong() {
                if (typeof songDetailView !== "undefined" && songDetailView) {
                    songDetailView.reset()
                }
            }

            function ensureSongLoaded() {
                if (typeof songDetailView !== "undefined" && songDetailView) {
                    songDetailView.ensureLoaded()
                }
            }

            // 스코프 해결 프로퍼티들 (슬롯 내부 자식들이 상위 ID를 참조할 수 있도록 매핑)
            readonly property var detailedViewStackContainer: (parent && parent.parent) ? parent.parent : null
            // No slot-level currentSong / currentPack / difficultiesToShow: children read their own view's
            // (songDetailScrollView.currentSong, packDashboardScrollView.currentPack). An unqualified name
            // inside this component resolves to slotRoot, so do not reintroduce same-named slot properties.

            // Opaque card backdrop inside the capture target so detailTransition's ShaderEffectSource
            // never renders AA text or borders onto a transparent FBO (matches 2acd400 for list views).
            Rectangle {
                z: -1
                anchors.fill: parent
                color: statsRoot.isNarrow ? Theme.bgWindow : Theme.bgCard
                radius: statsRoot.isNarrow ? 0 : 20
            }

            // Empty Song State Text (Slot-level isolation: zero layout jump)
            Text {
                id: slotEmptySongText
                anchors.horizontalCenter: parent.horizontalCenter
                y: 40
                text: qsTr("Select a song from the list to view details")
                color: Theme.textLight
                font.pixelSize: 16
                visible: slotRoot.viewType === "EMPTY_SONG"
            }

            // Empty Chart State Text (Slot-level isolation: zero layout jump)
            Text {
                id: slotEmptyChartText
                anchors.horizontalCenter: parent.horizontalCenter
                y: 40
                text: qsTr("Select a chart from the list to view details")
                color: Theme.textLight
                font.pixelSize: 16
                visible: slotRoot.viewType === "EMPTY_CHART"
            }

            // Empty Pack State Text (Slot-level isolation: zero layout jump)
            Text {
                id: slotEmptyPackText
                anchors.horizontalCenter: parent.horizontalCenter
                y: 40
                text: qsTr("Select a pack from the list to view details")
                color: Theme.textLight
                font.pixelSize: 16
                visible: slotRoot.viewType === "EMPTY_PACK"
            }

            // [Pack Dashboard View]
            ScrollView {
                id: packDashboardScrollView
                objectName: "packDashboardScrollView"
                anchors.fill: parent
                readonly property bool isActiveView: slotRoot.viewType === "PACK_DASHBOARD"
                Binding on contentWidth {
                    when: packDashboardScrollView.isActiveView
                    value: packDashboardScrollView.availableWidth
                    restoreMode: Binding.RestoreNone
                }
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                ScrollBar.vertical.policy: ScrollBar.AlwaysOff
                clip: true
                visible: slotRoot.viewType === "PACK_DASHBOARD"

                function _disableScroll() {
                    if (contentItem) {
                        contentItem.interactive = false
                        contentItem.boundsBehavior = Flickable.StopAtBounds
                        if (contentItem.contentY !== 0) contentItem.contentY = 0
                    }
                }
                Component.onCompleted: {
                    contentWidth = availableWidth
                    _disableScroll()
                }
                onContentItemChanged: _disableScroll()

                Connections {
                    target: packDashboardScrollView.contentItem
                    ignoreUnknownSignals: true
                    function onContentYChanged() {
                        if (packDashboardScrollView.contentItem && packDashboardScrollView.contentItem.contentY !== 0) {
                            packDashboardScrollView.contentItem.contentY = 0
                        }
                    }
                }

                opacity: 1.0

                // The dashboard is now the view, so song detail is hidden: release its thumbnails at once
                // (songDetailScrollView.onVisibleChanged calls ensureLoaded() when it returns).
                onVisibleChanged: {
                    if (visible) {
                        if (typeof songDetailView !== "undefined" && songDetailView) songDetailView.reset()
                    }
                }

                property var currentPack: slotRoot.packData

                ColumnLayout {
                    Binding on width {
                        when: packDashboardScrollView.isActiveView
                        value: packDashboardScrollView.width
                        restoreMode: Binding.RestoreNone
                    }
                    Component.onCompleted: width = packDashboardScrollView.width
                    spacing: 16

                    // Content Column when currentPack is valid
                    ColumnLayout {
                        id: packDashboardContentColumn
                        objectName: "packDashboardContentColumn"
                        Layout.fillWidth: true
                        Layout.margins: 0
                        spacing: 0
                        visible: Boolean(slotRoot.viewType === "PACK_DASHBOARD" && packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.id)

                        opacity: 1.0

                        Loader {
                            id: packDashboardViewLoader
                            Layout.fillWidth: true
                            asynchronous: statsRoot._isBackgroundPrewarm && !statsRoot.isPackMode && slotRoot.viewType !== "PACK_DASHBOARD"
                            active: statsRoot.packDashboardPrewarmed || statsRoot.isPackMode || slotRoot.viewType === "PACK_DASHBOARD"
                            // Pass the pack and viewport height through the Loader: inside the component,
                            // `packDashboardScrollView` resolves to StatisticsPackDashboardView's own
                            // same-named property (itself), not this ScrollView.
                            readonly property var dashboardPack: packDashboardScrollView.currentPack
                            property real dashboardAvailableHeight: 0
                            Binding on dashboardAvailableHeight {
                                when: packDashboardScrollView.isActiveView
                                value: packDashboardScrollView.availableHeight > 0 ? packDashboardScrollView.availableHeight : packDashboardScrollView.height
                                restoreMode: Binding.RestoreNone
                            }
                            Component.onCompleted: dashboardAvailableHeight = (packDashboardScrollView.availableHeight > 0 ? packDashboardScrollView.availableHeight : packDashboardScrollView.height)
                            sourceComponent: Component {
                                StatisticsPackDashboardView {
                                    id: packDashboardView
                                    width: packDashboardViewLoader.width
                                    availableHeight: packDashboardViewLoader.dashboardAvailableHeight
                                    currentPack: packDashboardViewLoader.dashboardPack
                                    isNarrow: statisticsRootItem.isNarrow
                                    isDiffCramped: statisticsRootItem.isDiffCramped
                                    statsRoot: statisticsRootItem
                                }
                            }
                        }
                    }
                }
            }

            // [Song Detail View]
            ScrollView {
                id: songDetailScrollView
                anchors.fill: parent
                readonly property bool isActiveView: slotRoot.viewType === "SONG_DETAIL" || slotRoot.viewType === "PACK_SUB_SONG" || slotRoot.viewType === "GRID_SUB_SONG"
                Binding on contentWidth {
                    when: songDetailScrollView.isActiveView
                    value: songDetailScrollView.availableWidth
                    restoreMode: Binding.RestoreNone
                }
                Component.onCompleted: contentWidth = availableWidth
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff; clip: true
                visible: slotRoot.viewType === "SONG_DETAIL" || slotRoot.viewType === "PACK_SUB_SONG" || slotRoot.viewType === "GRID_SUB_SONG"

                property var currentSong: slotRoot.songData

                opacity: 1.0

                onVisibleChanged: {
                    if (visible) {
                        if (typeof songDetailView !== "undefined" && songDetailView) songDetailView.ensureLoaded()
                        if (typeof bgImage !== "undefined" && bgImage) bgImage.ensureLoaded()
                        if (typeof mainThumbImage !== "undefined" && mainThumbImage) mainThumbImage.ensureLoaded()
                    }
                }

                ColumnLayout {
                    Binding on width {
                        when: songDetailScrollView.isActiveView
                        value: songDetailScrollView.width
                        restoreMode: Binding.RestoreNone
                    }
                    Component.onCompleted: width = songDetailScrollView.width
                    spacing: 16

                    // 1. Empty state when no song selected (Pack placeholder 규격과 100% 통일)
                    Text {
                        visible: !songDetailScrollView.currentSong
                        text: (statisticsHandler && statisticsHandler.displayMode === "chart") ?
                              qsTr("Select a chart from the list to view details") :
                              qsTr("Select a song from the list to view details")
                        color: Theme.textLight
                        font.pixelSize: 16
                        Layout.alignment: Qt.AlignHCenter
                        Layout.topMargin: 40
                    }

                    // 2. Content Column when currentSong is valid
                    ColumnLayout {
                        id: songDetailContentColumn
                        Layout.fillWidth: true
                        spacing: 0
                        visible: Boolean(songDetailScrollView.currentSong)

                        opacity: 1.0

                        StatisticsSongDetailView {
                            id: songDetailView
                            Layout.fillWidth: true
                            currentSong: songDetailScrollView.currentSong
                            difficultiesToShow: (songDetailScrollView.currentSong && songDetailScrollView.currentSong.allDifficulties) ? songDetailScrollView.currentSong.allDifficulties : []
                            showBackToPack: Boolean(typeof slotRoot !== 'undefined' && slotRoot && slotRoot.showBackToPack)
                            showBackToGrid: Boolean(typeof slotRoot !== 'undefined' && slotRoot && slotRoot.showBackToGrid)
                            statsRoot: statisticsRootItem
                            slotRoot: slotRoot
                            detailedViewStackContainer: detailedViewStackContainer
                            bestPotentialMarkLimit: statisticsRootItem.bestPotentialMarkLimit
                            isNarrow: statisticsRootItem.isNarrow
                            isDiffCramped: statisticsRootItem.isDiffCramped
                        }

                        // Not an inline handler: inside songDetailView, `statsRoot` resolves to its own property, not the root id.
                        Connections {
                            target: songDetailView
                            function onBackToGridRequested() {
                                statsRoot.onGridBackRequested()
                            }
                        }
                    }
                }
            }

            // [Grid Detail View (placed after songDetailScrollView to preserve scrollviews[0..1] test contract)]
            Loader {
                id: gridDetailViewLoader
                objectName: "gridDetailViewLoader"
                readonly property bool isActiveView: slotRoot.viewType === "GRID_VIEW"
                parent: isActiveView ? slotRoot : statsRoot.parkedViewsHostRef
                x: 0
                y: 0
                Binding on width {
                    when: gridDetailViewLoader.isActiveView
                    value: slotRoot.width
                    restoreMode: Binding.RestoreNone
                }
                Binding on height {
                    when: gridDetailViewLoader.isActiveView
                    value: slotRoot.height
                    restoreMode: Binding.RestoreNone
                }
                Component.onCompleted: {
                    if (width <= 0 && slotRoot.width > 0) width = slotRoot.width
                    if (height <= 0 && slotRoot.height > 0) height = slotRoot.height
                }
                asynchronous: !statsRoot.isGridMode
                active: statsRoot.gridViewsLoaded || isActiveView
                visible: isActiveView
                onLoaded: {
                    if (!isActiveView && item && typeof item.prewarmPool === "function") {
                        var cardW = statsRoot.gridCardWidthSteps[Math.max(0, Math.min(statsRoot.gridCardWidthSteps.length - 1, statsRoot.gridZoomStep))]
                        var scale = cardW / statsRoot.gridBaseCardW
                        var colSpacing = Math.round(statsRoot.gridBaseColSpacing * scale)
                        var availW = Math.max(cardW, statsRoot.detailPanelWidth - 32)
                        var estCols = Math.max(1, Math.floor((availW + colSpacing) / (cardW + colSpacing)))
                        item.prewarmPool(estCols)
                    }
                }
                sourceComponent: Component {
                    StatisticsGridDetailView {
                        id: gridDetailView
                        objectName: "gridDetailView"
                        anchors.fill: parent
                        visible: slotRoot.viewType === "GRID_VIEW"
                        gridTiers: ((slotRoot.viewType === "GRID_VIEW" || slotRoot.viewType === "GRID_SUB_SONG") && statisticsHandler) ? statsRoot.gridTiersData : []
                        tierMetrics: statsRoot.gridLayoutMetrics
                        holdOffscreenRows: statsRoot.gridResizeHold
                        jumpCovered: statsRoot.detailPaneCovered
                        canZoomIn: statsRoot.canGridZoomIn
                        canZoomOut: statsRoot.canGridZoomOut
                        onZoomInRequested: statsRoot.gridZoomIn()
                        onZoomOutRequested: statsRoot.gridZoomOut()
                        requestChange: function(action) { statsRoot.requestDetailChange(action) }
                        topCoverHeight: statsRoot.gridTopCoverHeight
                        sharedScrollY: statsRoot.syncGridScrollY
                        highlightSongDbId: statsRoot.gridHighlightSongDbId
                        highlightDifficulty: statsRoot.gridHighlightDifficulty
                        onCardHoverObserved: function(scenePos) {
                            statsRoot.onGridCardHover(scenePos)
                        }
                        onScrollSynced: function(newY) {
                            if (!statsRoot._applyingGridScrollTarget && Math.abs(newY - statsRoot.syncGridScrollY) > 0.5) {
                                statsRoot._activeScrollTarget = null
                            }
                            statsRoot.syncGridScrollY = newY
                        }
                        onWidthChanged: {
                            if (width > 100) {
                                statsRoot.detailPanelWidth = width
                            }
                        }
                        onCardViewportHeightChanged: {
                            if (cardViewportHeight > 100) {
                                statsRoot.gridViewportHeight = cardViewportHeight
                            }
                        }
                        Component.onCompleted: {
                            if (cardViewportHeight > 100) {
                                statsRoot.gridViewportHeight = cardViewportHeight
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // [4] 상세 페이지 컴포넌트
    // =========================================================================
    Component {
        id: detailPageComponent

        Rectangle {
            id: detailPageRoot
            color: isNarrow ? Theme.bgWindow : Theme.bgCard
            radius: isNarrow ? 0 : 20
            clip: true

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                // [Mobile Header]
                Rectangle {
                    Layout.fillWidth: true; height: 60; visible: isNarrow; color: Theme.bgCard
                    RowLayout {
                        anchors.fill: parent; anchors.margins: 15
                        Item {
                            implicitWidth: mobileBackRow.implicitWidth
                            implicitHeight: mobileBackRow.implicitHeight
                            Row {
                                id: mobileBackRow
                                spacing: 4
                                UiIcon { anchors.verticalCenter: parent.verticalCenter; name: "chevron_left"; size: 16; color: Theme.accent }
                                Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("Back"); font.bold: true; color: Theme.accent; font.pixelSize: 16 }
                            }
                            MouseArea { anchors.fill: parent; onClicked: mobileStack.pop() }
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: statsRoot.isPackDashboardTarget ? qsTr("Pack Detail") : qsTr("Song Detail")
                            font.bold: true
                            color: Theme.textPrimary
                            font.pixelSize: 16
                        }
                        Item { Layout.fillWidth: true }
                        Item { width: 40 }
                    }
                }

                // [Detailed View Stack Container (Single Slot + ViewTransitionController)]
                Item {
                    id: detailedViewStackContainer
                    objectName: "detailedViewStackContainer"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true

                    // 8대 정규화된 뷰 타입 상수 (Grid 뷰 및 Grid 곡 드릴다운 포함)
                    readonly property string viewSongDetail: "SONG_DETAIL"
                    readonly property string viewPackSubSong: "PACK_SUB_SONG"
                    readonly property string viewPackDashboard: "PACK_DASHBOARD"
                    readonly property string viewGrid: "GRID_VIEW"
                    readonly property string viewGridSubSong: "GRID_SUB_SONG"
                    readonly property string viewEmptySong: "EMPTY_SONG"
                    readonly property string viewEmptyChart: "EMPTY_CHART"
                    readonly property string viewEmptyPack: "EMPTY_PACK"

                    readonly property int activeSlotIndex: 0
                    readonly property bool isCrossfading: detailTransition.phase !== "idle"
                    readonly property bool isPackDashboardTarget: statsRoot.isPackDashboardTarget
                    readonly property var activeLoader: slotA
                    readonly property var activeSlot: slotA.item

                    function determineTargetViewType() {
                        if (!statisticsHandler) return viewEmptySong
                        var mode = statisticsHandler.displayMode
                        if (statisticsHandler.viewStyle === "grid") {
                            if (!statisticsHandler.isGridDetailView && statsRoot.currentSong) {
                                return viewGridSubSong
                            }
                            return viewGrid
                        } else if (mode === "pack") {
                            if (!statisticsHandler.isPackDetailView) {
                                return viewPackSubSong
                            }
                            var hasPack = Boolean(statisticsHandler.expandedPackIds && statisticsHandler.expandedPackIds.length > 0)
                            return hasPack ? viewPackDashboard : viewEmptyPack
                        } else if (mode === "chart") {
                            var hasChart = Boolean(statsRoot.currentSong)
                            return hasChart ? viewSongDetail : viewEmptyChart
                        } else {
                            var hasSong = Boolean(statsRoot.currentSong)
                            return hasSong ? viewSongDetail : viewEmptySong
                        }
                    }

                    function determineTargetPayload(targetType) {
                        if (targetType === viewSongDetail || targetType === viewPackSubSong || targetType === viewGridSubSong) {
                            return statsRoot.currentSong
                        } else if (targetType === viewPackDashboard) {
                            return (statisticsHandler && statsRoot.currentPackValue() && statsRoot.currentPackValue().id) ? statsRoot.currentPackValue() : null
                        }
                        return null
                    }

                    // PACK_SUB_SONG <-> SONG_DETAIL, GRID_SUB_SONG -> SONG_DETAIL / PACK_SUB_SONG for the same song
                    function _isSameSongInPlace(slot, targetType, targetPayload) {
                        var isPair =
                            (slot.viewType === viewPackSubSong && targetType === viewSongDetail) ||
                            (slot.viewType === viewSongDetail && targetType === viewPackSubSong) ||
                            (slot.viewType === viewGridSubSong && targetType === viewSongDetail) ||
                            (slot.viewType === viewGridSubSong && targetType === viewPackSubSong)
                        if (!isPair) return false
                        var curSid = slot.payload ? statsRoot.parseValidSongDbId(slot.payload.songDbId) : -1
                        var nextSid = targetPayload ? statsRoot.parseValidSongDbId(targetPayload.songDbId) : -1
                        var curSongId = curSid >= 0 ? curSid : (slot.payload && slot.payload.arcaeaId ? slot.payload.arcaeaId : null)
                        var nextSongId = nextSid >= 0 ? nextSid : (targetPayload && targetPayload.arcaeaId ? targetPayload.arcaeaId : null)
                        return curSongId !== null && nextSongId !== null && curSongId === nextSongId
                    }

                    function _applyTarget(targetType, targetPayload, targetShowBackToPack, targetShowBackToGrid) {
                        if (!statsRoot.slotAPrewarmed) statsRoot.slotAPrewarmed = true
                        if (!statsRoot.slotAPayloadReady) statsRoot.slotAPayloadReady = true
                        if (targetType === viewPackDashboard && !statsRoot.packDashboardPrewarmed) {
                            statsRoot.packDashboardPrewarmed = true
                        }
                        var slot = slotA.item
                        if (!slot) return

                        var prevType = slot.viewType

                        // Same-song in-place transition: keep thumbnails and animate header bar only.
                        // Set showBackToPack before showBackToGrid so GRID_SUB_SONG -> PACK_SUB_SONG
                        // never drops headerContainer.showBackToPack to false between the two writes.
                        if (_isSameSongInPlace(slot, targetType, targetPayload)) {
                            if (targetPayload) slot.songData = targetPayload
                            slot.payload = targetPayload
                            slot.viewType = targetType
                            slot.showBackToPack = Boolean(targetShowBackToPack)
                            slot.showBackToGrid = Boolean(targetShowBackToGrid)
                            return
                        }

                        var enteringSong = (targetType === viewSongDetail || targetType === viewPackSubSong || targetType === viewGridSubSong)
                        // Zero stale ghosting when entering a song detail from another view type.
                        if (enteringSong && prevType !== targetType && typeof slot.resetForNewSong === "function") {
                            slot.resetForNewSong()
                        }

                        if (enteringSong && targetPayload) {
                            slot.songData = targetPayload
                        } else if (targetType === viewPackDashboard && targetPayload) {
                            slot.packData = targetPayload
                        }
                        slot.payload = targetPayload
                        slot.viewType = targetType
                        if (enteringSong && typeof slot.ensureSongLoaded === "function") {
                            slot.ensureSongLoaded()
                        }

                        // Rule A-Grid: GRID_VIEW -> GRID_SUB_SONG starts collapsed (200px) then expands (238px).
                        if (prevType === viewGrid && targetType === viewGridSubSong) {
                            slot.showBackToGrid = false
                            Qt.callLater(function() {
                                if (slot && slot.viewType === viewGridSubSong) {
                                    slot.showBackToGrid = true
                                }
                            })
                        } else {
                            slot.showBackToGrid = Boolean(targetShowBackToGrid)
                        }

                        // Rule A: PACK_DASHBOARD -> PACK_SUB_SONG starts collapsed (200px) then expands (238px).
                        if (prevType === viewPackDashboard && targetType === viewPackSubSong) {
                            slot.showBackToPack = false
                            Qt.callLater(function() {
                                if (slot && slot.viewType === viewPackSubSong) {
                                    slot.showBackToPack = true
                                }
                            })
                        } else {
                            slot.showBackToPack = Boolean(targetShowBackToPack)
                        }
                    }

                    property bool _coveredSyncPending: false

                    // Runs from pageTransition.actionsFinished (its actions are done, `applying` is still true
                    // and the snapshot covers the pane): flush any detail fade and apply the final target once.
                    function _applyCoveredSync() {
                        if (!_coveredSyncPending) return
                        _coveredSyncPending = false
                        if (!activeSlot) return
                        detailTransition.flush()
                        var t = determineTargetViewType()
                        var p = determineTargetPayload(t)
                        _applyTarget(t, p, t === viewPackSubSong, t === viewGridSubSong)
                    }

                    Connections {
                        target: pageTransition
                        function onActionsFinished() { detailedViewStackContainer._applyCoveredSync() }
                    }

                    function syncDetailedView() {
                        var slot = activeSlot
                        if (!slot) return

                        var targetType = determineTargetViewType()
                        var targetPayload = determineTargetPayload(targetType)
                        var showBackToPack = (targetType === viewPackSubSong)
                        var showBackToGrid = (targetType === viewGridSubSong)

                        // Under an external covering snapshot (pageTransition): one switch emits several
                        // handler signals (viewStyle, displayMode, isGridDetailView, currentPack, currentSong...),
                        // each landing here with a partly updated state. Nothing is visible under the snapshot,
                        // so the apply waits until the page actions have finished (_applyCoveredSync) and runs
                        // once with the final target instead of 4-8 times through intermediate ones.
                        var coveredExternally = statsRoot.detailPaneCovered && !detailTransition.applying
                        if (coveredExternally) {
                            _coveredSyncPending = true
                            return
                        }

                        // Inside detailTransition's own action: apply directly without re-requesting.
                        if (detailTransition.applying) {
                            _applyTarget(targetType, targetPayload, showBackToPack, showBackToGrid)
                            return
                        }

                        // While capturing the outgoing snapshot, keep slotA intact until the capture frame
                        // completes; the queued apply reads the latest handler target when it runs.
                        if (detailTransition.phase === "capturing") {
                            return
                        }

                        // Same viewType: in-place update with zero detail fade.
                        if (slot.viewType === targetType) {
                            if (targetType === viewSongDetail || targetType === viewPackSubSong || targetType === viewGridSubSong) {
                                if (targetPayload) slot.songData = targetPayload
                                slot.payload = targetPayload
                                slot.showBackToPack = showBackToPack
                                slot.showBackToGrid = showBackToGrid
                            } else if (targetType === viewPackDashboard) {
                                if (targetPayload) slot.packData = targetPayload
                                slot.payload = targetPayload
                            }
                            return
                        }

                        // Same-song in-place transition (e.g. PACK_SUB_SONG <-> SONG_DETAIL).
                        if (_isSameSongInPlace(slot, targetType, targetPayload)) {
                            _applyTarget(targetType, targetPayload, showBackToPack, showBackToGrid)
                            return
                        }

                        // Genuine detail viewType change: capture outgoing view, apply latest target under
                        // the snapshot, then fade the snapshot out over 140ms.
                        detailTransition.request(function() {
                            var t = detailedViewStackContainer.determineTargetViewType()
                            var p = detailedViewStackContainer.determineTargetPayload(t)
                            detailedViewStackContainer._applyTarget(t, p, t === viewPackSubSong, t === viewGridSubSong)
                        })
                    }

                    onIsPackDashboardTargetChanged: {
                        detailedViewStackContainer.syncDetailedView()
                    }

                    function _initSlotFromTarget(slot) {
                        var t = determineTargetViewType()
                        var p = determineTargetPayload(t)
                        if (p && (t === viewSongDetail || t === viewPackSubSong || t === viewGridSubSong)) {
                            slot.songData = p
                        } else if (p && t === viewPackDashboard) {
                            slot.packData = p
                        }
                        slot.payload = p
                        slot.viewType = t
                        slot.showBackToPack = (t === viewPackSubSong)
                        slot.showBackToGrid = (t === viewGridSubSong)
                    }

                    Loader {
                        id: slotA
                        anchors.fill: parent
                        asynchronous: statsRoot._isBackgroundPrewarm
                        active: statsRoot.slotAPrewarmed
                        sourceComponent: detailedSlotViewComponent
                        visible: true
                        opacity: 1.0

                        onLoaded: {
                            if (item && statsRoot.slotAPayloadReady) {
                                detailedViewStackContainer._initSlotFromTarget(item)
                            }
                        }
                    }

                    Connections {
                        target: statsRoot
                        function onSlotAPayloadReadyChanged() {
                            if (statsRoot.slotAPayloadReady && slotA.item) {
                                detailedViewStackContainer._initSlotFromTarget(slotA.item)
                            }
                        }
                    }

                    Connections {
                        target: statisticsHandler
                        function onViewStyleChanged() {
                            detailedViewStackContainer.syncDetailedView()
                        }
                        function onDisplayModeChanged() {
                            detailedViewStackContainer.syncDetailedView()
                        }
                        function onIsPackDetailViewChanged() {
                            detailedViewStackContainer.syncDetailedView()
                        }
                        function onIsGridDetailViewChanged() {
                            detailedViewStackContainer.syncDetailedView()
                        }
                        function onCurrentPackChanged() {
                            detailedViewStackContainer.syncDetailedView()
                        }
                        function onExpandedPackIdsChanged() {
                            detailedViewStackContainer.syncDetailedView()
                        }
                    }

                    Connections {
                        target: statsRoot
                        function onCurrentSongChanged() {
                            detailedViewStackContainer.syncDetailedView()
                        }
                    }

                    Component.onCompleted: {
                        statsRoot.detailStackRef = detailedViewStackContainer
                        detailedViewStackContainer.syncDetailedView()
                    }
                    Component.onDestruction: {
                        if (statsRoot.detailStackRef === detailedViewStackContainer) {
                            statsRoot.detailStackRef = null
                        }
                    }
                }
            }

            // Detail-pane snapshot crossfade (140ms, OutQuad). detailedViewStackContainer is inside
            // a ColumnLayout, so this controller lives on detailPageRoot and maps its bounds at capture.
            ViewTransitionController {
                id: detailTransition
                objectName: "detailTransition"
                target: detailedViewStackContainer
                z: 10
                duration: 140
                easingType: Easing.OutQuad
                Component.onCompleted: statsRoot.detailTransitionRef = detailTransition
                Component.onDestruction: {
                    detailTransition.cancel()
                    if (statsRoot.detailTransitionRef === detailTransition) {
                        statsRoot.detailTransitionRef = null
                    }
                }
            }
        }
    }
    // =========================================================================
    // Grid List View (On-demand Component & Loader; placed after mobileStack to preserve loaders[0] test contract)
    // =========================================================================
    Component {
        id: gridListViewComponent

        StatisticsGridListView {
            id: gridListView
            objectName: "gridListView"
            anchors.fill: parent
            visible: statsRoot.isGridMode
            gridTiers: (statsRoot.isGridMode && statisticsHandler) ? statsRoot.gridTiersData : []
            tierMetrics: statsRoot.gridLayoutMetrics
            dashboardHeight: statsRoot.gridDashboardHeight
            packCompactBand: statsRoot.isPackGridView && Boolean(statisticsHandler && statisticsHandler.sortMode === "title")
            sharedScrollY: statsRoot.syncGridScrollY
            scrollLocked: statsRoot.gridSongDetailOpen
            onGroupActivated: function(index) {
                statsRoot.onGridGroupActivated(index)
            }
            onScrollSynced: function(newY) {
                if (!statsRoot._applyingGridScrollTarget && Math.abs(newY - statsRoot.syncGridScrollY) > 0.5) {
                    statsRoot._activeScrollTarget = null
                }
                statsRoot.syncGridScrollY = newY
            }

            opacity: 1.0
        }
    }

    Loader {
        id: gridListViewLoader
        objectName: "gridListViewLoader"
        parent: (statsRoot.isGridMode && statsRoot.listWrapperRef) ? statsRoot.listWrapperRef : parkedViewsHost
        x: 0
        y: 0
        Binding on width {
            when: statsRoot.isGridMode && Boolean(statsRoot.listWrapperRef)
            value: statsRoot.listWrapperRef ? statsRoot.listWrapperRef.width : 0
            restoreMode: Binding.RestoreNone
        }
        Binding on height {
            when: statsRoot.isGridMode && Boolean(statsRoot.listWrapperRef)
            value: statsRoot.listWrapperRef ? statsRoot.listWrapperRef.height : 0
            restoreMode: Binding.RestoreNone
        }
        Component.onCompleted: {
            if (width <= 0 && statsRoot.listWrapperRef) width = statsRoot.listWrapperRef.width
            if (height <= 0 && statsRoot.listWrapperRef) height = statsRoot.listWrapperRef.height
        }
        asynchronous: !statsRoot.isGridMode
        active: statsRoot.gridViewsLoaded
        visible: statsRoot.isGridMode
        sourceComponent: gridListViewComponent
    }

    // =========================================================================
    // Filter Popup (On-demand Component & Loader)
    // =========================================================================
    Component {
        id: filterPopupComponent

        StatisticsFilterPopup {
            id: filterPopup
            parent: statsRoot
            requestChange: function(action) { statsRoot.requestListChange(action, true) }
        }
    }

    Loader {
        id: filterPopupLoader
        active: false
        sourceComponent: filterPopupComponent

        onStatusChanged: {
            if (status === Loader.Ready && statsRoot.pendingOpenFilterPopup && item) {
                statsRoot.pendingOpenFilterPopup = false
                item.open()
            }
        }
    }
}
