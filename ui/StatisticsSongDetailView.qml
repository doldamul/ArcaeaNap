import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Effects

ColumnLayout {
    id: songDetailPage
    Layout.fillWidth: true
    spacing: 0

    property var currentSong: null
    property var difficultiesToShow: []
    property bool showBackToPack: false
    property bool showBackToGrid: false
    // "Back to grid" pressed (emitted before returnToGridView) so the Grid can highlight this song's card.
    signal backToGridRequested()
    property var statsRoot: null
    property var slotRoot: null
    property var detailedViewStackContainer: null
    property bool isNarrow: (statsRoot && statsRoot.isNarrow) ? statsRoot.isNarrow : false
    property bool isDiffCramped: (statsRoot && statsRoot.isDiffCramped) ? statsRoot.isDiffCramped : false
    property int bestPotentialMarkLimit: (statsRoot && statsRoot.bestPotentialMarkLimit !== undefined) ? statsRoot.bestPotentialMarkLimit : 0
    property string titleFontFamily: (statsRoot && statsRoot.titleFontFamily) ? statsRoot.titleFontFamily : ((typeof embeddedTitleFontFamily === "string" && embeddedTitleFontFamily.length > 0) ? embeddedTitleFontFamily : "Segoe UI")
    // NOTE: statistics_ui.qml은 statsRoot를 `statisticsRootItem`으로 넘긴다(`statsRoot: statsRoot`는 이 객체 자신의
    // 프로퍼티로 해석되어 null이 된다). thumbnailVersion은 썸네일 다운로드 완료 통지를 바로 받도록
    // 컨텍스트 핸들러의 thumbnailVersion(NOTIFY 시그널 보유)에 직접 바인딩한다.
    property int thumbnailVersion: statsHandler ? statsHandler.thumbnailVersion : (statisticsHandler ? statisticsHandler.thumbnailVersion : 0)

    // Aliases for external reference & contract preservation
    property alias headerContainer: headerContainer
    property alias backToPackBarContainer: backToPackBarContainer
    property alias backToPackMouse: backToPackMouse
    property alias bgImage: bgImage
    property alias mainThumbRect: mainThumbRect
    property alias mainThumbImage: mainThumbImage
    property alias headerChipBar: headerChipBar
    property alias packChip: packChip

    function parseValidSongDbId(v) {
        if (v === undefined || v === null || typeof v === "boolean") return -1
        if (String(v).trim() === "") return -1
        var n = Number(v)
        return (isFinite(n) && n >= 0) ? n : -1
    }

    function reset() {
        if (bgImage) bgImage.reset()
        if (mainThumbImage) mainThumbImage.reset()
    }

    function ensureLoaded() {
        if (bgImage) bgImage.ensureLoaded()
        if (mainThumbImage) mainThumbImage.ensureLoaded()
    }

                            // Song info header
                            Item {
                                id: headerContainer
                                property bool showBackToGrid: Boolean(
                                    (typeof slotRoot !== "undefined" && slotRoot && slotRoot.showBackToGrid) ||
                                    songDetailPage.showBackToGrid
                                )
                                property bool showBackToPack: Boolean(
                                    (typeof slotRoot !== "undefined" && slotRoot && slotRoot.showBackToPack) ||
                                    showBackToGrid
                                )
                            Layout.fillWidth: true
                            // One animated progress (0: no "Back to" bar, 1: bar shown) drives the header height and
                            // every top offset below, so on each frame they agree exactly. Separate Behaviors plus a
                            // RowLayout stretched between top and bottom anchors could round the thumbnail and the
                            // text column 1px apart while the header height waited for the layout polish.
                            // The bar state on screen. While the page snapshot is up (list/grid or display-mode switch)
                            // it keeps the captured state and follows showBackToPack once the 60ms fade has finished:
                            // collapsing under the page snapshot blends two crops of the background thumbnail. The
                            // detail crossfade is not waited for: the bar expanding or collapsing together with it is
                            // the intended spec (user decision 2026-12-10).
                            // barShowsGrid is the label the bar shows; it only follows showBackToGrid while the bar
                            // stays shown, so a leaving bar keeps its own label instead of flipping to the other one.
                            property bool barShown: false
                            property bool barShowsGrid: false
                            function _syncBar() {
                                if (_pageCovered) return
                                barShown = showBackToPack
                                if (showBackToPack) barShowsGrid = showBackToGrid
                            }
                            Component.onCompleted: { barShown = showBackToPack; barShowsGrid = showBackToGrid }
                            readonly property Item _pageTransition: songDetailPage.statsRoot ? songDetailPage.statsRoot.pageTransitionRef : null
                            readonly property bool _pageCovered: Boolean(_pageTransition && _pageTransition.phase !== "idle")
                            // Coalesced: one switch can pass through an intermediate slot state (e.g. the bar flags
                            // flip one after the other), which must not pick a label for the leaving bar.
                            onShowBackToPackChanged: Qt.callLater(_syncBar)
                            onShowBackToGridChanged: Qt.callLater(_syncBar)
                            on_PageCoveredChanged: _syncBar()
                            property real backBarProgress: barShown ? 1 : 0
                            // 160ms InOutQuad: with 140ms OutQuad the first frame after the page snapshot already took
                            // ~40% of the way (one 30ms frame), so the leaving bar read as vanishing at once; 200ms
                            // read as slower than the other crossfades.
                            Behavior on backBarProgress { NumberAnimation { duration: 160; easing.type: Easing.InOutQuad } }
                            readonly property real collapsedHeight: isNarrow ? 180 : 200
                            readonly property real collapsedTopMargin: isNarrow ? 15 : 24
                            readonly property real animatedTopMargin: collapsedTopMargin + backBarProgress * 38
                            Layout.preferredHeight: collapsedHeight + backBarProgress * (isNarrow ? 56 : 38)
                            implicitHeight: Layout.preferredHeight

                            readonly property int effectiveHeaderDiff: {
                                if (!currentSong) return 2
                                if (statisticsHandler && statisticsHandler.selectedDifficulty >= 0) {
                                    return statisticsHandler.selectedDifficulty
                                }
                                return (currentSong.thumbnailDifficulty !== undefined) ? currentSong.thumbnailDifficulty : (currentSong.difficulty !== undefined ? currentSong.difficulty : 2)
                            }

                            readonly property string effectiveHeaderVersion: {
                                if (!currentSong) return ""
                                var diff = effectiveHeaderDiff
                                var allDiffs = currentSong.allDifficulties || currentSong.filteredDifficulties || []
                                for (var i = 0; i < allDiffs.length; i++) {
                                    if (allDiffs[i].difficulty === diff && allDiffs[i].version) {
                                        return allDiffs[i].version
                                    }
                                }
                                return currentSong.version || ""
                            }

                            // 1. Return Bar to Pack Dashboard (Semi-transparent overlay at top of header)
                            Item {
                                id: backToPackBarContainer
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.right: parent.right
                                height: 38
                                z: 30
                                // The bar leaves with its space: on the same progress as the header height it slides
                                // up out of the header top (clipped here) and fades, and comes back down the same way.
                                visible: headerContainer.backBarProgress > 0.001
                                // The slide carries the exit; the fade only finishes it (still 0.75 at half way).
                                opacity: 1 - (1 - headerContainer.backBarProgress) * (1 - headerContainer.backBarProgress)
                                clip: true
                                property bool _barShown: false
                                onVisibleChanged: {
                                    if (!visible) {
                                        _barShown = false
                                    } else {
                                        Qt.callLater(function() {
                                            _barShown = visible
                                        })
                                    }
                                }
                                Component.onCompleted: _barShown = visible

                                Rectangle {
                                    id: backBarScrimRect
                                    // Stays on the card's rounded top; only the gradient and the row move, so nothing shows outside the corners.
                                    readonly property color scrim: Theme.isDarkMode ? Qt.rgba(0.05, 0.05, 0.12, 0.45) : Qt.rgba(1, 1, 1, 0.50)
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    height: parent.height + (isNarrow ? 0 : 20)
                                    radius: isNarrow ? 0 : 20
                                    // Where the fade ends: the whole rectangle at rest, pushed up by the hidden part of the bar.
                                    readonly property real fadeEnd: (height - (1 - headerContainer.backBarProgress) * 38) / height
                                    gradient: Gradient {
                                        GradientStop {
                                            position: 0.0
                                            color: Theme.alpha(backBarScrimRect.scrim, backBarScrimRect.scrim.a * backBarScrimRect.fadeEnd)
                                        }
                                        GradientStop {
                                            position: backBarScrimRect.fadeEnd
                                            color: "transparent"
                                        }
                                        GradientStop {
                                            position: 1.0
                                            color: "transparent"
                                        }
                                    }
                                    border.width: 0

                                    RowLayout {
                                        anchors.top: parent.top
                                        anchors.topMargin: -(1 - headerContainer.backBarProgress) * 38
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        height: 38
                                        anchors.leftMargin: 16
                                        anchors.rightMargin: 16
                                        spacing: 8

                                        Item {
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true

                                            Row {
                                                id: backToPackLabel
                                                objectName: "backToPackLabel"
                                                anchors.left: parent.left
                                                anchors.verticalCenter: parent.verticalCenter
                                                spacing: 4
                                                opacity: headerContainer.barShowsGrid ? 0.0 : 1.0
                                                Behavior on opacity {
                                                    enabled: backToPackBarContainer._barShown
                                                    NumberAnimation { duration: 140; easing.type: Easing.OutQuad }
                                                }
                                                UiIcon {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    name: "arrow_left"
                                                    size: 13
                                                    color: backToPackMouse.containsMouse ? Theme.accentHover : Theme.accent
                                                }
                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: qsTr("Back to Pack Dashboard")
                                                    color: backToPackMouse.containsMouse ? Theme.accentHover : Theme.accent
                                                    font.bold: true
                                                    font.pixelSize: 13
                                                }
                                            }

                                            Row {
                                                id: backToGridLabel
                                                objectName: "backToGridLabel"
                                                anchors.left: parent.left
                                                anchors.verticalCenter: parent.verticalCenter
                                                spacing: 4
                                                opacity: headerContainer.barShowsGrid ? 1.0 : 0.0
                                                Behavior on opacity {
                                                    enabled: backToPackBarContainer._barShown
                                                    NumberAnimation { duration: 140; easing.type: Easing.OutQuad }
                                                }
                                                UiIcon {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    name: "arrow_left"
                                                    size: 13
                                                    color: backToPackMouse.containsMouse ? Theme.accentHover : Theme.accent
                                                }
                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: qsTr("Back to Grid")
                                                    color: backToPackMouse.containsMouse ? Theme.accentHover : Theme.accent
                                                    font.bold: true
                                                    font.pixelSize: 13
                                                }
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: backToPackMouse
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        height: 38
                                        enabled: headerContainer.barShown
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (statisticsHandler) {
                                                if (headerContainer.barShowsGrid) {   // where the label says
                                                    songDetailPage.backToGridRequested()
                                                    statisticsHandler.returnToGridView()
                                                } else {
                                                    statisticsHandler.returnToPackDashboard()
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Background with Top-Rounded Corners
                            Item {
                                anchors.fill: parent
                                clip: true // Hide bottom overflow

                                // Mask + blur layers follow currentSong only (QML 원칙 8).
                                MaskedImageLayer {
                                    id: headerContentWrapper
                                    maskObjectName: "headerMaskItem"
                                    width: parent.width
                                    height: parent.height + (isNarrow ? 0 : 20)
                                    active: Boolean(currentSong)
                                    maskThresholdMin: 0.3
                                    maskSpreadAtMin: 0.2
                                    maskData: [
                                        Rectangle {
                                            anchors.fill: parent
                                            radius: isNarrow ? 0 : 20
                                            color: Theme.textTitle
                                            antialiasing: true
                                            smooth: true
                                        }
                                    ]

                                    // Fallback Background
                                    Rectangle {
                                        anchors.fill: parent
                                        color: Theme.bannerFallback
                                    }

                                    // Blurred Background Image
                                    BlurredBackdrop {
                                        anchors.fill: parent
                                        anchors.margins: -20
                                        active: Boolean(currentSong)
                                        blur: 0.6
                                        saturation: 0.8

                                        CrossfadeImage {
                                            id: bgImage
                                            anchors.fill: parent
                                            targetSource: {
                                                var _v = thumbnailVersion;
                                                return statsHandler && currentSong ? statsHandler.getThumbnailPathForDifficulty(currentSong.arcaeaId || "", headerContainer.effectiveHeaderDiff) : ""
                                            }
                                            // 클라우드 보관 썸네일 다운로드 대기 중이면 이전 이미지를 유지하고, 로드 완료 후에 크로스페이드
                                            holdWhileEmpty: {
                                                var _v = thumbnailVersion;
                                                return statsHandler && currentSong ? statsHandler.isThumbnailPending(currentSong.arcaeaId || "", headerContainer.effectiveHeaderDiff) : false
                                            }
                                            fillMode: Image.PreserveAspectCrop
                                            antialiasing: true
                                        }
                                    }

                                    // Dimming Overlay
                                    Rectangle {
                                        anchors.fill: parent
                                        color: Theme.overlay
                                    }
                                }
                            }
                            
                            RowLayout {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.topMargin: headerContainer.animatedTopMargin
                                // Same value the former bottom anchor gave once settled (bottom margin 15/24), but from
                                // the shared progress instead of headerContainer.height.
                                height: headerContainer.Layout.preferredHeight - headerContainer.animatedTopMargin - (isNarrow ? 15 : 24)
                                anchors.leftMargin: isNarrow ? 15 : 24
                                anchors.rightMargin: isNarrow ? 15 : 24
                                spacing: isNarrow ? 15 : 24
                                
                                // Thumbnail with real image + Custom Colored Shadow
                                Item {
                                    Layout.preferredWidth: isNarrow ? 120 : 152
                                    Layout.preferredHeight: isNarrow ? 120 : 152
                                    
                                    // 1. Shadow Layer (Behind) - Implemented as a blurred glowing rectangle
                                    Item {
                                        id: shadowContainer
                                        width: mainThumbRect.width + 20
                                        height: mainThumbRect.height + 20
                                        anchors.centerIn: mainThumbRect
                                        anchors.verticalCenterOffset: 6
                                        opacity: (typeof mainThumbImage !== "undefined" && mainThumbImage) ? mainThumbImage.activeOpacity : 0.0
                                        
                                        // Properties for efficient shadow updates
                                        property int diff: headerContainer.effectiveHeaderDiff
                                        property var arcaeaId: statsHandler && currentSong ? (currentSong.arcaeaId || "") : ""
                                        property string shadowColorString: {
                                            var _v = thumbnailVersion;
                                            return statsHandler ? statsHandler.getThumbnailColor(arcaeaId, diff) : Theme.bgCard
                                        }
                                        property color shadowColor: shadowColorString
                                        Behavior on shadowColor {
                                            ColorAnimation { duration: 140; easing.type: Easing.OutQuad }
                                        }
                                        
                                        // Shown/hidden by opacity (thumbnail crossfade); the layer follows currentSong only (QML 원칙 8).
                                        layer.enabled: Boolean(currentSong)
                                        layer.effect: MultiEffect {
                                            blurEnabled: true
                                            blur: 1.0
                                            blurMax: 48 // Very high blur for wide dispersion
                                            saturation: 0.1
                                            brightness: 0.1
                                        }
                                        
                                        Rectangle {
                                            anchors.fill: parent
                                            color: parent.shadowColor
                                            radius: 4
                                            opacity: 0.35 // Very soft opacity
                                        }
                                    }

                                    // 2. Main Thumbnail (Foreground)
                                    Rectangle {
                                        id: mainThumbRect
                                        anchors.fill: parent
                                        radius: 15
                                        color: "transparent"
                                        border.color: Qt.rgba(Theme.bgCard.r, Theme.bgCard.g, Theme.bgCard.b, (typeof mainThumbImage !== "undefined" && mainThumbImage) ? mainThumbImage.activeOpacity : 0.0)
                                        border.width: 2
                                        clip: true
                                        
                                        CrossfadeImage {
                                            id: mainThumbImage
                                            anchors.fill: parent
                                            anchors.margins: -1 // Slight negative margin to avoid edge artifacts
                                            targetSource: {
                                                var _v = thumbnailVersion;
                                                return statsHandler && currentSong ? statsHandler.getThumbnailPathForDifficulty(currentSong.arcaeaId || "", headerContainer.effectiveHeaderDiff) : ""
                                            }
                                            // 클라우드 보관 썸네일 다운로드 대기 중이면 이전 이미지를 유지하고, 로드 완료 후에 크로스페이드
                                            holdWhileEmpty: {
                                                var _v = thumbnailVersion;
                                                return statsHandler && currentSong ? statsHandler.isThumbnailPending(currentSong.arcaeaId || "", headerContainer.effectiveHeaderDiff) : false
                                            }
                                            fillMode: Image.PreserveAspectCrop
                                            smooth: true
                                        }
                                    }
                                }
                                
                                ColumnLayout {
                                    Layout.fillWidth: true; spacing: 10
                                    
                                    // Top All-in-One Glass Chip Bar
                                    Flow {
                                        id: headerChipBar
                                        Layout.fillWidth: true
                                        spacing: 6
                                        visible: Boolean(currentSong)

                                        property string displayPackName: {
                                            if (!currentSong) return ""
                                            if (isNarrow && (currentSong.strictPackAbbr || currentSong.packAbbr)) return currentSong.strictPackAbbr || currentSong.packAbbr
                                            return Theme.packDisplayName(currentSong.strictPack || currentSong.pack || currentSong.packAbbr || "")
                                        }

                                        // 1. Pack Chip (Clickable -> Pack Dashboard)
                                        Rectangle {
                                            id: packChip
                                            visible: Boolean(currentSong) && Boolean(headerChipBar.displayPackName)
                                            width: packText.implicitWidth + 20
                                            height: 24
                                            radius: 12
                                            color: Theme.packChipBg(currentSong ? currentSong.packColor : "", Theme.isDarkMode, packMouseArea.containsMouse)
                                            border.color: Theme.packChipBorder(currentSong ? currentSong.packColor : "", packMouseArea.containsMouse, 0.80, 0.95, Theme.badgePackBorder)
                                            border.width: 1

                                            Text {
                                                id: packText
                                                anchors.centerIn: parent
                                                text: headerChipBar.displayPackName
                                                color: Theme.packChipText(currentSong ? currentSong.packColor : "", Theme.isDarkMode, Theme.badgePackText, Theme.packChipTextErrorFallback)
                                                font.pixelSize: 11
                                                font.bold: true
                                            }

                                            MouseArea {
                                                id: packMouseArea
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (statisticsHandler && currentSong && (currentSong.strictPack || currentSong.pack)) {
                                                        var packName = currentSong.strictPack || currentSong.pack
                                                        if (songDetailPage.statsRoot) songDetailPage.statsRoot.selectPackByName(packName)
                                                        else statisticsHandler.selectPackByName(packName)
                                                    }
                                                }
                                            }
                                        }

                                        // 2. Version Chip
                                        Rectangle {
                                            visible: Boolean(currentSong) && Boolean(headerContainer.effectiveHeaderVersion || (currentSong && currentSong.version))
                                            width: verText.implicitWidth + 18
                                            height: 24
                                            radius: 12
                                            color: Theme.alpha(Theme.badgeVerBg, 0.65)
                                            border.color: Theme.alpha(Theme.badgeVerBorder, 0.80)
                                            border.width: 1
                                            Text {
                                                id: verText
                                                anchors.centerIn: parent
                                                text: "v" + (headerContainer.effectiveHeaderVersion || (currentSong ? currentSong.version : ""))
                                                color: Theme.badgeVerText
                                                font.pixelSize: 11
                                                font.bold: true
                                            }
                                        }

                                        // Divider between Provenance and Specs
                                        Item {
                                            visible: Boolean((Boolean(headerChipBar.displayPackName) || Boolean(currentSong && currentSong.version)) &&
                                                             (Boolean(currentSong && currentSong.bpm) || Boolean(currentSong && Number(currentSong.length) > 0)))
                                            width: 7
                                            height: 24
                                            Rectangle {
                                                anchors.centerIn: parent
                                                width: 1
                                                height: 14
                                                color: Theme.badgePillSep
                                            }
                                        }

                                        // 3. BPM Chip
                                        Rectangle {
                                            visible: Boolean(currentSong) && Boolean(currentSong.bpm)
                                            width: bpmText.implicitWidth + 18
                                            height: 24
                                            radius: 12
                                            color: Theme.alpha(Theme.badgeBpmBg, 0.65)
                                            border.color: Theme.alpha(Theme.badgeBpmBorder, 0.80)
                                            border.width: 1
                                            Text {
                                                id: bpmText
                                                anchors.centerIn: parent
                                                text: Boolean(currentSong) && Boolean(currentSong.bpm) ? ("BPM " + currentSong.bpm) : ""
                                                color: Theme.badgeBpmText
                                                font.pixelSize: 11
                                                font.bold: true
                                            }
                                        }

                                        // 4. Length Chip
                                        Rectangle {
                                            visible: Boolean(currentSong) && Number(currentSong.length) > 0
                                            width: lengthText.implicitWidth + 18
                                            height: 24
                                            radius: 12
                                            color: Theme.alpha(Theme.badgeLenBg, 0.65)
                                            border.color: Theme.alpha(Theme.badgeLenBorder, 0.80)
                                            border.width: 1
                                            Text {
                                                id: lengthText
                                                anchors.centerIn: parent
                                                text: {
                                                    if (!currentSong || !currentSong.length) return ""
                                                    var len = currentSong.length
                                                    return Math.floor(len / 60) + ":" + (len % 60).toString().padStart(2, '0')
                                                }
                                                color: Theme.badgeLenText
                                                font.pixelSize: 11
                                                font.bold: true
                                            }
                                        }
                                    }
                                    
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 10

                                        Text { 
                                            text: (currentSong && currentSong.title) ? currentSong.title : qsTr("Select a song")
                                            font.family: titleFontFamily
                                            color: Theme.detailHeaderTitle; font.bold: true
                                            font.pixelSize: isNarrow ? 24 : 36
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                        }
                                    }
                                    Text { 
                                        text: (currentSong && currentSong.artist) ? currentSong.artist : ""
                                        font.family: titleFontFamily
                                        color: Theme.detailHeaderArtist; font.pixelSize: 16
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                    }
                                }
                            }

                            Text {
                                text: {
                                    if (!currentSong) return ""
                                    var count = currentSong.songTotalPlayCount
                                    if (!count || count <= 0) return qsTr("Never played")
                                    return qsTr("%n plays", "", count)
                                }
                                color: Theme.detailHeaderPlayCount
                                font.pixelSize: 13
                                font.bold: true
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.margins: isNarrow ? 15 : 24
                            }

                            // Song Favorite Button in Detail Header (Top-Right)
                            Rectangle {
                                id: headerSongFavButton
                                visible: Boolean(currentSong && currentSong.arcaeaId)
                                z: 40
                                anchors.top: parent.top
                                anchors.topMargin: headerContainer.animatedTopMargin
                                anchors.right: parent.right
                                anchors.rightMargin: isNarrow ? 15 : 24
                                width: 28
                                height: 28
                                radius: 8
                                border.width: 0
                                property bool isSongFav: Boolean(currentSong && currentSong.isSongFavorite)
                                property bool effectiveFav: headerSongFavMouse.pressed ? !isSongFav : isSongFav
                                color: {
                                    if (headerSongFavMouse.pressed) return "transparent"
                                    var isHovered = headerSongFavMouse.containsMouse
                                    return isHovered ? Theme.heroActionBgHover : Theme.heroActionBg
                                }
                                Behavior on color { ColorAnimation { duration: 150 } }

                                FavGlyph {
                                    filled: parent.effectiveFav
                                    pixelSize: 18
                                    // Inactive outline sits on the header art: same tone as the sheet link next to it.
                                    glyphColor: parent.effectiveFav ? Theme.favoriteActive : Theme.detailHeaderArtist
                                }

                                MouseArea {
                                    id: headerSongFavMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: (mouse) => {
                                        mouse.accepted = true
                                        var sid = currentSong ? songDetailPage.parseValidSongDbId(currentSong.songDbId) : -1
                                        if (statisticsHandler && sid >= 0) {
                                            statisticsHandler.toggleSongFavorite(sid)
                                        }
                                    }
                                }
                            }

                            // Consultant Sheet search link (top-right, to the left of Favorite button)
                            Rectangle {
                                id: sheetSearchButton
                                property bool sheetAvailable: false
                                property bool showShortcut: settingsHandler ? settingsHandler.getShowSongHeaderShortcut() : true
                                property bool searching: false
                                // Active chart = the chart the header currently represents (Song/Chart/Pack-song views)
                                readonly property var activeChart: {
                                    if (!currentSong) return null
                                    var list = difficultiesToShow || []
                                    for (var i = 0; i < list.length; i++) {
                                        if (list[i].difficulty === headerContainer.effectiveHeaderDiff) return list[i]
                                    }
                                    if (currentSong.difficultyName) return currentSong
                                    return list.length > 0 ? list[list.length - 1] : null
                                }
                                readonly property string sheetDiffName: {
                                    if (!activeChart) return ""
                                    return activeChart.isInscribed ? "INS" : (activeChart.difficultyName || "")
                                }
                                readonly property string sheetTitle: {
                                    if (!currentSong) return ""
                                    var t = currentSong.canonical_title || currentSong.title || ""
                                    return settingsHandler ? settingsHandler.toSheetTitle(t) : t
                                }

                                function refresh() {
                                    sheetAvailable = !!settingsHandler
                                                     && settingsHandler.isGoogleSheetConnected()
                                                     && settingsHandler.hasBoundSheet()
                                    searching = !!settingsHandler && settingsHandler.isSearchingSheet()
                                    showShortcut = settingsHandler ? settingsHandler.getShowSongHeaderShortcut() : true
                                }

                                Component.onCompleted: refresh()

                                Connections {
                                    target: settingsHandler
                                    function onGoogleSheetConnectionChanged() { sheetSearchButton.refresh() }
                                    function onSheetBindingChanged() { sheetSearchButton.refresh() }
                                    function onIsSearchingSheetChanged(searching) { sheetSearchButton.searching = searching }
                                    function onShowSongHeaderShortcutChanged(show) { sheetSearchButton.showShortcut = show }
                                }

                                visible: currentSong !== null && sheetAvailable && sheetDiffName !== ""
                                         && !Boolean(activeChart && activeChart.isVirtual)
                                         // NOTE: 전역 statisticsHandler 상태(pack 대시보드 진입 등)를 직접 참조하면 크로스페이드 시작 전에
                                         // 0ms로 숨겨지므로 참조하지 않는다. 슬롯 가시성/페이드는 상위 컨테이너가 담당한다.
                                         && showShortcut
                                z: 40
                                anchors.top: parent.top
                                anchors.topMargin: headerContainer.animatedTopMargin
                                anchors.right: (headerSongFavButton.visible ? headerSongFavButton.left : parent.right)
                                anchors.rightMargin: headerSongFavButton.visible ? 8 : (isNarrow ? 15 : 24)
                                width: sheetSearchRow.implicitWidth + 16
                                height: 28
                                radius: 8
                                border.width: 0
                                color: {
                                    var isHovered = sheetSearchMouse.containsMouse && !searching
                                    return isHovered ? Theme.heroActionBgHover : Theme.heroActionBg
                                }

                                Behavior on color { ColorAnimation { duration: 150 } }

                                Row {
                                    id: sheetSearchRow
                                    anchors.centerIn: parent
                                    spacing: 4

                                    Image {
                                        width: 16
                                        height: 16
                                        anchors.verticalCenter: parent.verticalCenter
                                        source: (typeof consultantFaviconSource === "string" && consultantFaviconSource !== "") ? consultantFaviconSource : Qt.resolvedUrl("../resources/consultant_favicon.png")
                                        sourceSize.width: 32
                                        sourceSize.height: 32
                                        fillMode: Image.PreserveAspectFit
                                        mipmap: true
                                        smooth: true
                                    }
                                    Item {
                                        width: 14
                                        height: 14
                                        anchors.verticalCenter: parent.verticalCenter

                                        UiIcon {
                                            anchors.centerIn: parent
                                            visible: !sheetSearchButton.searching
                                            name: "external_link"
                                            size: 14
                                            color: Theme.detailHeaderArtist
                                        }
                                        SpinnerIndicator {
                                            anchors.fill: parent
                                            lineWidth: 2
                                            radiusOffset: 1.5
                                            strokeColor: Theme.detailHeaderArtist
                                            running: sheetSearchButton.searching
                                        }
                                    }
                                }

                                MouseArea {
                                    id: sheetSearchMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    enabled: !sheetSearchButton.searching
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (settingsHandler && sheetSearchButton.sheetTitle !== "") {
                                            settingsHandler.searchInConsultantSheet(
                                                currentSong.canonical_title || currentSong.title || "",
                                                sheetSearchButton.sheetDiffName)
                                        }
                                    }
                                }
                            }
                        }

                        // [Body] 난이도 카드 섹션
                        ColumnLayout {
                            Layout.fillWidth: true
                            anchors.margins: isNarrow ? 20 : 40
                            Layout.margins: isNarrow ? 20 : 40
                            spacing: 30
                            
                            visible: currentSong !== null

                            // [난이도 패널] SwipeView vs RowLayout
                            Item {
                                Layout.fillWidth: true
                                // FRAME/MAX 라인(PM 이상 성적)이 표시되는 경우, 두 라인 높이만큼 카드 영역을 더 확보해
                                // 하단 콘텐츠(PlayDate·배지·플레이카운트)가 잘리지 않게 한다. mobile(base 360)은 여유가
                                // 있어 소폭만, desktop(base 330)은 넉넉히 확보한다.
                                property bool anyFrameLine: {
                                    for (var i = 0; i < difficultiesToShow.length; i++) {
                                        var m = difficultiesToShow[i]
                                        if (m && m.hasScore && (m.bestScore || 0) >= 10000000) return true
                                    }
                                    return false
                                }
                                Layout.preferredHeight: ((isNarrow || isDiffCramped) ? 360 : 330)
                                                        + (anyFrameLine ? 36 : 0)
                                Layout.minimumHeight: ((isNarrow || isDiffCramped) ? 360 : 330)
                                                       + (anyFrameLine ? 36 : 0)
                                visible: difficultiesToShow.length > 0
                                
                                // [SwipeView for mobile/cramped]
                                ArrowNav {
                                    visible: isNarrow || isDiffCramped 
                                    targetView: diffSwipe

                                    SwipeView {
                                        id: diffSwipe
                                        anchors.fill: parent
                                        clip: false; spacing: 15
                                        
                                        Repeater {
                                            model: (isNarrow || isDiffCramped) ? difficultiesToShow : []
                                            
                                            DiffCard {
                                                diffName: modelData.difficultyName || ""
                                                diffLevel: modelData.level || ""
                                                diffColorTag: modelData.diffColorTag || ""
                                                isInscribed: modelData.isInscribed || false
                                                isVirtual: Boolean(modelData && modelData.isVirtual)
                                                score: modelData.bestScore || 0
                                                rank: modelData.rank || ""
                                                clearTypeText: modelData.clearTypeText || ""
                                                clearTypeAbbr: modelData.clearTypeAbbr || ""
                                                pure: modelData.pure || 0
                                                shinyPure: modelData.shinyPure || 0
                                                far: modelData.far || 0
                                                lost: modelData.lost || 0
                                                clearType: modelData.bestClearType || 0
                                                difficulty: modelData.difficulty || 0
                                                playCount: modelData.totalPlayCount || 0
                                                lastPlayedDate: modelData.lastPlayedDate || "-"
                                                bp: modelData.bp || 0
                                                shinyBp: modelData.s_bp || 0
                                                perceivedBp: modelData.perceived_bp || 0
                                                hasScore: modelData.hasScore || false
                                                ignoreChart: modelData.ignoreChart || false
                                                skillIssues: modelData.skillIssues || false
                                                hardBpm: modelData.hardBpm || false
                                                isSelected: statisticsHandler && modelData.difficulty === statisticsHandler.selectedDifficulty
                                                isFiltered: modelData.isFiltered || false
                                                potential: modelData.potential !== undefined ? modelData.potential : null
                                                scoreBelowMax: modelData.scoreBelowMax || 0
                                                cut200: modelData.cut200 || 0
                                                bestPotentialRank: {
                                                    var r = modelData.potentialRank || 0
                                                    return (bestPotentialMarkLimit > 0 && r > 0 && r <= bestPotentialMarkLimit) ? r : 0
                                                }
                                                isBest10: (bestPotentialMarkLimit > 0 && Boolean(modelData.isBest10) && bestPotentialRank > 0)

                                                isFavorite: Boolean(modelData && (modelData.isFavorite !== undefined ? modelData.isFavorite : modelData.isChartFavorite))

                                                onFavoriteClicked: function(diff) {
                                                    if (statisticsHandler && currentSong && currentSong.arcaeaId) {
                                                        statisticsHandler.toggleChartFavorite(currentSong.arcaeaId, diff)
                                                    }
                                                }

                                                onClicked: function(diff) {
                                                    if (statisticsHandler) {
                                                        statisticsHandler.setSelectedDifficulty(diff)
                                                        diffSwipe.currentIndex = index
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                PageIndicator {
                                    visible: (isNarrow || isDiffCramped) && difficultiesToShow.length > 1
                                    count: difficultiesToShow.length
                                    currentIndex: diffSwipe.currentIndex
                                    anchors.bottom: parent.bottom
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    delegate: Rectangle { width: 8; height: 8; radius: 4; color: index === diffSwipe.currentIndex ? Theme.accent : Theme.borderDivider }
                                }

                                // [Desktop] RowLayout
                                RowLayout {
                                    id: desktopRow
                                    anchors.fill: parent
                                    visible: !isNarrow && !isDiffCramped
                                    
                                    property int numCards: Math.max(1, difficultiesToShow.length)
                                    property real cardMaxWidth: 220
                                    property real baseSpacing: 15
                                    property real totalBaseRequired: (numCards * cardMaxWidth) + (Math.max(0, numCards - 1) * baseSpacing)
                                    
                                    property real extraWidth: Math.max(0, width - totalBaseRequired)
                                    property real sExtra: extraWidth / (numCards + 3)
                                    
                                    spacing: baseSpacing + sExtra
                                    
                                    Repeater {
                                        model: (!isNarrow && !isDiffCramped) ? difficultiesToShow : []
                                        
                                        DiffCard {
                                            Layout.leftMargin: index === 0 ? 2 * desktopRow.sExtra : 0
                                            Layout.rightMargin: index === desktopRow.numCards - 1 ? 2 * desktopRow.sExtra : 0
                                            Layout.maximumWidth: desktopRow.cardMaxWidth
                                            diffName: modelData.difficultyName || ""
                                            diffLevel: modelData.level || ""
                                            diffColorTag: modelData.diffColorTag || ""
                                            isInscribed: modelData.isInscribed || false
                                            isVirtual: Boolean(modelData && modelData.isVirtual)
                                            score: modelData.bestScore || 0
                                            rank: modelData.rank || ""
                                            clearTypeText: modelData.clearTypeText || ""
                                            clearTypeAbbr: modelData.clearTypeAbbr || ""
                                            pure: modelData.pure || 0
                                            shinyPure: modelData.shinyPure || 0
                                            far: modelData.far || 0
                                            lost: modelData.lost || 0
                                            clearType: modelData.bestClearType || 0
                                            difficulty: modelData.difficulty || 0
                                            playCount: modelData.totalPlayCount || 0
                                            lastPlayedDate: modelData.lastPlayedDate || "-"
                                            bp: modelData.bp || 0
                                            shinyBp: modelData.s_bp || 0
                                            perceivedBp: modelData.perceived_bp || 0
                                            hasScore: modelData.hasScore || false
                                            ignoreChart: modelData.ignoreChart || false
                                            skillIssues: modelData.skillIssues || false
                                            hardBpm: modelData.hardBpm || false
                                            isSelected: statisticsHandler && modelData.difficulty === statisticsHandler.selectedDifficulty
                                            isFiltered: modelData.isFiltered || false
                                            potential: modelData.potential !== undefined ? modelData.potential : null
                                            scoreBelowMax: modelData.scoreBelowMax || 0
                                            cut200: modelData.cut200 || 0
                                            bestPotentialRank: {
                                                var r = modelData.potentialRank || 0
                                                return (bestPotentialMarkLimit > 0 && r > 0 && r <= bestPotentialMarkLimit) ? r : 0
                                            }
                                            isFavorite: Boolean(modelData && (modelData.isFavorite !== undefined ? modelData.isFavorite : modelData.isChartFavorite))

                                            onFavoriteClicked: function(diff) {
                                                if (statisticsHandler && currentSong && currentSong.arcaeaId) {
                                                    statisticsHandler.toggleChartFavorite(currentSong.arcaeaId, diff)
                                                }
                                            }

                                            onClicked: function(diff) {
                                                if (statisticsHandler) {
                                                    statisticsHandler.setSelectedDifficulty(diff)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

}
