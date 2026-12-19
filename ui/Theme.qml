pragma Singleton
import QtQuick

QtObject {
    id: theme

    readonly property bool isDarkMode: (typeof themeHandler !== "undefined" && themeHandler) ? themeHandler.isDarkMode : false
    readonly property bool isDark: isDarkMode

    // Base UI
    property color bgWindow: isDarkMode ? "#1A1A1E" : "#F3F4F8"
    property color bgCard: isDarkMode ? "#2A2A2E" : "#FFFFFF"
    property color bgNav: isDarkMode ? "#222226" : "#FFFFFF"
    property color bgInput: isDarkMode ? "#333338" : "#F5F5F5"
    property color bgButton: isDarkMode ? "#3A3A40" : "#F0F0F0"
    property color bgCapsule: isDarkMode ? "#2E2E32" : "#F8F8F8"
    property color bgHover: isDarkMode ? "#454548" : "#E0E0E0"
    property color bgItemHover: isDarkMode ? "#333338" : "#FAFAFA"
    property color bgSelected: isDarkMode ? "#2A1A3A" : "#F8F0FF"
    property color gaugeTrackBg: isDarkMode ? "#252530" : "#E2E2E8"

    property color borderCard: isDarkMode ? "#3A3A3E" : "#E0E0E0"
    property color borderSubtle: isDarkMode ? "#333336" : "#EEEEEE"
    property color borderSep: isDarkMode ? "#2E2E32" : "#F0F0F0"
    property color borderDivider: isDarkMode ? "#3A3A3E" : "#DDDDDD"
    property color borderSelected: isDarkMode ? "#6040A0" : "#D0A0FF"

    property color textTitle: isDarkMode ? "#E8E8E8" : "#1A1A1A"
    property color textPrimary: isDarkMode ? "#D0D0D0" : "#333333"
    property color textSecondary: isDarkMode ? "#A0A0A0" : "#666666"
    property color textMuted: isDarkMode ? "#909090" : "#888888"
    property color textLight: isDarkMode ? "#808080" : "#999999"
    property color textFaint: isDarkMode ? "#707070" : "#AAAAAA"
    property color textDimmed: isDarkMode ? "#606060" : "#BBBBBB"
    property color textPotential: isDarkMode ? "#E0E0E0" : "#2A2A2A"
    property color textDisabled: isDarkMode ? "#666666" : "#999999"
    property color textPlaceholder: isDarkMode ? "#555555" : "#AAAAAA"
    property color listValue: isDarkMode ? "#B3A6C7" : "#7A6090"

    // Text rendered over the statistics detail header image.
    property color detailHeaderTitle: "#FFFFFF"
    // Back bar over the header image: the same in both themes.
    readonly property color backBarScrim: Qt.rgba(0.05, 0.05, 0.12, 0.45)
    readonly property color backBarText: "#B388FF"
    readonly property color backBarTextHover: "#D1B3FF"
    property color detailHeaderArtist: isDarkMode ? "#C8C8C8" : "#CCCCCC"
    property color detailHeaderPlayCount: isDarkMode ? "#D8D8D8" : "#CCCCCC"

    // Translucent action buttons on hero/header surfaces
    property color heroActionBg: isDarkMode ? alpha("#FFFFFF", 0.15) : alpha("#000000", 0.15)
    property color heroActionBgHover: isDarkMode ? alpha("#FFFFFF", 0.30) : alpha("#000000", 0.30)

    property color accent: isDarkMode ? "#B388FF" : "#6A0DAD"
    property color accentHover: isDarkMode ? "#D1B3FF" : "#9D70C9"

    // Recap December highlight surface (H1: soft winter frost tint + falling dot snow inside)
    property color recapFrostBgStart: isDarkMode ? "#2B2340" : "#F6F3FF"
    property color recapFrostBgEnd: isDarkMode ? "#222B3B" : "#EEF6FC"
    property color recapFrostBorder: isDarkMode ? "#695899" : "#C4B5E8"
    property color recapFrostSnow: isDarkMode ? "#FFFFFF" : "#8E9AD0"

    // Title-bar Recap capsule medal (M3: deep winter night in dark, twilight indigo-violet in light)
    property color recapMedalBg0: isDarkMode ? "#2A2046" : "#4B3580"
    property color recapMedalBgMid: isDarkMode ? "#1D1838" : "#312B68"
    property color recapMedalBgEnd: isDarkMode ? "#1B2A44" : "#25406B"
    property color recapMedalDawn: isDarkMode ? alpha("#7FD6E8", 0.45) : alpha("#8CDEF0", 0.52)
    property color recapMedalDawnClear: isDarkMode ? alpha("#7FD6E8", 0.0) : alpha("#8CDEF0", 0.0)
    property color recapMedalRimStart: "#FFFFFF"
    property color recapMedalRimEnd: isDarkMode ? "#9CC7EE" : "#A9D2F7"
    property color recapMedalShadow: isDarkMode ? alpha("#000000", 0.45) : alpha("#4B3580", 0.28)
    property color recapMedalYearText: "#C8E6FF"
    property color recapMedalLabelText: "#F5FAFF"

    // Recap slides: fixed "Twilight Aurora" palette (Recap_Spec section 4, BG2). Slides are
    // shared as images, so these do not follow the app theme.
    readonly property color recapBg0: "#392969"
    readonly property color recapBg38: "#241E4C"
    readonly property color recapBg70: "#1B2446"
    readonly property color recapBg100: "#183452"
    readonly property color recapVeilTop: alpha("#B388FF", 0.10)
    readonly property color recapVeilBottom: alpha("#6A0DAD", 0.10)
    readonly property color recapAuroraViolet0: alpha("#9C78FF", 0.34)
    readonly property color recapAuroraVioletMid: alpha("#7252D8", 0.11)
    readonly property color recapAuroraVioletClear: alpha("#7252D8", 0.0)
    readonly property color recapAuroraCyan0: alpha("#76D6EC", 0.38)
    readonly property color recapAuroraCyanMid: alpha("#489ED6", 0.12)
    readonly property color recapAuroraCyanClear: alpha("#489ED6", 0.0)
    readonly property color recapAuroraRibbonA: alpha("#A8D2F8", 0.10)
    readonly property color recapAuroraRibbonB: alpha("#B388FF", 0.11)
    // Recap cover (C1-B + C1-A period)
    readonly property color recapCoverKicker: "#C4DBFF"
    readonly property color recapCoverHalo0: alpha("#9CD6FF", 0.34)
    readonly property color recapCoverHaloMid: alpha("#B388FF", 0.12)
    readonly property color recapCoverHaloClear: alpha("#B388FF", 0.0)
    readonly property color recapCoverYearGlow: alpha("#7FD6E8", 0.24)
    readonly property color recapCoverYearGlowClear: alpha("#7FD6E8", 0.0)
    readonly property color recapCoverYearText: "#E6F4FF"
    readonly property color recapCoverDivider: alpha("#C8E6FF", 0.78)
    readonly property color recapCoverPillBg: alpha("#FFFFFF", 0.09)
    readonly property color recapCoverPillBorder: alpha("#C8E6FF", 0.24)
    readonly property color recapCoverPillText: "#D6ECFF"
    readonly property color recapCoverStatSep: alpha("#C8E6FF", 0.28)
    readonly property color recapCoverStatLabel: alpha("#D6ECFF", 0.60)
    readonly property color recapCoverPeriod: alpha("#C8E6FF", 0.54)
    readonly property color recapCoverIceTop: alpha("#E9F6FF", 0.85)
    readonly property color recapCoverIceMid: alpha("#9CC7EE", 0.38)
    readonly property color recapCoverIceClear: alpha("#9CC7EE", 0.0)
    readonly property color recapCoverIceRim: alpha("#DDF0FF", 0.85)
    // Recap footer small monochrome/frosted vector app glyph (T2)
    readonly property color recapFooterIconBg: alpha("#D2E8FF", 0.13)
    readonly property color recapFooterIconTopGlow: alpha("#DCF2FF", 0.22)
    readonly property color recapFooterIconTopGlowClear: alpha("#DCF2FF", 0.0)
    readonly property color recapFooterIconRim: alpha("#DEEEFF", 0.56)
    readonly property color recapFooterIconRing: alpha("#F4F8FF", 0.66)
    readonly property color recapFooterIconChev0: alpha("#D8ECFF", 0.46)
    readonly property color recapFooterIconChev1: alpha("#C4E0FF", 0.34)
    readonly property color recapFooterIconChev2: alpha("#B4D6FF", 0.24)
    // Full-bleed Recap window overlay controls (fixed over Winter Night slide)
    readonly property color recapProgressBg: alpha("#FFFFFF", 0.26)
    readonly property color recapProgressHover: alpha("#FFFFFF", 0.72)
    readonly property color recapProgressActive: "#D5B8FF"
    readonly property color recapOverlayScrim: alpha("#0E0A1C", 0.72)
    readonly property color recapOverlayText: alpha("#F4F2FF", 0.90)
    readonly property color recapSaveIdleIcon: alpha("#F4F2FF", 0.36)
    readonly property color recapSaveHoverIcon: alpha("#F4EEFF", 0.82)
    readonly property color recapSaveHoverBg: alpha("#B388FF", 0.24)
    readonly property color recapSaveHoverBorder: alpha("#D5B8FF", 0.46)
    readonly property color recapSaveActiveBg: alpha("#B388FF", 0.42)
    readonly property color recapSaveActiveBorder: alpha("#D5B8FF", 0.72)
    readonly property color recapCheckBorder: alpha("#D5B8FF", 0.72)
    readonly property color recapCheckFill: "#B388FF"
    readonly property color recapCheckGlyph: "#1A1033"
    readonly property color recapSongDimTop: alpha("#141026", 0.20)
    readonly property color recapSongDimBottom: alpha("#141026", 0.65)
    readonly property color recapText: "#F4EEFF"
    readonly property color recapTextMuted: alpha("#F4EEFF", 0.70)
    readonly property color recapTextFaint: alpha("#F4EEFF", 0.50)
    readonly property color recapTextStrong: alpha("#F4EEFF", 0.85)
    readonly property color recapYear: "#EDE3FF"
    readonly property color recapKicker: "#D1B3FF"
    readonly property color recapHero: "#E6D6FF"
    // Chart bars: a faint fill with an outline, so that the translucency reads as such.
    readonly property real recapBarFillAlpha: 0.28
    readonly property real recapBarLineAlpha: 0.85
    function recapBarFill(c) { return alpha(c, recapBarFillAlpha) }
    function recapBarLine(c) { return alpha(c, recapBarLineAlpha) }
    readonly property color recapBarPeakFill: alpha("#D1B3FF", 0.45)
    readonly property color recapBarPeakLine: alpha("#D1B3FF", 0.95)
    readonly property color recapBarNeutralFill: alpha("#FFFFFF", 0.10)
    readonly property color recapBarNeutralLine: alpha("#FFFFFF", 0.40)
    // Calendar days by update count, faint to strong.
    readonly property var recapCalendarLevels: [alpha("#D1B3FF", 0.28), alpha("#D1B3FF", 0.48),
                                                alpha("#D1B3FF", 0.70), alpha("#D1B3FF", 0.95)]
    readonly property color recapTileBg: alpha("#FFFFFF", 0.08)
    readonly property color recapTileBorder: alpha("#FFFFFF", 0.14)
    readonly property color recapBadgeBg: alpha("#D1B3FF", 0.18)
    readonly property color recapBadgeBorder: alpha("#D1B3FF", 0.40)
    readonly property color recapJacketFallback: "#3E3CA8"
    readonly property color recapJacketShadow: alpha("#000000", 0.45)
    readonly property color recapSnow: "#F0E8FF"
    // Difficulty colours on the dark slide (the dark-theme values, fixed).
    readonly property color recapDiffPst: "#40B8F0"
    readonly property color recapDiffPrs: "#70D870"
    readonly property color recapDiffFtr: "#B888FF"
    readonly property color recapDiffByd: "#F06060"
    readonly property color recapDiffEtr: "#A0A0A0"
    readonly property color recapDiffIns: "#8F8BFF"
    readonly property color recapBarTrack: alpha("#FFFFFF", 0.08)
    readonly property color recapPackHeroBg: alpha("#D1B3FF", 0.13)
    readonly property color recapPackHeroBorder: alpha("#D1B3FF", 0.34)
    readonly property color recapRankBadgeBg: alpha("#FFFFFF", 0.12)
    // Level-range color stops (aligned with StatisticsFilterPopup Level Range).
    readonly property color recapLevelPst: "#00A0E9"
    readonly property color recapLevelPrs: "#50C050"
    readonly property color recapLevelPrsDark: "#409A40"
    readonly property color recapLevelFtrLight: "#B888FF"
    readonly property color recapLevelFtr: "#A060FF"
    readonly property color recapLevelByd: "#E04040"
    function recapDiffColor(diff) {
        var d = Number(diff)
        if (d === 0) return recapDiffPst
        if (d === 1) return recapDiffPrs
        if (d === 2) return recapDiffFtr
        if (d === 3) return recapDiffByd
        if (d === 4) return recapDiffEtr
        return recapTextFaint
    }
    function recapLevelColor(levelVal) {
        var s = String(levelVal || "").trim()
        if (!s) return recapTextFaint
        var plus = s.indexOf("+") >= 0
        var n = parseFloat(s.replace("+", ""))
        if (!isFinite(n)) return recapTextFaint
        var lv = n + (plus ? 0.5 : 0.0)
        if (lv <= 1) return recapLevelPst
        if (lv <= 5) return mixColor(recapLevelPst, recapLevelPrs, (lv - 1) / 4)
        if (lv <= 7) return mixColor(recapLevelPrs, recapLevelPrsDark, (lv - 5) / 2)
        if (lv <= 8) return mixColor(recapLevelPrsDark, recapLevelFtrLight, lv - 7)
        if (lv <= 10) return mixColor(recapLevelFtrLight, recapLevelFtr, (lv - 8) / 2)
        if (lv <= 12) return mixColor(recapLevelFtr, recapLevelByd, (lv - 10) / 2)
        return recapLevelByd
    }
    function recapPackAccent(hexColor) {
        if (!hexColor) return recapKicker
        try {
            var hsl = _hsl(hexColor)
            if (hsl.s < 0.08) return Qt.hsla(0, 0, Math.max(0.72, hsl.l), 1.0)
            return Qt.hsla(hsl.h, Math.min(Math.max(hsl.s, 0.48), 0.78), Math.max(0.68, Math.min(0.82, hsl.l)), 1.0)
        } catch (e) {
            return recapKicker
        }
    }

    // Device pixel ratio of the main window's screen, set by main.qml; read by UiIcon.
    property real screenDpr: 1

    // Text vertical centering on cap height (see capCenterY).
    property FontMetrics _capFontMetrics: FontMetrics {}
    property var _capRiseCache: ({})

    // y for a text item that puts its cap-height center (not its ascent+descent line box center) at
    // the middle of a box of boxHeight. Fonts sit differently in their line box (Segoe UI rides low,
    // SF Pro is balanced), so a hand-tuned offset only fits one OS. Bind it to `y` rather than using
    // anchors.centerIn/verticalCenter + offset: anchor centering (alignWhenCentered) rounds even-height
    // items 0.5px down, which hit Windows (9px Segoe UI is 12 tall) but not macOS (11 tall).
    // Uses the font's design cap height (tightBoundingRect is padded ~0.3px on Windows) from one
    // shared, cached FontMetrics instead of per-item metrics objects, since Grid cards are created in bulk.
    // Pack name for display. "Uncategorized" is a data key (songs without pack info); only its label is translated.
    function packDisplayName(name) {
        return name === "Uncategorized" ? qsTr("Uncategorized") : (name || "")
    }

    function capCenterY(textItem, boxHeight) {
        return capCenterYFor(textItem.font, textItem.baselineOffset, boxHeight)
    }

    // Same, for an item that is not a single Text (e.g. a Row of Texts sharing one font):
    // pass that font and the baseline offset inside the item (a Row of Texts: the font's ascent).
    function capCenterYFor(font, baselineOffset, boxHeight) {
        var key = font.family + "|" + font.pixelSize + "|" + font.pointSize + "|" + font.weight + "|" + font.italic
        var rise = _capRiseCache[key]
        if (rise === undefined) {
            _capFontMetrics.font = font
            rise = _capFontMetrics.capitalHeight / 2
            _capRiseCache[key] = rise
        }
        return boxHeight / 2 - baselineOffset + rise
    }

    // Consultant Sheet flag icons (UiIcon flag_*; same in light and dark)
    readonly property color flagTrap: "#E5322D"
    readonly property color flagTrapGlyph: "#FFFFFF"
    readonly property color flagIndividual: "#F5C400"
    readonly property color flagIndividualGlyph: "#1A1A1A"
    readonly property color flagHardBpm: "#3B82F6"
    readonly property color flagHardBpmGlyph: "#FFFFFF"

    // Favorites
    readonly property color favoriteActive: "#FF5A79"
    readonly property color favoriteInactive: textMuted
    readonly property color favoriteHoverBg: isDarkMode ? "#33FF5A79" : "#1AFF5A79"
    readonly property color favoriteBadgeBg: isDarkMode ? "#26FF5A79" : "#14FF5A79"

    // Settings Specific
    property color divider: isDarkMode ? "#333336" : "#EEEEEE"
    property color settingsTextTitle: isDarkMode ? "#E0E0E0" : "#333333"
    property color settingsTextMuted: isDarkMode ? "#909090" : "#757575"
    property color themeSelectorClear: "#00FFFFFF"
    property color themeSelectorTrack: isDarkMode ? "#242429" : "#E8E9EE"
    property color themeSelectorSelected: isDarkMode ? "#3A3346" : "#FFFFFF"
    property color themeSelectorHover: isDarkMode ? "#11FFFFFF" : "#7AFFFFFF"
    property color themeSelectorText: isDarkMode ? "#9999A2" : "#74747B"
    property color themeSelectorTextSelected: isDarkMode ? "#D1B3FF" : "#6A0DAD"
    
    // Account Connections
    property color arcaeaBg: isDarkMode ? "#2A1A30" : "#F3E5F5"
    property color arcaeaTitle: isDarkMode ? "#CE93D8" : "#6A0DAD"
    property color arcaeaBgOff: isDarkMode ? "#2A2A2E" : "#F0F0F0"
    property color googleBg: isDarkMode ? "#1A2A1E" : "#E8F5E9"
    property color googleTitle: isDarkMode ? "#81C784" : "#2E7D32"
    property color googleBgOff: isDarkMode ? "#2A2A2E" : "#F0F0F0"
    property color titleOff: isDarkMode ? "#A0A0A0" : "#424242"
    property color statusOff: isDarkMode ? "#EF9A9A" : "#E53935"
    
    // Sheet Badges
    property color sheetBadgeBg: isDarkMode ? "#1A2A1E" : "#E8F5E9"
    property color sheetBadgeText: isDarkMode ? "#81C784" : "#2E7D32"
    property color arcaeaBadgeBg: isDarkMode ? "#1A2535" : "#E3F2FD"
    property color arcaeaBadgeText: isDarkMode ? "#64B5F6" : "#1565C0"
    
    // Buttons
    property color btnOpenBg: isDarkMode ? "#1A2A18" : "#F1F8E9"
    property color btnOpenBorder: isDarkMode ? "#558B2F" : "#C5E1A5"
    property color btnOpenText: isDarkMode ? "#A5D6A7" : "#33691E"
    property color btnChangeBg: isDarkMode ? "#333338" : "#F5F5F5"
    property color btnSendBg: isDarkMode ? "#C29EFF" : "#673AB7"
    property color btnSendPressed: isDarkMode ? "#673AB7" : "#5E35B1"
    property color btnDisabled: isDarkMode ? "#555555" : "#B0BEC5"

    // Song DB
    property color dbCardBg: isDarkMode ? "#1A2535" : "#E3F2FD"
    property color dbCardBorder: isDarkMode ? "#1E5580" : "#90CAF9"
    property color dbTitle: isDarkMode ? "#64B5F6" : "#1976D2"
    property color dbBtnBg: isDarkMode ? "#64B5F6" : "#64B5F6"
    
    // Browser
    property color browserBg: isDarkMode ? "#1A2A1E" : "#E8F5E9"
    property color browserBorder: isDarkMode ? "#2E7D32" : "#A5D6A7"
    property color browserTitle: isDarkMode ? "#81C784" : "#2E7D32"
    property color browserDesc: isDarkMode ? "#66BB6A" : "#4CAF50"
    property color browserBtnBg: isDarkMode ? "#FF9800" : "#FF9800"
    
    // Toggle
    property color toggleOn: isDarkMode ? "#B388FF" : "#6A0DAD"
    property color toggleOff: isDarkMode ? "#3A3A3E" : "#E0E0E0"
    property color toggleBorderOff: isDarkMode ? "#555555" : "#CCCCCC"

    // Difficulty Colors
    property color diffPst: isDarkMode ? "#40B8F0" : "#00A0E9"
    property color diffPrs: isDarkMode ? "#70D870" : "#50C050"
    property color diffFtr: isDarkMode ? "#B888FF" : "#A060FF"
    property color diffEtr: isDarkMode ? "#A0A0A0" : "#808080"
    property color diffByd: isDarkMode ? "#F06060" : "#E04040"
    property color diffIns: isDarkMode ? "#7470FF" : "#3E3CA8"

    // Score / Potential Colors
    property color scoreFar: isDarkMode ? "#E8B020" : "#E0A000"
    property color scoreLost: isDarkMode ? "#F06060" : "#E04040"

    // Clear range node colors (preserve the pre-dark semantic palette).
    property color clearLost: "#80354A"
    property color clearEasy: isDarkMode ? "#70D870" : "#50C050"
    property color clearComplete: "#A18FA7"
    property color clearHard: "#C2185B"
    property color clearFullRecall: "#F48FB1"
    property color clearPureMemory: "#4AA8A8"

    // Grid Mode Score Bar Palette
    property color gridScoreBarBgPm: isDarkMode ? "#1E8E85" : "#2DD4BF"
    property color gridScoreBarTextPm: isDarkMode ? "#FFFFFF" : "#06201D"
    property color gridScoreBarBgFr: isDarkMode ? "#C4457A" : "#EF93BE"
    property color gridScoreBarTextFr: isDarkMode ? "#FFFFFF" : "#1A1A1A"
    property color gridScoreBarBgClear: isDarkMode ? "#8A58B8" : "#CFB2F8"
    property color gridScoreBarTextClear: isDarkMode ? "#FFFFFF" : "#1E0A38"
    property color gridScoreBarStripeFr: isDarkMode ? "#FF70A6" : "#E63976"
    property color gridScoreBarBgMuted: isDarkMode ? "#383842" : "#E4E4EC"
    property color gridScoreBarTextMuted: isDarkMode ? "#C4C4CE" : "#4A4A56"
    property color gridScoreTextLost: isDarkMode ? "#FF7A7A" : "#C62828"

    // Grid Mode Grade Bar Palette
    property color gridGradeBarBgPm: isDarkMode ? "#21857F" : "#2DBDB5"
    property color gridGradeBarTextPm: isDarkMode ? "#F0FFFE" : "#063B3A"
    property color gridGradeBarBgExp: isDarkMode ? "#3D5BD0" : "#93ABF2"
    property color gridGradeBarTextExp: isDarkMode ? "#FFFFFF" : "#0A1858"
    property color gridGradeBarBgEx: isDarkMode ? "#253A86" : "#C9D4F8"
    property color gridGradeBarTextEx: isDarkMode ? "#D3DBFF" : "#26377C"
    property color gridGradeBarBgAa: isDarkMode ? "#482E57" : "#E5D2ED"
    property color gridGradeBarTextAa: isDarkMode ? "#F2E2FF" : "#3C1150"
    property color gridGradeBarBgB: gridScoreBarBgMuted
    property color gridGradeBarTextB: isDarkMode ? "#FF8A80" : "#B42318"
    property color gridGradeBarBgNone: gridScoreBarBgMuted
    property color gridGradeBarTextNone: gridScoreBarTextMuted

    // Grid Mode Group Dashboard Palette (tinted FR/PM and CLR capsules)
    property color gridDashFrTint: isDarkMode ? "#24F48FB1" : "#29F48FB1"
    property color gridDashFrEdge: isDarkMode ? "#66F48FB1" : "#59D64880"
    property color gridDashFrInk: isDarkMode ? "#F8A8C8" : "#A3245C"
    property color gridDashClrTint: isDarkMode ? "#24B388FF" : "#21A06EF0"
    property color gridDashClrEdge: isDarkMode ? "#66B388FF" : "#4D7846C8"
    property color gridDashClrInk: isDarkMode ? "#C9A8FF" : "#5B2A9A"
    // Pack-Grid: band of an unselected pack item (selected items use packHeroBg(packColor))
    property color gridPackBandIdleBg: isDarkMode ? "#323236" : "#F4F4F6"

    // Dropdown Palette
    property color dropdownFieldBg: isDarkMode ? "#3A3A40" : "#F0F0F0"
    property color dropdownFieldBgHover: isDarkMode ? "#45454C" : "#E8E8EC"
    property color dropdownFieldBorder: isDarkMode ? "#4A4A50" : "#DDDDDD"
    property color dropdownFieldBorderOpen: isDarkMode ? "#99B388FF" : "#8C6A0DAD"
    property color dropdownText: isDarkMode ? "#E0E0E0" : "#333333"
    property color dropdownChevron: isDarkMode ? "#A0A0A0" : "#767676"
    property color dropdownPopupBg: isDarkMode ? "#2E2E33" : "#FFFFFF"
    property color dropdownPopupBorder: isDarkMode ? "#45454C" : "#E0E0E0"
    property color dropdownShadow: isDarkMode ? "#73000000" : "#1F000000"
    property color dropdownItemHoverBg: isDarkMode ? "#3A3A42" : "#F2F2F5"
    property color dropdownItemSelectedBg: isDarkMode ? "#3A2A55" : "#F3E8FD"
    property color dropdownItemSelectedText: isDarkMode ? "#C9A8FF" : "#6A0DAD"

    // Grid Mode Score Bar Reference Palette — V3 (Cool Periwinkle, preserved for future reference)
    property color gridScoreBarBgClearRefV3: isDarkMode ? "#6E60A8" : "#CCC4F4"
    property color gridScoreBarTextClearRefV3: isDarkMode ? "#F5F3FF" : "#181236"
    property color gridScoreBarStripeFrRefV3: isDarkMode ? "#F472B6" : "#EC4899"
    
    // Ranks
    property color rankGold: isDarkMode ? "#D4B040" : "#C5A028"
    property color rankSilver: isDarkMode ? "#A0A0A0" : "#7A7A7A"
    property color rankBronze: isDarkMode ? "#C06838" : "#A0522D"
    property color rankPurple: isDarkMode ? "#B070E0" : "#984AD0"
    property color bestPotentialMark: isDarkMode ? "#B8B0D0" : "#6A6A8A"
    property color bestPotential10Mark: isDarkMode ? "#FFE082" : "#A07800"

    // Score rank colors (PM, EX+, EX, AA, A, B, C, D, -)
    property color scoreRankPm: isDarkMode ? "#55D6D6" : "#00AAAA"
    property color scoreRankExPlus: isDarkMode ? "#48B2E8" : "#2B88C4"
    property color scoreRankEx: isDarkMode ? "#5C7CFA" : "#4364D8"
    property color scoreRankAa: isDarkMode ? "#C060D8" : "#9642B0"
    property color scoreRankA: isDarkMode ? "#C655BA" : "#9C389E"
    property color scoreRankB: isDarkMode ? "#DF3C36" : "#BF2626"
    property color scoreRankC: isDarkMode ? "#D83232" : "#B82020"
    property color scoreRankD: isDarkMode ? "#A81818" : "#881010"
    property color scoreRankNone: isDarkMode ? "#60808088" : "#60888890"

    // Potential grade colors
    property color potentialTripleStar: isDarkMode ? "#F48FB1" : "#D14A6B"
    property color potentialDoubleStar: isDarkMode ? "#F06292" : "#C12955"
    property color potentialStar: isDarkMode ? "#EF6C75" : "#C62828"
    property color potentialRed: isDarkMode ? "#EF6C75" : "#C62828"
    property color potentialPurple: isDarkMode ? "#CE93D8" : "#8E24AA"
    property color potentialPurpleLow: isDarkMode ? "#BA68C8" : "#AB47BC"
    property color potentialGreen: isDarkMode ? "#81C784" : "#4CAF50"
    property color potentialBlue: isDarkMode ? "#4FC3F7" : "#29B6F6"

    // Diamonds
    property color diamondBg1: isDarkMode ? "#A09040" : "#c2a955"
    property color diamondBorder1: isDarkMode ? "#B8960B" : "#B8860B"
    property color diamondBg2: isDarkMode ? "#7A7D80" : "#8c8f93"
    property color diamondBorder2: isDarkMode ? "#909090" : "#636363"
    property color diamondBg3: isDarkMode ? "#9A5A3A" : "#b16a48"
    property color diamondBorder3: isDarkMode ? "#A06030" : "#8B4513"
    
    // Dots
    property color dotClosed: isDarkMode ? "#FF6B6B" : "#FF6B6B"
    // Title-bar update notice: opaque, so the bell's dot can cut a gap in the same color.
    property color noticeBg: mixColor(bgCard, accent, isDarkMode ? 0.18 : 0.10)
    property color noticeDot: isDarkMode ? "#FFB74D" : "#F57C00"
    property color dotAnalyzing: isDarkMode ? "#FFB74D" : "#FFB74D"
    property color dotReady: isDarkMode ? "#00FF00" : "#00FF00"
    property color dotInactive: isDarkMode ? "#555555" : "#CCCCCC"
    
    // Diff Cards BG
    property color dcBgPst: isDarkMode ? "#2C3641" : "#F5FCFF"
    property color dcBgPrs: isDarkMode ? "#2C3B2C" : "#F0FFF0"
    property color dcBgFtr: isDarkMode ? "#362C41" : "#F8F0FF"
    property color dcBgByd: isDarkMode ? "#3B2C2C" : "#FFF5F5"
    property color dcBgEtr: isDarkMode ? "#343236" : "#F5F0F5"
    property color dcBgIns: isDarkMode ? "#2B2A3E" : "#F4F4FD"
    property color dcBgPstSelected: isDarkMode ? "#315164" : "#E3F6FF"
    property color dcBgPrsSelected: isDarkMode ? "#315535" : "#E2F7E2"
    property color dcBgFtrSelected: isDarkMode ? "#503464" : "#F0E3FF"
    property color dcBgBydSelected: isDarkMode ? "#5F3333" : "#FFE3E3"
    property color dcBgEtrSelected: isDarkMode ? "#49404B" : "#EEE5EE"
    property color dcBgInsSelected: isDarkMode ? "#3A3860" : "#E4E3FA"

    // Badges / Misc
    property color badgeBpm: isDarkMode ? "#B388FF" : "#6A0DAD"
    property color badgeLen: isDarkMode ? "#5AA0E8" : "#4A90E2"

    // Detail Header Glass Pill Chips
    property color badgePackBg: isDarkMode ? "#2E243D" : "#F5EDFC"
    property color badgePackBorder: isDarkMode ? "#5A447A" : "#D8B4FE"
    property color badgePackText: isDarkMode ? "#D8B4FE" : "#7E22CE"
    property color packChipTextErrorFallback: "#1A1A20"

    property color badgeVerBg: isDarkMode ? "#1B332B" : "#ECFDF5"
    property color badgeVerBorder: isDarkMode ? "#2F6B55" : "#A7F3D0"
    property color badgeVerText: isDarkMode ? "#6EE7B7" : "#065F46"

    property color badgeBpmBg: isDarkMode ? "#242542" : "#EEF2FF"
    property color badgeBpmBorder: isDarkMode ? "#484A80" : "#C7D2FE"
    property color badgeBpmText: isDarkMode ? "#A5B4FC" : "#3730A3"

    property color badgeLenBg: isDarkMode ? "#1C2E3D" : "#F0F9FF"
    property color badgeLenBorder: isDarkMode ? "#345C7A" : "#BAE6FD"
    property color badgeLenText: isDarkMode ? "#7DD3FC" : "#075985"

    property color badgePillSep: isDarkMode ? "#444450" : "#B0B4C0"
    // Preserve the distinct legacy colors for the PM score-tier markers.
    property color frameHighlight: "#5AB8E0"
    property color maxHighlight: "#85D5F5"
    property color bannerFallback: isDarkMode ? "#1A0A28" : "#2A1040"
    property color scrollbar: isDarkMode ? "#7060A0" : "#B090D0"
    property color logBoxBg: isDarkMode ? "#2E2E32" : "#F8F8F8"
    property color logBoxBorder: isDarkMode ? "#333336" : "#EEEEEE"
    property color statusSeparator: isDarkMode ? "#444444" : "#DDDDDD"
    property color gearHoverBg: isDarkMode ? "#3A3A40" : "#E0E0E0"
    property color potentialStarColor: isDarkMode ? "#E05050" : "#C83232"
    property color placeholderBg: isDarkMode ? "#333338" : "#F0F0F0"
    property color placeholderBorder: isDarkMode ? "#3A3A3E" : "#E0E0E0"
    property color thumbPlaceholder: isDarkMode ? "#3A3A40" : "#EEEEEE"

    // Filtered diff cards retain their difficulty tint while clearly reading as disabled.
    // The light palette matches the pre-dark-mode presentation exactly.
    property color dcBgPstFiltered: isDarkMode ? "#29323D" : "#F8FAFA"
    property color dcBgPrsFiltered: isDarkMode ? "#293629" : "#F8FAF8"
    property color dcBgFtrFiltered: isDarkMode ? "#332A3D" : "#FAF8FC"
    property color dcBgBydFiltered: isDarkMode ? "#382A2A" : "#FAF8F8"
    property color dcBgEtrFiltered: isDarkMode ? "#302D33" : "#F8F8F8"
    property color dcBgInsFiltered: isDarkMode ? "#2A2B3D" : "#F8F8FC"
    property color dcBorderPstFiltered: isDarkMode ? "#4D6074" : "#50A0C5"
    property color dcBorderPrsFiltered: isDarkMode ? "#4F6B52" : "#78B078"
    property color dcBorderFtrFiltered: isDarkMode ? "#675274" : "#A080D0"
    property color dcBorderBydFiltered: isDarkMode ? "#755154" : "#C07070"
    property color dcBorderEtrFiltered: isDarkMode ? "#5F5967" : "#909090"
    property color dcBorderInsFiltered: isDarkMode ? "#58558A" : "#7B77C2"
    property color filteredCardStripe: isDarkMode ? "#B6A8C9" : "#000000"
    property real filteredCardStripeOpacity: isDarkMode ? 0.14 : 0.03
    property real filteredCardContentOpacity: isDarkMode ? 0.60 : 0.72

    function getDiffColor(diff) {
        var d = String(diff).toLowerCase();
        if (d === "pst" || d === "past" || d === "0") return diffPst;
        if (d === "prs" || d === "present" || d === "1") return diffPrs;
        if (d === "ftr" || d === "future" || d === "2") return diffFtr;
        if (d === "byd" || d === "beyond" || d === "3") return diffByd;
        if (d === "etr" || d === "eternal" || d === "4") return diffEtr;
        if (d === "ins" || d === "inscribed" || d === "???") return diffIns;
        return textMuted;
    }

    function getDiffCardBackground(diff, isSelected, isFiltered) {
        var d = String(diff).toLowerCase();
        if (isFiltered) {
            if (d === "pst" || d === "past" || d === "0") return dcBgPstFiltered;
            if (d === "prs" || d === "present" || d === "1") return dcBgPrsFiltered;
            if (d === "ftr" || d === "future" || d === "2") return dcBgFtrFiltered;
            if (d === "byd" || d === "beyond" || d === "3") return dcBgBydFiltered;
            if (d === "etr" || d === "eternal" || d === "4") return dcBgEtrFiltered;
            if (d === "ins" || d === "inscribed" || d === "???") return dcBgInsFiltered;
            return bgCard;
        }

        if (d === "pst" || d === "past" || d === "0") return isSelected ? dcBgPstSelected : dcBgPst;
        if (d === "prs" || d === "present" || d === "1") return isSelected ? dcBgPrsSelected : dcBgPrs;
        if (d === "ftr" || d === "future" || d === "2") return isSelected ? dcBgFtrSelected : dcBgFtr;
        if (d === "byd" || d === "beyond" || d === "3") return isSelected ? dcBgBydSelected : dcBgByd;
        if (d === "etr" || d === "eternal" || d === "4") return isSelected ? dcBgEtrSelected : dcBgEtr;
        if (d === "ins" || d === "inscribed" || d === "???") return isSelected ? dcBgInsSelected : dcBgIns;
        return bgCard;
    }

    function getFilteredDiffCardBorder(diff) {
        var d = String(diff).toLowerCase();
        if (d === "pst" || d === "past" || d === "0") return dcBorderPstFiltered;
        if (d === "prs" || d === "present" || d === "1") return dcBorderPrsFiltered;
        if (d === "ftr" || d === "future" || d === "2") return dcBorderFtrFiltered;
        if (d === "byd" || d === "beyond" || d === "3") return dcBorderBydFiltered;
        if (d === "etr" || d === "eternal" || d === "4") return dcBorderEtrFiltered;
        if (d === "ins" || d === "inscribed" || d === "???") return dcBorderInsFiltered;
        return borderDivider;
    }
    
    function getRankColor(rank) {
        var r = String(rank || "").toLowerCase();
        if (r === "pm") return scoreRankPm;
        if (r === "ex+") return scoreRankExPlus;
        if (r === "ex") return scoreRankEx;
        if (r === "aa") return scoreRankAa;
        if (r === "a") return scoreRankA;
        if (r === "b") return scoreRankB;
        if (r === "c") return scoreRankC;
        if (r === "d") return scoreRankD;
        if (r === "-" || r === "none") return scoreRankNone;
        return textSecondary;
    }

    function getPotentialRankColor(rank) {
        var n = Number(rank);
        if (!isFinite(n) || n <= 0) return textSecondary;
        if (n === 1) return rankGold;
        if (n === 2) return rankSilver;
        if (n === 3) return rankBronze;
        return rankPurple;
    }

    function getPotentialColor(rating) {
        if (rating === undefined || rating === null || isNaN(Number(rating))) return textMuted;
        var p = Number(rating);
        if (p >= 13000) return potentialTripleStar;
        if (p >= 12500) return potentialDoubleStar;
        if (p >= 12000) return potentialStar;
        if (p >= 11000) return potentialRed;
        if (p >= 10000) return potentialPurple;
        if (p >= 7000) return potentialPurpleLow;
        if (p >= 3000) return potentialGreen;
        return potentialBlue;
    }
    

    // Additional alpha masks and shadows
    property color mask10: isDarkMode ? "#1A1A1A1E" : "#1AFFFFFF"
    property color mask20: isDarkMode ? "#331A1A1E" : "#33FFFFFF"
    property color mask35: isDarkMode ? "#591A1A1E" : "#59FFFFFF"
    property color mask40: isDarkMode ? "#661A1A1E" : "#66FFFFFF"
    property color mask50: isDarkMode ? "#801A1A1E" : "#80FFFFFF"
    property color mask65: isDarkMode ? "#A61A1A1E" : "#A6FFFFFF"
    property color mask70: isDarkMode ? "#B31A1A1E" : "#B3FFFFFF"
    property color mask80: isDarkMode ? "#CC1A1A1E" : "#CCFFFFFF"
    property color mask88: isDarkMode ? "#E01A1A1E" : "#E0FFFFFF"
    property color mask90: isDarkMode ? "#E61A1A1E" : "#E6FFFFFF"
    property color mask92: isDarkMode ? "#EB1A1A1E" : "#EBFFFFFF"
    property color mask94: isDarkMode ? "#F01A1A1E" : "#F0FFFFFF"
    property color mask96: isDarkMode ? "#F51A1A1E" : "#F5FFFFFF"
    property color mask98: isDarkMode ? "#FA1A1A1E" : "#FAFFFFFF"
    property color mask100: isDarkMode ? "#FF1A1A1E" : "#FFFFFFFF"
    
    property color shadowLight: isDarkMode ? "#80000000" : "#40000000"
    property color shadowNormal: isDarkMode ? "#C0000000" : "#80000000"
    
    property color overlay: isDarkMode ? "#C0000000" : "#80000000"
    property color overlayDark: isDarkMode ? "#E0000000" : "#E0333333"
    property color overlayDarker: isDarkMode ? "#E6000000" : "#E6222222"
    property color overlayLight: isDarkMode ? "#D01A1A1E" : "#D0FFFFFF"
    property color overlayText: isDarkMode ? textTitle : bgCard
    
    property color dbBtnBgDown: isDarkMode ? "#1E88E5" : "#42A5F5"
    property color browserBtnBgDown: isDarkMode ? "#F57C00" : "#43A047"
    property color hoverOverlay: isDarkMode ? "#1AFFFFFF" : "#EFEFEF"
    
    property color borderOverlay: isDarkMode ? "#331A1A1E" : "#33FFFFFF"

    function getGridScoreBarBg(clearType, isMax) {
        var ct = Number(clearType || 0);
        if (isMax || ct === 6) return gridScoreBarBgPm;
        if (ct === 5) return gridScoreBarBgFr;
        if (ct >= 2 && ct <= 4) return gridScoreBarBgClear;
        return gridScoreBarBgMuted;
    }

    function getGridScoreBarText(clearType, isMax) {
        var ct = Number(clearType || 0);
        if (isMax || ct === 6) return gridScoreBarTextPm;
        if (ct === 5) return gridScoreBarTextFr;
        if (ct >= 2 && ct <= 4) return gridScoreBarTextClear;
        if (ct === 1) return gridScoreTextLost;
        return gridScoreBarTextMuted;
    }

    function getGridGradeBarBg(key) {
        var k = String(key || "").toLowerCase();
        if (k === "pm") return gridGradeBarBgPm;
        if (k === "exp" || k === "ex+" || k === "ex_plus") return gridGradeBarBgExp;
        if (k === "ex") return gridGradeBarBgEx;
        if (k === "aa" || k === "a") return gridGradeBarBgAa;
        if (k === "b" || k === "c" || k === "d" || k === "under_aa") return gridGradeBarBgB;
        return gridGradeBarBgNone;
    }

    function getGridGradeBarText(key) {
        var k = String(key || "").toLowerCase();
        if (k === "pm") return gridGradeBarTextPm;
        if (k === "exp" || k === "ex+" || k === "ex_plus") return gridGradeBarTextExp;
        if (k === "ex") return gridGradeBarTextEx;
        if (k === "aa" || k === "a") return gridGradeBarTextAa;
        if (k === "b" || k === "c" || k === "d" || k === "under_aa") return gridGradeBarTextB;
        return gridGradeBarTextNone;
    }

    function getGridGradeBarWeight(key) {
        var k = String(key || "").toLowerCase();
        if (k === "exp" || k === "ex+" || k === "ex_plus") return Font.ExtraBold;
        return Font.Bold;
    }

    function _hsl(hexColor) {
        var c = Qt.color(hexColor)
        var r = c.r, g = c.g, b = c.b
        var max = Math.max(r, g, b), min = Math.min(r, g, b)
        var h = 0, s = 0, l = (max + min) / 2
        if (max !== min) {
            var d = max - min
            s = l > 0.5 ? d / (2 - max - min) : d / (max + min)
            switch (max) {
                case r: h = (g - b) / d + (g < b ? 6 : 0); break
                case g: h = (b - r) / d + 2; break
                case b: h = (r - g) / d + 4; break
            }
            h /= 6
        }
        return { h: h, s: s, l: l }
    }

    function getPastelColor(hexColor, isDark, fallbackColor) {
        var fb = fallbackColor !== undefined ? fallbackColor : badgePackText
        if (!hexColor) return fb
        try {
            var hsl = _hsl(hexColor)
            var h = hsl.h, s = hsl.s
            var targetL = 0.88
            if (s < 0.08) return Qt.hsla(0, 0, targetL, 1.0)
            var targetS = Math.min(Math.max(s, 0.40), 0.65)
            return Qt.hsla(h, targetS, targetL, 1.0)
        } catch (e) {
            return fb
        }
    }

    function getDarkPastelColor(hexColor, emptyFallback, errorFallback) {
        var eFb = emptyFallback !== undefined ? emptyFallback : badgePackText
        var errFb = errorFallback !== undefined ? errorFallback : eFb
        if (!hexColor) return eFb
        try {
            var hsl = _hsl(hexColor)
            var h = hsl.h, s = hsl.s
            var targetL = 0.18
            if (s < 0.08) return Qt.hsla(0, 0, targetL, 1.0)
            var targetS = Math.min(Math.max(s, 0.40), 0.65)
            return Qt.hsla(h, targetS, targetL, 1.0)
        } catch (e) {
            return errFb
        }
    }

    function getDarkModePackBgColor(hexColor) {
        if (!hexColor) return alpha(badgePackBg, 0.90)
        try {
            var hsl = _hsl(hexColor)
            var h = hsl.h, s = hsl.s
            var targetL = 0.18
            var targetS = Math.min(s * 0.65, 0.45)
            var baseColor = (s < 0.08) ? Qt.hsla(0, 0, targetL, 1.0) : Qt.hsla(h, targetS, targetL, 1.0)
            return alpha(baseColor, 0.90)
        } catch (e) {
            return alpha(badgePackBg, 0.90)
        }
    }

    function getLightModePackBgColor(hexColor, containsMouse, minL, whiteMix, sScale, maxS, baseAlpha, hoverAlpha, fallbackToken) {
        var fbBase = fallbackToken !== undefined ? fallbackToken : badgePackBg
        var aBase = baseAlpha !== undefined ? baseAlpha : 0.90
        var aHover = hoverAlpha !== undefined ? hoverAlpha : aBase
        var alphaVal = containsMouse ? aHover : aBase
        if (!hexColor) return alpha(fbBase, alphaVal)
        try {
            var hsl = _hsl(hexColor)
            var h = hsl.h, s = hsl.s, l = hsl.l
            var wMix = whiteMix !== undefined ? whiteMix : 0.45
            var lMin = minL !== undefined ? minL : 0.86
            var sFactor = sScale !== undefined ? sScale : 0.65
            var sMax = maxS !== undefined ? maxS : 0.32
            var targetL = Math.max(l + (1.0 - l) * wMix, lMin)
            var targetS = Math.min(s * sFactor, sMax)
            var brightColor = (s < 0.08) ? Qt.hsla(0, 0, targetL, 1.0) : Qt.hsla(h, targetS, targetL, 1.0)
            return alpha(brightColor, alphaVal)
        } catch (e) {
            return (hoverAlpha !== undefined) ? alpha(hexColor, alphaVal) : alpha(fbBase, alphaVal)
        }
    }

    function packChipBg(hexColor, isDark, hovered) {
        var dark = (isDark !== undefined) ? Boolean(isDark) : isDarkMode
        if (hovered !== undefined) {
            if (!hexColor) return hovered ? alpha(badgePackBg, 0.85) : alpha(badgePackBg, 0.60)
            if (dark) return alpha(hexColor, hovered ? 0.50 : 0.35)
            return getLightModePackBgColor(hexColor, hovered, 0.84, 0.45, 0.65, 0.32, 0.82, 0.92, badgePackBg)
        }
        if (!hexColor) return alpha(badgePackBg, 0.90)
        return dark ? getDarkModePackBgColor(hexColor) : getLightModePackBgColor(hexColor, false, 0.86, 0.45, 0.65, 0.32, 0.90)
    }

    function packChipText(hexColor, isDark, fallbackColor, errorFallback) {
        var fb = fallbackColor !== undefined ? fallbackColor : badgePackText
        var errFb = errorFallback !== undefined ? errorFallback : fb
        if (!hexColor) return fb
        var dark = (isDark !== undefined) ? Boolean(isDark) : isDarkMode
        return dark ? getPastelColor(hexColor, true, fb) : getDarkPastelColor(hexColor, fb, errFb)
    }

    function packChipBorder(hexColor, hovered, baseAlpha, hoverAlpha, fallbackColor) {
        var aBase = baseAlpha !== undefined ? baseAlpha : 0.85
        var aHover = hoverAlpha !== undefined ? hoverAlpha : aBase
        var fb = fallbackColor !== undefined ? fallbackColor : badgePackBorder
        if (hexColor) return alpha(hexColor, hovered ? aHover : aBase)
        return (hoverAlpha !== undefined) ? alpha(fb, aBase) : fb
    }

    function packHeroBg(hexColor, isDark, hovered) {
        var dark = (isDark !== undefined) ? Boolean(isDark) : isDarkMode
        if (!hexColor) return bgCard
        if (dark) return alpha(hexColor, 0.22)
        return getLightModePackBgColor(hexColor, Boolean(hovered), 0.88, 0.60, 0.50, 0.20, 0.85, 0.94, bgCard)
    }

    function alpha(colorVal, alphaVal) {
        if (!colorVal) return "transparent"
        try {
            var c = Qt.color(colorVal)
            return Qt.rgba(c.r, c.g, c.b, alphaVal)
        } catch (e) {
            return colorVal
        }
    }

    function mixColor(colorA, colorB, t) {
        try {
            var ca = Qt.color(colorA)
            var cb = Qt.color(colorB)
            var f = Math.max(0.0, Math.min(1.0, Number(t)))
            return Qt.rgba(
                ca.r + (cb.r - ca.r) * f,
                ca.g + (cb.g - ca.g) * f,
                ca.b + (cb.b - ca.b) * f,
                ca.a + (cb.a - ca.a) * f
            )
        } catch (e) {
            return colorA
        }
    }

    // Pack-Grid unified color helpers (header tint/line + packChipText ink)
    function _clampMinL(colorVal, minL, fallbackColor) {
        if (!colorVal) return fallbackColor
        try {
            var hsl = _hsl(colorVal)
            if (hsl.l >= minL) return Qt.color(colorVal)
            if (hsl.s < 0.08) return Qt.hsla(0, 0, minL, 1.0)
            return Qt.hsla(hsl.h, hsl.s, minL, 1.0)
        } catch (e) {
            return fallbackColor
        }
    }

    function _packTone(pc, targetL, sMin, sMax, fallbackColor) {
        if (!pc) return fallbackColor
        try {
            var hsl = _hsl(pc)
            if (hsl.s < 0.08) return Qt.hsla(0, 0, targetL, 1.0)
            var targetS = Math.min(Math.max(hsl.s, sMin), sMax)
            return Qt.hsla(hsl.h, targetS, targetL, 1.0)
        } catch (e) {
            return fallbackColor
        }
    }

    function _relLum(colorVal) {
        var c = Qt.color(colorVal)
        function lin(v) {
            return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }

    function _clampContrastLightBand(bandColor, bodyColor, minRatio, maxS) {
        var hsl = _hsl(bandColor)
        var sUsed = hsl.s < 0.08 ? 0.0 : Math.min(hsl.s, maxS)
        var cand = hsl.s < 0.08 ? Qt.hsla(0, 0, hsl.l, 1.0) : Qt.hsla(hsl.h, sUsed, hsl.l, 1.0)
        var maxY = (_relLum(bodyColor) + 0.05) / minRatio - 0.05
        if (_relLum(cand) <= maxY) return cand
        var lo = 0.0
        var hi = hsl.l
        for (var i = 0; i < 16; ++i) {
            var mid = (lo + hi) / 2.0
            var testC = hsl.s < 0.08 ? Qt.hsla(0, 0, mid, 1.0) : Qt.hsla(hsl.h, sUsed, mid, 1.0)
            if (_relLum(testC) > maxY) {
                hi = mid
            } else {
                lo = mid
            }
        }
        return hsl.s < 0.08 ? Qt.hsla(0, 0, lo, 1.0) : Qt.hsla(hsl.h, sUsed, lo, 1.0)
    }

    function packHeaderInk(pc) {
        if (!pc) return accent
        return packChipText(pc, isDarkMode, accent, accent)
    }

    function packHeaderTint(pc) {
        if (!pc) return bgSelected
        if (isDarkMode) {
            return mixColor(bgCard, _clampMinL(pc, 0.58, bgSelected), 0.12)
        }
        return mixColor(pc, "#FFFFFF", 0.92)
    }

    function packHeaderLine(pc) {
        if (!pc) return accent
        var base = isDarkMode ? mixColor(pc, "#FFFFFF", 0.10) : mixColor(pc, "#000000", 0.10)
        return _clampMinL(base, isDarkMode ? 0.58 : 0.38, accent)
    }

    function packSelectedBody(pc) {
        if (!pc) return bgSelected
        return mixColor(bgCard, packHeaderTint(pc), isDarkMode ? 0.45 : 0.25)
    }

    function packSelectedBand(pc) {
        if (isDarkMode) return packHeaderTint(pc)
        if (!pc) return mixColor(bgSelected, accent, 0.14)
        return _clampContrastLightBand(mixColor(pc, "#FFFFFF", 0.87), packSelectedBody(pc), 1.22, 0.65)
    }

    function packSelectedRing(pc) {
        if (!pc) return alpha(accent, isDarkMode ? 0.16 : 0.08)
        return alpha(packHeaderLine(pc), isDarkMode ? 0.22 : 0.16)
    }

    function packSelectedSub(pc) {
        if (!pc) return textSecondary
        return isDarkMode
            ? _packTone(pc, 0.74, 0.30, 0.55, textSecondary)
            : _packTone(pc, 0.31, 0.35, 0.60, textSecondary)
    }

    function packSelectedVersionBg(pc) {
        if (!pc) return isDarkMode ? alpha(accent, 0.30) : Qt.rgba(1, 1, 1, 0.72)
        return isDarkMode
            ? mixColor(packHeaderTint(pc), packHeaderLine(pc), 0.22)
            : Qt.rgba(1, 1, 1, 0.72)
    }

    function packSelectedDivider(pc) {
        return alpha(pc ? packHeaderInk(pc) : textPrimary, isDarkMode ? 0.30 : 0.25)
    }

    function packSelectedTileBorder(pc) {
        if (!pc) return borderDivider
        return isDarkMode
            ? mixColor(bgCard, packHeaderLine(pc), 0.28)
            : mixColor("#FFFFFF", packHeaderLine(pc), 0.30)
    }

    // FR.PM / CLR / ALL 의 ALL 숫자 색. 팩 대시보드 헤더와 펼친 팩 항목이 같이 쓰며,
    // 접힌 팩 항목(list view 팩 목록)의 ALL 색과 같은 textMuted 로 통일한다.
    function packAllCountColor(pc) {
        return textMuted
    }

    // 팩 대시보드(detailed view) 카드 테두리·내부 구분선. 라이트만 packSelectedTileBorder 보다 진하게
    // (list view 팩 항목의 packHeaderLine 보다는 옅게). 다크는 packSelectedTileBorder 와 같다.
    function packDashboardTileBorder(pc) {
        if (!pc) return borderDivider
        return isDarkMode
            ? packSelectedTileBorder(pc)
            : mixColor("#FFFFFF", packHeaderLine(pc), 0.45)
    }

    function packHeroChipBg(pc) {
        if (!pc) return alpha(badgeVerBg, 0.65)
        var sMin = isDarkMode ? 0.30 : 0.35
        var sMax = isDarkMode ? 0.55 : 0.60
        return alpha(_packTone(pc, 0.30, sMin, sMax, badgeVerBg), 0.70)
    }

    function packHeroChipBorder(pc) {
        if (!pc) return alpha(badgeVerBorder, 0.80)
        var sMin = isDarkMode ? 0.30 : 0.35
        var sMax = isDarkMode ? 0.55 : 0.60
        return alpha(_packTone(pc, 0.70, sMin, sMax, badgeVerBorder), 0.70)
    }

    function packHeroChipText(pc) {
        if (!pc) return badgeVerText
        var sMin = isDarkMode ? 0.30 : 0.35
        var sMax = isDarkMode ? 0.55 : 0.60
        return _packTone(pc, 0.88, sMin, sMax, badgeVerText)
    }

    function packHeroWash(pc) {
        if (!pc) return "transparent"
        return alpha(pc, isDarkMode ? 0.07 : 0.09)
    }

    function packRowHover(pc) {
        if (!pc) return bgItemHover
        return alpha(packHeaderLine(pc), 0.08)
    }

}
