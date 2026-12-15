import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as Basic
import "GridTitleMeasureCache.js" as TitleMeasureCache

Item {
    id: cardRoot
    objectName: "gridChartCard"
    width: 112
    height: 176

    property var chartData: ({})
    property int thumbnailVersion: 0
    // While true (fast scroll jump), a rebound card drops its stale jacket and resolves the new one once this turns false.
    property bool deferThumbnail: false
    property string _thumbKey: ""
    property string _thumbSource: ""

    function _resolveThumbnail() {
        var d = cardRoot.chartData
        var aid = (d && d.arcaeaId) ? String(d.arcaeaId) : ""
        if (aid === "") {
            cardRoot._thumbKey = ""
            cardRoot._thumbSource = ""
            return
        }
        var diff = (d.difficulty !== undefined && d.difficulty !== null) ? Number(d.difficulty) : 2
        var key = aid + ":" + diff + ":" + cardRoot.thumbnailVersion
        if (key === cardRoot._thumbKey) return
        if (cardRoot.deferThumbnail) {
            cardRoot._thumbKey = ""
            cardRoot._thumbSource = ""
            return
        }
        var sHandler = (typeof statisticsHandler !== "undefined" && statisticsHandler) ? statisticsHandler : null
        var handler = (typeof statsHandler !== "undefined" && statsHandler) ? statsHandler : sHandler
        cardRoot._thumbKey = key
        cardRoot._thumbSource = handler ? (handler.getThumbnailPathForDifficulty(aid, diff) || "") : ""
    }

    onChartDataChanged: _resolveThumbnail()
    onThumbnailVersionChanged: _resolveThumbnail()
    onDeferThumbnailChanged: if (!deferThumbnail) _resolveThumbnail()
    Component.onCompleted: _resolveThumbnail()
    signal cardClicked(int songDbId, int difficulty)

    function parseValidSongDbId(v) {
        if (v === undefined || v === null || typeof v === "boolean") return -1
        if (String(v).trim() === "") return -1
        var n = Number(v)
        return (isFinite(n) && n >= 0) ? n : -1
    }

    readonly property string arcaeaId: chartData && chartData.arcaeaId ? String(chartData.arcaeaId) : ""
    readonly property int songDbId: chartData ? parseValidSongDbId(chartData.songDbId) : -1
    readonly property int difficulty: (chartData && chartData.difficulty !== undefined && chartData.difficulty !== null) ? Number(chartData.difficulty) : 2
    readonly property bool isInscribed: Boolean(chartData && (chartData.isInscribed || String(chartData.diffColorTag || "").toLowerCase() === "ins"))
    readonly property bool isSongCard: Boolean(chartData && chartData.cardKind === "song")
    readonly property int clearStage: (chartData && chartData.clearStage !== undefined && chartData.clearStage !== null) ? Number(chartData.clearStage) : ((chartData && chartData.clearType !== undefined && chartData.clearType !== null) ? Number(chartData.clearType) : 0)
    readonly property string lamp: chartData && chartData.lamp ? String(chartData.lamp) : ""
    readonly property string packColorHex: chartData && chartData.packColor ? String(chartData.packColor) : ""
    readonly property string packName: (chartData && chartData.packName !== undefined && chartData.packName !== null) ? String(chartData.packName) : ""
    readonly property string extraLabel: (chartData && chartData.extraLabel !== undefined && chartData.extraLabel !== null) ? String(chartData.extraLabel) : ""
    readonly property string extraValue: (chartData && chartData.extraValue !== undefined && chartData.extraValue !== null) ? String(chartData.extraValue) : ""
    readonly property bool hasIgnoreChart: Boolean(chartData && chartData.ignoreChart)
    readonly property bool hasSkillIssues: Boolean(chartData && chartData.skillIssues)
    readonly property bool hasHardBpm: Boolean(chartData && chartData.hardBpm)
    readonly property bool hasAnyFlag: hasIgnoreChart || hasSkillIssues || hasHardBpm
    readonly property string flagTooltipTitle: {
        if (!hasAnyFlag) return ""
        var parts = []
        if (hasIgnoreChart) parts.push(qsTr("Trap"))
        if (hasSkillIssues) parts.push(qsTr("Individual"))
        if (hasHardBpm) parts.push(qsTr("Hard Speed Change"))
        return parts.join(" · ")
    }
    property string barMode: (typeof statisticsHandler !== "undefined" && statisticsHandler && statisticsHandler.gridBarMode) ? String(statisticsHandler.gridBarMode) : "clear"
    readonly property bool isGradeBarMode: barMode === "grade"
    readonly property string gradeKey: {
        if (chartData && chartData.gradeKey !== undefined && chartData.gradeKey !== null && String(chartData.gradeKey) !== "") {
            return String(chartData.gradeKey)
        }
        var rawScore = 0
        if (chartData && chartData.score !== undefined && chartData.score !== null) {
            rawScore = Number(chartData.score)
        } else if (chartData && chartData.bestScore !== undefined && chartData.bestScore !== null) {
            rawScore = Number(chartData.bestScore)
        } else if (chartData && chartData.scoreText) {
            var cleaned = String(chartData.scoreText).replace(/,/g, "").trim()
            if (/^\d{6,8}$/.test(cleaned)) {
                rawScore = Number(cleaned)
            }
        }
        if (!isFinite(rawScore) || rawScore <= 0) return "none"
        if (rawScore >= 10000000) return "pm"
        if (rawScore >= 9900000) return "exp"
        if (rawScore >= 9800000) return "ex"
        if (rawScore >= 9200000) return "aa"
        return "b"
    }
    readonly property color scoreBarBgColor: cardRoot.isGradeBarMode ? Theme.getGridGradeBarBg(cardRoot.gradeKey) : Theme.getGridScoreBarBg(cardRoot.clearStage)
    readonly property color hoverBorderColor: {
        var c = cardRoot.scoreBarBgColor
        var luma = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
        return (!Theme.isDarkMode && luma > 0.78) ? Qt.darker(c, 1.15) : c
    }

    property var favOverrides: ({})
    property int favVersion: 0

    readonly property bool isChartFav: {
        var _v = cardRoot.favVersion
        var ov = cardRoot.favOverrides
        var key = cardRoot.arcaeaId + ":" + cardRoot.difficulty
        if (ov && cardRoot.arcaeaId && ov[key] !== undefined) {
            return Boolean(ov[key])
        }
        return Boolean(cardRoot.chartData && cardRoot.chartData.isChartFavorite)
    }

    readonly property bool isSongFav: {
        var _v = cardRoot.favVersion
        var ov = cardRoot.favOverrides
        var key = "song:" + cardRoot.songDbId
        if (ov && cardRoot.songDbId >= 0 && ov[key] !== undefined) {
            return Boolean(ov[key])
        }
        return Boolean(cardRoot.chartData && cardRoot.chartData.isSongFavorite)
    }

    // Selected-song highlight: keeps the hover look on without a pointer (statistics_ui gridHighlight*).
    property bool forcedHover: false
    readonly property bool showHover: cardHoverHandler.hovered || forcedHover
    // Reports the pointer's scene position while hovering, so the highlight can clear only after a real move.
    signal hoverObserved(point scenePos)

    HoverHandler {
        id: cardHoverHandler
        onHoveredChanged: if (hovered) cardRoot.hoverObserved(point.scenePosition)
        onPointChanged: if (hovered) cardRoot.hoverObserved(point.scenePosition)
    }

    // 1. Card Frame (112 x 132px: 20px Score Bar + 112px Jacket)
    // Nothing in the card sets clip: each clipped item is its own scissor, which splits the Grid's draw
    // batches (~150 clip roots per frame). Contents already fit their boxes; at fractional scales the
    // score bar's bottom edge and the info chip's border are antialiased by MSAA instead of cut on a pixel row.
    Rectangle {
        id: cardFrame
        anchors.top: parent.top
        anchors.left: parent.left
        width: 112
        height: 132
        radius: 10
        color: "transparent"

        // 1A. Top Score Bar (112 x 20px)
        Rectangle {
            id: scoreBar
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 20
            topLeftRadius: 9
            topRightRadius: 9
            color: cardRoot.scoreBarBgColor

            Text {
                id: scoreTextLabel
                anchors.centerIn: parent
                anchors.verticalCenterOffset: -0.25
                text: cardRoot.chartData && cardRoot.chartData.scoreText ? String(cardRoot.chartData.scoreText) : "-"
                font.pixelSize: 11
                font.weight: cardRoot.isGradeBarMode ? Theme.getGridGradeBarWeight(cardRoot.gradeKey) : Font.Bold
                color: cardRoot.isGradeBarMode ? Theme.getGridGradeBarText(cardRoot.gradeKey) : Theme.getGridScoreBarText(cardRoot.clearStage)
            }

            // Bottom subtle divider between score bar and jacket
            Rectangle {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: 1
                color: Theme.borderOverlay
            }
        }

        // 1B. Center Jacket Area (112 x 112px) with transparent placeholder (Tier-2 Thumbnail Architecture)
        Rectangle {
            id: jacketContainer
            anchors.top: scoreBar.bottom
            anchors.left: parent.left
            width: 112
            height: 112
            z: 1
            color: "transparent"

            Image {
                id: jacketImage
                anchors.fill: parent
                asynchronous: true
                cache: true
                sourceSize: Qt.size(224, 224)
                source: cardRoot._thumbSource
                fillMode: Image.PreserveAspectCrop
                mipmap: true
                smooth: true
                visible: status === Image.Ready
            }

            // Dark mode only: soft shade behind the pack badge so it reads on bright jackets.
            // A core under the badge plus 1px rings stacked outward fake a soft blur without a per-card effect.
            Item {
                id: packAbbrShade
                objectName: "packAbbrShade"
                anchors.fill: packAbbrBadge
                z: 19
                visible: Theme.isDarkMode && packAbbrBadge.visible

                Repeater {
                    model: 5
                    Rectangle {
                        required property int index
                        anchors.fill: parent
                        anchors.margins: -index
                        radius: packAbbrBadge.radius + index
                        color: Qt.rgba(0, 0, 0, index === 0 ? 0.30 : 0.10)
                    }
                }
            }

            // Top-Left Pack Abbr Badge (Unified with StatisticsSongDetailView packChip style)
            Rectangle {
                id: packAbbrBadge
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.topMargin: 4
                anchors.leftMargin: 4
                height: 17
                width: Math.min(68, Math.max(22, packAbbrText.implicitWidth + 8))
                radius: 5
                z: 20
                visible: Boolean(cardRoot.chartData && cardRoot.chartData.packAbbr)

                color: Theme.packChipBg(cardRoot.packColorHex, Theme.isDarkMode, packAbbrMouse.containsMouse)
                border.color: Theme.packChipBorder(cardRoot.packColorHex, packAbbrMouse.containsMouse, 0.80, 0.95, Theme.badgePackBorder)
                border.width: 1

                Text {
                    id: packAbbrText
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: Theme.capCenterY(packAbbrText, parent.height)
                    width: parent.width - 6
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    text: cardRoot.chartData && cardRoot.chartData.packAbbr ? String(cardRoot.chartData.packAbbr) : ""
                    font.pixelSize: 9
                    font.bold: true
                    color: Theme.packChipText(cardRoot.packColorHex, Theme.isDarkMode)
                }

                MouseArea {
                    id: packAbbrMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: function(mouse) {
                        mouse.accepted = true
                        if (typeof statisticsHandler !== "undefined" && statisticsHandler && cardRoot.packName) {
                            // Through statistics_ui.qml's entry point so a mode switch runs under the page snapshot.
                            if (typeof statsRoot !== "undefined" && statsRoot && typeof statsRoot.selectPackByName === "function")
                                statsRoot.selectPackByName(cardRoot.packName)
                            else
                                statisticsHandler.selectPackByName(cardRoot.packName)
                        }
                    }
                }
            }

            // Top-Right Extra Info Chip
            Rectangle {
                id: extraInfoChip
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.topMargin: 4
                anchors.rightMargin: 4
                height: 17
                readonly property real packBadgeW: packAbbrBadge.visible ? packAbbrBadge.width : 0
                readonly property real maxChipWidth: Math.max(20, 112 - 4 - packBadgeW - 4 - 4)
                readonly property real labelPartWidth: extraInfoLabel.visible ? (extraInfoLabel.implicitWidth + 3) : 0
                readonly property real naturalWidth: 10 + labelPartWidth + extraInfoValue.implicitWidth
                width: Math.min(maxChipWidth, naturalWidth)
                radius: 5
                visible: cardRoot.extraValue !== ""
                color: Theme.alpha(Theme.bgCard, 0.92)
                border.color: Theme.borderCard
                border.width: 1

                Text {
                    id: extraInfoLabel
                    anchors.left: parent.left
                    anchors.leftMargin: 5
                    anchors.baseline: extraInfoValue.baseline
                    visible: cardRoot.extraLabel !== ""
                    text: cardRoot.extraLabel
                    font.pixelSize: 9
                    font.weight: Font.DemiBold
                    color: Theme.textMuted
                }

                Text {
                    id: extraInfoValue
                    anchors.left: extraInfoLabel.visible ? extraInfoLabel.right : parent.left
                    anchors.leftMargin: extraInfoLabel.visible ? 3 : 5
                    anchors.right: parent.right
                    anchors.rightMargin: 5
                    y: Theme.capCenterY(extraInfoValue, parent.height)
                    text: cardRoot.extraValue
                    font.pixelSize: 9
                    font.bold: true
                    font.features: ({ "tnum": 1 })
                    color: Theme.textPrimary
                    elide: Text.ElideRight
                }
            }

            // Bottom-Right Difficulty + Level Badge (Unified with DiffCard tokens)
            Rectangle {
                id: diffLevelBadge
                visible: !cardRoot.isSongCard
                anchors.bottom: parent.bottom
                anchors.right: parent.right
                anchors.bottomMargin: 4
                anchors.rightMargin: 4
                height: 17
                width: Math.max(24, diffLevelText.implicitWidth + 8)
                radius: 5
                color: Theme.alpha(Theme.getDiffCardBackground(cardRoot.isInscribed ? "ins" : cardRoot.difficulty, true, false), 0.92)
                border.color: Theme.getDiffColor(cardRoot.isInscribed ? "ins" : cardRoot.difficulty)
                border.width: 1

                Text {
                    id: diffLevelText
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: Theme.capCenterY(diffLevelText, parent.height)
                    horizontalAlignment: Text.AlignHCenter
                    text: {
                        if (!cardRoot.chartData) return ""
                        var lvl = cardRoot.chartData.level ? String(cardRoot.chartData.level).trim() : ""
                        if (lvl) return lvl
                        var dName = (cardRoot.chartData.diffName || cardRoot.chartData.difficultyName) ? String(cardRoot.chartData.diffName || cardRoot.chartData.difficultyName).trim() : ""
                        return dName
                    }
                    font.pixelSize: 9
                    font.bold: true
                    color: Theme.getDiffColor(cardRoot.isInscribed ? "ins" : cardRoot.difficulty)
                }
            }

            // Song card: Design I unified badge (non-representative levels grouped on left + representative compartment on right)
            Rectangle {
                id: diffChipBadge
                objectName: "diffChipRow"
                visible: cardRoot.isSongCard
                anchors.bottom: parent.bottom
                anchors.right: parent.right
                anchors.bottomMargin: 4
                anchors.rightMargin: 4
                height: 17
                width: diffChipLayout.implicitWidth
                radius: 5
                color: Theme.alpha(Theme.bgCard, 0.92)
                border.color: repDiffColor
                border.width: 1

                readonly property var allDiffChips: (cardRoot.isSongCard && cardRoot.chartData && cardRoot.chartData.diffChips) ? cardRoot.chartData.diffChips : []
                readonly property var repChipData: {
                    var chips = allDiffChips
                    for (var i = 0; i < chips.length; i++) {
                        if (chips[i] && chips[i].isRep) return chips[i]
                    }
                    return null
                }
                readonly property var otherDiffChips: {
                    var chips = allDiffChips
                    var out = []
                    for (var i = 0; i < chips.length; i++) {
                        if (chips[i] && !chips[i].isRep) out.push(chips[i])
                    }
                    return out
                }
                // The non-representative levels as one StyledText string, each wrapped in its own colour: one Text
                // instead of a Repeater of Texts, so rebinding a card to another chart creates and destroys no items.
                // Levels are digits and "+" (no markup characters).
                readonly property string otherChipsHtml: {
                    var chips = otherDiffChips
                    var parts = []
                    for (var i = 0; i < chips.length; i++) {
                        var c = chips[i]
                        var key = String(c.diffColorTag || "").toLowerCase() === "ins" ? "ins" : Number(c.difficulty)
                        var level = (c.level !== undefined && c.level !== null) ? String(c.level) : ""
                        parts.push('<font color="' + String(Theme.getDiffColor(key)) + '">' + level + '</font>')
                    }
                    return parts.join(" ")
                }
                readonly property var repColorKey: {
                    if (repChipData) {
                        return String(repChipData.diffColorTag || "").toLowerCase() === "ins" ? "ins" : Number(repChipData.difficulty)
                    }
                    return cardRoot.isInscribed ? "ins" : cardRoot.difficulty
                }
                readonly property string repLevelText: {
                    if (repChipData && repChipData.level !== undefined && repChipData.level !== null && String(repChipData.level) !== "") {
                        return String(repChipData.level)
                    }
                    return (cardRoot.chartData && cardRoot.chartData.level) ? String(cardRoot.chartData.level) : ""
                }
                readonly property color repDiffColor: Theme.getDiffColor(repColorKey)

                Row {
                    id: diffChipLayout
                    height: parent.height
                    spacing: 0
                    layoutDirection: Qt.LeftToRight

                    Item {
                        id: diffChipOthers
                        objectName: "diffChipOthers"
                        visible: diffChipBadge.otherDiffChips.length > 0
                        height: parent.height
                        width: visible ? (othersText.implicitWidth + 8) : 0

                        FontMetrics {
                            id: othersFontMetrics
                            font.pixelSize: 8
                            font.weight: Font.ExtraBold
                        }

                        Text {
                            id: othersText
                            objectName: "diffChipOthersText"
                            anchors.horizontalCenter: parent.horizontalCenter
                            // Cap-height center on the badge center; baseline of the Text = font ascent
                            y: Theme.capCenterYFor(othersFontMetrics.font, othersFontMetrics.ascent, parent.height)
                            textFormat: Text.StyledText
                            text: diffChipBadge.otherChipsHtml
                            font.pixelSize: 8
                            font.weight: Font.ExtraBold
                            font.letterSpacing: -0.16
                            // spacing: 2 between levels: a space (advance + letter spacing + word spacing) is 2px wide
                            font.wordSpacing: 2 - othersFontMetrics.advanceWidth(" ") + 0.16
                        }
                    }

                    Rectangle {
                        id: diffChipRep
                        objectName: "diffChipRep"
                        height: parent.height
                        width: Math.max(20, repLevelLabel.implicitWidth + 8)
                        color: diffChipBadge.repDiffColor
                        topLeftRadius: diffChipOthers.visible ? 0 : 5
                        bottomLeftRadius: diffChipOthers.visible ? 0 : 5
                        topRightRadius: 5
                        bottomRightRadius: 5

                        Text {
                            id: repLevelLabel
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: Theme.capCenterY(repLevelLabel, parent.height)
                            horizontalAlignment: Text.AlignHCenter
                            text: diffChipBadge.repLevelText
                            font.pixelSize: 9
                            font.weight: Font.ExtraBold
                            color: "#FFFFFF"
                        }
                    }
                }
            }

            // Bottom-Left Chart Favorite Button (20 x 20px, Unified Favorite Tokens + Hover/Press Preview)
            Rectangle {
                id: chartFavButton
                visible: !cardRoot.isSongCard
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.bottomMargin: 4
                anchors.leftMargin: 4
                width: 20
                height: 20
                radius: 10
                z: 20
                property bool effectiveFav: chartFavMouse.pressed ? !cardRoot.isChartFav : cardRoot.isChartFav
                opacity: (cardRoot.isChartFav || chartFavMouse.containsMouse || cardRoot.showHover) ? 1.0 : 0.0
                color: Theme.alpha(Theme.bgWindow, 0.72)
                border.color: effectiveFav
                    ? Theme.alpha(Theme.favoriteActive, 0.65)
                    : Theme.borderSubtle
                border.width: 1

                Rectangle {
                    anchors.fill: parent
                    radius: width / 2
                    color: Theme.favoriteHoverBg
                    visible: chartFavMouse.containsMouse && !chartFavMouse.pressed
                }

                FavGlyph {
                    filled: chartFavButton.effectiveFav
                    pixelSize: 11
                    glyphColor: chartFavButton.effectiveFav ? Theme.favoriteActive : Theme.favoriteInactive
                }

                MouseArea {
                    id: chartFavMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: function(mouse) {
                        mouse.accepted = true
                        if (typeof statisticsHandler !== "undefined" && statisticsHandler && cardRoot.arcaeaId) {
                            statisticsHandler.toggleChartFavorite(cardRoot.arcaeaId, cardRoot.difficulty)
                        }
                    }
                }
            }
        }

        // Card Click MouseArea (below chartFavButton z:20, below jacketContainer z:1)
        MouseArea {
            id: cardClickMouse
            anchors.fill: parent
            z: 0
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (cardRoot.songDbId >= 0) {
                    cardRoot.cardClicked(cardRoot.songDbId, cardRoot.difficulty)
                }
            }
        }
    }

    // Corner Mask (covers corners outside radius 10 with card background color)
    Rectangle {
        id: cardCornerMask
        anchors.fill: cardFrame
        anchors.margins: -4
        radius: 14
        color: "transparent"
        border.width: 4
        border.color: Theme.bgCard
    }

    // Hover Ring: 2px ring outside card frame on hover
    Rectangle {
        id: cardHoverRing
        objectName: "cardHoverRing"
        anchors.fill: cardFrame
        anchors.margins: -2
        radius: 12
        color: "transparent"
        border.width: 2
        border.color: Theme.alpha(cardRoot.scoreBarBgColor, 0.35)
        // The selected-song highlight replaces this ring with selectionRing below; plain hover is unchanged.
        visible: cardRoot.showHover && !cardRoot.forcedHover
    }

    // Selected-song highlight: steady 2px ring in the card's hover border color + a soft glow that pulses once when the highlight turns on.
    Rectangle {
        id: selectionGlow
        objectName: "selectionGlow"
        anchors.fill: cardFrame
        anchors.margins: -7
        radius: 17
        color: "transparent"
        border.width: 4
        border.color: Theme.alpha(cardRoot.hoverBorderColor, 0.45)
        opacity: 0.0
        visible: cardRoot.forcedHover && opacity > 0
    }

    Rectangle {
        id: selectionRing
        objectName: "selectionRing"
        anchors.fill: cardFrame
        anchors.margins: -2
        radius: 12
        color: "transparent"
        border.width: 2
        border.color: cardRoot.hoverBorderColor
        visible: cardRoot.forcedHover
    }

    SequentialAnimation {
        id: selectionPulse
        objectName: "selectionPulse"
        // Short delay so the pulse is not hidden behind the List -> Grid / Back crossfade.
        PauseAnimation { duration: 140 }
        NumberAnimation { target: selectionGlow; property: "opacity"; from: 0.0; to: 1.0; duration: 780; easing.type: Easing.OutQuad }
        NumberAnimation { target: selectionGlow; property: "opacity"; from: 1.0; to: 0.0; duration: 960; easing.type: Easing.InQuad }
    }

    onForcedHoverChanged: {
        selectionPulse.stop()
        selectionGlow.opacity = 0.0
        if (forcedHover) selectionPulse.start()
    }

    // Frame Border: 1px frame border on top of mask
    Rectangle {
        id: cardFrameBorder
        anchors.fill: cardFrame
        radius: 10
        color: "transparent"
        border.width: 1
        border.color: cardRoot.showHover ? cardRoot.hoverBorderColor : Theme.borderCard
    }

    // 2. Outside Bottom Song Title Area (112 x 40px, up to 3 lines) + Inline or Next-Line Trailing Group (Song Favorite + Consultant Flags)
    Item {
        id: titleArea
        objectName: "titleArea"
        anchors.top: cardFrame.bottom
        anchors.topMargin: 4
        anchors.left: parent.left
        width: 112
        height: 40

        property int _lastLineNum: 0
        property real _lastLineY: 0
        property real _lastLineH: 0
        property real _line2Y: 0
        property real _line2H: 0
        property real lastLineEndX: 56
        property real lastLineY: 0

        property string _measuringTitle: ""
        property string _lastLaidOutTitle: ""

        readonly property string titleText: cardRoot.chartData && cardRoot.chartData.title ? String(cardRoot.chartData.title) : ""
        function _titleCacheKey(t) {
            return titleFontMetrics.font.family + "|" + titleFontMetrics.height + "|" + titleFontMetrics.descent + "|" + titleFontMetrics.advanceWidth("Wg") + "|" + t
        }
        function _applyTitleMeasurement() {
            var t = titleArea.titleText
            if (t === "") {
                _measuringTitle = ""
                _lastLaidOutTitle = ""
                _lastLineNum = 0
                _lastLineY = 0
                _lastLineH = 0
                _line2Y = 0
                _line2H = 0
                lastLineEndX = 56
                lastLineY = 0
                return
            }
            var cached = TitleMeasureCache.get(_titleCacheKey(t))
            if (cached) {
                _measuringTitle = ""
                _lastLineNum = cached.lastLineNum
                _lastLineY = cached.lastLineY
                _lastLineH = cached.lastLineH
                _line2Y = cached.line2Y
                _line2H = cached.line2H
                lastLineEndX = cached.lastLineEndX
                lastLineY = cached.lastLineYPos
                return
            }
            _measuringTitle = t
            if (titleMeasureText.text === t) {
                titleMeasureText.forceLayout()
            } else {
                titleMeasureText.text = t
            }
        }
        onTitleTextChanged: _applyTitleMeasurement()
        Component.onCompleted: _applyTitleMeasurement()

        // Trailing group order: [flags][2px][heart]. The heart is shown for favorites and while the card is
        // hovered; when it is hidden its 16px slot is dropped so the flags alone sit inline or centered.
        readonly property bool heartShown: cardRoot.isSongFav || cardRoot.showHover
        readonly property real flagWidth: (cardRoot.hasAnyFlag && flagLoader.item) ? flagLoader.item.implicitWidth : 0
        readonly property real heartSlotWidth: (heartShown || flagWidth <= 0) ? 16 : 0
        readonly property real flagGap: (flagWidth > 0 && heartSlotWidth > 0) ? 2 : 0
        readonly property real trailingWidth: flagWidth + flagGap + heartSlotWidth
        readonly property bool _hasTitle: titleText !== ""
        // Inline flags are centered together with the title's last line ([text][2px][flags]); the heart is
        // left out of the centering. lastLineEndX already includes the 2px gap after the text.
        readonly property real _inlineFlagShift: flagWidth > 0 ? (2 + flagWidth) / 2 : 0
        readonly property bool _fitsInline: _hasTitle && (_lastLineNum <= 2) && (lastLineEndX - _inlineFlagShift + trailingWidth <= width)
        readonly property bool forceTwoLines: _hasTitle && !_fitsInline && (_lastLineNum >= 2)
        readonly property real lastLineShift: _fitsInline ? _inlineFlagShift : 0
        onLastLineShiftChanged: {
            if (titleText !== "" && _lastLaidOutTitle === titleText) {
                songTitleText.forceLayout()
            }
        }
        readonly property real trailingX: {
            if (!_hasTitle) return 48
            if (_fitsInline) return Math.max(0, lastLineEndX - _inlineFlagShift)
            return Math.max(0, (width - trailingWidth) / 2)
        }
        readonly property real heartX: trailingX + flagWidth + flagGap
        readonly property real heartY: {
            if (!_hasTitle) return 0
            if (_fitsInline) return titleMeasureText._heartYForLine(_lastLineY, _lastLineH)
            if (_lastLineNum <= 1) return titleMeasureText._heartYForLine(_lastLineY + _lastLineH, _lastLineH)
            return titleMeasureText._heartYForLine(_line2Y, _line2H)
        }

        FontMetrics {
            id: titleFontMetrics
            font.pixelSize: 10
        }

        // Hidden 3-line elided text measures wrapped line count and geometry before deciding 2-line fallback
        Text {
            id: titleMeasureText
            visible: false
            width: 112
            text: ""
            font.pixelSize: 10
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            lineHeight: 1.1

            // Align heart center to glyph visual center (cap/x-height midpoint) rather than line box center (which includes descent & lineHeight leading)
            function _heartYForLine(lineY, lineH) {
                var extraLead = Math.max(0, lineH - titleFontMetrics.height)
                var visualShift = (titleFontMetrics.descent + extraLead * 0.5) * 0.35
                return lineY + (lineH - 16) / 2 - visualShift
            }

            onLineLaidOut: function(line) {
                var t = titleArea._measuringTitle
                if (t === "" || text !== t) return

                if (line.number === 0) {
                    titleArea._line2Y = line.y + line.height * 2
                    titleArea._line2H = line.height
                } else if (line.number === 2) {
                    titleArea._line2Y = line.y
                    titleArea._line2H = line.height
                }

                if (line.isLast) {
                    // AlignHCenter: line.x is the pre-alignment origin, so add the centering offset
                    var endX = line.x + (line.width + line.implicitWidth) / 2 + 2
                    var ly = _heartYForLine(line.y, line.height)
                    titleArea._lastLineNum = line.number
                    titleArea._lastLineY = line.y
                    titleArea._lastLineH = line.height
                    titleArea.lastLineEndX = endX
                    titleArea.lastLineY = ly
                    TitleMeasureCache.set(titleArea._titleCacheKey(t), {
                        lastLineNum: line.number,
                        lastLineY: line.y,
                        lastLineH: line.height,
                        line2Y: titleArea._line2Y,
                        line2H: titleArea._line2H,
                        lastLineEndX: endX,
                        lastLineYPos: ly
                    })
                }
            }
        }

        Text {
            id: songTitleText
            objectName: "songTitleText"
            anchors.top: parent.top
            anchors.left: parent.left
            width: 112
            text: titleArea.titleText
            font.pixelSize: 10
            color: Theme.textPrimary
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            maximumLineCount: titleArea.forceTwoLines ? 2 : 3
            elide: Text.ElideRight
            lineHeight: 1.1

            // Shift the last line left so it and the inline flags are centered as one group
            onLineLaidOut: function(line) {
                if (line.isLast) {
                    titleArea._lastLaidOutTitle = text
                    if (titleArea.lastLineShift > 0) {
                        line.x -= titleArea.lastLineShift
                    }
                }
            }
        }

        // Tight Right-End Song Favorite Button (16 x 16px, Unified Favorite Tokens + Hover/Press Preview)
        Rectangle {
            id: songFavButton
            objectName: "songFavButton"
            x: titleArea.heartX
            y: titleArea.heartY
            width: 16
            height: 16
            radius: 8
            z: 20
            property bool effectiveFav: songFavMouse.pressed ? !cardRoot.isSongFav : cardRoot.isSongFav
            opacity: (cardRoot.isSongFav || songFavMouse.containsMouse || cardRoot.showHover) ? 1.0 : 0.0
            color: (songFavMouse.containsMouse && !songFavMouse.pressed) ? Theme.favoriteHoverBg : "transparent"

            FavGlyph {
                filled: songFavButton.effectiveFav
                pixelSize: 10
                glyphColor: songFavButton.effectiveFav ? Theme.favoriteActive : Theme.favoriteInactive
            }

            MouseArea {
                id: songFavMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: function(mouse) {
                    mouse.accepted = true
                    if (typeof statisticsHandler !== "undefined" && statisticsHandler && cardRoot.songDbId >= 0) {
                        statisticsHandler.toggleSongFavorite(cardRoot.songDbId)
                    }
                }
            }
        }

        // On-demand Consultant Sheet Flag Icons + Tooltip (no background/border, never instantiated when hasAnyFlag is false)
        Loader {
            id: flagLoader
            objectName: "consultantFlagLoader"
            active: cardRoot.hasAnyFlag
            visible: cardRoot.hasAnyFlag
            x: titleArea.trailingX
            y: titleArea.heartY
            width: item ? item.implicitWidth : 0
            height: 16
            z: 20

            sourceComponent: Item {
                objectName: "consultantFlagGroup"
                implicitWidth: consultantFlagRow.implicitWidth
                implicitHeight: 16

                Row {
                    id: consultantFlagRow
                    objectName: "consultantFlagRow"
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.verticalCenterOffset: -0.75
                    spacing: 1

                    SheetFlag {
                        renderScale: cardRoot.scale
                        objectName: "flagTrapIcon"
                        visible: cardRoot.hasIgnoreChart
                        flag: "trap"
                        size: 10
                    }

                    SheetFlag {
                        renderScale: cardRoot.scale
                        objectName: "flagIndividualIcon"
                        visible: cardRoot.hasSkillIssues
                        flag: "individual"
                        size: 10
                    }

                    SheetFlag {
                        renderScale: cardRoot.scale
                        objectName: "flagHardBpmIcon"
                        visible: cardRoot.hasHardBpm
                        flag: "hard_bpm"
                        size: 10
                    }
                }

                HoverHandler {
                    id: flagHoverHandler
                    objectName: "consultantFlagHoverHandler"
                }

                Basic.ToolTip {
                    objectName: "consultantFlagToolTip"
                    visible: flagHoverHandler.hovered && cardRoot.flagTooltipTitle !== ""
                    delay: 300
                    contentItem: Column {
                        spacing: 2
                        Text {
                            text: cardRoot.flagTooltipTitle
                            color: Theme.textTitle
                            font.bold: true
                            font.pixelSize: 12
                        }
                        Text {
                            text: qsTr("Flagged in Consultant Sheet")
                            color: Theme.textSecondary
                            font.pixelSize: 10
                        }
                    }
                    background: Rectangle {
                        color: Theme.bgHover
                        radius: 6
                    }
                }
            }
        }
    }
}
