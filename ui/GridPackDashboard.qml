import QtQuick
import QtQuick.Layouts

// Pack-Grid left list item (design canvas "Pack-Grid items", P5-B; Title sort hides the right representative block while keeping the 56px 2-row band).
// Band: pack identity + the Pack List per-sort representative. Body: FR/PM·CLR·ALL capsules,
// Clear/Grade gauges 3px apart, and three fixed records (Best PTT / Best Score / Most Played).
Rectangle {
    id: root
    objectName: "packDashboard"

    property var tierData: ({})
    property bool isActive: false
    property bool compactBand: false

    readonly property var pack: (tierData && tierData.pack) ? tierData.pack : ({})
    readonly property string packColor: pack.packColor ? String(pack.packColor) : ""
    readonly property var rep: pack.rep ? pack.rep : ({})
    readonly property bool repHasValue: Boolean(rep.value_str)
    readonly property bool repHasSong: Boolean(rep.has_song)
    readonly property int thumbVersion: (typeof statisticsHandler !== "undefined" && statisticsHandler) ? statisticsHandler.thumbnailVersion : 0

    readonly property color bandColor: isActive ? Theme.packSelectedBand(root.packColor) : Theme.gridPackBandIdleBg
    readonly property color bandInk: isActive ? (root.packColor ? Theme.packHeaderInk(root.packColor) : Theme.textPrimary) : Theme.textPrimary
    readonly property color bandSubInk: isActive ? Theme.packSelectedSub(root.packColor) : Theme.textSecondary
    readonly property color versionChipBg: isActive ? Theme.packSelectedVersionBg(root.packColor) : Theme.bgButton
    readonly property color bandDividerColor: isActive ? Theme.packSelectedDivider(root.packColor) : Theme.borderDivider
    readonly property color tileBorderColor: isActive ? Theme.packSelectedTileBorder(root.packColor) : Theme.borderDivider
    readonly property color frameBorderColor: isActive ? Theme.packHeaderLine(root.packColor) : Theme.borderDivider
    readonly property color outerRingColor: Theme.packSelectedRing(root.packColor)

    readonly property bool isPackFav: Boolean(pack.isPackFavorite)
    // Uncategorized (no real pack) cannot be a favorite, so its heart never appears
    readonly property bool isPackFavoritable: pack.isPackFavoritable !== false
    readonly property bool isHovered: packHover.hovered

    // Passive hover tracking: keeps the item "hovered" while the cursor is over the heart's own MouseArea
    HoverHandler {
        id: packHover
        objectName: "packDashboardHover"
    }

    readonly property var lampMap: (tierData && tierData.lampCounts) ? tierData.lampCounts : ({})
    readonly property var gradeMap: (tierData && tierData.gradeCounts) ? tierData.gradeCounts : ({})
    readonly property int allCount: (tierData && tierData.allCount) ? tierData.allCount : 0

    function formatCount(val) {
        var n = Math.max(0, Math.round(Number(val || 0)))
        return n.toString().replace(/\B(?=(\d{3})+(?!\d))/g, ",")
    }

    readonly property string songsCountStr: formatCount(pack.songCount)
    readonly property string chartsCountStr: formatCount(tierData ? tierData.chartCount : 0)
    readonly property string playsCountStr: formatCount(pack.totalPlays)

    TextMetrics { id: songsNumMetrics; font.pixelSize: 12; font.weight: Font.ExtraBold; font.features: ({ "tnum": 1 }); text: root.songsCountStr }
    TextMetrics { id: chartsNumMetrics; font.pixelSize: 12; font.weight: Font.ExtraBold; font.features: ({ "tnum": 1 }); text: root.chartsCountStr }
    TextMetrics { id: playsNumMetrics; font.pixelSize: 12; font.weight: Font.ExtraBold; font.features: ({ "tnum": 1 }); text: root.playsCountStr }
    TextMetrics { id: songsLblMetrics; font.pixelSize: 9; font.bold: true; font.letterSpacing: 0.4; text: qsTr("SONGS") }
    TextMetrics { id: chartsLblMetrics; font.pixelSize: 9; font.bold: true; font.letterSpacing: 0.4; text: qsTr("CHARTS") }
    TextMetrics { id: playsLblMetrics; font.pixelSize: 9; font.bold: true; font.letterSpacing: 0.4; text: qsTr("PLAYS") }

    readonly property real statsFullWidth: Math.ceil(songsNumMetrics.advanceWidth) + Math.ceil(songsLblMetrics.advanceWidth) + 3
        + Math.ceil(chartsNumMetrics.advanceWidth) + Math.ceil(chartsLblMetrics.advanceWidth) + 3
        + Math.ceil(playsNumMetrics.advanceWidth) + Math.ceil(playsLblMetrics.advanceWidth) + 3
        + 20
    readonly property bool hideFullStatsLabels: fullBandLeftCol.width > 0 && statsFullWidth > fullBandLeftCol.width

    function thumbSource(songId, diffIndex) {
        var _v = root.thumbVersion
        var h = (typeof statsHandler !== "undefined" && statsHandler) ? statsHandler : ((typeof statisticsHandler !== "undefined") ? statisticsHandler : null)
        if (!h || !songId) return ""
        return h.getThumbnailPathForDifficulty(songId, diffIndex >= 0 ? diffIndex : 2)
    }

    function formatAvgScore(val) {
        var n = Math.round(Number(val || 0))
        if (n <= 0) return "-"
        return n.toString().replace(/\B(?=(\d{3})+(?!\d))/g, ",")
    }

    function buildSegments(stages, total) {
        var active = stages.filter(function(s) { return Number(s.count || 0) > 0 })
        var tot = 0
        for (var i = 0; i < active.length; i++) tot += Number(active[i].count || 0)
        if (tot <= 0) tot = Number(total || 0) > 0 ? Number(total) : 1
        return active.map(function(s) { return { col: s.col, widthFrac: Number(s.count || 0) / tot } })
    }

    readonly property var lampSegments: buildSegments([
        { count: lampMap.pm || 0, col: Theme.clearPureMemory },
        { count: lampMap.fr || 0, col: Theme.clearFullRecall },
        { count: lampMap.hard || 0, col: Theme.clearHard },
        { count: lampMap.complete || 0, col: Theme.clearComplete },
        { count: lampMap.easy || 0, col: Theme.clearEasy },
        { count: lampMap.lost || 0, col: Theme.clearLost },
        { count: lampMap.unplayed || 0, col: Theme.scoreRankNone }
    ], allCount)

    readonly property var gradeSegments: buildSegments([
        { count: gradeMap.pm || 0, col: Theme.scoreRankPm },
        { count: gradeMap.ex_plus || 0, col: Theme.scoreRankExPlus },
        { count: gradeMap.ex || 0, col: Theme.scoreRankEx },
        { count: gradeMap.aa || 0, col: Theme.scoreRankAa },
        { count: gradeMap.under_aa || 0, col: Theme.scoreRankA },
        { count: gradeMap.unplayed || 0, col: Theme.scoreRankNone }
    ], allCount)

    radius: 12
    color: isActive ? Theme.packSelectedBody(root.packColor) : Theme.bgCard

    Rectangle {
        id: activeOuterRing
        objectName: "packActiveOuterRing"
        visible: root.isActive
        anchors.fill: parent
        anchors.margins: -3
        radius: 15
        color: "transparent"
        border.width: 3
        border.color: root.outerRingColor
    }

    // Band: rounded on top only (a square filler hides the bottom corners); the frame border is drawn last.
    Rectangle {
        id: band
        objectName: "packBand"
        x: 0
        y: 0
        width: parent.width
        height: 56
        radius: 12
        color: root.bandColor

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 12
            color: parent.color
        }

        // Band (56px): Row 1 name + version chip; Row 2 songs/charts/plays; right representative block hidden in compactBand (Title sort)
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 14
            anchors.rightMargin: root.compactBand ? 14 : 10
            spacing: 10

            ColumnLayout {
                id: fullBandLeftCol
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 4

                RowLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 6

                    Text {
                        objectName: "packBandName"
                        text: Theme.packDisplayName(root.pack.name)
                        font.pixelSize: 15
                        font.bold: true
                        color: root.bandInk
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.maximumWidth: Math.ceil(implicitWidth)
                    }
                    // Pack favorite heart: shown when favorited or while the item is hovered; when hidden the
                    // RowLayout skips it, so the version chip closes up against the name
                    Rectangle {
                        id: packBandFavButton
                        objectName: "packBandFavButton"
                        visible: root.isPackFavoritable && (root.isPackFav || root.isHovered)
                        Layout.preferredWidth: 16
                        Layout.preferredHeight: 16
                        Layout.fillWidth: false
                        Layout.alignment: Qt.AlignVCenter
                        radius: 8
                        property bool effectiveFav: packBandFavMouse.pressed ? !root.isPackFav : root.isPackFav
                        color: (packBandFavMouse.containsMouse && !packBandFavMouse.pressed) ? Theme.favoriteHoverBg : "transparent"

                        FavGlyph {
                            filled: packBandFavButton.effectiveFav
                            pixelSize: 12
                            glyphColor: packBandFavButton.effectiveFav ? Theme.favoriteActive : Theme.favoriteInactive
                        }

                        MouseArea {
                            id: packBandFavMouse
                            objectName: "packBandFavMouse"
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: (mouse) => {
                                mouse.accepted = true
                                if (typeof statisticsHandler !== "undefined" && statisticsHandler && root.pack.name) {
                                    statisticsHandler.togglePackFavorite(root.pack.name)
                                }
                            }
                        }
                    }
                    Rectangle {
                        objectName: "packBandVersionChip"
                        visible: Boolean(root.pack.version)
                        Layout.preferredHeight: 16
                        Layout.preferredWidth: fullVersion.implicitWidth + 12
                        Layout.minimumWidth: fullVersion.implicitWidth + 12
                        Layout.fillWidth: false
                        Layout.alignment: Qt.AlignVCenter
                        radius: 8
                        color: root.versionChipBg
                        Text {
                            id: fullVersion
                            anchors.centerIn: parent
                            text: root.pack.version ? "v" + root.pack.version : ""
                            font.pixelSize: 10
                            font.bold: true
                            color: root.bandInk
                        }
                    }
                    Item {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                    }
                }

                Row {
                    objectName: "packBandStatsRow"
                    spacing: root.hideFullStatsLabels ? 8 : 10
                    Layout.fillWidth: true

                    Row {
                        spacing: 3
                        Text {
                            objectName: "packStatSongsNum"
                            text: root.songsCountStr
                            font.pixelSize: 12
                            font.weight: Font.ExtraBold
                            font.features: ({ "tnum": 1 })
                            color: root.bandInk
                            anchors.baseline: fullSongsLbl.baseline
                        }
                        Text {
                            id: fullSongsLbl
                            objectName: "packStatSongsLabel"
                            visible: !root.hideFullStatsLabels
                            text: qsTr("SONGS")
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 0.4
                            color: root.bandSubInk
                        }
                    }
                    Row {
                        spacing: 3
                        Text {
                            objectName: "packStatChartsNum"
                            text: root.chartsCountStr
                            font.pixelSize: 12
                            font.weight: Font.ExtraBold
                            font.features: ({ "tnum": 1 })
                            color: root.bandInk
                            anchors.baseline: fullChartsLbl.baseline
                        }
                        Text {
                            id: fullChartsLbl
                            objectName: "packStatChartsLabel"
                            visible: !root.hideFullStatsLabels
                            text: qsTr("CHARTS")
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 0.4
                            color: root.bandSubInk
                        }
                    }
                    Row {
                        spacing: 3
                        Text {
                            objectName: "packStatPlaysNum"
                            text: root.playsCountStr
                            font.pixelSize: 12
                            font.weight: Font.ExtraBold
                            font.features: ({ "tnum": 1 })
                            color: root.bandInk
                            anchors.baseline: fullPlaysLbl.baseline
                        }
                        Text {
                            id: fullPlaysLbl
                            objectName: "packStatPlaysLabel"
                            visible: !root.hideFullStatsLabels
                            text: qsTr("PLAYS")
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 0.4
                            color: root.bandSubInk
                        }
                    }
                }
            }

            Rectangle {
                objectName: "packBandRepDivider"
                visible: !root.compactBand && root.repHasValue
                Layout.preferredWidth: 1
                Layout.preferredHeight: 30
                Layout.fillWidth: false
                Layout.alignment: Qt.AlignVCenter
                color: root.bandDividerColor
            }

            ColumnLayout {
                visible: !root.compactBand && root.repHasValue
                spacing: 3
                Layout.fillWidth: false
                Layout.maximumWidth: 130
                Layout.minimumWidth: Math.min(130, implicitWidth)
                Text {
                    objectName: "packRepValue"
                    text: root.rep.value_str || ""
                    font.pixelSize: 13
                    font.weight: Font.ExtraBold
                    color: root.rep.is_max ? Theme.maxHighlight : root.bandInk
                    elide: Text.ElideRight
                    Layout.maximumWidth: 130
                    Layout.alignment: Qt.AlignRight
                }
                Text {
                    visible: root.repHasSong && Boolean(root.rep.diff_with_level)
                    text: root.rep.diff_with_level || ""
                    font.pixelSize: 10
                    font.bold: true
                    color: Theme.getDiffColor(root.rep.diff_color_tag)
                    elide: Text.ElideRight
                    Layout.maximumWidth: 130
                    Layout.alignment: Qt.AlignRight
                }
            }

            Rectangle {
                visible: !root.compactBand && root.repHasValue && root.repHasSong
                Layout.preferredWidth: 38
                Layout.preferredHeight: 38
                Layout.fillWidth: false
                radius: 6
                clip: true
                color: Theme.bgButton
                border.width: 1
                border.color: Theme.borderDivider
                Image {
                    anchors.fill: parent
                    anchors.margins: 1
                    source: root.repHasSong ? root.thumbSource(root.rep.song_id, root.rep.diff_index !== undefined ? root.rep.diff_index : 2) : ""
                    sourceSize: Qt.size(76, 76)
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                    visible: status === Image.Ready
                }
            }
        }
    }

    ColumnLayout {
        objectName: "packBodyColumn"
        anchors.top: band.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: 14
        anchors.rightMargin: 14
        anchors.topMargin: 12
        anchors.bottomMargin: 12
        spacing: 12

        // Capsules (same tokens as the group dashboard)
        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Repeater {
                model: [
                    { label: qsTr("FR/PM"), cnt: root.tierData.frpmCount || 0, dot: Theme.clearFullRecall, tint: Theme.gridDashFrTint, edge: Theme.gridDashFrEdge, ink: Theme.gridDashFrInk, tinted: true },
                    { label: qsTr("CLR"), cnt: root.tierData.clrCount || 0, dot: Theme.clearComplete, tint: Theme.gridDashClrTint, edge: Theme.gridDashClrEdge, ink: Theme.gridDashClrInk, tinted: true },
                    { label: qsTr("ALL"), cnt: root.allCount, dot: Theme.textSecondary, tinted: false }
                ]
                delegate: Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 26
                    radius: 13
                    color: modelData.tinted ? modelData.tint : (root.isActive ? Theme.bgCard : Theme.bgButton)
                    border.color: modelData.tinted ? modelData.edge : Theme.borderDivider
                    border.width: 1
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 6
                        Rectangle { Layout.preferredWidth: 7; Layout.preferredHeight: 7; radius: 3.5; color: modelData.dot }
                        Text { text: modelData.label; font.pixelSize: 11; font.bold: true; color: modelData.tinted ? modelData.ink : Theme.textSecondary }
                        Item { Layout.fillWidth: true }
                        Text { text: String(modelData.cnt); font.pixelSize: 11; font.bold: true; color: modelData.tinted ? modelData.ink : Theme.textPrimary }
                    }
                }
            }
        }

        // Clear / Grade gauges, 8px each, 3px apart
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 3
            Repeater {
                model: [
                    { label: qsTr("Clear"), segs: root.lampSegments },
                    { label: qsTr("Grade"), segs: root.gradeSegments }
                ]
                delegate: RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 8
                    spacing: 8
                    readonly property var segs: modelData.segs
                    Text {
                        text: modelData.label
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        color: Theme.textSecondary
                        lineHeight: 8
                        lineHeightMode: Text.FixedHeight
                        verticalAlignment: Text.AlignVCenter
                        Layout.preferredWidth: 44
                    }
                    Rectangle {
                        id: gaugeBar
                        Layout.fillWidth: true
                        Layout.preferredHeight: 8
                        radius: 4
                        color: Theme.gaugeTrackBg
                        border.width: 1
                        border.color: Theme.borderDivider
                        clip: true
                        readonly property var segments: parent.segs
                        Row {
                            anchors.fill: parent
                            anchors.margins: 1.5
                            spacing: 1
                            Repeater {
                                model: gaugeBar.segments
                                Rectangle {
                                    height: parent.height
                                    width: Math.max(0, modelData.widthFrac * (parent.width - Math.max(0, gaugeBar.segments.length - 1)))
                                    radius: 2.5
                                    color: modelData.col
                                }
                            }
                        }
                    }
                }
            }
        }

        // Fixed records: value · thumbnail · song title · level (difficulty-colored)
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 4
            Repeater {
                objectName: "packRecordRepeater"
                model: root.pack.records || []
                delegate: RowLayout {
                    objectName: "packRecordRow"
                    Layout.fillWidth: true
                    Layout.preferredHeight: 22
                    spacing: 8
                    readonly property bool hasSong: Boolean(modelData.songId)
                    Text {
                        text: modelData.key === "best_ptt" ? qsTr("BEST PTT") : (modelData.key === "best_score" ? qsTr("BEST SCORE") : qsTr("MOST PLAYED"))
                        font.pixelSize: 9
                        font.bold: true
                        font.letterSpacing: 0.4
                        color: Theme.textSecondary
                        Layout.preferredWidth: 68
                    }
                    Text {
                        text: modelData.value || "-"
                        font.pixelSize: 12
                        font.bold: true
                        color: Theme.textPrimary
                        Layout.preferredWidth: 66
                    }
                    Rectangle {
                        visible: parent.hasSong
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 22
                        Layout.leftMargin: -2
                        Layout.rightMargin: -2
                        radius: 4
                        clip: true
                        color: Theme.bgButton
                        border.width: 1
                        border.color: Theme.borderDivider
                        Image {
                            anchors.fill: parent
                            anchors.margins: 1
                            source: parent.visible ? root.thumbSource(modelData.songId, modelData.diffIndex) : ""
                            sourceSize: Qt.size(44, 44)
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: true
                            visible: status === Image.Ready
                        }
                    }
                    Text {
                        text: modelData.songTitle || ""
                        font.pixelSize: 12
                        color: Theme.textPrimary
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                    }
                    Text {
                        visible: Boolean(modelData.level)
                        text: modelData.level || ""
                        font.pixelSize: 11
                        font.weight: Font.ExtraBold
                        color: Theme.getDiffColor(modelData.diffColorTag)
                        horizontalAlignment: Text.AlignRight
                        Layout.minimumWidth: 26
                    }
                }
            }
        }

        // 4 Metric Tiles (Avg Score, Frame, Play Time, This Year)
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: false
            spacing: 6

            Repeater {
                objectName: "metricTileRepeater"
                model: [
                    {
                        title: qsTr("Avg Score"),
                        value: root.formatAvgScore(root.tierData ? root.tierData.avgScore : 0)
                    },
                    {
                        title: qsTr("Frame"),
                        value: String(root.tierData && root.tierData.frameCount !== undefined ? root.tierData.frameCount : 0),
                        ink: Theme.frameHighlight
                    },
                    {
                        title: qsTr("Play Time"),
                        value: root.tierData && root.tierData.playTimeStr ? String(root.tierData.playTimeStr) : "0m"
                    },
                    {
                        title: qsTr("This Year"),
                        value: root.tierData && root.tierData.thisYearPlayTimeStr ? String(root.tierData.thisYearPlayTimeStr) : "0m"
                    }
                ]

                delegate: Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 46
                    height: 46
                    radius: 8
                    color: "transparent"
                    border.color: root.tileBorderColor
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

    // Frame border on top of the band
    Rectangle {
        objectName: "packFrameBorder"
        anchors.fill: parent
        radius: 12
        color: "transparent"
        border.width: root.isActive ? 1.5 : 1
        border.color: root.frameBorderColor
    }
}
