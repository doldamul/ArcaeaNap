import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Shapes

// One Recap slide, 560x700 (Recap_Spec sections 4-6, recap_mock5 template). `slide` is one dict
// from recapHandler.buildSlides(); its `key` picks the layout. Every layout tolerates missing
// fields (an empty dict renders without errors). Colours are the fixed Winter Night palette
// (Theme.recap*), not the app theme: slides are shared as images.
Item {
    id: slideRoot

    property var slide: ({})
    property int year: 0
    property string playerName: ""
    property string playerTypeKey: ""
    property bool nameVisible: true
    property bool brandVisible: true
    property bool potentialVisible: true
    property bool excludeMemoryArchive: true
    property bool excludeArcaea: true
    property bool hideFooterOverlay: false
    property bool animateFooter: true
    property real snowTime: 0

    readonly property string slideKey: slide && slide.key ? String(slide.key) : ""
    readonly property bool isFeaturedSlide: playerTypeKey !== "" && slideKey !== "" && featuredSlideForType(playerTypeKey) === slideKey
    readonly property int shownYear: year > 0 ? year : new Date().getFullYear()
    readonly property bool isSongSlide: ["topChart", "mostUpdated", "mostImproved", "topPotential", "longestWait", "nearMiss",
        "hardestClear", "unbeaten"].indexOf(slideKey) >= 0
    // Recap_Spec section 10: these slides come from `scores`, which only gets a row on a record update.
    readonly property string recordNoteText: {
        if (slideKey === "unbeaten") {
            var counted = qsTr("Based on play count analysis")
            return hasValue("recordedAt") ? qsTr("Recorded on %1").arg(dateText(slide.recordedAt)) + " · " + counted : counted
        }
        if (slideKey === "mostUpdated" || slideKey === "longestWait") return qsTr("Based on ArcaeaNap record updates")
        if ((slideKey === "nearMiss" || slideKey === "topPotential") && hasValue("recordedAt"))
            return qsTr("Recorded on %1").arg(dateText(slide.recordedAt))
        if (["mostImproved", "topPotential", "nearMiss", "hardestClear"].indexOf(slideKey) >= 0) return qsTr("Based on ArcaeaNap record updates")
        return ""
    }
    readonly property bool showName: nameVisible && playerName !== ""
    readonly property string arcaeaId: isSongSlide && slide.arcaeaId ? String(slide.arcaeaId) : ""
    readonly property int difficulty: field("difficulty", 2)
    readonly property string jacketSource: jacketSourceFor(arcaeaId, difficulty)
    // Also used by the window to read the jackets ahead of their slides.
    function jacketSourceFor(id, diff) {
        var _v = (typeof statsHandler !== "undefined" && statsHandler) ? statsHandler.thumbnailVersion : 0
        if (!id || typeof statsHandler === "undefined" || !statsHandler) return ""
        return statsHandler.getThumbnailPathForDifficulty(id, diff) || ""
    }
    readonly property real contentBottomGap: 48

    // Shared rhythm, so that slides of the same shape line up with each other.
    readonly property int headerGap: 28      // header -> hero
    readonly property int heroSubGap: 10     // hero -> caption
    readonly property int bodyGap: 40        // caption -> chart
    readonly property int heroSize: 54
    readonly property int heroLabelSize: 22
    readonly property int barHeight: 16
    readonly property int barGap: 28
    readonly property int barFontSize: 16
    readonly property int barLabelWidth: 44
    readonly property int barValueWidth: 112
    readonly property int jacketTopGap: 68  // song slides: header -> jacket, fixed so jackets line up
    readonly property int jacketSize: 200    // thumbnails are 200x200: an exact 2x on 2x screens

    // --- value helpers ------------------------------------------------------------------------
    function field(name, fallback) {
        if (!slide) return fallback
        var v = slide[name]
        return (v === undefined || v === null) ? fallback : v
    }
    function num(v) {
        var n = Number(v)
        if (!isFinite(n)) n = 0
        return n.toLocaleString(Qt.locale(), "f", 0)
    }
    function durationText(seconds) {
        var s = Math.max(0, Number(seconds) || 0)
        var h = Math.floor(s / 3600)
        var m = Math.floor((s % 3600) / 60)
        return h > 0 ? qsTr("%1 h %2 min").arg(num(h)).arg(m) : qsTr("%1 min").arg(m)
    }
    function durationShortText(seconds) {
        var s = Math.max(0, Number(seconds) || 0)
        var h = Math.floor(s / 3600)
        if (h > 0) return qsTr("%1h").arg(num(h))
        var m = Math.max(1, Math.floor(s / 60))
        return qsTr("%1m").arg(num(m))
    }
    function _chev(k) {
        var y = [58.1, 65.6, 73.1][k]
        var t = 5.7
        return "M30.6 " + y + " L47.8 " + (y + 17.3) + " L47.8 " + (y + 17.3 + t) + " L30.6 " + (y + t) + " Z"
             + " M69.4 " + y + " L52.2 " + (y + 17.3) + " L52.2 " + (y + 17.3 + t) + " L69.4 " + (y + t) + " Z"
    }
    function hourText(h) {
        var hour = Number(h) || 0
        if (hour === 0) return qsTr("Midnight")
        if (hour === 12) return qsTr("Noon")
        return hour < 12 ? qsTr("%1 AM").arg(hour) : qsTr("%1 PM").arg(hour - 12)
    }
    function hasValue(name) { return field(name, null) !== null }
    function potentialText(rating) {
        return (rating === undefined || rating === null) ? "" : (Number(rating) / 1000).toFixed(3)
    }
    function potentialValueText(p) { return Number(p || 0).toFixed(3) }
    function dateText(ms) {
        return (ms === undefined || ms === null) ? "" : Qt.formatDate(new Date(Number(ms)), "yyyy.MM.dd")
    }
    function ccText(cc) { return (cc === undefined || cc === null) ? "" : Number(cc).toFixed(1) }
    function diffLabel(d) { return ["PST", "PRS", "FTR", "BYD", "ETR"][Number(d)] || "" }
    function diffPillText(d, lvl, inscribed) {
        var lbl = inscribed ? "INS" : diffLabel(d)
        var l = String(lvl || "").trim()
        return (lbl && l) ? (lbl + " " + l) : lbl
    }
    function playCountTemplate(n) {
        return Number(n) === 1 ? qsTr("%1 play") : qsTr("%1 plays")
    }
    function playCountText(n) {
        return playCountTemplate(n).arg(num(n))
    }
    function recordUpdateTemplate(n) {
        return Number(n) === 1 ? qsTr("%1 record update") : qsTr("%1 record updates")
    }
    function typeTitle(key) {
        switch (key) {
        case "devotee": return qsTr("The Devotee")
        case "explorer": return qsTr("The Explorer")
        case "challenger": return qsTr("The Challenger")
        case "polisher": return qsTr("The Polisher")
        case "nightowl": return qsTr("The Night Owl")
        case "burst": return qsTr("The Sprinter")
        }
        return qsTr("Your player type")
    }
    function typeDescription(key) {
        switch (key) {
        case "devotee": return qsTr("You kept coming back to the same few charts.")
        case "explorer": return qsTr("You roamed far and wide across the chart list.")
        case "challenger": return qsTr("You spent your time on charts at the edge of your level.")
        case "polisher": return qsTr("You polished charts below your level to near perfection.")
        case "nightowl": return qsTr("Your records came in while the world was asleep.")
        case "burst": return qsTr("You played in bursts, all in on a few big days.")
        }
        return ""
    }
    function songKicker(key) {
        switch (key) {
        case "topChart": return qsTr("Song of the year")
        case "mostUpdated": return qsTr("Chart of the year - Persistence")
        case "mostImproved": return qsTr("Chart of the year - Growth")
        case "topPotential": return qsTr("Chart of the year - Potential")
        case "longestWait": return qsTr("Chart of the year - Tenacity")
        case "nearMiss": return qsTr("Chart of the year - So close")
        case "unbeaten": return qsTr("Chart of the year - Homework")
        case "hardestClear": return qsTr("Hardest first clear")
        }
        return ""
    }
    function featuredSlideForType(typeKey) {
        switch (typeKey) {
        case "devotee": return "topChart"
        case "explorer": return "topPack"
        case "challenger": return "topPotential"
        case "polisher": return "nearMiss"
        case "nightowl": return "hourOfDay"
        case "burst": return "mostUpdated"
        }
        return ""
    }
    function featuredTitle(typeKey) {
        switch (typeKey) {
        case "devotee": return qsTr("Your signature chart")
        case "explorer": return qsTr("Footprints on the map")
        case "challenger": return qsTr("The wall you climbed")
        case "polisher": return qsTr("One step from PM")
        case "nightowl": return qsTr("While the world slept")
        case "burst": return qsTr("The chart you chased")
        }
        return ""
    }

    // --- background (BG2: Twilight Aurora night sky) ------------------------------------------
    Shape {
        objectName: "recapBgAurora"
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer

        // Base diagonal twilight indigo -> deep midnight -> cold dawn navy.
        ShapePath {
            strokeColor: "transparent"
            strokeWidth: -1
            fillGradient: LinearGradient {
                x1: 0; y1: 0
                x2: slideRoot.width * 0.85; y2: slideRoot.height
                GradientStop { position: 0.0; color: Theme.recapBg0 }
                GradientStop { position: 0.42; color: Theme.recapBg38 }
                GradientStop { position: 0.72; color: Theme.recapBg70 }
                GradientStop { position: 1.0; color: Theme.recapBg100 }
            }
            PathRectangle { x: 0; y: 0; width: slideRoot.width; height: slideRoot.height }
        }
        // Upper-right lavender aurora glow.
        ShapePath {
            strokeColor: "transparent"
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: slideRoot.width * 0.88; centerY: slideRoot.height * 0.12
                centerRadius: slideRoot.width * 0.85
                focalX: slideRoot.width * 0.88; focalY: slideRoot.height * 0.12; focalRadius: 0
                GradientStop { position: 0.0; color: Theme.recapAuroraViolet0 }
                GradientStop { position: 0.48; color: Theme.recapAuroraVioletMid }
                GradientStop { position: 1.0; color: Theme.recapAuroraVioletClear }
            }
            PathRectangle { x: 0; y: 0; width: slideRoot.width; height: slideRoot.height }
        }
        // Lower-left ice-cyan dawn glow.
        ShapePath {
            strokeColor: "transparent"
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: slideRoot.width * 0.18; centerY: slideRoot.height * 0.96
                centerRadius: slideRoot.width * 0.90
                focalX: slideRoot.width * 0.18; focalY: slideRoot.height * 0.96; focalRadius: 0
                GradientStop { position: 0.0; color: Theme.recapAuroraCyan0 }
                GradientStop { position: 0.48; color: Theme.recapAuroraCyanMid }
                GradientStop { position: 1.0; color: Theme.recapAuroraCyanClear }
            }
            PathRectangle { x: 0; y: 0; width: slideRoot.width; height: slideRoot.height }
        }
    }

    // Diagonal soft aurora ribbon clipped cleanly to the slide bounds.
    Item {
        anchors.fill: parent
        clip: true
        visible: !slideRoot.isSongSlide

        Rectangle {
            width: slideRoot.width * 1.6
            height: slideRoot.height * 1.4
            anchors.centerIn: parent
            rotation: -36
            gradient: Gradient {
                GradientStop { position: 0.28; color: "transparent" }
                GradientStop { position: 0.46; color: Theme.recapAuroraRibbonA }
                GradientStop { position: 0.56; color: Theme.recapAuroraRibbonB }
                GradientStop { position: 0.72; color: "transparent" }
            }
        }
    }

    // Song slides: the jacket blurred over the whole slide, then a dimming veil.
    Item {
        anchors.fill: parent
        clip: true
        visible: slideRoot.isSongSlide

        BlurredBackdrop {
            anchors.fill: parent
            anchors.margins: -40
            active: slideRoot.isSongSlide
            blur: 1.0
            saturation: 0.2
            opacity: 0.55

            Rectangle {
                anchors.fill: parent
                color: Theme.recapJacketFallback
            }
            Image {
                anchors.fill: parent
                source: slideRoot.jacketSource
                sourceSize.width: 128
                sourceSize.height: 128
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                opacity: status === Image.Ready ? 1 : 0
            }
        }
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.recapSongDimTop }
                GradientStop { position: 1.0; color: Theme.recapSongDimBottom }
            }
        }
    }

    RecapSnow {
        objectName: "recapSnow"
        anchors.fill: parent
        time: slideRoot.snowTime
    }

    // --- content ------------------------------------------------------------------------------
    Loader {
        id: contentLoader
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: slideRoot.slideKey === "cover" ? parent.bottom : footer.top
        anchors.leftMargin: 56
        anchors.rightMargin: 56
        anchors.topMargin: 56
        anchors.bottomMargin: slideRoot.slideKey === "cover" ? 72 : 0
        sourceComponent: {
            switch (slideRoot.slideKey) {
            case "cover": return coverComp
            case "type": return typeComp
            case "numbers": return numbersComp
            case "topLevels": return topLevelsComp
            case "topPack": return packComp
            case "hourOfDay": return hourComp
            case "summary": return summaryComp
            }
            return slideRoot.isSongSlide ? songComp : null
        }
    }

    Item {
        id: footer
        objectName: "slideFooter"
        visible: slideRoot.slideKey !== "cover"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: 56
        anchors.rightMargin: 56
        anchors.bottomMargin: 40
        height: footerBrandRow.height

        Text {
            objectName: "footerName"
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, Math.min(parent.width * 0.42, 192))
            horizontalAlignment: Text.AlignLeft
            wrapMode: Text.Wrap
            visible: slideRoot.showName
            opacity: slideRoot.hideFooterOverlay ? 0 : 1
            Behavior on opacity {
                enabled: slideRoot.animateFooter
                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
            }
            text: slideRoot.playerName
            color: Theme.recapTextFaint
            font.pixelSize: 15
            font.weight: Font.Bold
        }
        Item {
            id: footerBrandRow
            objectName: "footerBrandRow"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: footerBrandIcon.width + 6 + footerYear.implicitWidth
            height: Math.max(footerBrandIcon.height, footerYear.implicitHeight)
            visible: slideRoot.brandVisible
            opacity: slideRoot.hideFooterOverlay ? 0 : 1
            Behavior on opacity {
                enabled: slideRoot.animateFooter
                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
            }
            TextMetrics {
                id: footerYearMetrics
                font: footerYear.font
                text: "R2026"
            }
            FooterAppGlyph {
                id: footerBrandIcon
                objectName: "footerBrandIcon"
                x: 0
                iconSize: 14.5
                // Optical vertical alignment: center the diamond on the cap-height midline of
                // "Recap 2026" rather than the descender-biased font bounding box.
                y: Math.round((footerYear.y + footerYear.baselineOffset
                               + footerYearMetrics.tightBoundingRect.y
                               + footerYearMetrics.tightBoundingRect.height / 2
                               - height / 2) * 2) / 2
            }
            Text {
                id: footerYear
                objectName: "footerYear"
                x: footerBrandIcon.width + 6
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Recap %1").arg(slideRoot.shownYear)
                color: Theme.recapTextFaint
                font.pixelSize: 15
                font.weight: Font.Bold
            }
        }
    }

    // Pure-vector ArcaeaNap glyph (T2 frosted glass) tuned to match the footer typography weight.
    component FooterAppGlyph: Item {
        id: footerGlyph
        property real iconSize: 14.5
        width: iconSize
        height: iconSize

        Item {
            width: 100
            height: 100
            transform: Scale { xScale: footerGlyph.iconSize / 100; yScale: footerGlyph.iconSize / 100 }

            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer

                ShapePath {
                    strokeColor: "transparent"; strokeWidth: -1
                    fillColor: Theme.recapFooterIconBg
                    PathSvg { path: "M 50 2 L 98 50 L 50 98 L 2 50 Z" }
                }
                ShapePath {
                    strokeColor: "transparent"; strokeWidth: -1
                    fillGradient: LinearGradient {
                        x1: 0; y1: 0; x2: 0; y2: 55
                        GradientStop { position: 0.0; color: Theme.recapFooterIconTopGlow }
                        GradientStop { position: 1.0; color: Theme.recapFooterIconTopGlowClear }
                    }
                    PathSvg { path: "M 50 2 L 98 50 L 50 98 L 2 50 Z" }
                }
                ShapePath {
                    strokeColor: "transparent"; strokeWidth: -1
                    fillRule: ShapePath.OddEvenFill
                    fillColor: Theme.recapFooterIconRing
                    PathSvg { path: "M 50 27.5 L 72.5 50 L 50 72.5 L 27.5 50 Z M 50 39.5 L 39.5 50 L 50 60.5 L 60.5 50 Z" }
                }
                ShapePath {
                    strokeColor: "transparent"; strokeWidth: -1
                    fillColor: Theme.recapFooterIconChev0
                    PathSvg { path: slideRoot._chev(0) }
                }
                ShapePath {
                    strokeColor: "transparent"; strokeWidth: -1
                    fillColor: Theme.recapFooterIconChev1
                    PathSvg { path: slideRoot._chev(1) }
                }
                ShapePath {
                    strokeColor: "transparent"; strokeWidth: -1
                    fillColor: Theme.recapFooterIconChev2
                    PathSvg { path: slideRoot._chev(2) }
                }
            }

            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: Theme.recapFooterIconRim
                    strokeWidth: 5.2
                    joinStyle: ShapePath.MiterJoin
                    PathSvg { path: "M 50 2.5 L 97.5 50 L 50 97.5 L 2.5 50 Z" }
                }
            }
        }
    }

    // --- shared pieces ------------------------------------------------------------------------
    component IcyAppIcon: Item {
        id: icyIcon
        property real iconSize: 16
        width: iconSize
        height: iconSize

        Image {
            anchors.fill: parent
            source: (typeof appLogoSource === "string") ? appLogoSource : ""
            sourceSize: Qt.size(Math.max(36, Math.ceil(icyIcon.iconSize * 2)),
                                Math.max(36, Math.ceil(icyIcon.iconSize * 2)))
            fillMode: Image.PreserveAspectFit
            smooth: true
            mipmap: true
            asynchronous: false
        }

        // Cooled icy top wash + pale sky diamond rim echoing the title-bar Recap medal.
        Item {
            width: 100
            height: 100
            transform: Scale { xScale: icyIcon.iconSize / 100; yScale: icyIcon.iconSize / 100 }

            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeColor: "transparent"; strokeWidth: -1
                    fillGradient: LinearGradient {
                        x1: 0; y1: 0; x2: 0; y2: 100
                        GradientStop { position: 0.0; color: Theme.recapCoverIceTop }
                        GradientStop { position: 0.38; color: Theme.recapCoverIceMid }
                        GradientStop { position: 0.65; color: Theme.recapCoverIceClear }
                    }
                    PathSvg { path: "M 50 0 L 100 50 L 50 100 L 0 50 Z" }
                }
            }
            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: Theme.recapCoverIceRim
                    strokeWidth: 2.0
                    joinStyle: ShapePath.MiterJoin
                    PathSvg { path: "M 50 1.4 L 98.6 50 L 50 98.6 L 1.4 50 Z" }
                }
            }
        }
    }

    component Kicker: Text {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        color: Theme.recapKicker
        font.pixelSize: 17
        font.weight: Font.ExtraBold
        font.letterSpacing: 0.34
    }
    // Slide header: shows the default kicker, or a player-type badge + small default label +
    // specialised title when this slide is featured for the user's player type (Recap_Spec §6).
    component SlideHeader: ColumnLayout {
        property string baseTitle: ""
        property bool centered: false
        readonly property bool featured: slideRoot.isFeaturedSlide
        Layout.fillWidth: true
        spacing: 8

        Row {
            objectName: "featuredTypeRow"
            visible: parent.featured
            Layout.alignment: parent.centered ? Qt.AlignHCenter : Qt.AlignLeft
            spacing: 10
            Rectangle {
                objectName: "featuredTypeBadge"
                anchors.verticalCenter: parent.verticalCenter
                width: badgeLabel.implicitWidth + 18
                height: badgeLabel.implicitHeight + 8
                radius: height / 2
                color: Theme.recapBadgeBg
                border.color: Theme.recapBadgeBorder
                border.width: 1
                Text {
                    id: badgeLabel
                    anchors.centerIn: parent
                    text: slideRoot.typeTitle(slideRoot.playerTypeKey)
                    color: Theme.recapKicker
                    font.pixelSize: 13
                    font.weight: Font.ExtraBold
                }
            }
            Text {
                objectName: "featuredBaseTitle"
                anchors.verticalCenter: parent.verticalCenter
                text: baseTitle
                color: Theme.recapTextFaint
                font.pixelSize: 13
                font.weight: Font.Bold
            }
        }
        Kicker {
            horizontalAlignment: parent.centered ? Text.AlignHCenter : Text.AlignLeft
            text: parent.featured ? slideRoot.featuredTitle(slideRoot.playerTypeKey) : baseTitle
        }
    }
    component Muted: Text {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        color: Theme.recapTextMuted
        font.pixelSize: 18
        font.weight: Font.DemiBold
    }
    // Big value with optional translated prefix/suffix template (e.g. qsTr("%1 plays") -> "%1회 플레이",
    // qsTr("Chart constant %1") -> "보면 상수 %1") aligned on the same baseline.
    component HeroValue: Item {
        id: heroRoot
        property string value: ""
        property string template: ""
        property int valueSize: 36
        property int labelSize: 19
        readonly property int markerIdx: template.indexOf("%1")
        readonly property string rawPrefix: markerIdx >= 0 ? template.slice(0, markerIdx) : ""
        readonly property string rawSuffix: markerIdx >= 0 ? template.slice(markerIdx + 2) : ""
        readonly property bool prefixHasSpace: rawPrefix.length > 0 && rawPrefix.charAt(rawPrefix.length - 1) === " "
        readonly property bool suffixHasSpace: rawSuffix.length > 0 && rawSuffix.charAt(0) === " "
        readonly property string prefixStr: rawPrefix.trim()
        readonly property string suffixStr: rawSuffix.trim()
        readonly property real prefixGap: prefixStr !== "" ? (prefixHasSpace ? 8 : 2) : 0
        readonly property real suffixGap: suffixStr !== "" ? (suffixHasSpace ? 8 : 2) : 0
        implicitWidth: (prefixStr !== "" ? prefixText.implicitWidth + prefixGap : 0)
            + valueText.implicitWidth
            + (suffixStr !== "" ? suffixGap + suffixText.implicitWidth : 0)
        implicitHeight: valueText.implicitHeight

        Text {
            id: prefixText
            x: 0
            y: valueText.baselineOffset - baselineOffset
            visible: heroRoot.prefixStr !== ""
            text: heroRoot.prefixStr
            color: Theme.recapText
            font.pixelSize: heroRoot.labelSize
            font.weight: Font.Bold
        }
        Text {
            id: valueText
            x: heroRoot.prefixStr !== "" ? (prefixText.implicitWidth + heroRoot.prefixGap) : 0
            text: heroRoot.value
            color: Theme.recapHero
            font.pixelSize: heroRoot.valueSize
            font.weight: Font.Black
        }
        Text {
            id: suffixText
            x: valueText.x + valueText.implicitWidth + heroRoot.suffixGap
            y: valueText.baselineOffset - baselineOffset
            visible: heroRoot.suffixStr !== ""
            text: heroRoot.suffixStr
            color: Theme.recapText
            font.pixelSize: heroRoot.labelSize
            font.weight: Font.Bold
        }
    }

    // Left-aligned horizontal bar row shared by difficulty breakdown and top-10 level chart.
    component HorizontalBarRow: RowLayout {
        id: barRowRoot
        property string label: ""
        property real labelWidth: slideRoot.barLabelWidth
        property color labelColor: Theme.recapText
        property color barColor: Theme.recapKicker
        property bool neutral: false
        property real ratio: 0
        property string valueText: ""
        property real valueWidth: slideRoot.barValueWidth
        property int barHeight: slideRoot.barHeight
        property int fontSize: slideRoot.barFontSize
        property bool emphasized: false
        Layout.fillWidth: true
        spacing: 12

        Text {
            Layout.preferredWidth: barRowRoot.labelWidth
            Layout.alignment: Qt.AlignVCenter
            horizontalAlignment: Text.AlignLeft
            text: barRowRoot.label
            color: barRowRoot.labelColor
            font.pixelSize: barRowRoot.fontSize
            font.weight: Font.ExtraBold
        }
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: barRowRoot.barHeight
            Layout.alignment: Qt.AlignVCenter
            Rectangle {
                anchors.fill: parent
                radius: height / 2
                color: Theme.recapBarTrack
            }
            Rectangle {
                objectName: "barFill"
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                height: parent.height
                width: barRowRoot.ratio > 0
                    ? Math.min(parent.width, Math.max(barRowRoot.barHeight, parent.width * barRowRoot.ratio))
                    : 0
                radius: height / 2
                color: barRowRoot.neutral ? Theme.recapBarNeutralFill : Theme.recapBarFill(barRowRoot.barColor)
                border.color: barRowRoot.neutral ? Theme.recapBarNeutralLine : Theme.recapBarLine(barRowRoot.barColor)
                border.width: 1
            }
        }
        Text {
            objectName: "barValueText"
            Layout.preferredWidth: barRowRoot.valueWidth
            Layout.alignment: Qt.AlignVCenter
            horizontalAlignment: Text.AlignRight
            text: barRowRoot.valueText
            color: barRowRoot.emphasized ? Theme.recapText : Theme.recapTextMuted
            font.pixelSize: barRowRoot.fontSize
            font.weight: barRowRoot.emphasized ? Font.ExtraBold : Font.Bold
        }
    }

    // Full-width track; the fill is the pack's share of the #1 pack's plays.
    component PackBar: Item {
        property real ratio: 0
        property color accent: Theme.recapKicker
        property bool neutral: false
        Layout.fillWidth: true
        Layout.preferredHeight: slideRoot.barHeight
        Rectangle {
            anchors.fill: parent
            radius: height / 2
            color: Theme.recapBarTrack
        }
        Rectangle {
            objectName: "packBarFill"
            height: parent.height
            width: parent.ratio > 0 ? Math.min(parent.width, Math.max(height, parent.width * parent.ratio)) : 0
            radius: height / 2
            color: parent.neutral ? Theme.recapBarNeutralFill : Theme.recapBarFill(parent.accent)
            border.color: parent.neutral ? Theme.recapBarNeutralLine : Theme.recapBarLine(parent.accent)
            border.width: 1
        }
    }

    component DatedScore: Column {
        property real score: 0
        property string date: ""
        spacing: 2
        Text {
            objectName: "datedScore"
            anchors.horizontalCenter: parent.horizontalCenter
            text: slideRoot.num(parent.score)
            color: Theme.recapTextMuted
            font.pixelSize: 18
            font.weight: Font.DemiBold
        }
        Text {
            objectName: "datedScoreDate"
            anchors.horizontalCenter: parent.horizontalCenter
            visible: text !== ""
            text: parent.date
            color: Theme.recapTextFaint
            font.pixelSize: 12
            font.weight: Font.DemiBold
        }
    }

    // --- layouts ------------------------------------------------------------------------------
    Component {
        id: coverComp
        ColumnLayout {
            id: coverLayout
            spacing: 0
            readonly property int coverPlays: Number(slideRoot.field("totalPlays", 0)) || 0
            readonly property int coverCharts: Number(slideRoot.field("chartsPlayed", 0)) || 0
            readonly property int coverSeconds: Number(slideRoot.field("estSeconds", 0)) || 0
            readonly property bool hasCoverStats: coverPlays > 0

            Item { Layout.fillHeight: true }

            Text {
                Layout.alignment: Qt.AlignHCenter
                text: qsTr("ARCAEANAP RECAP")
                color: Theme.recapCoverKicker
                font.pixelSize: 15
                font.weight: Font.ExtraBold
                font.letterSpacing: 3.6
            }

            // Centered icy app emblem with radial frost halo.
            Item {
                objectName: "coverEmblem"
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 22
                Layout.preferredWidth: 96
                Layout.preferredHeight: 96

                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        strokeColor: "transparent"; strokeWidth: -1
                        fillGradient: RadialGradient {
                            centerX: 48; centerY: 48; centerRadius: 46
                            focalX: 48; focalY: 48; focalRadius: 0
                            GradientStop { position: 0.0; color: Theme.recapCoverHalo0 }
                            GradientStop { position: 0.52; color: Theme.recapCoverHaloMid }
                            GradientStop { position: 1.0; color: Theme.recapCoverHaloClear }
                        }
                        PathRectangle { x: 0; y: 0; width: 96; height: 96 }
                    }
                }

                IcyAppIcon {
                    iconSize: 60
                    anchors.centerIn: parent
                }
            }

            // Hero year with soft cyan elliptical back-glow (radius stays inside bounds so edges
            // fade completely to transparent without hard top/bottom clipping).
            Item {
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 10
                implicitWidth: coverYearText.implicitWidth + 32
                implicitHeight: coverYearText.implicitHeight

                Shape {
                    id: yearGlowShape
                    objectName: "coverYearGlow"
                    readonly property real glowRadius: 165
                    anchors.centerIn: parent
                    width: 340
                    height: 340
                    preferredRendererType: Shape.CurveRenderer
                    transform: Scale {
                        origin.x: yearGlowShape.width / 2
                        origin.y: yearGlowShape.height / 2
                        yScale: 0.58
                    }
                    ShapePath {
                        strokeColor: "transparent"; strokeWidth: -1
                        fillGradient: RadialGradient {
                            centerX: yearGlowShape.width / 2; centerY: yearGlowShape.height / 2
                            centerRadius: yearGlowShape.glowRadius
                            focalX: yearGlowShape.width / 2; focalY: yearGlowShape.height / 2; focalRadius: 0
                            GradientStop { position: 0.0; color: Theme.recapCoverYearGlow }
                            GradientStop { position: 1.0; color: Theme.recapCoverYearGlowClear }
                        }
                        PathRectangle { x: 0; y: 0; width: yearGlowShape.width; height: yearGlowShape.height }
                    }
                }

                Text {
                    id: coverYearText
                    objectName: "coverYear"
                    anchors.centerIn: parent
                    text: String(slideRoot.field("year", slideRoot.shownYear))
                    color: Theme.recapCoverYearText
                    font.pixelSize: 106
                    font.weight: Font.Black
                    font.letterSpacing: -4
                    lineHeight: 0.92
                }
            }

            // Thin frost hairline divider.
            Rectangle {
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 18
                Layout.preferredWidth: 72
                Layout.preferredHeight: 1.5
                radius: 1
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: 0.5; color: Theme.recapCoverDivider }
                    GradientStop { position: 1.0; color: "transparent" }
                }
            }

            Text {
                objectName: "coverName"
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 20
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                visible: slideRoot.showName
                wrapMode: Text.Wrap
                text: slideRoot.playerName
                color: Theme.recapText
                font.pixelSize: 27
                font.weight: Font.ExtraBold
                lineHeight: 1.1
            }

            Rectangle {
                objectName: "coverPotential"
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: slideRoot.showName ? 10 : 20
                visible: slideRoot.potentialVisible && slideRoot.hasValue("rating")
                implicitWidth: coverPotentialText.implicitWidth + 32
                implicitHeight: coverPotentialText.implicitHeight + 12
                radius: implicitHeight / 2
                color: Theme.recapCoverPillBg
                border.color: Theme.recapCoverPillBorder
                border.width: 1

                Text {
                    id: coverPotentialText
                    anchors.centerIn: parent
                    text: qsTr("Potential %1").arg(slideRoot.potentialText(slideRoot.field("rating", null)))
                    color: Theme.recapCoverPillText
                    font.pixelSize: 16
                    font.weight: Font.Bold
                }
            }

            // C1-B: borderless 3-column typographic summary separated by hairline dividers.
            RowLayout {
                objectName: "coverStatsRow"
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 32
                Layout.fillWidth: true
                Layout.maximumWidth: 380
                spacing: 0
                visible: coverLayout.hasCoverStats

                Column {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    spacing: 4
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: slideRoot.num(coverLayout.coverPlays)
                        color: Theme.recapText
                        font.pixelSize: 24
                        font.weight: Font.Black
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: qsTr("total plays")
                        color: Theme.recapCoverStatLabel
                        font.pixelSize: 13
                        font.weight: Font.Bold
                    }
                }

                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 34
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "transparent" }
                        GradientStop { position: 0.5; color: Theme.recapCoverStatSep }
                        GradientStop { position: 1.0; color: "transparent" }
                    }
                }

                Column {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    spacing: 4
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: slideRoot.num(coverLayout.coverCharts)
                        color: Theme.recapText
                        font.pixelSize: 24
                        font.weight: Font.Black
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: qsTr("charts played")
                        color: Theme.recapCoverStatLabel
                        font.pixelSize: 13
                        font.weight: Font.Bold
                    }
                }

                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 34
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "transparent" }
                        GradientStop { position: 0.5; color: Theme.recapCoverStatSep }
                        GradientStop { position: 1.0; color: "transparent" }
                    }
                }

                Column {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    spacing: 4
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: slideRoot.durationShortText(coverLayout.coverSeconds)
                        color: Theme.recapText
                        font.pixelSize: 24
                        font.weight: Font.Black
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: qsTr("play time")
                        color: Theme.recapCoverStatLabel
                        font.pixelSize: 13
                        font.weight: Font.Bold
                    }
                }
            }

            // C1-A: subtle wide-tracked year period stamp.
            Text {
                objectName: "coverPeriod"
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: coverLayout.hasCoverStats ? 28 : 36
                text: slideRoot.shownYear + ".01 — " + slideRoot.shownYear + ".12"
                color: Theme.recapCoverPeriod
                font.pixelSize: 13
                font.weight: Font.Bold
                font.letterSpacing: 3.4
            }

            Item { Layout.fillHeight: true }
        }
    }

    Component {
        id: typeComp
        ColumnLayout {
            spacing: 0
            Kicker { text: qsTr("Player type of the year") }
            Item { Layout.fillHeight: true }
            Text {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: slideRoot.typeTitle(slideRoot.field("typeKey", ""))
                color: Theme.recapText
                font.pixelSize: 54
                font.weight: Font.Black
                lineHeight: 1.12
            }
            Muted {
                Layout.topMargin: 20
                Layout.bottomMargin: 96
                visible: text !== ""
                text: slideRoot.typeDescription(slideRoot.field("typeKey", ""))
                lineHeight: 1.5
            }
        }
    }

    Component {
        id: numbersComp
        ColumnLayout {
            id: numbersLayout
            spacing: 0
            readonly property var parts: {
                var rows = slideRoot.field("byDifficulty", [])
                var out = []
                for (var i = 0; i < (rows ? rows.length : 0); i++) {
                    if (rows[i] && Number(rows[i].count) > 0) out.push(rows[i])
                }
                out.sort(function(a, b) { return (Number(b.count) || 0) - (Number(a.count) || 0) })
                return out
            }
            readonly property int maxCount: parts.length > 0 ? (Number(parts[0].count) || 0) : 0
            readonly property int totalPlaysVal: Number(slideRoot.field("totalPlays", 0)) || 0

            Kicker { text: qsTr("Plays by difficulty") }
            HeroValue {
                Layout.topMargin: slideRoot.headerGap
                value: slideRoot.num(numbersLayout.totalPlaysVal)
                template: slideRoot.playCountTemplate(numbersLayout.totalPlaysVal)
                valueSize: slideRoot.heroSize
                labelSize: slideRoot.heroLabelSize
            }
            Muted {
                Layout.topMargin: slideRoot.heroSubGap
                text: qsTr("Across all difficulties")
            }
            ColumnLayout {
                objectName: "difficultyBars"
                Layout.fillWidth: true
                Layout.topMargin: slideRoot.bodyGap
                spacing: slideRoot.barGap
                Repeater {
                    model: numbersLayout.parts.length
                    delegate: HorizontalBarRow {
                        required property int index
                        readonly property var part: numbersLayout.parts[index]
                        readonly property int cnt: Number(part ? part.count : 0) || 0
                        objectName: "difficultyBarRow"
                        label: slideRoot.diffLabel(part ? part.difficulty : -1)
                        labelColor: Theme.recapDiffColor(part ? part.difficulty : -1)
                        barColor: Theme.recapDiffColor(part ? part.difficulty : -1)
                        ratio: numbersLayout.maxCount > 0 ? cnt / numbersLayout.maxCount : 0
                        valueText: slideRoot.playCountText(cnt)
                        emphasized: index === 0
                    }
                }
            }
            Item { Layout.fillHeight: true }
            Item { Layout.preferredHeight: slideRoot.contentBottomGap }
        }
    }

    Component {
        id: topLevelsComp
        ColumnLayout {
            id: levelsLayout
            spacing: 0
            readonly property var levels: {
                var rows = slideRoot.field("levels", [])
                var out = []
                for (var i = 0; i < (rows ? rows.length : 0); i++) {
                    if (rows[i] && Number(rows[i].count) > 0) out.push(rows[i])
                }
                out.sort(function(a, b) { return (Number(b.count) || 0) - (Number(a.count) || 0) })
                return out.slice(0, 5)
            }
            readonly property int maxCount: levels.length > 0 ? (Number(levels[0].count) || 0) : 0
            readonly property string topLevel: {
                var t = slideRoot.field("topLevel", "")
                if (t) return String(t)
                return levels.length > 0 ? String(levels[0].level || "") : ""
            }

            Kicker { text: qsTr("Most played levels") }
            HeroValue {
                Layout.topMargin: slideRoot.headerGap
                visible: levelsLayout.topLevel !== ""
                value: levelsLayout.topLevel
                template: qsTr("Level %1")
                valueSize: slideRoot.heroSize
                labelSize: slideRoot.heroLabelSize
            }
            Muted {
                Layout.topMargin: slideRoot.heroSubGap
                visible: levelsLayout.topLevel !== ""
                text: qsTr("Your most played level")
            }
            ColumnLayout {
                objectName: "levelBars"
                Layout.fillWidth: true
                Layout.topMargin: slideRoot.bodyGap
                spacing: slideRoot.barGap
                Repeater {
                    model: levelsLayout.levels.length
                    delegate: HorizontalBarRow {
                        required property int index
                        readonly property var item: levelsLayout.levels[index]
                        readonly property int cnt: Number(item ? item.count : 0) || 0
                        readonly property string lvl: item && item.level ? String(item.level) : ""
                        objectName: "levelBarRow"
                        label: lvl
                        labelColor: index === 0 ? Theme.recapLevelColor(lvl) : Theme.recapTextMuted
                        barColor: Theme.recapLevelColor(lvl)
                        neutral: index !== 0
                        ratio: levelsLayout.maxCount > 0 ? cnt / levelsLayout.maxCount : 0
                        valueText: slideRoot.playCountText(cnt)
                        emphasized: index === 0
                    }
                }
            }
            Item { Layout.fillHeight: true }
            Item { Layout.preferredHeight: slideRoot.contentBottomGap }
        }
    }

    Component {
        id: songComp
        ColumnLayout {
            id: songLayout
            spacing: 0
            readonly property string key: slideRoot.slideKey
            // The song of the year sums every difficulty, so it names none.
            readonly property var pills: key !== "topChart" && slideRoot.hasValue("difficulty")
                ? [{ difficulty: slideRoot.difficulty, level: slideRoot.field("level", ""),
                     isInscribed: slideRoot.field("isInscribed", false) }] : []
            SlideHeader {
                baseTitle: slideRoot.songKicker(songLayout.key)
            }
            Item {
                objectName: "songJacket"
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: slideRoot.jacketTopGap
                Layout.preferredWidth: slideRoot.jacketSize
                Layout.preferredHeight: slideRoot.jacketSize
                RectangularShadow {
                    anchors.fill: parent
                    offset.y: 12
                    blur: 28
                    radius: 14
                    color: Theme.recapJacketShadow
                    visible: jacketImage.status === Image.Ready
                }
                MaskedImageLayer {
                    anchors.fill: parent
                    active: slideRoot.isSongSlide
                    maskData: [
                        Rectangle { anchors.fill: parent; radius: 14; color: Theme.recapText; antialiasing: true }
                    ]
                    Image {
                        id: jacketImage
                        objectName: "songJacketImage"
                        anchors.fill: parent
                        source: slideRoot.jacketSource
                        sourceSize.width: slideRoot.jacketSize * 2
                        sourceSize.height: slideRoot.jacketSize * 2
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        smooth: true
                        opacity: status === Image.Ready ? 1 : 0
                    }
                }
            }
            Row {
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 14
                Layout.preferredHeight: 23  // kept when empty, so song slides line up
                spacing: 8
                Repeater {
                    model: songLayout.pills.length
                    delegate: Rectangle {
                        required property int index
                        readonly property var pill: songLayout.pills[index]
                        objectName: "diffPill"
                        readonly property bool inscribed: Boolean(pill && pill.isInscribed)
                        readonly property color accent: inscribed
                            ? Theme.recapDiffIns : Theme.recapDiffColor(pill ? pill.difficulty : -1)
                        width: diffText.implicitWidth + 14
                        height: diffText.implicitHeight + 6
                        radius: 6
                        color: Theme.alpha(accent, 0.12)
                        border.color: Theme.alpha(accent, 0.70)
                        border.width: 1
                        Text {
                            id: diffText
                            objectName: "diffPillText"
                            anchors.centerIn: parent
                            text: pill ? slideRoot.diffPillText(pill.difficulty, pill.level, inscribed) : ""
                            color: accent
                            font.pixelSize: 13
                            font.weight: Font.Bold
                        }
                    }
                }
            }
            // Song titles are never cut: they wrap, and shrink if they need more than two lines.
            Text {
                objectName: "songTitle"
                Layout.alignment: Qt.AlignHCenter
                Layout.fillWidth: true
                Layout.topMargin: 20
                Layout.maximumHeight: 60
                horizontalAlignment: Text.AlignHCenter
                // Text.Wrap prefers word boundaries while still breaking unspaced CJK tokens.
                wrapMode: Text.Wrap
                fontSizeMode: Text.VerticalFit
                minimumPixelSize: 12
                text: String(slideRoot.field("title", ""))
                color: Theme.recapText
                font.pixelSize: 24
                font.weight: Font.ExtraBold
                lineHeight: 1.15
            }
            HeroValue {
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 12
                valueSize: slideRoot.heroSize
                labelSize: slideRoot.heroLabelSize
                value: {
                    switch (songLayout.key) {
                    case "topChart": return slideRoot.num(slideRoot.field("count", 0))
                    case "mostUpdated": return slideRoot.num(slideRoot.field("updates", 0))
                    case "mostImproved": return "+" + slideRoot.num(slideRoot.field("gain", 0))
                    case "topPotential": return slideRoot.potentialValueText(slideRoot.field("potential", 0))
                    case "longestWait":
                    case "unbeaten": return slideRoot.num(slideRoot.field("tries", 0))
                    case "nearMiss": return slideRoot.num(slideRoot.field("score", 0))
                    case "hardestClear": return slideRoot.ccText(slideRoot.field("cc", null))
                    }
                    return ""
                }
                template: {
                    switch (songLayout.key) {
                    case "topChart": return slideRoot.playCountTemplate(slideRoot.field("count", 0))
                    case "mostUpdated": return slideRoot.recordUpdateTemplate(slideRoot.field("updates", 0))
                    case "mostImproved": return qsTr("%1 points")
                    case "topPotential": return qsTr("Play potential %1")
                    case "longestWait": return qsTr("%1 plays to improve")
                    case "unbeaten": return qsTr("%1 more tries")
                    case "hardestClear": return qsTr("Chart constant %1")
                    }
                    return ""
                }
            }
            Muted {
                objectName: "songDetail"
                Layout.topMargin: slideRoot.heroSubGap
                horizontalAlignment: Text.AlignHCenter
                visible: text !== ""
                text: {
                    switch (songLayout.key) {
                    case "topChart":
                        return qsTr("About %1 of play time").arg(slideRoot.durationText(slideRoot.field("estSeconds", 0)))
                    case "unbeaten":
                        return qsTr("Still at %1").arg(slideRoot.num(slideRoot.field("score", 0)))
                    case "topPotential":
                        return qsTr("%1 · Chart constant %2").arg(slideRoot.num(slideRoot.field("score", 0)))
                            .arg(slideRoot.ccText(slideRoot.field("cc", null)))
                    case "nearMiss":
                        var lost = qsTr("Far %1 · Lost %2").arg(slideRoot.num(slideRoot.field("near", 0)))
                            .arg(slideRoot.num(slideRoot.field("lost", 0)))
                        return slideRoot.hasValue("cc")
                            ? lost + " · " + qsTr("Chart constant %1").arg(slideRoot.ccText(slideRoot.field("cc", null)))
                            : lost
                    }
                    return ""
                }
            }
            // Before -> after, each score with the day it was set.
            Row {
                objectName: "scorePair"
                visible: songLayout.key === "mostImproved" || songLayout.key === "longestWait"
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: slideRoot.heroSubGap
                spacing: 14
                readonly property bool improved: songLayout.key === "mostImproved"
                DatedScore {
                    score: slideRoot.field(parent.improved ? "firstScore" : "fromScore", 0)
                    date: slideRoot.dateText(slideRoot.field(parent.improved ? "firstAt" : "fromAt", null))
                }
                Text {
                    y: 1
                    text: "\u2192"
                    color: Theme.recapTextMuted
                    font.pixelSize: 18
                    font.weight: Font.DemiBold
                }
                DatedScore {
                    score: slideRoot.field(parent.improved ? "bestScore" : "score", 0)
                    date: slideRoot.dateText(slideRoot.field(parent.improved ? "bestAt" : "recordedAt", null))
                }
            }
            // Every record of the year for the most updated chart as a line over its grade cuts.
            // Where grade lines would collide, the higher grade stays and the lower ones are left out.
            Item {
                id: trend
                objectName: "updateTrend"
                readonly property var all: songLayout.key === "mostUpdated" ? slideRoot.field("history", []) : []
                readonly property var grades: {
                    var out = [{ name: "C", score: 8600000 }, { name: "B", score: 8900000 },
                        { name: "A", score: 9200000 }, { name: "AA", score: 9500000 },
                        { name: "EX", score: 9800000 }, { name: "EX+", score: 9900000 },
                        { name: "PM", score: 10000000 }]
                    var frame = Number(slideRoot.field("frameScore", 0))
                    var max = Number(slideRoot.field("maxScore", 0))
                    if (frame > 10000000 && frame < max) out.push({ name: "FRAME", score: frame })
                    if (max > 10000000) out.push({ name: "MAX", score: max })
                    return out
                }
                readonly property var scores: (all || []).map(function(r) { return Number(r.score) || 0 })
                readonly property real best: scores.length ? Math.max.apply(null, scores) : 0
                readonly property real low: scores.length ? Math.min.apply(null, scores) : 0
                // The next grade above the best score stays in view as the goal line.
                readonly property real high: {
                    for (var i = 0; i < grades.length; i++)
                        if (grades[i].score >= best)
                            return grades[i].score - best <= 100000 ? grades[i].score : best
                    return best
                }
                readonly property real minLineGap: 11
                readonly property var lines: {
                    var out = []
                    for (var i = grades.length - 1; scores.length && i >= 0; i--) {
                        var g = grades[i]
                        if (g.score < low || g.score > high) continue
                        if (out.length && py(g.score) - py(out[out.length - 1].score) < minLineGap) continue
                        out.push(g)
                    }
                    return out
                }
                // The same inset on both sides centres the grid lines; it holds half an end figure
                // on each side and the grade names on the right.
                readonly property real plotLeft: 48
                readonly property real plotRight: width - plotLeft
                readonly property real plotHeight: 40
                function px(i) { return plotLeft + i * (plotRight - plotLeft) / Math.max(1, scores.length - 1) }
                function py(score) {
                    return plotHeight - 6 - (score - low) / Math.max(1, high - low) * (plotHeight - 12)
                }
                visible: scores.length > 0
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 2
                Layout.preferredWidth: 440
                Layout.preferredHeight: 84
                Repeater {
                    model: trend.lines.length
                    delegate: Item {
                        required property int index
                        readonly property var grade: trend.lines[index]
                        y: trend.py(grade.score)
                        Shape {
                            preferredRendererType: Shape.CurveRenderer
                            ShapePath {
                                strokeColor: Theme.recapBarNeutralLine
                                strokeWidth: 1
                                strokeStyle: ShapePath.DashLine
                                dashPattern: [3, 4]
                                fillColor: "transparent"
                                startX: trend.plotLeft - 2; startY: 0
                                PathLine { x: trend.plotRight + 2; y: 0 }
                            }
                        }
                        Text {
                            objectName: "gradeLabel"
                            x: trend.plotRight + 6
                            y: -height / 2
                            text: grade.name
                            color: Theme.recapTextFaint
                            font.pixelSize: 9
                            font.weight: Font.ExtraBold
                        }
                    }
                }
                // Baseline, with a leader from each end point down to its figures.
                Rectangle {
                    x: trend.plotLeft; y: trend.plotHeight
                    width: trend.plotRight - trend.plotLeft; height: 1
                    color: Theme.recapBarNeutralLine
                }
                Repeater {
                    model: trend.scores.length > 1 ? [0, trend.scores.length - 1] : (trend.scores.length ? [0] : [])
                    delegate: Item {
                        required property int modelData
                        readonly property bool atEnd: modelData > 0
                        Rectangle {
                            x: trend.px(modelData) - 0.5
                            y: trend.py(trend.scores[modelData])
                            width: 1
                            height: trend.plotHeight + 4 - y
                            color: Theme.recapText
                        }
                        DatedScore {
                            objectName: "trendEnd"
                            x: trend.px(modelData) - width / 2
                            y: trend.plotHeight + 5
                            score: trend.scores[modelData]
                            date: slideRoot.dateText(trend.all[modelData].time)
                        }
                    }
                }
                Shape {
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        strokeColor: Theme.recapBarPeakLine
                        strokeWidth: 1.5
                        fillColor: "transparent"
                        PathPolyline {
                            path: {
                                var out = []
                                for (var i = 0; i < trend.scores.length; i++)
                                    out.push(Qt.point(trend.px(i), trend.py(trend.scores[i])))
                                return out
                            }
                        }
                    }
                }
                Repeater {
                    model: trend.scores.length
                    delegate: Rectangle {
                        required property int index
                        readonly property bool isEnd: index === 0 || index === trend.scores.length - 1
                        objectName: "trendPoint"
                        x: trend.px(index) - width / 2
                        y: trend.py(trend.scores[index]) - height / 2
                        width: isEnd ? 7 : (trend.scores.length > 20 ? 4 : 5)
                        height: width
                        radius: width / 2
                        color: Theme.recapText
                    }
                }
            }
            Muted {
                objectName: "missedGrade"
                Layout.topMargin: 4
                horizontalAlignment: Text.AlignHCenter
                font.pixelSize: 15
                visible: text !== ""
                text: {
                    if (songLayout.key !== "nearMiss") return ""
                    var parts = []
                    var grade = slideRoot.field("missedGrade", "")
                    var tries = Number(slideRoot.field("moreTries", 0))
                    if (grade) parts.push(qsTr("One Far short of %1").arg(grade))
                    if (tries >= 2) parts.push(qsTr("%1 more tries since, none better").arg(slideRoot.num(tries)))
                    return parts.join(" · ")
                }
            }
            Text {
                objectName: "recordUpdateNote"
                Layout.fillWidth: true
                // Under the trend the note sits between the two end figures, on their date line.
                Layout.topMargin: trend.visible ? -height : 4
                visible: text !== ""
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: slideRoot.recordNoteText
                color: Theme.recapTextFaint
                font.pixelSize: 13
                font.weight: Font.DemiBold
            }
            Item { Layout.fillHeight: true }
        }
    }

    Component {
        id: packComp
        ColumnLayout {
            id: packLayout
            spacing: 0
            readonly property var excluded: {
                var out = []
                if (slideRoot.excludeMemoryArchive) out.push("Memory Archive")
                if (slideRoot.excludeArcaea) out.push("Arcaea")
                return out
            }
            // Pack names are compared raw (not translated); shares stay relative to all plays.
            readonly property var shown: {
                var list = slideRoot.field("packs", [])
                var out = []
                for (var i = 0; i < (list ? list.length : 0) && out.length < 3; i++) {
                    if (list[i] && excluded.indexOf(String(list[i].pack)) < 0) out.push(list[i])
                }
                return out
            }
            readonly property var best: shown.length > 0 ? shown[0] : null
            readonly property var runnersUp: shown.slice(1)
            readonly property int topCount: best ? Number(best.count) || 0 : 0
            readonly property int topSharePct: Math.round((best ? Number(best.share) || 0 : 0) * 100)
            readonly property color topAccent: Theme.recapPackAccent(best && best.packColor ? String(best.packColor) : "")

            SlideHeader { baseTitle: qsTr("Pack of the year") }

            // #1 Pack: larger text; its bar is the 100% reference for the others.
            ColumnLayout {
                objectName: "topPackHero"
                visible: packLayout.best !== null
                Layout.topMargin: slideRoot.headerGap
                Layout.fillWidth: true
                spacing: 0

                Text {
                    objectName: "topPackName"
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: Theme.packDisplayName(packLayout.best ? String(packLayout.best.pack) : "")
                    color: Theme.recapText
                    font.pixelSize: 32
                    font.weight: Font.Black
                    lineHeight: 1.12
                }
                HeroValue {
                    Layout.topMargin: 10
                    value: slideRoot.num(packLayout.topCount)
                    template: slideRoot.playCountTemplate(packLayout.topCount)
                    valueSize: 34
                    labelSize: 17
                }
                Text {
                    Layout.topMargin: 6
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: qsTr("%1% of your plays").arg(packLayout.topSharePct)
                    color: Theme.recapTextMuted
                    font.pixelSize: 15
                    font.weight: Font.DemiBold
                }
                PackBar {
                    Layout.topMargin: 14
                    ratio: 1
                    accent: packLayout.topAccent
                }
            }

            // #2 and #3: same structure, smaller text, bars relative to #1.
            ColumnLayout {
                objectName: "packRunnerUps"
                visible: packLayout.runnersUp.length > 0
                Layout.topMargin: 32
                Layout.fillWidth: true
                spacing: 28

                Repeater {
                    model: packLayout.runnersUp.length
                    delegate: ColumnLayout {
                        id: runner
                        required property int index
                        readonly property var item: packLayout.runnersUp[index]
                        readonly property int itemCount: Number(item ? item.count : 0) || 0
                        readonly property int itemSharePct: Math.round(Number(item ? item.share : 0) * 100)
                        objectName: "packRunnerUpRow"
                        Layout.fillWidth: true
                        spacing: 10

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            Text {
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                text: Theme.packDisplayName(runner.item && runner.item.pack ? String(runner.item.pack) : "")
                                color: Theme.recapText
                                font.pixelSize: 18
                                font.weight: Font.ExtraBold
                                lineHeight: 1.15
                            }
                            Text {
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                text: qsTr("%1 · %2%").arg(slideRoot.playCountText(runner.itemCount)).arg(runner.itemSharePct)
                                color: Theme.recapTextMuted
                                font.pixelSize: 14
                                font.weight: Font.DemiBold
                            }
                        }
                        PackBar {
                            ratio: packLayout.topCount > 0 ? runner.itemCount / packLayout.topCount : 0
                            neutral: true
                        }
                    }
                }
            }

            Muted {
                Layout.topMargin: 28
                visible: packLayout.best === null
                text: qsTr("No packs to show")
            }

            Item { Layout.fillHeight: true }

            Text {
                objectName: "packScopeNote"
                Layout.fillWidth: true
                Layout.bottomMargin: 20
                wrapMode: Text.Wrap
                visible: packLayout.excluded.length > 0
                opacity: slideRoot.hideFooterOverlay ? 0 : 1
                Behavior on opacity {
                    enabled: slideRoot.animateFooter
                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                }
                text: qsTr("Excludes %1").arg(packLayout.excluded.join(", "))
                color: Theme.recapTextFaint
                font.pixelSize: 13
                font.weight: Font.DemiBold
            }
        }
    }

    Component {
        id: hourComp
        ColumnLayout {
            id: hourLayout
            spacing: 0
            readonly property var hist: slideRoot.field("hist", [])
            readonly property real peakValue: {
                var m = 0
                for (var i = 0; i < (hist ? hist.length : 0); i++) m = Math.max(m, Number(hist[i]) || 0)
                return m
            }
            readonly property int peakHour: slideRoot.field("peakHour", -1)
            // Record updates per six-hour band.
            readonly property var bands: {
                var names = [qsTr("Late night"), qsTr("Morning"), qsTr("Afternoon"), qsTr("Evening")]
                var out = []
                for (var b = 0; b < 4; b++) {
                    var sum = 0
                    for (var h = b * 6; h < b * 6 + 6 && h < (hist ? hist.length : 0); h++) sum += Number(hist[h]) || 0
                    out.push({ label: names[b], count: sum })
                }
                return out
            }
            readonly property real bandMax: Math.max(bands[0].count, bands[1].count, bands[2].count, bands[3].count)
            SlideHeader { baseTitle: qsTr("Play time") }
            Text {
                Layout.topMargin: slideRoot.headerGap
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                visible: hourLayout.peakHour >= 0
                text: slideRoot.hourText(hourLayout.peakHour)
                color: Theme.recapText
                font.pixelSize: slideRoot.heroSize
                font.weight: Font.Black
                font.letterSpacing: -1.6
            }
            Muted {
                Layout.topMargin: slideRoot.heroSubGap
                text: qsTr("When most of your records were set")
            }
            Item {
                id: chart
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.topMargin: slideRoot.bodyGap

                Row {
                    id: bars
                    objectName: "hourBars"
                    anchors.fill: parent
                    spacing: 6
                    readonly property real barWidth: (width - spacing * 23) / 24
                    Repeater {
                        model: 24
                        delegate: Item {
                            required property int index
                            width: bars.barWidth
                            height: bars.height
                            Rectangle {
                                anchors.bottom: parent.bottom
                                width: parent.width
                                radius: 3
                                readonly property real v: hourLayout.hist && index < hourLayout.hist.length
                                    ? (Number(hourLayout.hist[index]) || 0) : 0
                                height: hourLayout.peakValue > 0 ? Math.max(2, parent.height * v / hourLayout.peakValue) : 2
                                readonly property bool isPeak: index === hourLayout.peakHour
                                color: isPeak ? Theme.recapBarPeakFill : Theme.recapBarFill(Theme.recapKicker)
                                border.color: Theme.recapBarPeakLine
                                border.width: isPeak ? 1 : 0
                            }
                        }
                    }
                }

                // Update count beside the top of the peak bar, on whichever side has the lower neighbours.
                Rectangle {
                    id: peakLabel
                    objectName: "hourPeakLabel"
                    readonly property int hour: hourLayout.peakHour
                    readonly property real count: hourLayout.hist && hour >= 0 && hour < hourLayout.hist.length
                        ? (Number(hourLayout.hist[hour]) || 0) : 0
                    readonly property real barX: hour * (bars.barWidth + bars.spacing)
                    function around(step) {
                        var m = 0
                        var reach = Math.ceil((width + 4) / (bars.barWidth + bars.spacing))
                        for (var i = 1; i <= reach; i++) m = Math.max(m, Number(hourLayout.hist[hour + step * i]) || 0)
                        return m
                    }
                    readonly property bool onLeft: {
                        if (barX + bars.barWidth + 4 + width > chart.width) return true
                        if (barX - 4 - width < 0) return false
                        return around(-1) < around(1)
                    }
                    visible: count > 0
                    x: onLeft ? barX - 4 - width : barX + bars.barWidth + 4
                    y: 0
                    width: peakText.implicitWidth + 14
                    height: peakText.implicitHeight + 6
                    radius: height / 2
                    color: Theme.recapCoverPillBg
                    border.color: Theme.recapCoverPillBorder
                    border.width: 1
                    Text {
                        id: peakText
                        objectName: "hourPeakLabelText"
                        anchors.centerIn: parent
                        text: (peakLabel.count === 1 ? qsTr("%1 update") : qsTr("%1 updates"))
                            .arg(slideRoot.num(peakLabel.count))
                        color: Theme.recapText
                        font.pixelSize: 15
                        font.weight: Font.ExtraBold
                    }
                }
            }
            Item {
                Layout.fillWidth: true
                Layout.topMargin: 12
                implicitHeight: axisStart.implicitHeight
                Text {
                    id: axisStart
                    text: slideRoot.hourText(0)
                    color: Theme.recapTextMuted
                    font.pixelSize: 15
                    font.weight: Font.Bold
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: slideRoot.hourText(12)
                    color: Theme.recapTextMuted
                    font.pixelSize: 15
                    font.weight: Font.Bold
                }
                Text {
                    anchors.right: parent.right
                    text: slideRoot.hourText(23)
                    color: Theme.recapTextMuted
                    font.pixelSize: 15
                    font.weight: Font.Bold
                }
            }
            Row {
                id: bandRow
                Layout.fillWidth: true
                Layout.topMargin: 28
                Layout.bottomMargin: 36
                spacing: 8
                Repeater {
                    model: 4
                    delegate: Rectangle {
                        required property int index
                        readonly property var band: hourLayout.bands[index]
                        readonly property bool isTop: band.count > 0 && band.count === hourLayout.bandMax
                        objectName: "hourBandTile"
                        width: (bandRow.width - bandRow.spacing * 3) / 4
                        height: bandColumn.implicitHeight + 20
                        radius: 14
                        color: isTop ? Theme.recapPackHeroBg : Theme.recapTileBg
                        border.color: isTop ? Theme.recapPackHeroBorder : Theme.recapTileBorder
                        border.width: 1
                        Column {
                            id: bandColumn
                            anchors.centerIn: parent
                            width: parent.width - 8
                            spacing: 4
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: band.label
                                color: Theme.recapTextMuted
                                font.pixelSize: 13
                                font.weight: Font.Bold
                            }
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                fontSizeMode: Text.HorizontalFit
                                minimumPixelSize: 11
                                text: (band.count === 1 ? qsTr("%1 update") : qsTr("%1 updates")).arg(slideRoot.num(band.count))
                                color: isTop ? Theme.recapText : Theme.recapTextStrong
                                font.pixelSize: 17
                                font.weight: Font.ExtraBold
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: summaryComp
        ColumnLayout {
            id: summaryLayout
            spacing: 0
            readonly property var days: slideRoot.field("days", [])
            readonly property int bestCount: Number(slideRoot.field("bestCount", 0)) || 0
            readonly property int updates: Number(slideRoot.field("updates", 0)) || 0
            readonly property var monthNames: [qsTr("Jan"), qsTr("Feb"), qsTr("Mar"), qsTr("Apr"), qsTr("May"),
                qsTr("Jun"), qsTr("Jul"), qsTr("Aug"), qsTr("Sep"), qsTr("Oct"), qsTr("Nov"), qsTr("Dec")]
            readonly property var stats: {
                var bestMonth = Number(slideRoot.field("bestMonth", 0))
                var best = bestMonth > 0
                    ? qsTr("Busiest · %1").arg(qsTr("%1 %2", "month day").arg(monthNames[bestMonth - 1])
                                               .arg(slideRoot.field("bestDay", 0)))
                    : qsTr("Busiest day")
                return [
                    { value: qsTr("%1", "count days").arg(slideRoot.num(slideRoot.field("activeDays", 0))), label: qsTr("days with records") },
                    { value: qsTr("%1", "count days").arg(slideRoot.num(slideRoot.field("longestStreak", 0))), label: qsTr("longest streak") },
                    { value: qsTr("%1", "count times").arg(slideRoot.num(bestCount)), label: best }
                ]
            }
            // Four steps relative to the busiest day; the square root keeps quiet days visible.
            function dayColor(count) {
                if (!count) return Theme.recapBarTrack
                var step = Math.ceil(Math.sqrt(count / Math.max(1, bestCount)) * 4) - 1
                return Theme.recapCalendarLevels[Math.max(0, Math.min(3, step))]
            }

            Kicker { text: qsTr("%1 record calendar").arg(slideRoot.shownYear) }
            HeroValue {
                objectName: "calendarHero"
                Layout.topMargin: slideRoot.headerGap
                value: slideRoot.num(summaryLayout.updates)
                template: slideRoot.recordUpdateTemplate(summaryLayout.updates)
                valueSize: slideRoot.heroSize
                labelSize: slideRoot.heroLabelSize
            }
            Grid {
                objectName: "recapCalendar"
                Layout.topMargin: 16
                columns: 4
                columnSpacing: 30
                rowSpacing: 22   // room for the busiest day's label above or below its month
                Repeater {
                    model: 12
                    delegate: Item {
                        id: month
                        required property int index
                        readonly property int firstWeekday: new Date(slideRoot.shownYear, index, 1).getDay()
                        readonly property int length: new Date(slideRoot.shownYear, index + 1, 0).getDate()
                        readonly property int offset: Math.round((Date.UTC(slideRoot.shownYear, index, 1)
                            - Date.UTC(slideRoot.shownYear, 0, 1)) / 86400000)
                        readonly property bool hasBest: summaryLayout.bestCount > 0
                            && Number(slideRoot.field("bestMonth", 0)) === index + 1
                        // Centre of the busiest day's cell; the grid starts 4px under the month name.
                        readonly property int bestCell: firstWeekday + Number(slideRoot.field("bestDay", 1)) - 1
                        readonly property real gridTop: monthName.height + 4
                        readonly property real dotX: (bestCell % 7) * 13 + 5.5
                        readonly property real dotY: gridTop + Math.floor(bestCell / 7) * 13 + 5.5
                        // The label goes above the month name or below the month's last week,
                        // whichever is nearer to the day, and never closer to it than minLeader.
                        readonly property real minLeader: 14
                        readonly property real weeksBottom: gridTop + Math.ceil((firstWeekday + length) / 7) * 13 - 2
                        readonly property real belowTop: Math.max(weeksBottom + 2, dotY + minLeader)
                        readonly property bool labelBelow: belowTop - dotY < dotY + 1
                        implicitWidth: dayGrid.width
                        implicitHeight: gridTop + dayGrid.height
                        Text {
                            id: monthName
                            objectName: "monthName"
                            text: summaryLayout.monthNames[month.index]
                            color: Theme.recapTextMuted
                            font.pixelSize: 13
                            font.weight: Font.Bold
                        }
                        Grid {
                            id: dayGrid
                            y: month.gridTop
                            columns: 7
                            spacing: 2
                            Repeater {
                                model: 42
                                delegate: Rectangle {
                                    required property int index
                                    readonly property int day: index - month.firstWeekday  // 0-based
                                    readonly property bool inMonth: day >= 0 && day < month.length
                                    readonly property int count: inMonth && summaryLayout.days
                                        ? (Number(summaryLayout.days[month.offset + day]) || 0) : 0
                                    objectName: inMonth ? "calendarDay" : ""
                                    width: 11
                                    height: 11
                                    radius: 3
                                    color: inMonth ? summaryLayout.dayColor(count) : "transparent"
                                }
                            }
                        }
                        // Callout from the dot to the label. Going up, days under the month name turn
                        // right in the gap above the grid first.
                        Item {
                            visible: month.hasBest
                            readonly property real turnY: month.gridTop - 2
                            readonly property real lineX: month.labelBelow
                                ? month.dotX : Math.max(month.dotX, monthName.width + 6)
                            readonly property real topY: month.labelBelow ? month.dotY : bestLabel.y + bestLabel.height
                            Rectangle {
                                x: month.dotX - 0.5
                                y: parent.lineX > month.dotX ? parent.turnY : parent.topY
                                width: 1
                                height: month.dotY - y
                                visible: !month.labelBelow
                                color: Theme.recapText
                            }
                            Rectangle {
                                objectName: month.hasBest ? "bestDayTurn" : ""
                                visible: parent.lineX > month.dotX
                                x: month.dotX - 0.5
                                y: parent.turnY - 0.5
                                width: parent.lineX - month.dotX + 1
                                height: 1
                                color: Theme.recapText
                            }
                            Rectangle {
                                objectName: month.hasBest ? "bestDayRiser" : ""
                                x: parent.lineX - 0.5
                                y: parent.topY
                                width: 1
                                height: month.labelBelow ? month.belowTop - month.dotY
                                    : (parent.lineX > month.dotX ? parent.turnY : month.dotY) - parent.topY
                                color: Theme.recapText
                            }
                            Rectangle {
                                objectName: month.hasBest ? "bestDayDot" : ""
                                x: month.dotX - 2.5
                                y: month.dotY - 2.5
                                width: 5
                                height: 5
                                radius: 2.5
                                color: Theme.recapText
                            }
                        }
                        Text {
                            id: bestLabel
                            objectName: month.hasBest ? "bestDayLabel" : ""
                            visible: month.hasBest
                            x: Math.max(0, Math.min(month.width - width,
                                                    (month.labelBelow ? month.dotX
                                                        : Math.max(month.dotX, monthName.width + 6)) - width / 2))
                            y: month.labelBelow ? month.belowTop : -height - 1
                            text: qsTr("Best day")
                            color: Theme.recapText
                            font.pixelSize: 11
                            font.weight: Font.ExtraBold
                        }
                    }
                }
            }
            RowLayout {
                objectName: "calendarStats"
                Layout.topMargin: 22
                Layout.fillWidth: true
                spacing: 0
                Repeater {
                    model: 3
                    delegate: Column {
                        required property int index
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        spacing: 2
                        Text {
                            objectName: "calendarStatValue"
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: summaryLayout.stats[index].value
                            color: Theme.recapText
                            font.pixelSize: 24
                            font.weight: Font.Black
                        }
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.Wrap
                            text: summaryLayout.stats[index].label
                            color: Theme.recapCoverStatLabel
                            font.pixelSize: 13
                            font.weight: Font.Bold
                        }
                    }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }
}
