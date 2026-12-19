// main.qml
import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Basic as Basic
import QtQuick.Layouts
import QtQuick.Window

ApplicationWindow {
    id: window
    width: 1280
    height: 900
    // Native bridges configure the hidden platform window before this binding shows it.
    property QtObject nativeBridge: mainNativeBridge
    // If the optional native title-bar bridge is unavailable, keep the regular
    // platform window visible instead of leaving the application apparently
    // stuck in the hidden pre-attach state.
    property bool nativeBridgeFallbackVisible: false

    // Publish this window's screen DPR once for every UiIcon (a per-icon Screen attached object was
    // the main cost of creating icons in bulk). Follows the window across monitors.
    Binding {
        target: Theme
        property: "screenDpr"
        value: Screen.devicePixelRatio > 0 ? Screen.devicePixelRatio : 1
    }

    // NOTE: ApplicationWindow.visibility starts as Hidden until explicitly shown.
    property bool isNativeBridgeReady: nativeBridge ? nativeBridge.available : false
    visible: usesAppWindowTitleBar
             ? (isNativeBridgeReady || nativeBridgeFallbackVisible)
             : (!usesMacCocoaWindow || isNativeBridgeReady || nativeBridgeFallbackVisible)
    title: "ArcaeaNap"
    color: Theme.bgWindow
    flags: usesAppWindowTitleBar ? Qt.Window : Qt.Window | Qt.ExpandedClientAreaHint | Qt.NoTitleBarBackgroundHint
    
    minimumWidth: 1280
    minimumHeight: 900

    // 현재 선택된 탭 인덱스 (0: Home, 1: Analyze, 2: Statistics)
    // Settings는 별도 윈도우로 분리됨
    property int currentTab: 0

    property real safeAreaTop: usesMacCocoaWindow ? (nativeBridge ? nativeBridge.safeAreaTop : 0) : window.SafeArea.margins.top
    property real titleBarHeight: usesAppWindowTitleBar
        ? (nativeBridge ? nativeBridge.height : 0)
        : (usesMacCocoaWindow ? 52 : Math.max(40, window.safeAreaTop + 12))
    property real titleBarLeftInset: usesAppWindowTitleBar
        ? (nativeBridge ? nativeBridge.leftInset : 0)
        : (usesMacCocoaWindow && nativeBridge ? nativeBridge.safeAreaLeft : 0)
    property real titleBarRightInset: usesAppWindowTitleBar
        ? (nativeBridge ? nativeBridge.rightInset : 0)
        : (usesMacCocoaWindow && nativeBridge ? nativeBridge.safeAreaRight : 0)

    readonly property string baseUiFontFamily: {
        if (typeof embeddedBaseUiFontFamily === "string" && embeddedBaseUiFontFamily.length > 0) {
            return embeddedBaseUiFontFamily
        }
        return "Segoe UI"
    }
    readonly property string titleFontFamily: {
        if (typeof embeddedTitleFontFamily === "string" && embeddedTitleFontFamily.length > 0) {
            return embeddedTitleFontFamily
        }
        return baseUiFontFamily
    }

    // Do not set `font.family` on ApplicationWindow: assigning a single family string
    // drops the fallback font list ([base UI font, Pretendard JP]) configured on QGuiApplication.font(),
    // which Controls inherit from the window.

    function showWindow(targetWindow) {
        if (!targetWindow) {
            return
        }
        if (targetWindow.visible) {
            targetWindow.raise()
            targetWindow.requestActivate()
        } else {
            targetWindow.show()
        }
    }

    function showAboutWindow() {
        if (!aboutWindowLoader.active) {
            aboutWindowLoader.active = true
        }
        aboutWindow.appTitle = (typeof appTitle === "string") ? appTitle : "ArcaeaNap"
        aboutWindow.appVersion = (typeof appVersion === "string") ? appVersion : ""
        aboutWindow.appLicense = (typeof appLicense === "string") ? appLicense : ""
        aboutWindow.repositoryUrl = (typeof repositoryUrl === "string") ? repositoryUrl : ""
        aboutWindow.appLogoSource = (typeof appLogoSource === "string") ? appLogoSource : ""
        aboutWindow.openSourceItems = (typeof openSourceItems !== "undefined") ? openSourceItems : []
        aboutWindow.buildDate = (typeof buildDate === "string") ? buildDate : ""
        aboutWindow.websiteUrl = (typeof websiteUrl === "string") ? websiteUrl : ""
        aboutWindow.privacyPolicyUrl = (typeof privacyPolicyUrl === "string") ? privacyPolicyUrl : ""
        aboutWindow.termsOfServiceUrl = (typeof termsOfServiceUrl === "string") ? termsOfServiceUrl : ""
        showWindow(aboutWindow)
        aboutWindow.lockInitialWindowSize()
    }

    function showOssLicensesWindow() {
        if (!ossLicensesWindowLoader.active) {
            ossLicensesWindowLoader.active = true
        }
        if (!ossLicensesWindow) {
            return
        }
        ossLicensesWindow.openSourceItems = (typeof openSourceItems !== "undefined") ? openSourceItems : []
        showWindow(ossLicensesWindow)
    }

    // External data refresh for the Statistics tab: crossfade when it is the active tab (statistics_ui
    // refreshDataWithTransition), apply immediately when it is hidden on another tab.
    function refreshStatisticsData() {
        if (!statisticsHandler) return
        if (window.currentTab === 2 && typeof statisticsTabLoader !== "undefined" && statisticsTabLoader && statisticsTabLoader.item && typeof statisticsTabLoader.item.refreshDataWithTransition === "function") {
            statisticsTabLoader.item.refreshDataWithTransition()
        } else {
            statisticsHandler.refreshData()
        }
    }

    function updateNativeDragRegions() {
        if (!usesAppWindowTitleBar || !isNativeBridgeReady) return;
        const dragLeft = window.titleBarLeftInset;
        const dragRight = Math.max(dragLeft, window.width - window.titleBarRightInset);
        const dragRects = [];
        const interactiveItems = [brandContainer, settingsBtn, recapIconBtn];
        if (typeof updateNotice !== "undefined" && updateNotice && updateNotice.visible) {
            interactiveItems.push(updateNotice);
        }
        if (typeof sheetLinkButton !== "undefined" && sheetLinkButton && sheetLinkButton.visible) {
            interactiveItems.push(sheetLinkButton);
        }
        if (typeof tabRepeater !== "undefined" && tabRepeater) {
            for (let i = 0; i < tabRepeater.count; i++) {
                if (i !== window.currentTab) {
                    let tabItem = tabRepeater.itemAt(i);
                    if (tabItem) interactiveItems.push(tabItem);
                }
            }
        } else if (typeof menuContainer !== "undefined" && menuContainer) {
            interactiveItems.push(menuContainer);
        }
        const interactiveRanges = interactiveItems
            .filter(item => item && item.visible && item.width > 0)
            .map(item => {
                const point = item.mapToItem(navBar, 0, 0);
                return {
                    left: Math.max(dragLeft, point.x),
                    right: Math.min(dragRight, point.x + item.width)
                }
            }).sort((a, b) => a.left - b.left);
        let cursor = dragLeft;
        for (const range of interactiveRanges) {
            if (range.right <= cursor) continue;
            if (range.left > cursor) {
                dragRects.push({ x: cursor, y: 0, width: range.left - cursor, height: window.titleBarHeight });
            }
            cursor = Math.max(cursor, range.right);
        }
        if (dragRight > cursor) {
            dragRects.push({ x: cursor, y: 0, width: dragRight - cursor, height: window.titleBarHeight });
        }
        if (nativeBridge) {
            nativeBridge.setDragRectangles(dragRects);
        }
    }
    Timer {
        id: dragRegionResizeTimer
        interval: 130
        repeat: false
        onTriggered: window.updateNativeDragRegions()
    }
    onWidthChanged: {
        if (usesAppWindowTitleBar && isNativeBridgeReady) {
            dragRegionResizeTimer.restart()
        }
    }
    onCurrentTabChanged: { Qt.callLater(updateNativeDragRegions); }
    Connections {
        target: nativeBridge
        function onMetricsChanged() { Qt.callLater(window.updateNativeDragRegions); }
        function onAvailableChanged() {
            if (isNativeBridgeReady && nativeBridge) {
                nativeBridge.setDarkMode(Theme.isDarkMode)
                if (usesAppWindowTitleBar) {
                    window.width = 1280
                    window.height = 900
                }
            }
        }
    }

    Connections {
        target: Theme
        function onIsDarkModeChanged() {
            if (nativeBridge) nativeBridge.setDarkMode(Theme.isDarkMode)
        }
    }

    Component.onCompleted: {
        if (typeof perfTrace !== "undefined" && perfTrace) perfTrace.mark("main_qml_completed")
        bridgeManager.attachBridgeStyle(mainNativeBridge, window, 1)
        if (nativeBridge && !nativeBridge.available) {
            nativeBridgeFallbackVisible = true
        }
        updateNativeDragRegions()

        if (startupHandler) {
            startupHandler.checkAndLoad()
            startupHandler.start_idle_detection(window)
        }
    }

    // The left group (brand, update notice, sheet link) would reach the centered tabs: only the
    // notice shrinks. Judged by its full width: reading the compact one would flip the result back and forth.
    readonly property bool updateNoticeCompact: {
        var end = brandContainer.x + brandContainer.width
        if (updateNotice.visible) end += 12 + updateNotice.fullWidth
        if (sheetLinkButton.visible) end += 12 + sheetLinkButton.width
        return end + 12 > menuContainer.x + centerWrapper.x
    }

    // --- 통합 상단 네비게이션 바 ---
    // On macOS with ExpandedClientAreaHint, children start at SafeArea top.
    // Extend the navBar upward into the title bar area so there's no gap.
    Rectangle {
        id: navBar
        width: parent.width
        // 전체화면에서는 QML 좌표계가 절대 최상단(0,0)에 맞춰지므로 y를 0으로 고정하여 위로 잘리는 현상 방지
        y: usesAppWindowTitleBar || (usesMacCocoaWindow && window.visibility === Window.FullScreen) ? 0 : -safeAreaTop
        height: usesAppWindowTitleBar ? titleBarHeight : (usesMacCocoaWindow ? titleBarHeight : titleBarHeight + safeAreaTop)
        color: Theme.bgCard
        z: 10

        // Content container: spans the full navBar so content is vertically
        // centered across the entire bar (including the title bar area).
        // Horizontal traffic-light avoidance is handled by titleBarLeftInset.
        Item {
            id: navBarContent
            anchors.fill: parent
        }

        MouseArea {
            id: moveSurface
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton
            z: 0
            enabled: !usesAppWindowTitleBar
            onPressed: window.startSystemMove()
            onDoubleClicked: {
                if (window.visibility === Window.Maximized) window.showNormal()
                else window.showMaximized()
            }
        }

        // 1. 브랜드 로고 + 텍스트 (왼쪽 고정)
        Item {
            id: brandContainer
            anchors.left: parent.left
            // macOS 전체화면에서는 신호등이 숨겨지므로 기본 패딩(20) 적용.
            // 창 모드에서는 브리지가 계산한 신호등 너비(titleBarLeftInset)에 + 20 패딩 추가하여 넉넉하게 띄움.
            anchors.leftMargin: usesMacCocoaWindow ? (window.visibility === Window.FullScreen ? 20 : titleBarLeftInset + 20) : Math.max(12, titleBarLeftInset + 12)
            anchors.verticalCenter: navBarContent.verticalCenter
            width: brandRow.implicitWidth
            height: 40
            visible: window.width > 800

            Row {
                id: brandRow
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                Image {
                    id: brandLogo
                    width: 24
                    height: 24
                    source: (typeof appLogoSource === "string") ? appLogoSource : ""
                    fillMode: Image.PreserveAspectFit
                    mipmap: true
                    visible: source !== ""
                }

                Text {
                    id: logoText
                    text: "ArcaeaNap"
                    font.pixelSize: 18
                    font.bold: true
                    color: Theme.textTitle
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: window.showAboutWindow()
            }
        }

        // 1-b. 업데이트 알림 (브랜드 우측, available일 때만)
        // 탭(정중앙 고정)에 닿을 만큼 자리가 모자라면 종 아이콘만 남기고, 마우스를 올리면 제자리에서 펼쳐 그린다.
        Item {
            id: updateNotice
            readonly property real fullWidth: 28 + noticeText.implicitWidth + 11
            visible: !!updateHandler && updateHandler.phase === "available"
            onVisibleChanged: Qt.callLater(window.updateNativeDragRegions)
            anchors.left: brandContainer.right
            anchors.leftMargin: 12
            anchors.verticalCenter: navBarContent.verticalCenter
            width: window.updateNoticeCompact ? 28 : fullWidth
            height: 28
            onWidthChanged: Qt.callLater(window.updateNativeDragRegions)
            z: noticeReveal.visible ? 2 : 0

            // Backdrop that hides the tabs if the expanded text reaches them. Paint only: the
            // item's width, click area and native drag region stay compact.
            Item {
                id: noticeReveal
                objectName: "updateNoticeReveal"
                width: updateNotice.fullWidth + 8 + 24
                height: 32
                anchors.verticalCenter: parent.verticalCenter
                opacity: window.updateNoticeCompact && noticeMouse.containsMouse ? 1 : 0
                visible: opacity > 0
                Behavior on opacity { NumberAnimation { duration: 120 } }

                Rectangle {
                    width: parent.width - 24
                    height: parent.height
                    color: Theme.bgCard
                }
                Rectangle {
                    anchors.right: parent.right
                    width: 24
                    height: parent.height
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: Theme.bgCard }
                        GradientStop { position: 1.0; color: Theme.alpha(Theme.bgCard, 0) }
                    }
                }
            }

            // Circle around the bell when compact; grows into the full pill on hover.
            Rectangle {
                id: noticePill
                width: window.updateNoticeCompact
                       ? 28 + (updateNotice.fullWidth - 28) * noticeReveal.opacity : updateNotice.fullWidth
                height: 28
                radius: 14
                color: Theme.noticeBg
                clip: true

                UiIcon {
                    id: noticeBell
                    x: 6
                    anchors.verticalCenter: parent.verticalCenter
                    name: "bell_filled"
                    size: 16
                    color: Theme.accent

                    // Unread dot with a gap cut out of the bell.
                    Rectangle {
                        x: 8.3; y: -0.7
                        width: 8; height: 8; radius: 4
                        color: Theme.noticeBg

                        Rectangle {
                            anchors.centerIn: parent
                            anchors.alignWhenCentered: false
                            width: 5.4; height: 5.4; radius: 2.7
                            color: Theme.noticeDot
                        }
                    }
                }
                Text {
                    id: noticeText
                    x: 28
                    anchors.verticalCenter: parent.verticalCenter
                    opacity: window.updateNoticeCompact ? noticeReveal.opacity : 1
                    text: qsTr("New update available")
                    color: Theme.accent
                    font.bold: true
                    font.pixelSize: 13
                }
            }

            MouseArea {
                id: noticeMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: window.showAboutWindow()
            }
        }

        // 1-c. Consultant Sheet 바로가기 (Google Sheet 연동 + 시트 바인딩 시에만 표시)
        Rectangle {
            id: sheetLinkButton
            property bool sheetAvailable: false
            property bool showShortcut: settingsHandler ? settingsHandler.getShowTitlebarShortcut() : true
            property string targetKey: "main"
            readonly property string targetDisplayName: ({
                "main": "Main",
                "ptt_analysis": "PTT Analysis",
                "statistics": "Statistics",
                "score": "Score",
                "cc_table": "CC Table",
                "tools": "Tools"
            })[targetKey] || "Main"

            function refresh() {
                sheetAvailable = !!settingsHandler
                                 && settingsHandler.isGoogleSheetConnected()
                                 && settingsHandler.hasBoundSheet()
                targetKey = settingsHandler ? settingsHandler.getConsultantSheetTarget() : "main"
                showShortcut = settingsHandler ? settingsHandler.getShowTitlebarShortcut() : true
            }

            Component.onCompleted: refresh()

            Connections {
                target: settingsHandler
                function onGoogleSheetConnectionChanged() { sheetLinkButton.refresh() }
                function onSheetBindingChanged() { sheetLinkButton.refresh() }
                function onConsultantSheetTargetChanged(target) { sheetLinkButton.targetKey = target }
                function onShowTitlebarShortcutChanged(show) { sheetLinkButton.showShortcut = show }
            }

            visible: sheetAvailable && window.width > 800 && showShortcut
            onVisibleChanged: Qt.callLater(window.updateNativeDragRegions)
            anchors.left: parent.left
            anchors.leftMargin: {
                var base = updateNotice.visible ? (updateNotice.x + updateNotice.width)
                         : (brandContainer.visible ? (brandContainer.x + brandContainer.width) : brandContainer.x)
                return base + 12
            }
            anchors.verticalCenter: navBarContent.verticalCenter
            width: sheetLinkRow.implicitWidth + 16
            opacity: 1 - noticeReveal.opacity   // the expanded notice would leave a cut-off tail of the link
            height: 28
            onWidthChanged: Qt.callLater(window.updateNativeDragRegions)
            radius: 8
            color: "transparent"

            Row {
                id: sheetLinkRow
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
                Text {
                    text: qsTr("Consultant Sheet")
                    color: sheetLinkMouse.containsMouse ? Theme.accentHover : Theme.textSecondary
                    font.bold: true
                    font.pixelSize: 14
                    anchors.verticalCenter: parent.verticalCenter

                    Behavior on color { ColorAnimation { duration: 150 } }
                }
                UiIcon {
                    name: "external_link"
                    size: 14
                    color: sheetLinkMouse.containsMouse ? Theme.accentHover : Theme.textSecondary
                    anchors.verticalCenter: parent.verticalCenter

                    Behavior on color { ColorAnimation { duration: 150 } }
                }
            }

            MouseArea {
                id: sheetLinkMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: if (settingsHandler) settingsHandler.openConsultantSheet()
            }
        }

        // 2. 탭 메뉴 컨테이너 (정중앙 고정)
        Item {
            id: menuContainer
            width: 400 
            height: navBarContent.height
            
            // [핵심] navBarContent의 정중앙에 강제로 위치시킴
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: navBarContent.verticalCenter

            // --- (이하 탭 메뉴 내부 코드는 기존과 동일) ---
            Item {
                id: centerWrapper
                anchors.centerIn: parent
                width: buttonRow.width
                height: 70

                Row {
                    id: buttonRow
                    
                    // [수정됨] 반응형 간격 (Dynamic Spacing)
                    // 너비 800px 이상일 땐 40px 유지
                    // 너비 800px ~ 400px 구간에선 40px -> 15px로 점차 좁아짐
                    spacing: {
                        var minSp = 15
                        var maxSp = 40
                        var titleHiddenWidth = 800
                        var minWinWidth = 400
                        
                        // 현재 창 너비에 따른 비율 계산
                        var ratio = (window.width - minWinWidth) / (titleHiddenWidth - minWinWidth)
                        
                        // 15 ~ 40 사이로 값 제한 (Clamp)
                        var dynamicSpacing = minSp + (maxSp - minSp) * ratio
                        return Math.max(minSp, Math.min(maxSp, dynamicSpacing))
                    }
                    
                    Repeater {
                        id: tabRepeater
                        model: [qsTr("Home"), qsTr("Analyze"), qsTr("Statistics")]
                        // itemAt() is not notifiable: bump a revision whenever delegates are
                        // (re)created (startup, language switch rebuilds the model) so slidingBar re-resolves.
                        property int itemsRevision: 0
                        onItemAdded: itemsRevision++
                        onItemRemoved: itemsRevision++

                        delegate: Item {
                            id: tabBtn
                            width: tabText.implicitWidth
                            height: 70
                            property bool isActive: window.currentTab === index

                            MouseArea {
                                id: tabMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: parent.isActive ? Qt.ArrowCursor : Qt.PointingHandCursor
                                onPressed: (mouse) => {
                                    if (parent.isActive && !usesAppWindowTitleBar) {
                                        window.startSystemMove()
                                    }
                                }
                                onDoubleClicked: (mouse) => {
                                    if (parent.isActive && !usesAppWindowTitleBar) {
                                        if (window.visibility === Window.Maximized) window.showNormal()
                                        else window.showMaximized()
                                    }
                                }
                                onClicked: {
                                    if (!parent.isActive) {
                                        window.currentTab = index
                                    }
                                }
                            }

                            Text {
                                id: tabText
                                text: modelData
                                anchors.centerIn: parent
                                anchors.verticalCenterOffset: parent.isActive ? -2 : 0
                                scale: parent.isActive ? 1.15 : 1.0
                                color: parent.isActive ? Theme.accent : (tabMouse.containsMouse ? Theme.accentHover : Theme.textMuted)
                                font.bold: true 
                                font.pixelSize: 16

                                Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }
                                Behavior on color { ColorAnimation { duration: 150 } }
                                Behavior on anchors.verticalCenterOffset { NumberAnimation { duration: 200 } }
                            }
                        }
                    }
                }

                Rectangle {
                    id: slidingBar
                    height: 3
                    width: 40
                    radius: 2
                    color: Theme.accent
                    y: 50 
                    
                    property Item activeItem: tabRepeater.itemsRevision >= 0 ? tabRepeater.itemAt(window.currentTab) : null
                    x: activeItem ? (activeItem.x + (activeItem.width - width) / 2) : 0

                    Behavior on x {
                        enabled: slidingBar.activeItem !== null
                        NumberAnimation { duration: 350; easing.type: Easing.OutQuad }
                    }
                }
            }
        }

        // 2-b. Recap 아이콘 버튼 (설정 버튼 왼쪽, Recap을 열 수 있을 때만)
        RecapIconButton {
            id: recapIconBtn
            visible: typeof recapHandler !== "undefined" && !!recapHandler && recapHandler.available
            onVisibleChanged: Qt.callLater(window.updateNativeDragRegions)
            onWidthChanged: Qt.callLater(window.updateNativeDragRegions)
            anchors.right: settingsBtn.left
            anchors.rightMargin: 6
            anchors.verticalCenter: navBarContent.verticalCenter
            onClicked: window.openRecapWindow()
        }

        // 3. 설정 아이콘 버튼 (오른쪽 고정)
        Item {
            id: settingsBtn
            width: 40
            height: 40
            
            // [핵심] 오른쪽 끝에 강제로 고정
            anchors.right: parent.right
            anchors.rightMargin: Math.max(40, titleBarRightInset + 16)
            anchors.verticalCenter: navBarContent.verticalCenter
            
            Rectangle {
                anchors.fill: parent
                radius: 8 
                color: Theme.borderCard 
                opacity: settingsMouse.containsMouse ? 1.0 : 0.0
                Behavior on opacity { NumberAnimation { duration: 200 } }
            }

            UiIcon {
                id: settingsIcon
                name: "settings"
                size: 22
                anchors.centerIn: parent
                color: settingsMouse.containsMouse ? Theme.textPrimary : Theme.textMuted
                Behavior on color { ColorAnimation { duration: 200 } }
            }

            MouseArea {
                id: settingsMouse
                anchors.fill: parent
                hoverEnabled: true 
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    window.openSettingsWindow()
                }
            }
        }
    }

    // --- Recap Window (별도 윈도우, Recap_Spec 3절) ---
    // Same lifecycle as the settings window: `active` is set imperatively (never bound), the
    // window opens once the asynchronous load is ready. Slides are built when the window is
    // created, so it is unloaded after closing and the next open shows fresh data.
    property bool pendingOpenRecap: false

    function openRecapWindow() {
        if (recapWindowLoader.status === Loader.Ready && recapWindowLoader.item) {
            if (!recapWindowLoader.item.visible) {
                recapWindowLoader.item.show()
            }
            recapWindowLoader.item.raise()
            recapWindowLoader.item.requestActivate()
        } else {
            pendingOpenRecap = true
            if (!recapWindowLoader.active) {
                recapWindowLoader.active = true
            }
        }
    }

    Loader {
        id: recapWindowLoader
        source: "recap_ui.qml"
        asynchronous: true
        active: false

        onStatusChanged: {
            if (status === Loader.Ready && pendingOpenRecap) {
                pendingOpenRecap = false
                openRecapWindow()
            }
        }
    }

    Connections {
        target: recapWindowLoader.item
        ignoreUnknownSignals: true
        function onClosing(close) {
            Qt.callLater(function() {
                window.pendingOpenRecap = false
                recapWindowLoader.active = false
            })
        }
    }

    property Window recapWindow: recapWindowLoader.item

    // --- Settings Window (별도 윈도우) ---
    property bool pendingOpenSettings: false
    property string pendingSettingsSection: ""

    function openSettingsWindow(section) {
        if (settingsWindowLoader.status === Loader.Ready && settingsWindowLoader.item) {
            if (!section && typeof settingsWindowLoader.item.resetScroll === "function") {
                settingsWindowLoader.item.resetScroll()
            }
            if (!settingsWindowLoader.item.visible) {
                settingsWindowLoader.item.show()
            }
            settingsWindowLoader.item.raise()
            settingsWindowLoader.item.requestActivate()
            if (section) {
                Qt.callLater(function() {
                    if (settingsWindowLoader.item && typeof settingsWindowLoader.item.scrollToSection === "function") {
                        settingsWindowLoader.item.scrollToSection(section)
                    }
                })
            }
        } else {
            pendingOpenSettings = true
            pendingSettingsSection = section || ""
            if (!settingsWindowLoader.active) {
                settingsWindowLoader.active = true
            }
        }
    }

    property bool isMainRendered: false

    Connections {
        target: window
        function onFrameSwapped() {
            if (!window.isMainRendered) {
                window.isMainRendered = true
            }
        }
    }

    Connections {
        target: startupHandler
        function onAppBecameIdle() {
            if (!settingsWindowLoader.active) {
                settingsWindowLoader.active = true
            }
        }
    }

    function prewarmSettingsWindow() {
        settingsWindowLoader.active = false
        Qt.callLater(function() {
            settingsWindowLoader.active = true
        })
    }

    Loader {
        id: settingsWindowLoader
        source: "settings_ui.qml"
        asynchronous: true
        active: false

        onStatusChanged: {
            if (status === Loader.Ready) {
                if (pendingOpenSettings) {
                    pendingOpenSettings = false
                    var sec = pendingSettingsSection
                    pendingSettingsSection = ""
                    openSettingsWindow(sec)
                }
                // 1차 프리웜(설정창) 완료 후 다음 유휴 턴에 2차 프리웜(Statistics 탭) 가동
                Qt.callLater(function() {
                    if (typeof statisticsTabLoader !== "undefined" && statisticsTabLoader && !statisticsTabLoader.wasLoaded) {
                        statisticsTabLoader.prewarm()
                    }
                })
            }
        }
    }

    Connections {
        target: settingsWindowLoader.item
        ignoreUnknownSignals: true
        function onClosing(close) {
            Qt.callLater(function() {
                window.prewarmSettingsWindow()
            })
        }
    }

    property Window settingsWindow: settingsWindowLoader.item

    Loader {
        id: aboutWindowLoader
        source: "about_ui.qml"
        active: false
    }

    property Window aboutWindow: aboutWindowLoader.item

    Connections {
        target: aboutWindowLoader.item
        function onVisibleChanged() {
            if (aboutWindowLoader.item && !aboutWindowLoader.item.visible) {
                Qt.callLater(function() { aboutWindowLoader.active = false })
            }
        }
    }

    Loader {
        id: ossLicensesWindowLoader
        source: "oss_licenses_ui.qml"
        asynchronous: false
        active: false
    }

    property Window ossLicensesWindow: ossLicensesWindowLoader.item

    Connections {
        target: ossLicensesWindowLoader.item
        function onVisibleChanged() {
            if (ossLicensesWindowLoader.item && !ossLicensesWindowLoader.item.visible) {
                Qt.callLater(function() { ossLicensesWindowLoader.active = false })
            }
        }
    }

    Connections {
        target: aboutWindow
        function onOpenOssRequested() {
            window.showOssLicensesWindow()
        }
    }

    onClosing: {
        if (settingsWindow && settingsWindow.visible) {
            settingsWindow.close()
        }
        if (recapWindow && recapWindow.visible) {
            recapWindow.close()
        }
        if (aboutWindow && aboutWindow.visible) {
            aboutWindow.close()
        }
        if (ossLicensesWindow && ossLicensesWindow.visible) {
            ossLicensesWindow.close()
        }
        Qt.quit()
    }

    // --- 페이지 컨테이너 (StackLayout) ---
    // 현재 currentTab 값에 따라 보여주는 페이지가 바뀝니다.
    Item {
        id: contentArea
        objectName: "contentArea"
        anchors.top: navBar.bottom
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right

        // 탭 전환 애니메이션 컴포넌트 정의
        component TabPage: Loader {
            id: tabLoader
            property int tabIndex: 0 // 이 탭의 고유 번호
            property bool wasLoaded: false
            asynchronous: true
            x: 0
            y: 0

            function prewarm() { if (!wasLoaded) wasLoaded = true }
            
            // 첫 진입 시점까지 로드를 지연하고, 한 번 로드된 이후에는 언로드하지 않고 유지
            active: window.currentTab === tabIndex || wasLoaded

            // 리사이즈 중 숨겨진 비활성 프리웜 탭의 레이아웃 재계산을 차단하고, 탭 진입·표시 중에만 부모 크기를 추적
            readonly property bool trackParentSize: window.currentTab === tabIndex || visible
            onActiveChanged: {
                if (active && !trackParentSize && parent) {
                    width = parent.width
                    height = parent.height
                }
            }
            Binding on width {
                value: tabLoader.parent ? tabLoader.parent.width : 0
                when: tabLoader.trackParentSize
                restoreMode: Binding.RestoreNone
            }
            Binding on height {
                value: tabLoader.parent ? tabLoader.parent.height : 0
                when: tabLoader.trackParentSize
                restoreMode: Binding.RestoreNone
            }
            onLoaded: {
                if (!trackParentSize && parent && (width <= 0 || height <= 0)) {
                    width = parent.width
                    height = parent.height
                }
            }
            
            Connections {
                target: window
                function onCurrentTabChanged() {
                    if (window.currentTab === tabLoader.tabIndex) {
                        tabLoader.wasLoaded = true
                    }
                }
            }

            Component.onCompleted: {
                if (window.currentTab === tabIndex) {
                    wasLoaded = true
                }
            }
            
            // 현재 탭이면 불투명(1), 아니면 투명(0)
            opacity: window.currentTab === tabIndex ? 1 : 0
            
            // 투명해지면 클릭 안 되게 비활성화 (성능 최적화)
            visible: opacity > 0
            
            // [핵심] opacity 값이 변할 때 0.2초 동안 부드럽게 애니메이션
            Behavior on opacity {
                NumberAnimation { 
                    duration: 200 
                    easing.type: Easing.InOutQuad 
                }
            }
        }

        // 1. Home 페이지 (기동 시 즉시 렌더링을 위해 동기 로드)
        TabPage {
            id: homeTabLoader
            source: "home_ui.qml"
            tabIndex: 0
            asynchronous: false
        }

        // 2. Analyze 페이지
        TabPage {
            id: analyzeTabLoader
            source: "analyze_ui.qml"
            tabIndex: 1

            // 4차 유휴 프리웜: 3차(Analyze) 완료 후 유휴 시점에 Statistics Grid 뷰를 비동기 프리웜해
            // 최초 List -> Grid 전환의 동기 생성 지연을 없앤다.
            Timer {
                id: gridPrewarmDelayTimer
                interval: 400
                repeat: false
                onTriggered: {
                    if (typeof statisticsTabLoader !== "undefined" && statisticsTabLoader && statisticsTabLoader.item && typeof statisticsTabLoader.item.prewarmGridViews === "function") {
                        statisticsTabLoader.item.prewarmGridViews()
                    }
                }
            }

            // Perf timeline (no-op unless ARCAEANAP_PERF=1): the 3-stage idle prewarm is done.
            onStatusChanged: {
                if (status === Loader.Ready) {
                    if (typeof perfTrace !== "undefined" && perfTrace) {
                        perfTrace.mark("prewarm_done")
                    }
                    Qt.callLater(function() {
                        gridPrewarmDelayTimer.start()
                    })
                }
            }
        }

        // 3. Statistics 페이지
        TabPage {
            id: statisticsTabLoader
            source: "statistics_ui.qml"
            tabIndex: 2

            Timer {
                id: analyzePrewarmDelayTimer
                interval: 320
                repeat: false
                onTriggered: {
                    if (typeof analyzeTabLoader !== "undefined" && analyzeTabLoader && !analyzeTabLoader.wasLoaded) {
                        analyzeTabLoader.prewarm()
                    }
                }
            }

            onStatusChanged: {
                if (status === Loader.Ready) {
                    // 2차 프리웜(Statistics 탭) 완료 후 다음 유휴 턴에 3차 프리웜(Analyze 탭) 가동
                    Qt.callLater(function() {
                        analyzePrewarmDelayTimer.start()
                    })
                }
            }
        }
    }

    // --- Loading Overlay ---
    property bool isLoading: false
    
    // --- Cache Migration State ---
    property bool isCacheMigrating: false
    
    Connections {
        target: settingsHandler
        function onCacheMigrationStarting() {
            window.isCacheMigrating = true
        }
        function onCacheMigrationFinished(error) {
            window.isCacheMigrating = false
        }
        function onCachePathApplied() {
            if (statsHandler) {
                statsHandler.refreshStats()
            }
            window.refreshStatisticsData()
            if (profileHandler) {
                profileHandler.refreshProfile()
            }
            if (analysisHandler) {
                analysisHandler.refreshViewData()
            }
        }
        function onSongDatabaseUpdateStarting() {
            songDbUpdateModal.show()
        }
        function onSongDatabaseUpdateFinished(success, message) {
            songDbUpdateModal.close()
            if (success) {
                if (statsHandler) statsHandler.refreshStats()
                window.refreshStatisticsData()
            } else {
                songDbErrorText.text = message
                songDbErrorPopup.open()
            }
        }
        function onSongTitleLanguageChanged() {
            window.refreshStatisticsData()
        }
        function onUiLanguageChanged() {
            // Grid tier titles / list values are built in Python with the active translator.
            window.refreshStatisticsData()
        }
    }

    // --- Song Database Update Modal (ApplicationModal blocks all windows) ---
    Window {
        id: songDbUpdateModal
        modality: Qt.ApplicationModal
        flags: Qt.Dialog | Qt.CustomizeWindowHint | Qt.WindowTitleHint
        title: qsTr("Updating Song Database")
        width: 350
        height: 160
        minimumWidth: 350
        maximumWidth: 350
        minimumHeight: 160
        maximumHeight: 160
        color: Theme.bgWindow
        visible: false

        Column {
            anchors.centerIn: parent
            spacing: 16

            BusyIndicator {
                anchors.horizontalCenter: parent.horizontalCenter
                running: songDbUpdateModal.visible
            }

            Text {
                text: qsTr("Updating song database...")
                font.pixelSize: 15
                font.bold: true
                color: Theme.textPrimary
                anchors.horizontalCenter: parent.horizontalCenter
            }

            Text {
                text: qsTr("This may take a minute.")
                font.pixelSize: 12
                color: Theme.textMuted
                anchors.horizontalCenter: parent.horizontalCenter
            }
        }
    }

    // --- Song Database Update Error Popup ---
    Popup {
        id: songDbErrorPopup
        anchors.centerIn: parent
        width: 380
        height: songDbErrorContent.implicitHeight + 40
        modal: true
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        z: 1001

        background: Rectangle {
            color: Theme.bgCard
            radius: 12
            border.color: Theme.statusOff
            border.width: 2
        }

        Column {
            id: songDbErrorContent
            anchors.fill: parent
            anchors.margins: 20
            spacing: 12

            Text {
                text: qsTr("Update Failed")
                font.bold: true
                font.pixelSize: 16
                color: Theme.statusOff
            }

            Text {
                id: songDbErrorText
                wrapMode: Text.WordWrap
                width: parent.width
                color: Theme.textPrimary
            }

            Basic.Button {
                text: qsTr("OK")
                anchors.right: parent.right
                onClicked: songDbErrorPopup.close()
                background: Rectangle { color: Theme.bgButton; radius: 6 }
                contentItem: Text {
                    text: parent.text
                    color: parent.enabled ? Theme.textPrimary : Theme.textDisabled
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
            }
        }
    }

    Popup {
        id: dbMissingPopup
        anchors.centerIn: parent
        width: 420
        height: dbMissingContent.implicitHeight + 40
        modal: true
        focus: true
        closePolicy: Popup.NoAutoClose // 수동 조작으로만 닫히게 설정

        property string helpText: qsTr("Hover over an option to see details.")
        // true: songs.db는 있으나 구 스키마 — 업데이트 안내(재구축 전까지 기존 데이터로 동작)
        property bool outdated: false

        background: Rectangle {
            color: Theme.bgCard
            radius: 12
            border.color: Theme.borderCard
            border.width: 1
        }

        ColumnLayout {
            id: dbMissingContent
            anchors.fill: parent
            anchors.margins: 20
            spacing: 20

            Text {
                Layout.fillWidth: true
                text: dbMissingPopup.outdated ? qsTr("Song Database Update Required") : qsTr("Song Database Missing")
                font.bold: true
                font.pixelSize: 18
                color: Theme.textPrimary
                horizontalAlignment: Text.AlignHCenter
            }

            Text {
                Layout.fillWidth: true
                text: dbMissingPopup.outdated
                      ? qsTr("Your song database uses an older format. Rebuild it to fix song matching. Your current data keeps working until then.")
                      : qsTr("songs.db is required to show your song data. Generate it now (this may take a few minutes).")
                wrapMode: Text.WordWrap
                color: Theme.textSecondary
                horizontalAlignment: Text.AlignHCenter
            }

            Text {
                Layout.fillWidth: true
                Layout.preferredHeight: 40
                text: dbMissingPopup.helpText
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                color: Theme.textSecondary
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Basic.Button {
                    id: generateNowBtn
                    Layout.fillWidth: true
                    text: dbMissingPopup.outdated ? qsTr("Rebuild Now") : qsTr("Generate Now")
                    hoverEnabled: true
                    onHoveredChanged: {
                        if (hovered) {
                            dbMissingPopup.helpText = dbMissingPopup.outdated
                                ? qsTr("Rebuild songs.db in the new format now. This may take a few minutes.")
                                : qsTr("Start generating songs.db now. This may take a few minutes.")
                        } else if (!generateLaterBtn.hovered) {
                            dbMissingPopup.helpText = qsTr("Hover over an option to see details.")
                        }
                    }
                    onClicked: {
                        dbMissingPopup.close()
                        if (startupHandler) {
                            startupHandler.startInitialLoad()
                        }
                    }
                    background: Rectangle { color: Theme.bgButton; radius: 8 }
                    contentItem: Text {
                        text: parent.text
                        color: parent.enabled ? Theme.textPrimary : Theme.textDisabled
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                }

                Basic.Button {
                    id: generateLaterBtn
                    Layout.fillWidth: true
                    text: dbMissingPopup.outdated ? qsTr("Later") : qsTr("Generate Later")
                    hoverEnabled: true
                    onHoveredChanged: {
                        if (hovered) {
                            dbMissingPopup.helpText = dbMissingPopup.outdated
                                ? qsTr("Keep using the current data. You can rebuild it later in the Settings tab.")
                                : qsTr("Skip for now. You can generate it later in the Settings tab.")
                        } else if (!generateNowBtn.hovered) {
                            dbMissingPopup.helpText = qsTr("Hover over an option to see details.")
                        }
                    }
                    onClicked: {
                        dbMissingPopup.close()
                        window.isLoading = false
                    }
                    background: Rectangle { color: Theme.bgButton; radius: 8 }
                    contentItem: Text {
                        text: parent.text
                        color: parent.enabled ? Theme.textPrimary : Theme.textDisabled
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                }
            }
        }
    }

    Connections {
        target: startupHandler
        function onLoadingStarted() {
            window.isLoading = true
        }
        function onLoadingFinished() {
            window.isLoading = false
            if (settingsHandler) {
                settingsHandler.settingsChanged() // isSongsDbExisting 프로퍼티 갱신을 유도
            }
            // Refresh handlers only after songs.db was actually (re)built. When it already existed at launch,
            // StatsHandler/StatisticsHandler have loaded it in their constructors, so reloading is duplicate work.
            if (startupHandler && startupHandler.dbRebuilt) {
                if (statsHandler) {
                    statsHandler.refreshStats()
                }
                window.refreshStatisticsData()
            }
        }
        function onErrorOccurred(msg) {
            console.log("Loading error: " + msg)
            window.isLoading = false
        }
        function onSongsDbMissing() {
            // DB가 없을 때 팝업 표시
            dbMissingPopup.outdated = false
            window.isLoading = false
            dbMissingPopup.open()
        }
        function onSongsDbOutdated() {
            // DB는 있으나 구 스키마: 업데이트 안내(기존 데이터로 계속 동작)
            dbMissingPopup.outdated = true
            window.isLoading = false
            dbMissingPopup.open()
        }
    }
    
    // Refresh Home/Statistics tabs when Arcaea Online data is saved
    Connections {
        target: analysisHandler
        function onDataUpdated() {
            if (statsHandler) {
                statsHandler.refreshStats()
            }
            window.refreshStatisticsData()
        }
        function onSessionReset(message) {
            toastText.text = message
            toastAnimation.restart()
        }
    }

    // --- Toast Notification ---
    Rectangle {
        id: toastContainer
        width: toastText.implicitWidth + 40
        height: toastText.implicitHeight + 24
        radius: 20
        color: Theme.overlayDark

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 40

        opacity: 0
        scale: 0.85
        z: 100
        visible: opacity > 0

        Text {
            id: toastText
            anchors.centerIn: parent
            color: Theme.overlayText
            font.pixelSize: 14
            font.bold: true
            text: ""
        }

        // 말풍선 꼬리 (하단 중앙 삼각형)
        Canvas {
            property color fillColor: Theme.overlayDark
            width: 16; height: 8
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.bottom
            onFillColorChanged: requestPaint()
            onPaint: {
                var ctx = getContext("2d")
                ctx.fillStyle = fillColor
                ctx.beginPath()
                ctx.moveTo(0, 0)
                ctx.lineTo(8, 8)
                ctx.lineTo(16, 0)
                ctx.closePath()
                ctx.fill()
            }
        }

        SequentialAnimation {
            id: toastAnimation

            // 등장: 아래에서 위로 슬라이드 + 페이드인
            ParallelAnimation {
                NumberAnimation {
                    target: toastContainer; property: "opacity"
                    from: 0; to: 1; duration: 300
                    easing.type: Easing.OutCubic
                }
                NumberAnimation {
                    target: toastContainer; property: "scale"
                    from: 0.85; to: 1.0; duration: 300
                    easing.type: Easing.OutBack
                }
                NumberAnimation {
                    target: toastContainer; property: "anchors.bottomMargin"
                    from: 20; to: 40; duration: 300
                    easing.type: Easing.OutCubic
                }
            }

            // 3초 대기
            PauseAnimation { duration: 3000 }

            // 퇴장: 페이드아웃 + 축소
            ParallelAnimation {
                NumberAnimation {
                    target: toastContainer; property: "opacity"
                    from: 1; to: 0; duration: 400
                    easing.type: Easing.InCubic
                }
                NumberAnimation {
                    target: toastContainer; property: "scale"
                    from: 1.0; to: 0.85; duration: 400
                    easing.type: Easing.InCubic
                }
            }
        }
    }

    Rectangle {
        id: loadingOverlay
        anchors.fill: parent
        color: Theme.shadowNormal // Semi-transparent black
        z: 999
        visible: window.isLoading
        
        // Block input
        MouseArea { anchors.fill: parent }

        ColumnLayout {
            anchors.centerIn: parent
            spacing: 20
            
            BusyIndicator {
                Layout.alignment: Qt.AlignHCenter
                running: loadingOverlay.visible
                
                contentItem: Rectangle {
                    implicitWidth: 64
                    implicitHeight: 64
                    color: "transparent"
                    border.color: Theme.overlayText
                    border.width: 4
                    radius: 32
                    
                    Rectangle {
                        width: 12
                        height: 12
                        radius: 6
                        color: Theme.overlayText
                        x: 26
                        y: 4
                        
                        transform: Rotation {
                            origin.x: 6
                            origin.y: 28
                            angle: 0
                            
                            NumberAnimation on angle {
                                from: 0
                                to: 360
                                duration: 1000
                                loops: Animation.Infinite
                                running: loadingOverlay.visible
                            }
                        }
                    }
                }
            }
            
            Text {
                text: qsTr("Loading song data...")
                color: Theme.overlayText
                font.pixelSize: 24
                font.bold: true
                Layout.alignment: Qt.AlignHCenter
                style: Text.Outline
                styleColor: Theme.overlayDarker
            }
        }
    }
}
