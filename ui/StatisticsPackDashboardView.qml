import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Effects

ColumnLayout {
    id: packDashboardPage
    Layout.fillWidth: true
    spacing: 0

    property var currentPack: null
    property real availableHeight: 0
    property bool isNarrow: (statsRoot && statsRoot.isNarrow) ? statsRoot.isNarrow : false
    property bool isDiffCramped: (statsRoot && statsRoot.isDiffCramped) ? statsRoot.isDiffCramped : false
    property var statsRoot: null
    property string titleFontFamily: (statsRoot && statsRoot.titleFontFamily) ? statsRoot.titleFontFamily : ((typeof embeddedTitleFontFamily === "string" && embeddedTitleFontFamily.length > 0) ? embeddedTitleFontFamily : "Segoe UI")
    // NOTE: statistics_ui.qml은 statsRoot를 `statisticsRootItem`으로 넘긴다(`statsRoot: statsRoot`는 이 객체 자신의
    // 프로퍼티로 해석되어 null이 된다). thumbnailVersion은 썸네일 다운로드 완료 통지를 바로 받도록
    // 컨텍스트 핸들러의 thumbnailVersion(NOTIFY 시그널 보유)에 직접 바인딩한다.
    property int thumbnailVersion: statsHandler ? statsHandler.thumbnailVersion : (statisticsHandler ? statisticsHandler.thumbnailVersion : 0)
    property var packDashboardScrollView: this
    readonly property string packColor: (currentPack && (currentPack.color || currentPack.pack_color)) ? String(currentPack.color || currentPack.pack_color) : ""
    readonly property real minTop5CardHeight: bestPotCard.minTop5Height
    readonly property real topRecordsHeight: {
        if (isNarrow || availableHeight <= 0) return minTop5CardHeight
        var pad = isNarrow ? 12 : 20
        var fixedHeight = packHeroCard.implicitHeight + (pad * 2) + (packDashboardBodyColumn.spacing * 2) + dualGraphLayout.implicitHeight + statsGrid.implicitHeight
        return Math.max(minTop5CardHeight, availableHeight - fixedHeight)
    }

    function isValidSongRef(songRef) {
        if (songRef === undefined || songRef === null || typeof songRef === "boolean") return false
        if (typeof songRef === "number") return isFinite(songRef) && songRef >= 0
        return String(songRef).trim() !== ""
    }

    function openPackSong(songRef, diffIndex) {
        var packId = packDashboardScrollView.currentPack ? packDashboardScrollView.currentPack.id : ""
        if (typeof statisticsHandler !== "undefined" && statisticsHandler && packId && isValidSongRef(songRef)) {
            statisticsHandler.selectPackSong(packId, songRef, diffIndex)
            if (isNarrow && typeof mobileStack !== "undefined" && typeof detailPageComponent !== "undefined") {
                mobileStack.push(detailPageComponent)
            }
        }
    }

    // Aliases for external reference & contract preservation
    property alias packHeroCard: packHeroCard
    property alias heroCardColLayout: heroCardColLayout
    property alias clearLampCard: clearLampCard
    property alias scoreGradeCard: scoreGradeCard
    property alias bestPotCard: bestPotCard
    property alias bestScoreCard: bestScoreCard
    property alias mostPlayedCard: mostPlayedCard
    property alias dualGraphLayout: dualGraphLayout
    property alias songStatsRow: songStatsRow

                            // 1. Pack Hero Card (Flush top/left/right with top-rounded mask matching Song Detail header)
                            Rectangle {
                                id: packHeroCard
                                objectName: "packHeroCard"
                                Layout.fillWidth: true
                                implicitHeight: heroCardColLayout.implicitHeight + (isNarrow ? 24 : 40)
                                Layout.preferredHeight: implicitHeight
                                radius: 0
                                color: "transparent"
                                border.width: 0
                                clip: true

                                // Background with Top-Rounded Corners (matches StatisticsSongDetailView header)
                                Item {
                                    id: packHeroBgClip
                                    anchors.fill: parent
                                    clip: true

                                    // Mask + blur layers follow currentPack only (QML 원칙 8).
                                    MaskedImageLayer {
                                        id: packHeroBgWrapper
                                        objectName: "packHeroBgWrapper"
                                        maskObjectName: "packHeroMaskItem"
                                        width: parent.width
                                        height: parent.height + (isNarrow ? 0 : 20)
                                        active: Boolean(currentPack)
                                        maskThresholdMin: 0.3
                                        maskSpreadAtMin: 0.2
                                        maskData: [
                                            Rectangle {
                                                id: packHeroMaskRect
                                                objectName: "packHeroMaskRect"
                                                anchors.fill: parent
                                                radius: isNarrow ? 0 : 20
                                                color: Theme.textTitle
                                                antialiasing: true
                                                smooth: true
                                            }
                                        ]

                                        // 1. Fallback Background
                                        Rectangle {
                                            anchors.fill: parent
                                            color: Theme.bannerFallback
                                        }

                                        // 2. Blurred Background Image (Most Played Song Thumbnail)
                                        BlurredBackdrop {
                                            anchors.fill: parent
                                            anchors.margins: -20
                                            active: Boolean(currentPack)
                                            blur: 0.3
                                            saturation: 0.8

                                            Image {
                                                id: packHeroBgImage
                                                anchors.fill: parent
                                                asynchronous: true
                                                cache: true
                                                retainWhileLoading: true
                                                source: {
                                                    var _v = thumbnailVersion
                                                    if (!packDashboardScrollView.currentPack) return ""
                                                    var p = packDashboardScrollView.currentPack
                                                    if (p.most_played_jacket_path) {
                                                        return "file:///" + p.most_played_jacket_path.replace(/\\/g, "/")
                                                    }
                                                    if (statsHandler && p.most_played_song_id) {
                                                        return statsHandler.getThumbnailPathForDifficulty(p.most_played_song_id, p.most_played_thumb_diff !== undefined ? p.most_played_thumb_diff : 2)
                                                    }
                                                    return ""
                                                }
                                                fillMode: Image.PreserveAspectCrop
                                                antialiasing: true
                                                // Hidden while loading by opacity, never by tearing the blur layer down.
                                                opacity: status === Image.Ready ? 1 : 0
                                            }
                                        }

                                        // 3. Dimming Overlay
                                        Rectangle {
                                            anchors.fill: parent
                                            anchors.margins: -2
                                            color: Theme.overlay
                                        }

                                        // 4. Pack Color Wash Overlay
                                        Rectangle {
                                            id: packHeroWashLayer
                                            objectName: "packHeroWashLayer"
                                            anchors.fill: parent
                                            color: Theme.packHeroWash(packDashboardPage.packColor)
                                        }
                                    }
                                }

                                // 5. Pack Color Bottom Accent Line (full-width flush at bottom)
                                Rectangle {
                                    id: packHeroBottomLine
                                    objectName: "packHeroBottomLine"
                                    z: 2
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    anchors.leftMargin: 0
                                    anchors.rightMargin: 0
                                    anchors.bottomMargin: 0
                                    height: 3
                                    radius: 0
                                    visible: Boolean(packDashboardPage.packColor)
                                    color: Theme.packHeaderLine(packDashboardPage.packColor)
                                }

                                ColumnLayout {
                                    id: heroCardColLayout
                                    z: 1
                                    anchors.fill: parent
                                    anchors.margins: isNarrow ? 12 : 20
                                    spacing: 14

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 16

                                        // Left: Title, Badges, Total Plays
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 8

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 8

                                                Text {
                                                    text: Theme.packDisplayName(packDashboardScrollView.currentPack ? packDashboardScrollView.currentPack.name : "")
                                                    font.family: titleFontFamily
                                                    font.pixelSize: 22
                                                    font.bold: true
                                                    color: Theme.detailHeaderTitle
                                                    elide: Text.ElideRight
                                                    Layout.fillWidth: false
                                                    Layout.maximumWidth: Math.max(0, heroCardColLayout.width - heroProgressCard.Layout.preferredWidth - 16 - heroPackFavButton.Layout.preferredWidth - parent.spacing)
                                                }

                                                // Pack Favorite Button right next to pack name (28x28)
                                                Rectangle {
                                                    id: heroPackFavButton
                                                    visible: Boolean(packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.name
                                                        && packDashboardScrollView.currentPack.isPackFavoritable !== false)
                                                    Layout.preferredWidth: 28
                                                    Layout.preferredHeight: 28
                                                    Layout.alignment: Qt.AlignVCenter
                                                    radius: 8
                                                    border.width: 0
                                                    property bool isPackFav: Boolean(packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.isPackFavorite)
                                                    property bool effectiveFav: heroPackFavMouse.pressed ? !isPackFav : isPackFav
                                                    color: {
                                                        if (heroPackFavMouse.pressed) return "transparent"
                                                        var isHovered = heroPackFavMouse.containsMouse
                                                        return isHovered ? Theme.heroActionBgHover : Theme.heroActionBg
                                                    }
                                                    Behavior on color { ColorAnimation { duration: 150 } }

                                                    FavGlyph {
                                                        filled: parent.effectiveFav
                                                        pixelSize: 18
                                                        glyphColor: parent.effectiveFav ? Theme.favoriteActive : Theme.favoriteInactive
                                                    }

                                                    MouseArea {
                                                        id: heroPackFavMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: (mouse) => {
                                                            mouse.accepted = true
                                                            if (statisticsHandler && packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.name) {
                                                                statisticsHandler.togglePackFavorite(packDashboardScrollView.currentPack.name)
                                                            }
                                                        }
                                                    }
                                                }

                                                Item { Layout.fillWidth: true }
                                            }

                                            RowLayout {
                                                spacing: 8

                                                // Song & chart count
                                                Text {
                                                    text: qsTr("%1 songs • %2 charts")
                                                          .arg((packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.song_count) ? packDashboardScrollView.currentPack.song_count : 0)
                                                          .arg((packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.chart_count) ? packDashboardScrollView.currentPack.chart_count : 0)
                                                    font.pixelSize: 13
                                                    color: Theme.detailHeaderArtist
                                                    Layout.alignment: Qt.AlignVCenter
                                                }

                                                // Version
                                                Rectangle {
                                                    id: heroVersionChip
                                                    objectName: "heroVersionChip"
                                                    visible: Boolean(packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.version)
                                                    implicitWidth: heroVerText.implicitWidth + 18
                                                    implicitHeight: 24
                                                    radius: 12
                                                    color: Theme.packHeroChipBg(packDashboardPage.packColor)
                                                    border.color: Theme.packHeroChipBorder(packDashboardPage.packColor)
                                                    border.width: 1
                                                    Layout.alignment: Qt.AlignVCenter

                                                    Text {
                                                        id: heroVerText
                                                        objectName: "heroVersionText"
                                                        anchors.centerIn: parent
                                                        text: "v" + (packDashboardScrollView.currentPack ? (packDashboardScrollView.currentPack.version || "") : "")
                                                        color: Theme.packHeroChipText(packDashboardPage.packColor)
                                                        font.pixelSize: 11
                                                        font.bold: true
                                                    }
                                                }
                                            }

                                            // Total Plays
                                            Text {
                                                id: totalPlaysText
                                                text: qsTr("Total %1 Plays").arg(((packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.total_plays !== undefined) ? packDashboardScrollView.currentPack.total_plays : 0).toLocaleString(Qt.locale("en_US"), 'f', 0))
                                                font.pixelSize: 14
                                                font.bold: true
                                                color: Theme.detailHeaderTitle
                                            }
                                        }

                                        // Right: Progress Card (Restored to rightmost end)
                                        Rectangle {
                                            id: heroProgressCard
                                            Layout.preferredWidth: 200
                                            Layout.preferredHeight: 80
                                            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                                            radius: 12
                                            color: {
                                                var p = packDashboardScrollView.currentPack
                                                if (p && (p.color || p.pack_color)) {
                                                    var c = p.color || p.pack_color
                                                    return Theme.packHeroBg(c, Theme.isDarkMode, false)
                                                }
                                                return Theme.bgCard
                                            }
                                            border.width: Theme.isDarkMode ? 1 : 1.5
                                            border.color: {
                                                var p = packDashboardScrollView.currentPack
                                                if (p && (p.color || p.pack_color)) {
                                                    return Theme.alpha(p.color || p.pack_color, 0.80)
                                                }
                                                return Theme.borderDivider
                                            }

                                            // Helper to tint a base color towards a tint color by weight (0.0: pure base, 1.0: pure tint)
                                            function tintColor(baseColorHex, tintColorHex, weight) {
                                                if (!tintColorHex) return baseColorHex
                                                try {
                                                    var c1 = Qt.color(baseColorHex)
                                                    var c2 = Qt.color(tintColorHex)
                                                    var w = (weight !== undefined) ? weight : 0.30
                                                    var r = c1.r * (1.0 - w) + c2.r * w
                                                    var g = c1.g * (1.0 - w) + c2.g * w
                                                    var b = c1.b * (1.0 - w) + c2.b * w
                                                    return Qt.rgba(r, g, b, 1.0)
                                                } catch (e) {
                                                    return baseColorHex
                                                }
                                            }

                                            readonly property color labelColor: {
                                                var p = packDashboardScrollView.currentPack
                                                if (p && (p.color || p.pack_color)) {
                                                    var c = p.color || p.pack_color
                                                    return Theme.packChipText(c, Theme.isDarkMode, Theme.textMuted, "#1A1A20")
                                                }
                                                return Theme.textMuted
                                            }

                                            ColumnLayout {
                                                anchors.centerIn: parent
                                                spacing: 4

                                                Text {
                                                    Layout.alignment: Qt.AlignHCenter
                                                    textFormat: Text.StyledText
                                                    font.pixelSize: 22
                                                    font.bold: true

                                                    readonly property var currentPack: packDashboardScrollView.currentPack
                                                    readonly property int allCount: currentPack ? (currentPack.all_count || 0) : 0
                                                    readonly property int frpmCount: currentPack ? (currentPack.frpm_count || 0) : 0
                                                    readonly property int pmCount: {
                                                        if (!currentPack) return 0
                                                        if (typeof currentPack.pm_count !== "undefined") return currentPack.pm_count
                                                        if (currentPack.lamp_counts && typeof currentPack.lamp_counts.pm !== "undefined") return currentPack.lamp_counts.pm
                                                        return 0
                                                    }

                                                    readonly property bool isAllPm: allCount > 0 && pmCount === allCount
                                                    readonly property bool isAllFr: !isAllPm && allCount > 0 && frpmCount === allCount

                                                    // 기본 FR.PM 대표색
                                                    readonly property color baseFrpmColor: {
                                                        var hasPack = currentPack && (currentPack.color || currentPack.pack_color)
                                                        if (Theme.isDarkMode) {
                                                            return hasPack ? heroProgressCard.tintColor(Theme.clearFullRecall, heroProgressCard.labelColor, 0.30) : Theme.clearFullRecall
                                                        }
                                                        return "#F06595"
                                                    }

                                                    // 기본 CLR 대표색
                                                    readonly property color baseClrColor: {
                                                        var hasPack = currentPack && (currentPack.color || currentPack.pack_color)
                                                        if (Theme.isDarkMode) {
                                                            return hasPack ? heroProgressCard.tintColor(Theme.clearComplete, heroProgressCard.labelColor, 0.30) : Theme.clearComplete
                                                        }
                                                        return "#8C7594"
                                                    }

                                                    // 기본 ALL 대표색
                                                    readonly property color baseAllColor: Theme.packAllCountColor(currentPack ? (currentPack.color || currentPack.pack_color || "") : "")

                                                    // 기본 슬래시 색상
                                                    readonly property color defaultSlashColor: Theme.isDarkMode ? Theme.textMuted : "#6B7280"

                                                    // 조건부 일원화 적용 최종 색상 프로퍼티 (외부 및 마크업 참조)
                                                    property color frpmColor: isAllPm ? heroProgressCard.labelColor : baseFrpmColor
                                                    property color clrColor: isAllPm ? heroProgressCard.labelColor : (isAllFr ? baseFrpmColor : baseClrColor)
                                                    property color allColor: isAllPm ? heroProgressCard.labelColor : (isAllFr ? baseFrpmColor : baseAllColor)
                                                    property color slashColor: isAllPm ? heroProgressCard.labelColor : (isAllFr ? baseFrpmColor : defaultSlashColor)

                                                    text: "<font color='" + frpmColor + "'>" + frpmCount + "</font>" +
                                                          "<font color='" + slashColor + "'> / </font>" +
                                                          "<font color='" + clrColor + "'>" + (currentPack ? currentPack.clr_count : 0) + "</font>" +
                                                          "<font color='" + slashColor + "'> / </font>" +
                                                          "<font color='" + allColor + "'>" + allCount + "</font>"
                                                }

                                                Text {
                                                    Layout.alignment: Qt.AlignHCenter
                                                    text: qsTr("FR/PM / CLR / ALL")
                                                    font.pixelSize: 11
                                                    font.bold: true
                                                    color: heroProgressCard.labelColor
                                                }
                                            }
                                        }
                                }
                            }
                        }

                            // Body area below flush header (preserves 20px / 12px margins)
                            ColumnLayout {
                                id: packDashboardBodyColumn
                                objectName: "packDashboardBodyColumn"
                                Layout.fillWidth: true
                                Layout.topMargin: isNarrow ? 12 : 20
                                Layout.leftMargin: isNarrow ? 12 : 20
                                Layout.rightMargin: isNarrow ? 12 : 20
                                Layout.bottomMargin: isNarrow ? 12 : 20
                                spacing: 16

                            // 2. Song-Based Statistics 3-Card Row (Top Records: Best Potential, Best Score, Most Played)
                            GridLayout {
                                id: songStatsRow
                                objectName: "songStatsRow"
                                Layout.fillWidth: true
                                Layout.preferredHeight: packDashboardPage.isNarrow ? -1 : packDashboardPage.topRecordsHeight
                                columns: isNarrow ? 1 : 3
                                columnSpacing: 10
                                rowSpacing: 10

                                // Card 1: Best Potential
                                PackTopRecordsCard {
                                    id: bestPotCard
                                    objectName: "bestPotCard"
                                    Layout.fillWidth: true
                                    Layout.fillHeight: !packDashboardPage.isNarrow
                                    Layout.preferredHeight: packDashboardPage.topRecordsHeight
                                    title: qsTr("Best Potential")
                                    kind: "potential"
                                    packColor: packDashboardPage.packColor
                                    packId: packDashboardScrollView.currentPack ? (packDashboardScrollView.currentPack.id || "") : ""
                                    thumbnailVersion: packDashboardPage.thumbnailVersion
                                    records: (packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.top_potential_list) ? packDashboardScrollView.currentPack.top_potential_list : []
                                    onRecordClicked: (songRef, diffIndex) => packDashboardPage.openPackSong(songRef, diffIndex)
                                }

                                // Card 2: Best Score
                                PackTopRecordsCard {
                                    id: bestScoreCard
                                    objectName: "bestScoreCard"
                                    Layout.fillWidth: true
                                    Layout.fillHeight: !packDashboardPage.isNarrow
                                    Layout.preferredHeight: packDashboardPage.topRecordsHeight
                                    title: qsTr("Best Score")
                                    kind: "score"
                                    packColor: packDashboardPage.packColor
                                    packId: packDashboardScrollView.currentPack ? (packDashboardScrollView.currentPack.id || "") : ""
                                    thumbnailVersion: packDashboardPage.thumbnailVersion
                                    records: (packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.top_score_list) ? packDashboardScrollView.currentPack.top_score_list : []
                                    onRecordClicked: (songRef, diffIndex) => packDashboardPage.openPackSong(songRef, diffIndex)
                                }

                                // Card 3: Most Played
                                PackTopRecordsCard {
                                    id: mostPlayedCard
                                    objectName: "mostPlayedCard"
                                    Layout.fillWidth: true
                                    Layout.fillHeight: !packDashboardPage.isNarrow
                                    Layout.preferredHeight: packDashboardPage.topRecordsHeight
                                    title: qsTr("Most Played")
                                    kind: "plays"
                                    packColor: packDashboardPage.packColor
                                    packId: packDashboardScrollView.currentPack ? (packDashboardScrollView.currentPack.id || "") : ""
                                    thumbnailVersion: packDashboardPage.thumbnailVersion
                                    records: (packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.most_played_list) ? packDashboardScrollView.currentPack.most_played_list : []
                                    onRecordClicked: (songRef, diffIndex) => packDashboardPage.openPackSong(songRef, diffIndex)
                                }
                            }


                            // 3. Dual Symmetrical Graphs: Clear Status (Left) & Score Grade (Right)
                            GridLayout {
                                id: dualGraphLayout
                                Layout.fillWidth: true
                                columns: isNarrow ? 1 : 2
                                columnSpacing: 10
                                rowSpacing: 10

                                function calcLegendTextWidth(str) {
                                    var w = 0;
                                    for (var i = 0; i < str.length; i++) {
                                        var code = str.charCodeAt(i);
                                        var ch = str.charAt(i);
                                        if (code >= 0x1100) w += 10;
                                        else if (ch === ' ') w += 3;
                                        else if (ch === '-' || ch === 'I' || ch === 'l') w += 4;
                                        else if (ch === 'M' || ch === 'W') w += 8;
                                        else if (ch >= 'A' && ch <= 'Z') w += 7;
                                        else if (ch === '+' || (ch >= '0' && ch <= '9')) w += 6;
                                        else w += 5;
                                    }
                                    return w;
                                }

                                function calcFirstLineCount(items, availW) {
                                    if (!items || items.length === 0) return 0;
                                    var N = items.length;
                                    var minGap = 8;
                                    var wLimit = (availW && availW > 0) ? availW : 320;

                                    // 1. 전체가 1줄에 들어가는지 검사
                                    var totalW = 0;
                                    for (var i = 0; i < N; i++) totalW += (items[i].itemWidth || 30);
                                    if (totalW + (N - 1) * minGap <= wLimit) {
                                        return N;
                                    }

                                    // 2. 가용 폭 내에서 1줄에 들어갈 수 있는 최대 개수 K 탐색 (Greedy Packing)
                                    var curW = 0;
                                    var K = 0;
                                    for (var j = 0; j < N; j++) {
                                        var nextW = curW + (items[j].itemWidth || 30) + (j > 0 ? minGap : 0);
                                        if (nextW <= wLimit) {
                                            curW = nextW;
                                            K = j + 1;
                                        } else {
                                            break;
                                        }
                                    }
                                    // 최소 1개는 1행에, 최소 1개는 2행에 분배
                                    return Math.max(1, Math.min(K, N - 1));
                                }

                                function isLegendTwoLines(segments, availW) {
                                    if (!segments || segments.length <= 1) return false;
                                    var K = calcFirstLineCount(segments, availW);
                                    return K < segments.length;
                                }

                                function getLegendItemX(items, index, availW, isTwo) {
                                    if (!items || items.length === 0 || index < 0 || index >= items.length) return 0;
                                    var N = items.length;
                                    var wLimit = (availW && availW > 0) ? availW : 320;
                                    var K = isTwo ? calcFirstLineCount(items, wLimit) : N;
                                    if (K <= 1) return Math.max(0, Math.round((wLimit - (items[0].itemWidth || 30)) / 2));

                                    // Calculate maximum width for each column to ensure vertical alignment
                                    var colWidths = [];
                                    var sumColW = 0;
                                    for (var c = 0; c < K; c++) {
                                        var w = items[c] ? (items[c].itemWidth || 30) : 0;
                                        if (isTwo && (K + c < N)) {
                                            var w2 = items[K + c].itemWidth || 30;
                                            if (w2 > w) w = w2;
                                        }
                                        colWidths.push(w);
                                        sumColW += w;
                                    }

                                    var col = (isTwo && index >= K) ? (index - K) : index;
                                    if (col === 0) return 0;
                                    if (col === K - 1) return Math.max(0, wLimit - colWidths[K - 1]);

                                    var gap = (wLimit - sumColW) / (K - 1);
                                    var prevW = 0;
                                    for (var j = 0; j < col; j++) prevW += colWidths[j];
                                    return Math.max(0, Math.round(prevW + col * gap));
                                }

                                function getLegendItemY(items, index, availW, isTwo) {
                                    var isT = (typeof availW === "boolean") ? availW : isTwo;
                                    var wLim = (typeof availW === "number" && availW > 0) ? availW : 320;
                                    if (!isT || !items) return 0;
                                    var K = calcFirstLineCount(items, wLim);
                                    return (index >= K) ? 15 : 0;
                                }

                                // Left Card: Clear Status
                                Rectangle {
                                    id: clearLampCard
                                    objectName: "clearLampCard"
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 104
                                    radius: 12
                                    color: packDashboardPage.packColor ? Theme.packSelectedBody(packDashboardPage.packColor) : Theme.bgButton
                                    border.width: 1
                                    border.color: packDashboardPage.packColor ? Theme.packDashboardTileBorder(packDashboardPage.packColor) : Theme.borderDivider

                                    property var lamps: (packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.lamp_counts) ? packDashboardScrollView.currentPack.lamp_counts : ({})
                                    property int totalCount: (packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.all_count > 0) ? packDashboardScrollView.currentPack.all_count : 0

                                    // 폭과 무관한 단계 목록. 창 크기 조절 중에 폭이 바뀌어도 다시 만들지 않는다.
                                    property var clearStages: {
                                        var stages = [
                                            { fullName: qsTr("Pure Memory", "clearFull"), shortName: qsTr("PM", "clearShort"), count: lamps.pm || 0, col: Theme.clearPureMemory },
                                            { fullName: qsTr("Full Recall", "clearFull"), shortName: qsTr("FR", "clearShort"), count: lamps.fr || 0, col: Theme.clearFullRecall },
                                            { fullName: qsTr("Hard Clear", "clearFull"), shortName: qsTr("Hard", "clearShort"), count: lamps.hard || 0, col: Theme.clearHard },
                                            { fullName: qsTr("Track Complete", "clearFull"), shortName: qsTr("Clear", "clearShort"), count: lamps.complete || 0, col: Theme.clearComplete },
                                            { fullName: qsTr("Easy Clear", "clearFull"), shortName: qsTr("Easy", "clearShort"), count: lamps.easy || 0, col: Theme.clearEasy },
                                            { fullName: qsTr("Track Lost", "clearFull"), shortName: qsTr("Lost", "clearShort"), count: lamps.lost || 0, col: Theme.clearLost },
                                            { fullName: "-", shortName: "-", count: lamps.unplayed || 0, col: Theme.scoreRankNone }
                                        ]
                                        return stages.filter(function(s) { return s.count > 0 })
                                    }
                                    readonly property real clearFullLegendWidth: {
                                        var active = clearStages
                                        var w = 0
                                        for (var k = 0; k < active.length; k++) {
                                            w += 8 + dualGraphLayout.calcLegendTextWidth(active[k].fullName + " " + active[k].count)
                                        }
                                        if (active.length > 1) w += (active.length - 1) * 8
                                        return w
                                    }
                                    // 폭에는 이 bool만 의존한다. 값이 실제로 바뀔 때만 clearSegments(와 Repeater delegate)가 다시 만들어진다.
                                    readonly property bool clearUseFullNames: clearFullLegendWidth <= (clearLegendArea.width > 0 ? clearLegendArea.width : 320)

                                    property var clearSegments: {
                                        var active = clearStages
                                        var useFull = clearUseFullNames
                                        var tot = 0
                                        for (var i = 0; i < active.length; i++) tot += active[i].count
                                        if (tot <= 0) tot = totalCount > 0 ? totalCount : 1
                                        var out = []
                                        for (var j = 0; j < active.length; j++) {
                                            var s = active[j]
                                            var name = useFull ? s.fullName : s.shortName
                                            out.push({
                                                fullName: s.fullName, shortName: s.shortName, count: s.count, col: s.col,
                                                name: name,
                                                widthFrac: s.count / tot,
                                                itemWidth: 8 + dualGraphLayout.calcLegendTextWidth(name + " " + s.count)
                                            })
                                        }
                                        return out
                                    }

                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 12
                                        anchors.rightMargin: 12
                                        anchors.topMargin: 10
                                        anchors.bottomMargin: 10
                                        spacing: 5

                                        // Header Row
                                        RowLayout {
                                            Layout.fillWidth: true

                                            Text {
                                                objectName: "cardTitle"
                                                text: qsTr("Clear Status")
                                                font.pixelSize: 12
                                                font.bold: true
                                                color: packDashboardPage.packColor ? Theme.packSelectedSub(packDashboardPage.packColor) : Theme.textSecondary
                                            }

                                            Item { Layout.fillWidth: true }

                                            RowLayout {
                                                spacing: 2
                                                Text {
                                                    text: String(packDashboardScrollView.currentPack ? packDashboardScrollView.currentPack.clear_count : 0)
                                                    font.pixelSize: 13
                                                    font.bold: true
                                                    color: Theme.clearComplete
                                                    Layout.alignment: Qt.AlignBaseline
                                                }
                                                Text {
                                                    text: "/" + String(packDashboardScrollView.currentPack ? packDashboardScrollView.currentPack.all_count : 0)
                                                    font.pixelSize: 11
                                                    font.bold: false
                                                    color: Theme.textMuted
                                                    Layout.alignment: Qt.AlignBaseline
                                                }
                                                Text {
                                                    text: " (" + (packDashboardScrollView.currentPack ? packDashboardScrollView.currentPack.clear_rate : 0) + "%)"
                                                    font.pixelSize: 11
                                                    font.bold: true
                                                    color: Theme.textSecondary
                                                    Layout.alignment: Qt.AlignBaseline
                                                }
                                            }
                                        }

                                        // 14px Multi-segment Gauge Bar (Pill-in-Pill)
                                        Rectangle {
                                            id: clearGaugeBar
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 14
                                            radius: 6
                                            color: Theme.gaugeTrackBg
                                            border.width: 1
                                            border.color: Theme.borderDivider
                                            clip: true

                                            Row {
                                                anchors.fill: parent
                                                anchors.margins: 2
                                                spacing: 2

                                                Repeater {
                                                    model: clearLampCard.clearSegments

                                                    Rectangle {
                                                        height: parent.height
                                                        width: Math.max(0, modelData.widthFrac * (parent.width - Math.max(0, clearLampCard.clearSegments.length - 1) * 2))
                                                        radius: 3
                                                        color: modelData.col
                                                    }
                                                }
                                            }
                                        }

                                        // Dynamic Space-Between Legend (Auto 1-line or 2-line layout)
                                        Item {
                                            id: clearLegendArea
                                            Layout.fillWidth: true
                                            Layout.topMargin: 2
                                            property bool isTwoLines: dualGraphLayout.isLegendTwoLines(clearLampCard.clearSegments, width)
                                            Layout.preferredHeight: isTwoLines ? 29 : 14

                                            Repeater {
                                                model: clearLampCard.clearSegments

                                                Item {
                                                    x: dualGraphLayout.getLegendItemX(clearLampCard.clearSegments, index, clearLegendArea.width, clearLegendArea.isTwoLines)
                                                    y: dualGraphLayout.getLegendItemY(clearLampCard.clearSegments, index, clearLegendArea.width, clearLegendArea.isTwoLines)
                                                    width: modelData.itemWidth
                                                    height: 14

                                                    Row {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        spacing: 3

                                                        Rectangle {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            width: 5
                                                            height: 5
                                                            radius: 2.5
                                                            color: modelData.col
                                                        }

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: modelData.name + " " + modelData.count
                                                            font.pixelSize: 10
                                                            font.bold: true
                                                            color: (modelData.name === "-" || modelData.name === "Unplayed") ? Theme.textMuted : modelData.col
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                // Right Card: Score Grade
                                Rectangle {
                                    id: scoreGradeCard
                                    objectName: "scoreGradeCard"
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 104
                                    radius: 12
                                    color: packDashboardPage.packColor ? Theme.packSelectedBody(packDashboardPage.packColor) : Theme.bgButton
                                    border.width: 1
                                    border.color: packDashboardPage.packColor ? Theme.packDashboardTileBorder(packDashboardPage.packColor) : Theme.borderDivider

                                    property var grades: (packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.score_grade_counts) ? packDashboardScrollView.currentPack.score_grade_counts : ({})
                                    property int totalCount: (packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.all_count > 0) ? packDashboardScrollView.currentPack.all_count : 0

                                    property var gradeSegments: {
                                        var stages = [
                                            { name: "PM", count: grades.pm || 0, col: Theme.scoreRankPm },
                                            { name: "EX+", count: grades.ex_plus || 0, col: Theme.scoreRankExPlus },
                                            { name: "EX", count: grades.ex || 0, col: Theme.scoreRankEx },
                                            { name: "AA", count: grades.aa || 0, col: Theme.scoreRankAa },
                                            { name: "A", count: grades.a || 0, col: Theme.scoreRankA },
                                            { name: "B", count: grades.b || 0, col: Theme.scoreRankB },
                                            { name: "C", count: grades.c || 0, col: Theme.scoreRankC },
                                            { name: "D", count: grades.d || 0, col: Theme.scoreRankD },
                                            { name: "-", count: grades.unplayed || 0, col: Theme.scoreRankNone }
                                        ]
                                        var active = stages.filter(function(s) { return s.count > 0 })
                                        var tot = 0
                                        for (var i = 0; i < active.length; i++) tot += active[i].count
                                        if (tot <= 0) tot = totalCount > 0 ? totalCount : 1
                                        for (var j = 0; j < active.length; j++) {
                                            active[j].widthFrac = active[j].count / tot
                                            active[j].itemWidth = 8 + dualGraphLayout.calcLegendTextWidth(active[j].name + " " + active[j].count)
                                        }
                                        return active
                                    }

                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 12
                                        anchors.rightMargin: 12
                                        anchors.topMargin: 10
                                        anchors.bottomMargin: 10
                                        spacing: 5

                                        // Header Row
                                        RowLayout {
                                            Layout.fillWidth: true

                                            Text {
                                                objectName: "cardTitle"
                                                text: qsTr("Score Grade")
                                                font.pixelSize: 12
                                                font.bold: true
                                                color: packDashboardPage.packColor ? Theme.packSelectedSub(packDashboardPage.packColor) : Theme.textSecondary
                                            }

                                            Item { Layout.fillWidth: true }

                                            RowLayout {
                                                spacing: 2
                                                Text {
                                                    text: String(packDashboardScrollView.currentPack ? packDashboardScrollView.currentPack.ex_plus_count : 0)
                                                    font.pixelSize: 13
                                                    font.bold: true
                                                    color: Theme.scoreRankExPlus
                                                    Layout.alignment: Qt.AlignBaseline
                                                }
                                                Text {
                                                    text: "/" + String(packDashboardScrollView.currentPack ? packDashboardScrollView.currentPack.all_count : 0)
                                                    font.pixelSize: 11
                                                    font.bold: false
                                                    color: Theme.textMuted
                                                    Layout.alignment: Qt.AlignBaseline
                                                }
                                                Text {
                                                    text: " (" + (packDashboardScrollView.currentPack ? packDashboardScrollView.currentPack.ex_plus_rate : 0) + "%)"
                                                    font.pixelSize: 11
                                                    font.bold: true
                                                    color: Theme.textSecondary
                                                    Layout.alignment: Qt.AlignBaseline
                                                }
                                            }
                                        }

                                        // 14px Multi-segment Gauge Bar (Pill-in-Pill)
                                        Rectangle {
                                            id: gradeGaugeBar
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 14
                                            radius: 6
                                            color: Theme.gaugeTrackBg
                                            border.width: 1
                                            border.color: Theme.borderDivider
                                            clip: true

                                            Row {
                                                anchors.fill: parent
                                                anchors.margins: 2
                                                spacing: 2

                                                Repeater {
                                                    model: scoreGradeCard.gradeSegments

                                                    Rectangle {
                                                        height: parent.height
                                                        width: Math.max(0, modelData.widthFrac * (parent.width - Math.max(0, scoreGradeCard.gradeSegments.length - 1) * 2))
                                                        radius: 3
                                                        color: modelData.col
                                                    }
                                                }
                                            }
                                        }

                                        // Dynamic Space-Between Legend (Auto 1-line or 2-line layout)
                                        Item {
                                            id: gradeLegendArea
                                            Layout.fillWidth: true
                                            Layout.topMargin: 2
                                            property bool isTwoLines: dualGraphLayout.isLegendTwoLines(scoreGradeCard.gradeSegments, width)
                                            Layout.preferredHeight: isTwoLines ? 29 : 14

                                            Repeater {
                                                model: scoreGradeCard.gradeSegments

                                                Item {
                                                    x: dualGraphLayout.getLegendItemX(scoreGradeCard.gradeSegments, index, gradeLegendArea.width, gradeLegendArea.isTwoLines)
                                                    y: dualGraphLayout.getLegendItemY(scoreGradeCard.gradeSegments, index, gradeLegendArea.width, gradeLegendArea.isTwoLines)
                                                    width: modelData.itemWidth
                                                    height: 14

                                                    Row {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        spacing: 3

                                                        Rectangle {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            width: 5
                                                            height: 5
                                                            radius: 2.5
                                                            color: modelData.col
                                                        }

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: modelData.name + " " + modelData.count
                                                            font.pixelSize: 10
                                                            font.bold: true
                                                            color: (modelData.name === "-" || modelData.name === "Unplayed") ? Theme.textMuted : modelData.col
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // 4. 4-Column Stats Grid (Average Score, FRAME, Play Time, This Year)
                            GridLayout {
                                id: statsGrid
                                Layout.fillWidth: true
                                columns: isDiffCramped ? 2 : 4
                                columnSpacing: 12
                                rowSpacing: 12

                                // Column 1: Average Score
                                Rectangle {
                                    objectName: "avgScoreCard"
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 104
                                    radius: 12
                                    color: packDashboardPage.packColor ? Theme.packSelectedBody(packDashboardPage.packColor) : Theme.bgButton
                                    border.width: 1
                                    border.color: packDashboardPage.packColor ? Theme.packDashboardTileBorder(packDashboardPage.packColor) : Theme.borderDivider

                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.margins: 12
                                        spacing: 6

                                        Text {
                                            objectName: "cardTitle"
                                            text: qsTr("Average Score")
                                            font.pixelSize: 12
                                            font.bold: true
                                            color: packDashboardPage.packColor ? Theme.packSelectedSub(packDashboardPage.packColor) : Theme.textSecondary
                                        }

                                        Text {
                                            text: (packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.avg_score > 0) ? Math.round(packDashboardScrollView.currentPack.avg_score).toLocaleString(Qt.locale("en_US"), 'f', 0) : "-"
                                            font.pixelSize: 20
                                            font.bold: true
                                            color: Theme.textPrimary
                                            Layout.alignment: Qt.AlignVCenter
                                        }
                                    }
                                }

                                // Column 2: FRAME
                                Rectangle {
                                    objectName: "frameCard"
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 104
                                    radius: 12
                                    color: packDashboardPage.packColor ? Theme.packSelectedBody(packDashboardPage.packColor) : Theme.bgButton
                                    border.width: 1
                                    border.color: packDashboardPage.packColor ? Theme.packDashboardTileBorder(packDashboardPage.packColor) : Theme.borderDivider

                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.margins: 12
                                        spacing: 6

                                        Text {
                                            objectName: "cardTitle"
                                            text: qsTr("FRAME", "frame-limited max achievements, word label")
                                            font.pixelSize: 12
                                            font.bold: true
                                            color: packDashboardPage.packColor ? Theme.packSelectedSub(packDashboardPage.packColor) : Theme.textSecondary
                                        }

                                        RowLayout {
                                            spacing: 2
                                            Layout.alignment: Qt.AlignVCenter
                                            Text {
                                                objectName: "frameValueText"
                                                text: String((packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.frame_count !== undefined) ? packDashboardScrollView.currentPack.frame_count : 0)
                                                font.pixelSize: 20
                                                font.bold: true
                                                color: Theme.frameHighlight
                                                Layout.alignment: Qt.AlignBaseline
                                            }
                                            Text {
                                                text: " / " + String((packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.all_count !== undefined) ? packDashboardScrollView.currentPack.all_count : (packDashboardScrollView.currentPack ? (packDashboardScrollView.currentPack.chart_count || 0) : 0))
                                                font.pixelSize: 13
                                                font.bold: false
                                                color: Theme.textMuted
                                                Layout.alignment: Qt.AlignBaseline
                                            }
                                        }
                                    }
                                }

                                // Column 3: Play Time
                                Rectangle {
                                    objectName: "playTimeCard"
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 104
                                    radius: 12
                                    color: packDashboardPage.packColor ? Theme.packSelectedBody(packDashboardPage.packColor) : Theme.bgButton
                                    border.width: 1
                                    border.color: packDashboardPage.packColor ? Theme.packDashboardTileBorder(packDashboardPage.packColor) : Theme.borderDivider

                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.margins: 12
                                        spacing: 6

                                        Text {
                                            objectName: "cardTitle"
                                            text: qsTr("Play Time")
                                            font.pixelSize: 12
                                            font.bold: true
                                            color: packDashboardPage.packColor ? Theme.packSelectedSub(packDashboardPage.packColor) : Theme.textSecondary
                                        }

                                        Text {
                                            text: (packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.play_time_str) ? packDashboardScrollView.currentPack.play_time_str : "0m"
                                            font.pixelSize: 20
                                            font.bold: true
                                            color: Theme.textPrimary
                                            Layout.alignment: Qt.AlignVCenter
                                        }
                                    }
                                }

                                // Column 4: This Year
                                Rectangle {
                                    objectName: "thisYearCard"
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 104
                                    radius: 12
                                    color: packDashboardPage.packColor ? Theme.packSelectedBody(packDashboardPage.packColor) : Theme.bgButton
                                    border.width: 1
                                    border.color: packDashboardPage.packColor ? Theme.packDashboardTileBorder(packDashboardPage.packColor) : Theme.borderDivider

                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.margins: 12
                                        spacing: 6

                                        Text {
                                            objectName: "cardTitle"
                                            text: qsTr("This Year")
                                            font.pixelSize: 12
                                            font.bold: true
                                            color: packDashboardPage.packColor ? Theme.packSelectedSub(packDashboardPage.packColor) : Theme.textSecondary
                                        }

                                        RowLayout {
                                            spacing: 6
                                            Layout.alignment: Qt.AlignVCenter

                                            Text {
                                                text: (packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.this_year_play_time_str) ? packDashboardScrollView.currentPack.this_year_play_time_str : "0m"
                                                font.pixelSize: 20
                                                font.bold: true
                                                color: Theme.textPrimary
                                            }

                                            Text {
                                                text: "(" + ((packDashboardScrollView.currentPack && packDashboardScrollView.currentPack.this_year_play_time_share !== undefined) ? packDashboardScrollView.currentPack.this_year_play_time_share : 0) + "%)"
                                                font.pixelSize: 13
                                                font.bold: true
                                                color: Theme.textSecondary
                                            }
                                        }
                                    }
                                }
                            }
                            }

}
