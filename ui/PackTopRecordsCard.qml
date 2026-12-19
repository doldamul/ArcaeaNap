import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: cardRoot

    property string title: ""
    property var records: []
    property string kind: "potential" // "potential" | "score" | "plays"
    property string packColor: ""
    property string packId: ""
    property int thumbnailVersion: 0

    signal recordClicked(var songRef, int diffIndex)

    // Layout metrics (Design Section 8: Top 5 -> Top 10 by card height)
    readonly property int topPadding: 16
    readonly property int bottomPadding: 12
    readonly property int sidePadding: 16
    readonly property int contentSpacing: 10
    readonly property int titleHeight: 18
    readonly property int firstBlockHeight: 92 // 64 thumb row + 8 gap + 20 title line
    readonly property int firstBottomGap: 12
    readonly property int dividerHeight: 1
    readonly property int rowHeight: 44
    readonly property int minRowGap: 6
    readonly property int minRowPitch: rowHeight + minRowGap // 50px
    readonly property int cardChromeHeight: topPadding + bottomPadding + titleHeight + contentSpacing + firstBlockHeight + firstBottomGap + dividerHeight + contentSpacing // 171px
    readonly property int minRowsAreaHeight: 4 * rowHeight + 3 * minRowGap // 194px
    readonly property int minTop5Height: cardChromeHeight + minRowsAreaHeight // 365px

    readonly property real effectiveCardHeight: height > 0 ? height : minTop5Height
    readonly property real rowsAreaHeight: Math.max(minRowsAreaHeight, effectiveCardHeight - cardChromeHeight)
    readonly property int maxSubRows: Math.max(4, Math.min(9, Math.floor((rowsAreaHeight + minRowGap) / minRowPitch)))
    readonly property real rowPitch: (rowsAreaHeight - rowHeight) / Math.max(1, maxSubRows - 1)
    readonly property int displayedTopCount: hasRecords ? Math.min(normalizedRecords.length, 1 + maxSubRows) : 0

    readonly property var normalizedRecords: {
        var out = []
        if (records && records.length !== undefined) {
            var n = Math.min(10, records.length)
            for (var i = 0; i < n; ++i) {
                if (records[i]) out.push(records[i])
            }
        }
        return out
    }
    readonly property bool hasRecords: normalizedRecords.length > 0
    readonly property var firstRecordList: hasRecords ? [normalizedRecords[0]] : []
    readonly property var restRecords: normalizedRecords.length > 1 ? normalizedRecords.slice(1, 1 + maxSubRows) : []
    // Rows are built once per record list; the card height only decides how many show. Slicing the
    // Repeater model by maxSubRows rebuilt every row (and reloaded its thumbnail) each time a window
    // resize crossed a row step.
    readonly property var allRestRecords: normalizedRecords.length > 1 ? normalizedRecords.slice(1) : []

    implicitHeight: minTop5Height
    radius: 12
    color: packColor ? Theme.packSelectedBody(packColor) : Theme.bgButton
    border.width: 1
    border.color: packColor ? Theme.packDashboardTileBorder(packColor) : Theme.borderDivider

    function thumbSource(rec) {
        var _v = cardRoot.thumbnailVersion
        if (!rec) return ""
        if (rec.jacket_path) {
            return "file:///" + String(rec.jacket_path).replace(/\\/g, "/")
        }
        if (typeof statsHandler !== "undefined" && statsHandler && rec.song_id) {
            var d = rec.diff_index !== undefined ? rec.diff_index : 2
            return statsHandler.getThumbnailPathForDifficulty(rec.song_id, d)
        }
        return ""
    }

    function formatValue(rec) {
        if (!rec) return "-"
        if (cardRoot.kind === "potential") {
            var pv = rec.potential !== undefined ? rec.potential : rec.value
            return (pv !== undefined && pv > 0) ? Number(pv).toFixed(4) : "-"
        }
        if (cardRoot.kind === "score") {
            var sv = rec.score !== undefined ? rec.score : rec.value
            return (sv !== undefined && sv > 0) ? Number(sv).toLocaleString(Qt.locale("en_US"), "f", 0) : "-"
        }
        if (cardRoot.kind === "plays") {
            var cnt = rec.play_count !== undefined ? Number(rec.play_count) : 0
            return String(cnt)
        }
        return "-"
    }

    function diffText(rec) {
        if (!rec) return "-"
        if (rec.diff_with_level) return String(rec.diff_with_level)
        if (rec.diff_name) {
            return String(rec.diff_name) + (rec.level_str ? (" " + String(rec.level_str)) : "")
        }
        return "-"
    }

    function diffColor(rec) {
        if (!rec || !rec.diff_color_tag) return Theme.textMuted
        return Theme.getDiffColor(rec.diff_color_tag)
    }

    function valueColor(rec, isFirst) {
        if (cardRoot.kind === "score" && rec && rec.is_max) return Theme.maxHighlight
        return isFirst ? Theme.textTitle : Theme.textPrimary
    }

    function parseValidSongDbId(v) {
        if (v === undefined || v === null || typeof v === "boolean") return -1
        if (String(v).trim() === "") return -1
        var n = Number(v)
        return (isFinite(n) && n >= 0) ? n : -1
    }

    function recordSongRef(rec) {
        if (!rec) return ""
        var sid = parseValidSongDbId(rec.song_db_id)
        if (sid >= 0) {
            return sid
        }
        return rec.song_id ? rec.song_id : ""
    }

    function hasRecordTarget(rec) {
        var ref = recordSongRef(rec)
        return ref !== undefined && ref !== null && ref !== ""
    }

    function activateRecord(rec) {
        var ref = recordSongRef(rec)
        if (ref !== undefined && ref !== null && ref !== "") {
            var d = (rec && rec.diff_index !== undefined && rec.diff_index !== null) ? rec.diff_index : -1
            cardRoot.recordClicked(ref, d)
        }
    }

    ColumnLayout {
        id: cardContent
        anchors.fill: parent
        anchors.topMargin: cardRoot.topPadding
        anchors.bottomMargin: cardRoot.bottomPadding
        anchors.leftMargin: cardRoot.sidePadding
        anchors.rightMargin: cardRoot.sidePadding
        spacing: cardRoot.contentSpacing

        Text {
            objectName: "cardTitle"
            text: cardRoot.title
            font.pixelSize: 13
            font.bold: true
            color: cardRoot.packColor ? Theme.packSelectedSub(cardRoot.packColor) : Theme.textSecondary
            Layout.fillWidth: true
            Layout.preferredHeight: cardRoot.titleHeight
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }

        // Empty state when no records
        Item {
            objectName: "topRecordEmpty"
            visible: !cardRoot.hasRecords
            Layout.fillWidth: true
            Layout.fillHeight: true

            Text {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.topMargin: 16
                text: "-"
                font.pixelSize: 18
                font.bold: true
                color: Theme.textMuted
            }
        }

        // 1st place block (upper: 64px thumb + diff/value, lower: full-width 16px bold title)
        Repeater {
            model: cardRoot.firstRecordList

            Rectangle {
                id: firstRowRect
                objectName: "topRecordFirst"
                Layout.fillWidth: true
                Layout.leftMargin: -6
                Layout.rightMargin: -6
                implicitHeight: cardRoot.firstBlockHeight
                Layout.preferredHeight: cardRoot.firstBlockHeight
                radius: 8
                color: firstRowMouse.containsMouse ? Theme.packRowHover(cardRoot.packColor) : "transparent"

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 64
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 64
                            Layout.preferredHeight: 64
                            Layout.alignment: Qt.AlignVCenter

                            // Subtle pack-color drop shadow behind thumbnail (works in both RHI and offscreen)
                            Rectangle {
                                visible: Boolean(cardRoot.packColor)
                                x: -1
                                y: 2
                                width: 66
                                height: 66
                                radius: 11
                                color: cardRoot.packColor ? Theme.alpha(Theme.packHeaderLine(cardRoot.packColor), 0.16) : "transparent"
                            }
                            Rectangle {
                                visible: Boolean(cardRoot.packColor)
                                x: 0
                                y: 2
                                width: 64
                                height: 64
                                radius: 10
                                color: cardRoot.packColor ? Theme.alpha(Theme.packHeaderLine(cardRoot.packColor), 0.24) : "transparent"
                            }

                            Rectangle {
                                objectName: "topRecordThumb"
                                width: 64
                                height: 64
                                radius: 10
                                clip: true
                                color: firstThumbImg.status === Image.Ready ? "transparent" : Theme.gaugeTrackBg

                                Image {
                                    id: firstThumbImg
                                    anchors.fill: parent
                                    asynchronous: true
                                    cache: true
                                    sourceSize: Qt.size(128, 128)
                                    source: cardRoot.thumbSource(modelData)
                                    fillMode: Image.PreserveAspectCrop
                                    smooth: true
                                    antialiasing: true
                                    visible: status === Image.Ready
                                }
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 4

                            Text {
                                objectName: "topRecordDiff"
                                text: cardRoot.diffText(modelData)
                                font.pixelSize: 12
                                font.weight: Font.ExtraBold
                                color: cardRoot.diffColor(modelData)
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 0

                                Text {
                                    objectName: "topRecordValue"
                                    text: cardRoot.formatValue(modelData)
                                    font.pixelSize: 20
                                    font.weight: Font.ExtraBold
                                    color: cardRoot.valueColor(modelData, true)
                                    elide: Text.ElideRight
                                    Layout.fillWidth: cardRoot.kind !== "plays"
                                    Layout.alignment: Qt.AlignBaseline
                                }

                                Text {
                                    objectName: "topRecordValueSuffix"
                                    visible: cardRoot.kind === "plays"
                                    text: qsTr(" plays")
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                    color: Theme.textMuted
                                    Layout.alignment: Qt.AlignBaseline
                                }

                                Item {
                                    visible: cardRoot.kind === "plays"
                                    Layout.fillWidth: true
                                }
                            }
                        }
                    }

                    Text {
                        id: firstTitleText
                        objectName: "topRecordTitle"
                        text: (modelData && modelData.song_title) ? modelData.song_title : "-"
                        font.pixelSize: 16
                        font.bold: true
                        color: Theme.textTitle
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                        Layout.preferredHeight: 20
                        verticalAlignment: Text.AlignVCenter

                        HoverHandler {
                            id: firstTitleHover
                        }
                        ToolTip.visible: firstTitleHover.hovered && firstTitleText.truncated
                        ToolTip.text: firstTitleText.text
                        ToolTip.delay: 350
                    }
                }

                MouseArea {
                    id: firstRowMouse
                    objectName: "topRecordMouse"
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: cardRoot.hasRecordTarget(modelData) ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: cardRoot.activateRecord(modelData)
                }
            }
        }

        // Divider between 1st place and 2nd+ places (12px below 1st block = 10 spacing + 2 topMargin)
        Rectangle {
            objectName: "topRecordDivider"
            visible: cardRoot.restRecords.length > 0
            Layout.fillWidth: true
            Layout.topMargin: cardRoot.firstBottomGap - cardRoot.contentSpacing
            Layout.preferredHeight: cardRoot.dividerHeight
            color: cardRoot.packColor ? Theme.packDashboardTileBorder(cardRoot.packColor) : Theme.borderSubtle
        }

        // 2nd~10th place rows positioned by computed rowPitch
        Item {
            id: rowsArea
            objectName: "topRecordsRowsArea"
            visible: cardRoot.hasRecords
            Layout.fillWidth: true
            Layout.fillHeight: true

            Repeater {
                model: cardRoot.allRestRecords

                Rectangle {
                    id: subRowRect
                    objectName: "topRecordRow"
                    visible: index < cardRoot.maxSubRows
                    x: -6
                    y: Math.round(index * cardRoot.rowPitch)
                    width: rowsArea.width + 12
                    height: cardRoot.rowHeight
                    radius: 6
                    color: subRowMouse.containsMouse ? Theme.packRowHover(cardRoot.packColor) : "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        spacing: 8

                        Text {
                            objectName: "topRecordRank"
                            text: String(index + 2)
                            font.pixelSize: 11
                            color: Theme.textMuted
                            Layout.preferredWidth: 14
                            horizontalAlignment: Text.AlignHCenter
                            Layout.alignment: Qt.AlignVCenter
                        }

                        Rectangle {
                            objectName: "topRecordThumb"
                            Layout.preferredWidth: 32
                            Layout.preferredHeight: 32
                            Layout.alignment: Qt.AlignVCenter
                            radius: 6
                            clip: true
                            color: subThumbImg.status === Image.Ready ? "transparent" : Theme.gaugeTrackBg

                            Image {
                                id: subThumbImg
                                anchors.fill: parent
                                asynchronous: true
                                cache: true
                                sourceSize: Qt.size(64, 64)
                                source: cardRoot.thumbSource(modelData)
                                fillMode: Image.PreserveAspectCrop
                                smooth: true
                                antialiasing: true
                                visible: status === Image.Ready
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 2

                            Text {
                                id: subTitleText
                                objectName: "topRecordTitle"
                                text: (modelData && modelData.song_title) ? modelData.song_title : "-"
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                                color: Theme.textPrimary
                                elide: Text.ElideRight
                                Layout.fillWidth: true

                                HoverHandler {
                                    id: subTitleHover
                                }
                                ToolTip.visible: subTitleHover.hovered && subTitleText.truncated
                                ToolTip.text: subTitleText.text
                                ToolTip.delay: 350
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 0

                                Text {
                                    objectName: "topRecordDiff"
                                    text: cardRoot.diffText(modelData)
                                    font.pixelSize: 11
                                    font.weight: Font.ExtraBold
                                    color: cardRoot.diffColor(modelData)
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                    Layout.rightMargin: 6
                                    Layout.alignment: Qt.AlignBaseline
                                }

                                Text {
                                    objectName: "topRecordValue"
                                    text: cardRoot.formatValue(modelData)
                                    font.pixelSize: 14
                                    font.bold: true
                                    color: cardRoot.valueColor(modelData, false)
                                    Layout.alignment: Qt.AlignBaseline
                                }

                                Text {
                                    objectName: "topRecordValueSuffix"
                                    visible: cardRoot.kind === "plays"
                                    text: qsTr(" plays")
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                    color: Theme.textMuted
                                    Layout.alignment: Qt.AlignBaseline
                                }
                            }
                        }
                    }

                    MouseArea {
                        id: subRowMouse
                        objectName: "topRecordMouse"
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: cardRoot.hasRecordTarget(modelData) ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: cardRoot.activateRecord(modelData)
                    }
                }
            }
        }
    }
}
