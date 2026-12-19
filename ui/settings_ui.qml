// settings_ui.qml
// Separate window for Settings
import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Basic as Basic
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Window
import QtQuick.Dialogs

Window {
    id: settingsWindow
    width: 600
    height: 800
    minimumWidth: 600
    maximumWidth: 600
    minimumHeight: 600
    title: usesMacCocoaWindow ? "" : qsTr("Settings")
    color: Theme.bgWindow

    flags: usesAppWindowTitleBar ? (Qt.Dialog | Qt.WindowCloseButtonHint | Qt.WindowTitleHint) : (Qt.Dialog | Qt.WindowCloseButtonHint | Qt.WindowTitleHint | Qt.ExpandedClientAreaHint | Qt.NoTitleBarBackgroundHint)

    // 메인 윈도우 위에 고정되지 않도록 부모 관계 해제
    transientParent: null

    property QtObject nativeBridge: settingsNativeBridge
    property bool isNativeBridgeReady: nativeBridge ? nativeBridge.available : false

    property real safeAreaTop: usesMacCocoaWindow ? (nativeBridge ? nativeBridge.safeAreaTop : 0) : 0
    property real titleBarHeight: usesAppWindowTitleBar ? (nativeBridge ? nativeBridge.height : 0) : (usesMacCocoaWindow ? 40 : Math.max(40, safeAreaTop + 12))

    MouseArea {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: titleBarHeight
        acceptedButtons: Qt.LeftButton
        z: 999
        onPressed: settingsWindow.startSystemMove()
    }
    property bool isBridgeAttached: false

    function ensureBridgeAttached() {
        if ((!isBridgeAttached || (nativeBridge && !nativeBridge.available)) && visible) {
            bridgeManager.attachBridgeStyle(settingsNativeBridge, settingsWindow, 2)
            isBridgeAttached = true
        }
    }

    Component.onCompleted: {
        if (visible) {
            ensureBridgeAttached()
        }
    }

    onVisibleChanged: {
        if (visible) {
            ensureBridgeAttached()
            if (isNativeBridgeReady && nativeBridge) {
                nativeBridge.setDarkMode(Theme.isDarkMode)
                nativeBridge.refreshMetrics()
                updateNativeDragRegions()
                if (typeof nativeBridge.resetHoverState === "function") {
                    nativeBridge.resetHoverState()
                }
            }
        }
    }

    onClosing: function(close) {
        settingsWindow.hide()
        close.accepted = true
    }

    function resetScroll() {
        if (typeof scrollView !== "undefined" && scrollView && scrollView.contentItem) {
            scrollView.contentItem.contentY = 0
        }
    }

    Connections {
        target: nativeBridge
        function onAvailableChanged() {
            if (isNativeBridgeReady && nativeBridge) {
                nativeBridge.setDarkMode(Theme.isDarkMode)
                if (usesAppWindowTitleBar) {
                    settingsWindow.width = 600
                    settingsWindow.height = 800
                }
            }
        }
        function onMetricsChanged() {
            Qt.callLater(settingsWindow.updateNativeDragRegions);
        }
    }

    Connections {
        target: Theme
        function onIsDarkModeChanged() {
            if (nativeBridge) nativeBridge.setDarkMode(Theme.isDarkMode)
        }
    }

    function updateNativeDragRegions() {
        if (!usesAppWindowTitleBar || !isNativeBridgeReady) return;
        const dragRects = [{ x: 0, y: 0, width: settingsWindow.width, height: titleBarHeight }];
        if (nativeBridge) {
            nativeBridge.setDragRectangles(dragRects);
        }
    }
    onWidthChanged: { Qt.callLater(updateNativeDragRegions); }
    onHeightChanged: { Qt.callLater(updateNativeDragRegions); }

    function scrollToSection(sectionName) {
        if (sectionName === "excludedPacks") {
            Qt.callLater(function() {
                if (typeof excludedPacksSection !== "undefined" && typeof scrollView !== "undefined") {
                    var pos = excludedPacksSection.mapToItem(scrollView.contentItem, 0, 0)
                    var targetY = Math.max(0, Math.min(scrollView.contentHeight - scrollView.height, pos.y - 20))
                    scrollView.contentItem.contentY = targetY
                }
            })
        }
    }

    // No version fetch on visibility change — versions are stored in account_connections.json
    // and loaded on init via getSheetVersions()

    // Cache Migration Loading Modal
    property bool isMigrating: false
    property string pendingCachePath: ""
    property string cachePathModeHelpText: qsTr("Hover over an option to see details.")
    
    Connections {
        target: settingsHandler
        function onCacheMigrationStarting() {
            settingsWindow.isMigrating = true
            // Use Timer to give QML time to release file handles
            migrationTimer.start()
        }
        function onCacheMigrationFinished(error) {
            settingsWindow.isMigrating = false
            if (error !== "") {
                errorMessageText.text = error
                errorPopup.open()
            }
        }
        function onArcaeaOnlineConnectionChanged() {
            // Force property update by reassigning
            if (arcaeaButton) {
                arcaeaButton.isConnected = settingsHandler.isArcaeaOnlineConnected()
                arcaeaButton.isConnecting = settingsHandler.isArcaeaOnlineConnecting()
                arcaeaButton.connectionInfo = settingsHandler.getArcaeaOnlineConnectionInfo()
            }
        }
        function onGoogleSheetConnectionChanged() {
            // Force property update by reassigning
            if (googleButton) {
                googleButton.isConnected = settingsHandler.isGoogleSheetConnected()
                googleButton.connectionInfo = settingsHandler.getGoogleSheetConnectionInfo()
            }
            // Refresh all sheet binding state when connection changes
            if (sheetMgmtCard) {
                var connected = settingsHandler.isGoogleSheetConnected()
                sheetMgmtCard.isGoogleConnected = connected
                sheetMgmtCard.boundSheetInfo = settingsHandler.getBoundSheetInfo()
                sheetMgmtCard.isBinding = settingsHandler.isBindingSheet()
                // When disconnected, fully reset sheet state so UI reverts to "bind sheet" form
                if (!connected) {
                    sheetMgmtCard.sheetVersions = ({})
                    sheetMgmtCard.lastSynced = 0
                    sheetMgmtCard.isSending = false
                }
            }
        }
        function onSheetBindingChanged() {
            if (sheetMgmtCard) {
                sheetMgmtCard.boundSheetInfo = settingsHandler.getBoundSheetInfo()
                sheetMgmtCard.isBinding = settingsHandler.isBindingSheet()
                sheetMgmtCard.lastSynced = settingsHandler.getLastSyncedTime()
            }
        }
        function onSheetVersionsChanged() {
            if (sheetMgmtCard) {
                sheetMgmtCard.sheetVersions = settingsHandler.getSheetVersions()
            }
        }
        function onSendDataStatusChanged() {
            if (sheetMgmtCard) {
                sheetMgmtCard.isSending = settingsHandler.isSendingData()
                sheetMgmtCard.lastSynced = settingsHandler.getLastSyncedTime()
            }
        }
        function onSongDatabaseWriteConflictDetected(message) {
            songDbWriteConflictText.text = message
            songDbWriteConflictPopup.open()
        }
    }
    
    Timer {
        id: migrationTimer
        interval: 100  // Short delay to ensure image sources are cleared
        repeat: false
        onTriggered: {
            if (settingsHandler) settingsHandler.executeCacheMigration()
        }
    }
    
    // Modal Loading Overlay
    Rectangle {
        id: migrationOverlay
        anchors.fill: parent
        color: Theme.shadowNormal
        visible: settingsWindow.isMigrating
        z: 1000
        
        MouseArea {
            anchors.fill: parent
            // Block all mouse events
        }
        
        Rectangle {
            anchors.centerIn: parent
            width: 280
            height: 120
            radius: 16
            color: Theme.bgCard
            
            Column {
                anchors.centerIn: parent
                spacing: 16
                
                BusyIndicator {
                    running: settingsWindow.isMigrating
                    anchors.horizontalCenter: parent.horizontalCenter
                }
                
                Text {
                    text: qsTr("Moving cache files...")
                    font.pixelSize: 14
                    font.bold: true
                    color: Theme.textPrimary
                    anchors.horizontalCenter: parent.horizontalCenter
                }
            }
        }
    }
    
    // Error Popup
    Popup {
        id: errorPopup
        anchors.centerIn: parent
        width: 350
        height: errorContent.implicitHeight + 40
        modal: true
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        
        background: Rectangle {
            color: Theme.bgCard
            radius: 12
            border.color: Theme.statusOff
            border.width: 2
        }
        
        Column {
            id: errorContent
            anchors.fill: parent
            anchors.margins: 20
            spacing: 12
            
            Row {
                spacing: 6
                UiIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "warning"
                    size: 16
                    color: Theme.statusOff
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Migration Failed")
                    font.bold: true
                    font.pixelSize: 16
                    color: Theme.statusOff
                }
            }
            
            Text {
                id: errorMessageText
                wrapMode: Text.WordWrap
                width: parent.width
                color: Theme.textPrimary
            }
            
            Basic.Button {
                text: qsTr("OK")
                anchors.right: parent.right
                onClicked: errorPopup.close()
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
        id: songDbWriteConflictPopup
        anchors.centerIn: parent
        width: 420
        height: conflictContent.implicitHeight + 40
        modal: true
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

        background: Rectangle {
            color: Theme.bgCard
            radius: 12
            border.color: Theme.browserBtnBg
            border.width: 2
        }

        Column {
            id: conflictContent
            anchors.fill: parent
            anchors.margins: 20
            spacing: 12

            Row {
                spacing: 6
                UiIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "warning"
                    size: 16
                    color: Theme.browserBtnBg
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Concurrent Write Risk Detected")
                    font.bold: true
                    font.pixelSize: 16
                    color: Theme.browserBtnBg
                }
            }

            Text {
                id: songDbWriteConflictText
                width: parent.width
                wrapMode: Text.WordWrap
                color: Theme.textPrimary
            }

            Row {
                anchors.right: parent.right
                spacing: 8

                Basic.Button {
                    text: qsTr("Cancel")
                    onClicked: songDbWriteConflictPopup.close()
                    background: Rectangle { color: Theme.bgButton; radius: 6 }
                    contentItem: Text {
                        text: parent.text
                        color: parent.enabled ? Theme.textPrimary : Theme.textDisabled
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                }

                Basic.Button {
                    text: qsTr("Force Update")
                    onClicked: {
                        songDbWriteConflictPopup.close()
                        if (settingsHandler) settingsHandler.forceUpdateSongDatabase()
                    }
                    background: Rectangle { color: Theme.browserBtnBg; radius: 6 }
                    contentItem: Text {
                        text: qsTr("Force Update")
                        color: Theme.bgCard
                        font.bold: true
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                }
            }
        }
    }

    Dialog {
        id: cachePathModeDialog
        parent: settingsWindow.contentItem
        anchors.centerIn: parent
        width: 500
        height: cachePathModeContent.implicitHeight + 24
        modal: true
        padding: 0
        closePolicy: Popup.NoAutoClose
        onClosed: {
            settingsWindow.pendingCachePath = ""
            settingsWindow.cachePathModeHelpText = qsTr("Hover over an option to see details.")
        }

        background: Rectangle {
            color: Theme.bgCard
            radius: 12
            border.color: Theme.borderCard
            border.width: 1
        }

        ColumnLayout {
            id: cachePathModeContent
            anchors.fill: parent
            anchors.margins: 12
            spacing: 14

            RowLayout {
                Layout.fillWidth: true

                Text {
                    Layout.fillWidth: true
                    text: qsTr("Which cache path data would you like to use?")
                    font.bold: true
                    font.pixelSize: 16
                    color: Theme.textPrimary
                    wrapMode: Text.WordWrap
                }

                Basic.Button {
                    hoverEnabled: true
                    onClicked: cachePathModeDialog.close()
                    background: Rectangle {
                        color: parent.hovered ? Theme.hoverOverlay : "transparent"
                        radius: 12
                    }
                    contentItem: Item {
                        implicitWidth: 14; implicitHeight: 14
                        UiIcon {
                            anchors.centerIn: parent
                            name: "close"
                            size: 14
                            color: parent.parent.enabled ? Theme.textPrimary : Theme.textDisabled
                        }
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                Layout.preferredHeight: 72
                text: settingsWindow.cachePathModeHelpText
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                color: Theme.textSecondary
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Basic.Button {
                    id: useOldCacheDataButton
                    Layout.fillWidth: true
                    text: qsTr("Use data from old cache path")
                    hoverEnabled: true
                    onHoveredChanged: {
                        if (hovered) {
                            settingsWindow.cachePathModeHelpText =
                                qsTr("Move ArcaeaNap data from your current cache path to the new one.\nExisting files in the new path will be overwritten.")
                        } else if (!useNewCacheDataButton.hovered) {
                            settingsWindow.cachePathModeHelpText = qsTr("Hover over an option to see details.")
                        }
                    }
                    onClicked: {
                        if (settingsHandler && settingsWindow.pendingCachePath !== "") {
                            settingsHandler.prepareCacheMigration(settingsWindow.pendingCachePath)
                        }
                        cachePathModeDialog.close()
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
                    id: useNewCacheDataButton
                    Layout.fillWidth: true
                    text: qsTr("Use data from new cache path")
                    hoverEnabled: true
                    onHoveredChanged: {
                        if (hovered) {
                            settingsWindow.cachePathModeHelpText =
                                qsTr("Use ArcaeaNap data already in the new cache path.\nNothing will be copied or deleted.\nRecommended for multi-client setups.")
                        } else if (!useOldCacheDataButton.hovered) {
                            settingsWindow.cachePathModeHelpText = qsTr("Hover over an option to see details.")
                        }
                    }
                    onClicked: {
                        if (settingsHandler && settingsWindow.pendingCachePath !== "") {
                            settingsHandler.switchCachePathOnly(settingsWindow.pendingCachePath)
                        }
                        cachePathModeDialog.close()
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

    Item {
        id: settingsScrollArea
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.top: parent.top

        ScrollView {
            id: scrollView
            anchors.fill: parent
            contentWidth: availableWidth
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ScrollBar.vertical.policy: ScrollBar.AlwaysOff
            clip: true
            padding: 40
        
        TapHandler {
            onTapped: {
                profileDescArea.focus = false
                profileDescArea.deselect()
            }
        }

        ColumnLayout {
            width: scrollView.availableWidth
            spacing: 30

            // --- 0. Appearance Section ---
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: appearanceLayout.implicitHeight + 60
                color: Theme.bgCard
                radius: 20
                border.color: Theme.borderCard; border.width: 1

                ColumnLayout {
                    id: appearanceLayout
                    anchors.fill: parent
                    anchors.margins: 30
                    spacing: 24

                    Text { text: qsTr("Appearance"); font.bold: true; font.pixelSize: 18; color: Theme.textPrimary }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 20
                        Text { text: qsTr("Theme"); font.bold: true; color: Theme.textPrimary }
                        Item { Layout.fillWidth: true }

                        ThemeModeSelector {
                            mode: typeof themeHandler === "undefined" || !themeHandler ? "system" : themeHandler.themeMode
                            onModeRequested: function(requestedMode) {
                                if (typeof themeHandler !== "undefined" && themeHandler)
                                    themeHandler.setThemeMode(requestedMode)
                            }
                        }
                    }
                }
            }

            // --- 1. General Section ---
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: generalLayout.implicitHeight + 60
                color: Theme.bgCard
                radius: 20
                border.color: Theme.borderCard; border.width: 1

                ColumnLayout {
                    id: generalLayout
                    anchors.fill: parent
                    anchors.margins: 30
                    spacing: 24

                    // Header
                    Text { text: qsTr("General"); font.bold: true; font.pixelSize: 18; color: Theme.textPrimary }

                    // Account Connections
                    Text { text: qsTr("Account Connections"); font.bold: true; color: Theme.textPrimary }
                    RowLayout {
                        spacing: 20
                        
                        // Arcaea Online Button
                        Rectangle {
                            id: arcaeaButton
                            width: 200; height: 80
                            radius: 10
                            color: isConnected ? Theme.arcaeaBg : Theme.bgButton
                            Behavior on color { PropertyAction {} }
                            
                            property bool isConnected: settingsHandler ? settingsHandler.isArcaeaOnlineConnected() : false
                            property bool isConnecting: settingsHandler ? settingsHandler.isArcaeaOnlineConnecting() : false
                            property var connectionInfo: settingsHandler ? settingsHandler.getArcaeaOnlineConnectionInfo() : ({})
                            
                            Column {
                                anchors.centerIn: parent
                                spacing: 4
                                
                                Text { 
                                    text: "Arcaea Online"
                                    font.bold: true
                                    font.pixelSize: 14
                                    color: arcaeaButton.isConnected ? Theme.accent : Theme.titleOff
                                    anchors.horizontalCenter: parent.horizontalCenter
                                }
                                
                                Text {
                                    visible: arcaeaButton.isConnected
                                    text: {
                                        var info = arcaeaButton.connectionInfo
                                        if (!info || Object.keys(info).length === 0) return ""
                                        var displayName = info.name || info.user_id || ""
                                        if (displayName && info.formatted_date) {
                                            return displayName + "\n" + info.formatted_date
                                        }
                                        return displayName
                                    }
                                    font.pixelSize: 10
                                    color: Theme.settingsTextMuted
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    horizontalAlignment: Text.AlignHCenter
                                }
                                
                                Text {
                                    visible: !arcaeaButton.isConnected
                                    text: qsTr("Not Connected")
                                    font.pixelSize: 11
                                    color: Theme.statusOff
                                    anchors.horizontalCenter: parent.horizontalCenter
                                }
                            }
                            
                            // Hover overlay
                            Rectangle {
                                anchors.fill: parent
                                color: Theme.shadowNormal
                                radius: parent.radius
                                visible: arcaeaButtonMouseArea.containsMouse || arcaeaButton.isConnecting
                                
                                Text {
                                    anchors.centerIn: parent
                                    text: {
                                        if (arcaeaButton.isConnecting) return qsTr("Cancel")
                                        return arcaeaButton.isConnected ? qsTr("Disconnect") : qsTr("Connect")
                                    }
                                    color: {
                                        if (arcaeaButton.isConnecting) {
                                            return arcaeaButtonMouseArea.containsMouse ? "white" : Theme.toggleBorderOff
                                        }
                                        return "white"
                                    }
                                    font.bold: true
                                    font.pixelSize: arcaeaButton.isConnecting ? 12 : 14
                                    visible: true
                                }
                            }

                            SpinnerIndicator {
                                anchors.centerIn: parent
                                width: 64; height: 64
                                lineWidth: 3
                                strokeColor: "white"
                                radiusOffset: 4
                                running: arcaeaButton.isConnecting
                            }

                            MouseArea {
                                id: arcaeaButtonMouseArea
                                anchors.fill: parent
                                cursorShape: arcaeaButton.isConnecting ? Qt.ArrowCursor : Qt.PointingHandCursor
                                hoverEnabled: true
                                onClicked: {
                                    if (arcaeaButton.isConnecting) {
                                        if (settingsHandler) settingsHandler.cancelArcaeaOnlineConnection()
                                        return
                                    }
                                    if (arcaeaButton.isConnected) {
                                        disconnectArcaeaDialog.open()
                                    } else {
                                        if (settingsHandler) settingsHandler.connectArcaeaOnline()
                                    }
                                }
                            }
                        }
                        
                        // Google Sheet Button
                        Rectangle {
                            id: googleButton
                            width: 200; height: 80
                            radius: 10
                            color: isConnected ? Theme.googleBg : Theme.bgButton
                            Behavior on color { PropertyAction {} }
                            
                            property bool isConnected: settingsHandler ? settingsHandler.isGoogleSheetConnected() : false
                            property var connectionInfo: settingsHandler ? settingsHandler.getGoogleSheetConnectionInfo() : ({})
                            
                            Column {
                                anchors.centerIn: parent
                                spacing: 4
                                
                                Text { 
                                    text: "Google Sheet"
                                    font.bold: true
                                    font.pixelSize: 14
                                    color: googleButton.isConnected ? Theme.googleTitle : Theme.titleOff
                                    anchors.horizontalCenter: parent.horizontalCenter
                                }
                                
                                Text {
                                    visible: googleButton.isConnected
                                    text: {
                                        var info = googleButton.connectionInfo
                                        if (!info || Object.keys(info).length === 0) return ""
                                        if (info.user_email) {
                                            if (info.formatted_date) {
                                                return info.user_email + "\n" + info.formatted_date
                                            }
                                            return info.user_email
                                        }
                                        return ""
                                    }
                                    font.pixelSize: 10
                                    color: Theme.settingsTextMuted
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    horizontalAlignment: Text.AlignHCenter
                                }
                                
                                Text {
                                    visible: !googleButton.isConnected
                                    text: qsTr("Not Connected")
                                    font.pixelSize: 11
                                    color: Theme.statusOff
                                    anchors.horizontalCenter: parent.horizontalCenter
                                }
                            }
                            
                            // Hover overlay
                            Rectangle {
                                anchors.fill: parent
                                color: Theme.shadowNormal
                                radius: parent.radius
                                visible: googleButtonMouseArea.containsMouse
                                z: 10
                                
                                Text {
                                    anchors.centerIn: parent
                                    text: googleButton.isConnected ? qsTr("Disconnect") : qsTr("Connect")
                                    color: Theme.overlayText
                                    font.bold: true
                                    font.pixelSize: 14
                                    z: 1
                                }
                            }
                            
                            MouseArea {
                                id: googleButtonMouseArea
                                z: 20
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                hoverEnabled: true
                                onClicked: {
                                    if (googleButton.isConnected) {
                                        disconnectGoogleDialog.open()
                                    } else {
                                        if (settingsHandler) settingsHandler.connectGoogleSheet()
                                    }
                                }
                            }
                        }
                    }
                    
                    // Disconnect confirmation dialogs
                    Dialog {
                        id: disconnectArcaeaDialog
                        title: qsTr("Disconnect Account")
                        parent: settingsWindow.contentItem
                        anchors.centerIn: parent
                        width: 300
                        height: 140
                        modal: true
                        
                        background: Rectangle {
                            color: Theme.bgCard
                            radius: 12
                            border.color: Theme.borderCard
                            border.width: 1
                        }
                        
                        Column {
                            spacing: 20
                            anchors.fill: parent
                            anchors.margins: 20
                            
                            Text {
                                text: qsTr("Disconnect Arcaea Online?")
                                wrapMode: Text.WordWrap
                                width: parent.width
                                color: Theme.textPrimary
                            }
                            
                            RowLayout {
                                anchors.right: parent.right
                                spacing: 10
                                
                                Basic.Button {
                                    text: qsTr("Cancel")
                                    onClicked: disconnectArcaeaDialog.close()
                                    background: Rectangle { color: Theme.bgButton; radius: 6 }
                                    contentItem: Text {
                                        text: parent.text
                                        color: parent.enabled ? Theme.textPrimary : Theme.textDisabled
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                }
                                
                                Basic.Button {
                                    text: qsTr("Disconnect")
                                    onClicked: {
                                        if (settingsHandler) settingsHandler.disconnectArcaeaOnline()
                                        disconnectArcaeaDialog.close()
                                    }
                                    background: Rectangle { color: Theme.statusOff; radius: 6 }
                                    contentItem: Text {
                                        text: parent.text
                                        color: Theme.bgCard
                                        font.bold: true
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                }
                            }
                        }
                    }
                    
                    Dialog {
                        id: disconnectGoogleDialog
                        title: qsTr("Disconnect Account")
                        parent: settingsWindow.contentItem
                        anchors.centerIn: parent
                        width: 300
                        height: 140
                        modal: true
                        
                        background: Rectangle {
                            color: Theme.bgCard
                            radius: 12
                            border.color: Theme.borderCard
                            border.width: 1
                        }
                        
                        Column {
                            spacing: 20
                            anchors.fill: parent
                            anchors.margins: 20
                            
                            Text {
                                text: qsTr("Disconnect Google Sheet?")
                                wrapMode: Text.WordWrap
                                width: parent.width
                                color: Theme.textPrimary
                            }
                            
                            RowLayout {
                                anchors.right: parent.right
                                spacing: 10
                                
                                Basic.Button {
                                    text: qsTr("Cancel")
                                    onClicked: disconnectGoogleDialog.close()
                                    background: Rectangle { color: Theme.bgButton; radius: 6 }
                                    contentItem: Text {
                                        text: parent.text
                                        color: parent.enabled ? Theme.textPrimary : Theme.textDisabled
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                }
                                
                                Basic.Button {
                                    text: qsTr("Disconnect")
                                    onClicked: {
                                        if (settingsHandler) settingsHandler.disconnectGoogleSheet()
                                        disconnectGoogleDialog.close()
                                    }
                                    background: Rectangle { color: Theme.statusOff; radius: 6 }
                                    contentItem: Text {
                                        text: parent.text
                                        color: Theme.bgCard
                                        font.bold: true
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                }
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

                    // Database Management
                    // Arcaea Consultant Sheet Section
                    Text { text: qsTr("Arcaea Consultant Sheet"); font.bold: true; color: Theme.textPrimary }
                    
                    // Sheet Management Card
                    Rectangle {
                        id: sheetMgmtCard
                        Layout.fillWidth: true
                        Layout.preferredHeight: sheetMgmtLayout.implicitHeight + 30
                        color: Theme.bgCard
                        radius: 12
                        border.color: Theme.borderCard; border.width: 1
                        
                        property bool isGoogleConnected: settingsHandler ? settingsHandler.isGoogleSheetConnected() : false
                        property var boundSheetInfo: settingsHandler ? settingsHandler.getBoundSheetInfo() : ({})
                        property bool isBinding: settingsHandler ? settingsHandler.isBindingSheet() : false
                        property bool isSending: settingsHandler ? settingsHandler.isSendingData() : false
                        property real lastSynced: settingsHandler ? settingsHandler.getLastSyncedTime() : 0
                        property var sheetVersions: settingsHandler ? settingsHandler.getSheetVersions() : ({})
                        property string parsedSheetVer: (sheetVersions && sheetVersions.sheet_ver) ? String(sheetVersions.sheet_ver) : "?"
                        property string parsedArcaeaVer: (sheetVersions && sheetVersions.arcaea_ver) ? String(sheetVersions.arcaea_ver) : "?"
                        property bool hasBoundSheet: !!(boundSheetInfo && boundSheetInfo.sheet_id && boundSheetInfo.sheet_id !== "")
                        property string boundSheetName: (boundSheetInfo && boundSheetInfo.sheet_name) ? boundSheetInfo.sheet_name : ""
                        
                        onBoundSheetInfoChanged: {
                            if (hasBoundSheet && (parsedSheetVer === '?' || parsedArcaeaVer === '?')) {
                                if (settingsHandler && !settingsHandler.isFetchingSheetVersions()) {
                                    settingsHandler.refreshSheetVersions()
                                }
                            }
                        }
                        
                        Component.onCompleted: {
                            if (hasBoundSheet && (parsedSheetVer === '?' || parsedArcaeaVer === '?')) {
                                if (settingsHandler && !settingsHandler.isFetchingSheetVersions()) {
                                    settingsHandler.refreshSheetVersions()
                                }
                            }
                        }
                        
                        ColumnLayout {
                            id: sheetMgmtLayout
                            anchors.fill: parent
                            anchors.margins: 15
                            spacing: 12
                            
                            // Header removed as requested
                            // Text { text: "Sheet Management"; font.bold: true; color: Theme.googleTitle; font.pixelSize: 13 }
                            
                            // State: No sheet bound - show Bind Sheet button
                            Basic.Button {
                                id: bindSheetButton
                                Layout.fillWidth: true
                                visible: !sheetMgmtCard.hasBoundSheet && !sheetMgmtCard.isBinding
                                text: qsTr("Bind Sheet")
                                onClicked: if (settingsHandler) settingsHandler.bindSheet()
                                background: Rectangle {
                                    color: bindSheetButton.down ? Theme.browserBtnBgDown : Theme.browserDesc
                                    radius: 8
                                }
                                contentItem: Text {
                                    text: bindSheetButton.text
                                    color: Theme.bgCard
                                    font.bold: true
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                }
                            }
                            
                            // State: Binding in progress
                            RowLayout {
                                Layout.fillWidth: true
                                visible: sheetMgmtCard.isBinding
                                spacing: 10
                                
                                BusyIndicator {
                                    width: 24; height: 24
                                    running: sheetMgmtCard.isBinding
                                }
                                Text {
                                    text: qsTr("Opening Google Picker...")
                                    color: Theme.settingsTextMuted
                                    font.pixelSize: 12
                                    Layout.fillWidth: true
                                }
                                Basic.Button {
                                    text: qsTr("Cancel")
                                    onClicked: if (settingsHandler) settingsHandler.cancelBindSheet()
                                    background: Rectangle { color: Theme.bgButton; radius: 6 }
                                    contentItem: Text { text: qsTr("Cancel"); color: Theme.textPrimary; font.pixelSize: 11; anchors.centerIn: parent }
                                }
                            }
                            
                            // State: Sheet bound - show sheet info + actions
                            ColumnLayout {
                                Layout.fillWidth: true
                                visible: sheetMgmtCard.hasBoundSheet && !sheetMgmtCard.isBinding
                                spacing: 10
                                
                                // Sheet title
                                Text {
                                    text: sheetMgmtCard.boundSheetName
                                    font.bold: true
                                    font.pixelSize: 14
                                    color: Theme.textPrimary
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                                
                                // Sheet versions + Open Sheet + Change icon
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    
                                    // Version Badges
                                    RowLayout {
                                        spacing: 8
                                        
                                        Rectangle {
                                            color: Theme.googleBg
                                            radius: 4
                                            implicitWidth: verRow1.implicitWidth + 16
                                            implicitHeight: verRow1.implicitHeight + 8
                                            
                                            RowLayout {
                                                id: verRow1
                                                anchors.centerIn: parent
                                                spacing: 4
                                                Text { text: qsTr("Sheet"); font.pixelSize: 11; color: Theme.googleTitle; font.bold: true }
                                                SpinnerIndicator {
                                                    implicitWidth: 11; implicitHeight: 11
                                                    lineWidth: 1.5
                                                    strokeColor: Theme.textPrimary
                                                    running: !sheetMgmtCard.parsedSheetVer || sheetMgmtCard.parsedSheetVer === '?'
                                                }
                                                Text {
                                                    text: sheetMgmtCard.parsedSheetVer || ''
                                                    font.pixelSize: 11; color: Theme.textPrimary
                                                    visible: sheetMgmtCard.parsedSheetVer && sheetMgmtCard.parsedSheetVer !== '?'
                                                }
                                            }
                                        }
                                        
                                        Rectangle {
                                            color: Theme.arcaeaBadgeBg
                                            radius: 4
                                            implicitWidth: verRow2.implicitWidth + 16
                                            implicitHeight: verRow2.implicitHeight + 8
                                            
                                            RowLayout {
                                                id: verRow2
                                                anchors.centerIn: parent
                                                spacing: 4
                                                Text { text: "Arcaea"; font.pixelSize: 11; color: Theme.arcaeaBadgeText; font.bold: true }
                                                SpinnerIndicator {
                                                    implicitWidth: 11; implicitHeight: 11
                                                    lineWidth: 1.5
                                                    strokeColor: Theme.textPrimary
                                                    running: !sheetMgmtCard.parsedArcaeaVer || sheetMgmtCard.parsedArcaeaVer === '?'
                                                }
                                                Text {
                                                    text: sheetMgmtCard.parsedArcaeaVer || ''
                                                    font.pixelSize: 11; color: Theme.textPrimary
                                                    visible: sheetMgmtCard.parsedArcaeaVer && sheetMgmtCard.parsedArcaeaVer !== '?'
                                                }
                                            }
                                        }
                                    }
                                    
                                    Item { Layout.fillWidth: true }
                                    
                                    // Open Sheet button
                                    Basic.Button {
                                        text: qsTr("Open Sheet")
                                        onClicked: if (settingsHandler) settingsHandler.openBoundSheet()
                                        background: Rectangle { color: Theme.btnOpenBg; radius: 4; border.color: Theme.btnOpenBorder }
                                        contentItem: Text { text: qsTr("Open Sheet"); color: Theme.btnOpenText; font.pixelSize: 11; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
                                        implicitHeight: 26
                                    }
                                    
                                    // Change sheet icon button
                                    Basic.Button {
                                        onClicked: if (settingsHandler) settingsHandler.bindSheet()
                                        background: Rectangle { color: Theme.bgInput; radius: 4; border.color: Theme.borderCard }
                                        contentItem: Item { UiIcon { anchors.centerIn: parent; name: "refresh"; size: 14; color: Theme.textPrimary } }
                                        implicitWidth: 30; implicitHeight: 26
                                    }
                                }
                                
                                // Spacer for visual balance
                                Item { height: 4 }
                                
                                // Send Data button (full width)
                                Basic.Button {
                                    id: sendDataButton
                                    Layout.fillWidth: true
                                    enabled: !sheetMgmtCard.isSending
                                    onClicked: if (settingsHandler) settingsHandler.sendData()
                                    background: Rectangle {
                                        color: {
                                            if (!sendDataButton.enabled) return Theme.btnDisabled
                                            return sendDataButton.down ? Theme.btnSendPressed : Theme.btnSendBg
                                        }
                                        radius: 8
                                    }
                                    contentItem: RowLayout {
                                        spacing: 8
                                        Item { Layout.fillWidth: true }
                                        SpinnerIndicator {
                                            Layout.preferredWidth: 14
                                            Layout.preferredHeight: 14
                                            lineWidth: 2
                                            strokeColor: "white"
                                            radiusOffset: 1.5
                                            running: sheetMgmtCard.isSending
                                        }
                                        Text {
                                            text: sheetMgmtCard.isSending ? qsTr("Sending...") : qsTr("Send Data")
                                            color: Theme.bgCard
                                            font.bold: true
                                            horizontalAlignment: Text.AlignHCenter
                                            verticalAlignment: Text.AlignVCenter
                                        }
                                        Item { Layout.fillWidth: true }
                                    }
                                }
                                
                                // Last synced info
                                Text {
                                    text: {
                                        if (sheetMgmtCard.lastSynced <= 0) return qsTr("Last synced: Never")
                                        var date = new Date(sheetMgmtCard.lastSynced * 1000)
                                        return qsTr("Last synced: %1").arg(Qt.formatDateTime(date, "yyyy-MM-dd hh:mm"))
                                    }
                                    font.pixelSize: 11
                                    color: Theme.settingsTextMuted
                                }
                            }
                        }
                        
                        // Disabled overlay when Google account not connected
                        Rectangle {
                            anchors.fill: parent
                            color: Theme.overlayLight
                            radius: parent.radius
                            visible: !sheetMgmtCard.isGoogleConnected
                            
                            Text {
                                anchors.centerIn: parent
                                text: qsTr("Connect Google account first")
                                font.pixelSize: 12
                                color: Theme.textLight
                                font.italic: true
                            }
                            
                            MouseArea {
                                anchors.fill: parent
                                // Block all interactions
                            }
                        }
                    }

                    // Titlebar & Song Header Consultant Sheet Shortcuts (placed below card without divider)
                    ColumnLayout {
                        id: titlebarLinkTargetGroup
                        Layout.fillWidth: true
                        Layout.topMargin: 2
                        spacing: 8
                        property string currentTarget: settingsHandler ? settingsHandler.getConsultantSheetTarget() : "main"
                        property bool isSheetReady: Boolean(settingsHandler && settingsHandler.isGoogleSheetConnected() && settingsHandler.hasBoundSheet())

                        Connections {
                            target: settingsHandler
                            function onConsultantSheetTargetChanged(target) {
                                titlebarLinkTargetGroup.currentTarget = target
                            }
                            function onShowTitlebarShortcutChanged(show) {
                                showWebsiteShortcutCheckBox.checked = show
                            }
                            function onShowSongHeaderShortcutChanged(show) {
                                showSongHeaderShortcutCheckBox.checked = show
                            }
                        }

                        ThemedCheckBox {
                            id: showWebsiteShortcutCheckBox
                            text: qsTr("Show Website Shortcut in Titlebar")
                            enabled: titlebarLinkTargetGroup.isSheetReady
                            opacity: enabled ? 1.0 : 0.4
                            checked: settingsHandler ? settingsHandler.getShowTitlebarShortcut() : true
                            onCheckedChanged: if (settingsHandler) settingsHandler.setShowTitlebarShortcut(checked)

                            Behavior on opacity {
                                NumberAnimation { duration: 150 }
                            }
                        }

                        Flow {
                            Layout.fillWidth: true
                            Layout.leftMargin: 4
                            spacing: 10
                            enabled: titlebarLinkTargetGroup.isSheetReady && showWebsiteShortcutCheckBox.checked
                            opacity: enabled ? 1.0 : 0.4

                            Behavior on opacity {
                                NumberAnimation { duration: 150 }
                            }

                            ThemedRadioButton {
                                text: qsTr("Main")
                                checked: titlebarLinkTargetGroup.currentTarget === "main"
                                onToggled: if (checked && settingsHandler) settingsHandler.setConsultantSheetTarget("main")
                            }
                            ThemedRadioButton {
                                text: qsTr("PTT Analysis")
                                checked: titlebarLinkTargetGroup.currentTarget === "ptt_analysis"
                                onToggled: if (checked && settingsHandler) settingsHandler.setConsultantSheetTarget("ptt_analysis")
                            }
                            ThemedRadioButton {
                                text: qsTr("Statistics")
                                checked: titlebarLinkTargetGroup.currentTarget === "statistics"
                                onToggled: if (checked && settingsHandler) settingsHandler.setConsultantSheetTarget("statistics")
                            }
                            ThemedRadioButton {
                                text: qsTr("Score")
                                checked: titlebarLinkTargetGroup.currentTarget === "score"
                                onToggled: if (checked && settingsHandler) settingsHandler.setConsultantSheetTarget("score")
                            }
                            ThemedRadioButton {
                                text: qsTr("CC Table")
                                checked: titlebarLinkTargetGroup.currentTarget === "cc_table"
                                onToggled: if (checked && settingsHandler) settingsHandler.setConsultantSheetTarget("cc_table")
                            }
                            ThemedRadioButton {
                                text: qsTr("Tools")
                                checked: titlebarLinkTargetGroup.currentTarget === "tools"
                                onToggled: if (checked && settingsHandler) settingsHandler.setConsultantSheetTarget("tools")
                            }
                        }

                        ThemedCheckBox {
                            id: showSongHeaderShortcutCheckBox
                            Layout.topMargin: 4
                            text: qsTr("Show Search Shortcut in Song Header")
                            enabled: titlebarLinkTargetGroup.isSheetReady
                            opacity: enabled ? 1.0 : 0.4
                            checked: settingsHandler ? settingsHandler.getShowSongHeaderShortcut() : true
                            onCheckedChanged: if (settingsHandler) settingsHandler.setShowSongHeaderShortcut(checked)

                            Behavior on opacity {
                                NumberAnimation { duration: 150 }
                            }
                        }
                    }
                    
                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

                    // Database Management
                    Text {
                        text: settingsHandler && settingsHandler.isSongsDbExisting ? qsTr("Song Database") : qsTr("Generate Song Database")
                        font.bold: true; color: Theme.textPrimary
                    }
                    
                    Rectangle {
                        Layout.fillWidth: true
                        height: 50
                        radius: 10
                        color: Theme.arcaeaBadgeBg
                        border.color: Theme.dbCardBorder
                        
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 20; anchors.rightMargin: 20
                            
                            Column {
                                spacing: 2
                                Text {
                                    text: settingsHandler && settingsHandler.isSongsDbExisting ? qsTr("Update Song Database") : qsTr("Generate Song Database")
                                    font.bold: true; color: Theme.dbTitle
                                }
                                Text {
                                    text: settingsHandler && settingsHandler.isSongsDbExisting ? qsTr("Rebuild song database from online sources") : qsTr("Generate song database from online sources")
                                    font.pixelSize: 11; color: Theme.dbTitle
                                }
                            }
                            
                            Item { Layout.fillWidth: true }
                            
                            Basic.Button {
                                id: updateDbButton
                                text: {
                                    if (settingsHandler && settingsHandler.isUpdatingSongDatabase()) {
                                        return qsTr("Updating...")
                                    }
                                    return settingsHandler && settingsHandler.isSongsDbExisting ? qsTr("Update") : qsTr("Generate")
                                }
                                enabled: !settingsHandler || !settingsHandler.isUpdatingSongDatabase()
                                onClicked: if (settingsHandler) settingsHandler.updateSongDatabase()

                                background: Rectangle {
                                    color: {
                                        if (!updateDbButton.enabled) return Theme.btnDisabled
                                        return updateDbButton.down ? Theme.dbBtnBgDown : Theme.dbBtnBg
                                    }
                                    radius: 6
                                }
                                contentItem: Text {
                                    text: updateDbButton.text
                                    color: Theme.bgCard
                                    font.bold: true
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                }
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

                    // Browser Setup
                    Text { text: qsTr("Browser"); font.bold: true; color: Theme.textPrimary }

                    Rectangle {
                        id: browserSetupCard
                        Layout.fillWidth: true
                        Layout.preferredHeight: browserSetupLayout.implicitHeight + 30
                        radius: 10
                        color: browserSetupCard.installed ? Theme.googleBg : Theme.bgInput
                        border.color: browserSetupCard.installed ? Theme.browserBorder : Theme.browserBorder
                        border.width: 1

                        property bool installed: settingsHandler ? settingsHandler.isBrowserInstalled() : false
                        property bool installing: settingsHandler ? settingsHandler.isInstallingBrowser() : false
                        property string installLog: ""

                        Connections {
                            target: settingsHandler
                            function onBrowserInstallStatusChanged() {
                                browserSetupCard.installed = settingsHandler.isBrowserInstalled()
                                browserSetupCard.installing = settingsHandler.isInstallingBrowser()
                                if (!browserSetupCard.installing) {
                                    browserSetupCard.installLog = ""
                                }
                            }
                            function onBrowserInstallLogAdded(message) {
                                browserSetupCard.installLog = message
                            }
                        }

                        ColumnLayout {
                            id: browserSetupLayout
                            anchors.fill: parent
                            anchors.margins: 15
                            spacing: 10

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 10

                                Column {
                                    spacing: 2
                                    Text {
                                        text: browserSetupCard.installed ? qsTr("Chromium Installed") : qsTr("Chromium Not Installed")
                                        font.bold: true
                                        color: browserSetupCard.installed ? Theme.googleTitle : Theme.browserBtnBg
                                    }
                                    Text {
                                        text: browserSetupCard.installed
                                            ? qsTr("Browser is ready for analysis")
                                            : qsTr("Required for Arcaea Online analysis")
                                        font.pixelSize: 11
                                        color: browserSetupCard.installed ? Theme.browserDesc : Theme.browserBtnBg
                                    }
                                }

                                Item { Layout.fillWidth: true }

                                Basic.Button {
                                    id: installBrowserBtn
                                    text: {
                                        if (browserSetupCard.installing) return qsTr("Installing...")
                                        return browserSetupCard.installed ? qsTr("Reinstall") : qsTr("Install")
                                    }
                                    enabled: !browserSetupCard.installing
                                    onClicked: if (settingsHandler) settingsHandler.installBrowser()
                                    background: Rectangle {
                                        color: {
                                            if (!installBrowserBtn.enabled) return Theme.btnDisabled
                                            return installBrowserBtn.down ? Theme.browserBtnBg : Theme.browserBtnBg
                                        }
                                        radius: 6
                                    }
                                    contentItem: Text {
                                        text: installBrowserBtn.text
                                        color: Theme.bgCard
                                        font.bold: true
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                }
                            }

                            // Log output
                            Text {
                                visible: browserSetupCard.installing && browserSetupCard.installLog !== ""
                                Layout.fillWidth: true
                                text: browserSetupCard.installLog
                                font.pixelSize: 11
                                color: Theme.textSecondary
                                elide: Text.ElideRight
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

                    // Analyze Mode Toggle (S1: rounded sub-card with rotating G2 gradient border in December)
                    Item {
                        id: playCountSettingRow
                        objectName: "playCountSettingRow"
                        Layout.fillWidth: true
                        z: 20
                        property bool promoActive: typeof recapHandler !== "undefined" && recapHandler
                            ? recapHandler.promoVisible : false
                        property bool recapUnlocked: typeof recapHandler !== "undefined" && recapHandler
                            ? recapHandler.available : false
                        readonly property bool highlightActive: promoActive || recapUnlocked
                        property bool hovered: playCountSettingHover.hovered
                        readonly property bool hintShown: highlightActive && hovered
                        implicitHeight: playCountRowHeader.implicitHeight + (highlightActive ? 20 : 0)

                        // Hover-only hint sliding out from BEHIND the sub-card upward without expanding the ScrollView.
                        // Drawn at z: -1 (behind RecapPromoBorder at z: 0) while the row itself sits at z: 20 above
                        // the sibling divider above. A borderless soft-blurred backdrop sits strictly behind the text
                        // so only the divider right behind the letters fades out softly toward the edges.
                        Item {
                            id: settingsRecapPromoHintWrap
                            objectName: "settingsRecapPromoHintWrap"
                            z: -1
                            x: 12
                            width: Math.min(parent.width - 24, settingsRecapPromoHint.implicitWidth)
                            height: settingsRecapPromoHint.implicitHeight
                            y: playCountSettingRow.hintShown ? (-height - 6) : 0
                            opacity: playCountSettingRow.hintShown ? 1 : 0
                            visible: opacity > 0

                            Behavior on y { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                            RectangularShadow {
                                anchors.fill: settingsRecapPromoHint
                                anchors.leftMargin: -6
                                anchors.rightMargin: -6
                                anchors.topMargin: -2
                                anchors.bottomMargin: -2
                                radius: height / 2
                                blur: 14
                                spread: 0
                                color: Theme.alpha(Theme.bgCard, 0.92)
                            }

                            Text {
                                id: settingsRecapPromoHint
                                objectName: "settingsRecapPromoHint"
                                anchors.left: parent.left
                                anchors.right: parent.right
                                wrapMode: Text.Wrap
                                font.pixelSize: 12
                                color: Theme.accent
                                text: playCountSettingRow.recapUnlocked
                                    ? qsTr("Save this year's play counts before the annual reset")
                                    : qsTr("Analyze play counts to view your %1 Recap").arg(new Date().getFullYear())
                            }
                        }

                        RecapPromoBorder {
                            objectName: "settingsRecapPromoBorder"
                            z: 0
                            anchors.fill: parent
                            active: playCountSettingRow.highlightActive
                            visible: active
                            radius: 12
                            borderWidth: 1.5
                            innerColor: Theme.bgCard
                        }

                        HoverHandler {
                            id: playCountSettingHover
                        }

                        RowLayout {
                            id: playCountRowHeader
                            z: 1
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: playCountSettingRow.highlightActive ? 12 : 0
                            anchors.rightMargin: playCountSettingRow.highlightActive ? 12 : 0

                            ColumnLayout {
                                spacing: 4

                                RowLayout {
                                    spacing: 6
                                    Text {
                                        text: qsTr("Play Count Analyze Mode")
                                        font.bold: true
                                        color: Theme.textPrimary
                                    }

                                    UiIcon {
                                        name: "info"
                                        size: 14
                                        color: helpMouse.containsMouse ? Theme.accent : Theme.textLight

                                        MouseArea {
                                            id: helpMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                        }

                                        Basic.ToolTip {
                                            visible: helpMouse.containsMouse
                                            delay: 100
                                            timeout: -1 // 무기한 표시 (마우스가 떠나면 visible에 의해 사라짐)
                                            x: parent.width + 10
                                            y: -10

                                            contentItem: Text {
                                                text: qsTr("Arcaea Online resets 'Yearly Play Count' data annually on Jan 1st (00:00 GMT).\n\n") +
                                                      qsTr("Normally, the analyzer updates play count of a record only when a new score is found, for ensuring record consistency and preventing server strain. Enable this mode to temporarily bypass limits and update play counts for ALL songs.\n") +
                                                      qsTr("This is useful for archiving your complete yearly statistics before the reset.")
                                                font.pixelSize: 12
                                                color: Theme.bgCard
                                                wrapMode: Text.WordWrap
                                            }

                                            background: Rectangle {
                                                color: Theme.textPrimary
                                                radius: 6
                                                opacity: 0.95
                                            }

                                            width: 350
                                        }
                                    }
                                }
                            }

                            Item { Layout.fillWidth: true }

                            Item {
                                id: analyzeToggle
                                width: 48; height: 26
                                Layout.alignment: Qt.AlignRight
                                property bool checked: settingsHandler ? settingsHandler.getAnalyzeModeEnabled() : false

                                Connections {
                                    target: settingsHandler
                                    function onAnalyzeModeChanged(enabled) {
                                        analyzeToggle.checked = enabled
                                    }
                                }

                                Rectangle {
                                    id: toggleTrack
                                    anchors.fill: parent
                                    radius: 13
                                    color: analyzeToggle.checked ? Theme.accent : Theme.borderCard
                                    border.color: analyzeToggle.checked ? Theme.accent : Theme.toggleBorderOff
                                    Behavior on color { ColorAnimation { duration: 200 } }
                                    Behavior on border.color { ColorAnimation { duration: 200 } }

                                    Rectangle {
                                        width: 22; height: 22; radius: 11
                                        anchors.verticalCenter: parent.verticalCenter
                                        x: analyzeToggle.checked ? parent.width - width - 2 : 2
                                        color: Theme.bgCard

                                        Behavior on x { NumberAnimation { duration: 200; easing.type: Easing.InOutCubic } }
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        analyzeToggle.checked = !analyzeToggle.checked
                                        if (settingsHandler) settingsHandler.setAnalyzeModeEnabled(analyzeToggle.checked)
                                    }
                                }
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

                    // Language
                    ColumnLayout {
                        spacing: 8
                        Text { text: qsTr("Language"); font.bold: true; color: Theme.textPrimary }
                        RowLayout {
                            spacing: 10
                            Text { text: qsTr("Interface:"); color: Theme.textPrimary }
                            ThemedComboBox {
                                id: uiLanguageCombo
                                // Language names are written in their own language and never translated.
                                readonly property var languageOptions: [
                                    { value: "en", label: "English" },
                                    { value: "ko", label: "한국어" }
                                ]
                                optionLabels: languageOptions.map(function(o) { return o.label })
                                optionValues: languageOptions.map(function(o) { return o.value })
                                selectedValue: settingsHandler ? settingsHandler.getUiLanguage() : "en"
                                onOptionSelected: function(value) {
                                    if (settingsHandler) settingsHandler.setUiLanguage(value)
                                }
                            }
                        }
                        RowLayout {
                            spacing: 10
                            Text { text: qsTr("Song Title:"); color: Theme.textPrimary }
                            ThemedRadioButton {
                                text: "English"
                                checked: settingsHandler ? settingsHandler.getSongTitleLanguage() === 'en' : true
                                onToggled: if (checked && settingsHandler) settingsHandler.setSongTitleLanguage('en')
                            }
                            ThemedRadioButton {
                                text: "日本語"
                                checked: settingsHandler ? settingsHandler.getSongTitleLanguage() === 'jp' : false
                                onToggled: if (checked && settingsHandler) settingsHandler.setSongTitleLanguage('jp')
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

                    // Cache Path
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Text { text: qsTr("Cache Path"); font.bold: true; color: Theme.textPrimary }
                        Text { text: qsTr("Location where scores and images are stored"); font.pixelSize: 12; color: Theme.textMuted }
                        
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            
                            Basic.TextField {
                                id: cachePathField
                                Layout.fillWidth: true
                                text: settingsHandler ? settingsHandler.getCachePath() : ""
                                readOnly: true
                                color: Theme.textPrimary
                                selectionColor: Theme.accent
                                selectedTextColor: Theme.bgCard
                                placeholderTextColor: Theme.textPlaceholder
                                background: Rectangle {
                                    color: Theme.bgInput; radius: 8; border.width: 0
                                }
                                
                                // Update when cache path changes
                                Connections {
                                    target: settingsHandler
                                    function onCachePathChanged() {
                                        cachePathField.text = settingsHandler.getCachePath()
                                    }
                                }
                            }
                            
                            // Open folder button
                            Basic.Button {
                                background: Rectangle { color: Theme.bgButton; radius: 8 }
                                contentItem: Item {
                                    implicitWidth: 16; implicitHeight: 16
                                    UiIcon { anchors.centerIn: parent; name: "folder_open"; size: 16; color: Theme.textPrimary }
                                }
                                onClicked: if (settingsHandler) settingsHandler.openCacheFolder()
                                Basic.ToolTip { text: qsTr("Open folder"); visible: parent.hovered }
                            }
                            
                            // Change folder button
                            Basic.Button {
                                background: Rectangle { color: Theme.bgButton; radius: 8 }
                                contentItem: Item {
                                    implicitWidth: 16; implicitHeight: 16
                                    UiIcon { anchors.centerIn: parent; name: "folder_pen"; size: 16; color: Theme.textPrimary }
                                }
                                onClicked: folderDialog.open()
                                Basic.ToolTip { text: qsTr("Change folder"); visible: parent.hovered }
                            }
                        }
                    }

                    FolderDialog {
                        id: folderDialog
                        title: qsTr("Select Cache Directory")
                        onAccepted: {
                            settingsWindow.pendingCachePath = folderDialog.selectedFolder
                            settingsWindow.cachePathModeHelpText = qsTr("Hover over an option to see details.")
                            cachePathModeDialog.open()
                        }
                        onRejected: {
                            settingsWindow.pendingCachePath = ""
                        }
                    }
                }
            }

            // --- 2. Statistics Section ---
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: statisticsLayout.implicitHeight + 60
                color: Theme.bgCard
                radius: 20
                border.color: Theme.borderCard; border.width: 1

                ColumnLayout {
                    id: statisticsLayout
                    anchors.fill: parent
                    anchors.margins: 30
                    spacing: 24

                    Text { text: qsTr("Statistics"); font.bold: true; font.pixelSize: 18; color: Theme.textPrimary }

                    // Best Potential Mark
                    ColumnLayout {
                        spacing: 8
                        Text { text: qsTr("Best Potential Mark"); font.bold: true; color: Theme.textPrimary }
                        RowLayout {
                            spacing: 10
                            ThemedRadioButton {
                                text: qsTr("None")
                                checked: settingsHandler ? settingsHandler.getBestPotentialMark() === 'none' : true
                                onToggled: if (checked && settingsHandler) settingsHandler.setBestPotentialMark('none')
                            }
                            ThemedRadioButton {
                                text: "B10"
                                checked: settingsHandler ? settingsHandler.getBestPotentialMark() === '10' : false
                                onToggled: if (checked && settingsHandler) settingsHandler.setBestPotentialMark('10')
                            }
                            ThemedRadioButton {
                                text: "B30"
                                checked: settingsHandler ? settingsHandler.getBestPotentialMark() === '30' : false
                                onToggled: if (checked && settingsHandler) settingsHandler.setBestPotentialMark('30')
                            }
                            ThemedRadioButton {
                                text: "B50"
                                checked: settingsHandler ? settingsHandler.getBestPotentialMark() === '50' : false
                                onToggled: if (checked && settingsHandler) settingsHandler.setBestPotentialMark('50')
                            }
                            ThemedRadioButton {
                                text: "B100"
                                checked: settingsHandler ? settingsHandler.getBestPotentialMark() === '100' : false
                                onToggled: if (checked && settingsHandler) settingsHandler.setBestPotentialMark('100')
                            }
                            ThemedRadioButton {
                                text: qsTr("All")
                                checked: settingsHandler ? settingsHandler.getBestPotentialMark() === 'all' : false
                                onToggled: if (checked && settingsHandler) settingsHandler.setBestPotentialMark('all')
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

                    // Grid Score Display
                    ColumnLayout {
                        id: gridScoreDisplaySection
                        Layout.fillWidth: true
                        spacing: 8

                        function getEffectiveGridScoreOption() {
                            if (!settingsHandler) return "score"
                            if (typeof settingsHandler.getGridScoreDisplayOption === "function") {
                                var opt = String(settingsHandler.getGridScoreDisplayOption() || "score")
                                if (opt === "standard") return "score"
                                return opt
                            }
                            if (typeof settingsHandler.getGridScoreDisplayMode === "function") {
                                var mode = settingsHandler.getGridScoreDisplayMode()
                                if (mode === "percent") {
                                    var pm = (typeof settingsHandler.getGridPmDetailEnabled === "function")
                                        ? Boolean(settingsHandler.getGridPmDetailEnabled())
                                        : true
                                    return pm ? "percent_pm" : "percent"
                                }
                                return "score"
                            }
                            return "score"
                        }

                        function applyGridScoreOption(opt) {
                            if (!settingsHandler) return
                            if (typeof settingsHandler.setGridScoreDisplayOption === "function") {
                                settingsHandler.setGridScoreDisplayOption(opt)
                                return
                            }
                            if (typeof settingsHandler.setGridScoreDisplayMode === "function") {
                                if (opt === "score") {
                                    settingsHandler.setGridScoreDisplayMode('standard')
                                } else if (opt === "percent") {
                                    settingsHandler.setGridScoreDisplayMode('percent')
                                    if (typeof settingsHandler.setGridPmDetailEnabled === "function") {
                                        settingsHandler.setGridPmDetailEnabled(false)
                                    }
                                } else if (opt === "percent_pm") {
                                    settingsHandler.setGridScoreDisplayMode('percent')
                                    if (typeof settingsHandler.setGridPmDetailEnabled === "function") {
                                        settingsHandler.setGridPmDetailEnabled(true)
                                    }
                                }
                            }
                        }

                        function syncGridScoreRadios() {
                            var opt = getEffectiveGridScoreOption()
                            gridStandardScoreRadio.checked = (opt === "score" || opt === "standard")
                            gridPercentScoreRadio.checked = (opt === "percent")
                            gridPercentPmScoreRadio.checked = (opt === "percent_pm")
                        }

                        Text { text: qsTr("Grid Score Display"); font.bold: true; color: Theme.textPrimary }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            ThemedRadioButton {
                                id: gridStandardScoreRadio
                                text: qsTr("Standard Score (9,985,420)")
                                checked: gridScoreDisplaySection.getEffectiveGridScoreOption() === "score"
                                onToggled: if (checked) gridScoreDisplaySection.applyGridScoreOption("score")
                            }
                            ThemedRadioButton {
                                id: gridPercentScoreRadio
                                text: qsTr("Percentage (99.85)")
                                checked: gridScoreDisplaySection.getEffectiveGridScoreOption() === "percent"
                                onToggled: if (checked) gridScoreDisplaySection.applyGridScoreOption("percent")
                            }
                            ThemedRadioButton {
                                id: gridPercentPmScoreRadio
                                text: qsTr("Percentage + PM detail (MAX / -N)")
                                checked: gridScoreDisplaySection.getEffectiveGridScoreOption() === "percent_pm"
                                onToggled: if (checked) gridScoreDisplaySection.applyGridScoreOption("percent_pm")
                            }
                        }

                        Connections {
                            target: settingsHandler
                            ignoreUnknownSignals: true
                            function onGridScoreDisplayOptionChanged(opt) {
                                gridScoreDisplaySection.syncGridScoreRadios()
                            }
                            function onGridScoreDisplayModeChanged(mode) {
                                gridScoreDisplaySection.syncGridScoreRadios()
                            }
                            function onGridPmDetailEnabledChanged(enabled) {
                                gridScoreDisplaySection.syncGridScoreRadios()
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

                    // Pack Classification Mode
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Text { text: qsTr("Pack Classification Mode"); font.bold: true; color: Theme.textPrimary }
                        RowLayout {
                            spacing: 10
                            ThemedRadioButton {
                                id: strictRadio
                                text: qsTr("Strict")
                                checked: settingsHandler ? settingsHandler.getPackClassificationMode() === 'strict' : true
                                onToggled: if (checked && settingsHandler) settingsHandler.setPackClassificationMode('strict')
                            }
                            ThemedRadioButton {
                                id: conceptualRadio
                                text: qsTr("Conceptual")
                                checked: settingsHandler ? settingsHandler.getPackClassificationMode() === 'conceptual' : false
                                onToggled: if (checked && settingsHandler) settingsHandler.setPackClassificationMode('conceptual')
                            }
                        }
                        Text {
                            text: qsTr("Strict maintains separate packs. Conceptual merges append and associated songs into main packs.")
                            font.pixelSize: 12
                            color: Theme.textMuted
                            wrapMode: Text.WordWrap
                            Layout.fillWidth: true
                        }

                        Connections {
                            target: settingsHandler
                            function onPackClassificationModeChanged(mode) {
                                strictRadio.checked = (mode === 'strict')
                                conceptualRadio.checked = (mode === 'conceptual')
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

                    // Excluded Packs
                    ColumnLayout {
                        id: excludedPacksSection
                        Layout.fillWidth: true
                        spacing: 8

                        Text { text: qsTr("Excluded Packs"); font.bold: true; color: Theme.textPrimary }

                        Text {
                            text: qsTr("Songs belonging to excluded packs will be hidden from the Statistics tab.")
                            font.pixelSize: 12
                            color: Theme.textMuted
                            wrapMode: Text.WordWrap
                            Layout.fillWidth: true
                        }

                        Rectangle {
                            id: excludedPacksBox
                            Layout.fillWidth: true
                            height: 140
                            color: Theme.bgInput
                            border.color: Theme.borderDivider
                            border.width: 1
                            radius: 6
                            clip: true

                            ListView {
                                id: excludedPacksList
                                anchors.fill: parent
                                anchors.margins: 4
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds
                                interactive: contentHeight > height
                                spacing: 2
                                model: settingsHandler ? settingsHandler.excludedPacks : []

                                NumberAnimation {
                                    id: parentSmoothScrollAnim
                                    target: (typeof scrollView !== "undefined" && scrollView.contentItem) ? scrollView.contentItem : null
                                    property: "contentY"
                                    duration: 120
                                    easing.type: Easing.OutQuad
                                }

                                NumberAnimation {
                                    id: listSmoothScrollAnim
                                    target: excludedPacksList
                                    property: "contentY"
                                    duration: 120
                                    easing.type: Easing.OutQuad
                                }

                                WheelHandler {
                                    id: packListWheelHandler
                                    target: excludedPacksList
                                    enabled: excludedPacksList.interactive
                                    onWheel: function(event) {
                                        var isPixel = (event.pixelDelta.y !== 0)
                                        var rawDelta = isPixel ? event.pixelDelta.y : event.angleDelta.y
                                        if (rawDelta === 0) return

                                        // Native wheel 1-tick (angleDelta 120) corresponds to exactly 72px (0.6x)
                                        var delta = isPixel ? rawDelta : (rawDelta * 0.6)

                                        var isScrollable = excludedPacksList.contentHeight > excludedPacksList.height
                                        var canScrollUp = isScrollable && !excludedPacksList.atYBeginning && delta > 0
                                        var canScrollDown = isScrollable && !excludedPacksList.atYEnd && delta < 0

                                        if (canScrollUp || canScrollDown) {
                                            var maxY = Math.max(0, excludedPacksList.contentHeight - excludedPacksList.height)
                                            if (isPixel) {
                                                listSmoothScrollAnim.stop()
                                                excludedPacksList.contentY = Math.max(0, Math.min(maxY, excludedPacksList.contentY - delta))
                                            } else {
                                                var currentListY = listSmoothScrollAnim.running ? listSmoothScrollAnim.to : excludedPacksList.contentY
                                                var targetListY = Math.max(0, Math.min(maxY, currentListY - delta))
                                                listSmoothScrollAnim.stop()
                                                listSmoothScrollAnim.from = excludedPacksList.contentY
                                                listSmoothScrollAnim.to = targetListY
                                                listSmoothScrollAnim.start()
                                            }
                                            event.accepted = true
                                        } else {
                                            if (typeof scrollView !== "undefined" && scrollView.contentItem) {
                                                var parentMaxY = Math.max(0, scrollView.contentHeight - scrollView.height)
                                                if (isPixel) {
                                                    parentSmoothScrollAnim.stop()
                                                    scrollView.contentItem.contentY = Math.max(0, Math.min(parentMaxY, scrollView.contentItem.contentY - delta))
                                                } else {
                                                    var currentParentY = parentSmoothScrollAnim.running ? parentSmoothScrollAnim.to : scrollView.contentItem.contentY
                                                    var targetParentY = Math.max(0, Math.min(parentMaxY, currentParentY - delta))
                                                    parentSmoothScrollAnim.stop()
                                                    parentSmoothScrollAnim.from = scrollView.contentItem.contentY
                                                    parentSmoothScrollAnim.to = targetParentY
                                                    parentSmoothScrollAnim.start()
                                                }
                                                event.accepted = true
                                            } else {
                                                event.accepted = false
                                            }
                                        }
                                    }
                                }

                                delegate: Rectangle {
                                    width: excludedPacksList.width
                                    height: 28
                                    color: itemMouse.containsMouse ? Theme.bgItemHover : (index % 2 === 0 ? Qt.rgba(Theme.textPrimary.r, Theme.textPrimary.g, Theme.textPrimary.b, 0.04) : "transparent")
                                    radius: 4

                                    MouseArea {
                                        id: itemMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 18
                                        spacing: 8

                                        Text {
                                            text: modelData
                                            color: Theme.textPrimary
                                            font.pixelSize: 13
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                            verticalAlignment: Text.AlignVCenter
                                        }

                                        // '-' remove button (centered text, theme color, no scrollbar overlap)
                                        Rectangle {
                                            width: 18
                                            height: 18
                                            radius: 9
                                            color: removeMouse.containsMouse ? Theme.statusOff : Qt.rgba(Theme.statusOff.r, Theme.statusOff.g, Theme.statusOff.b, 0.15)
                                            border.color: Theme.statusOff
                                            border.width: 1
                                            Layout.alignment: Qt.AlignVCenter

                                            UiIcon {
                                                anchors.centerIn: parent
                                                name: "minus"
                                                size: 12
                                                color: removeMouse.containsMouse ? "#ffffff" : Theme.statusOff
                                            }

                                            MouseArea {
                                                id: removeMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (settingsHandler) {
                                                        settingsHandler.removeExcludedPack(modelData)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                footer: Rectangle {
                                    id: addFooterItem
                                    width: excludedPacksList.width
                                    height: 28
                                    color: addMouse.containsMouse ? Theme.bgItemHover : "transparent"
                                    radius: 4

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 18
                                        spacing: 8

                                        Rectangle {
                                            width: 18
                                            height: 18
                                            radius: 9
                                            color: addMouse.containsMouse ? Qt.darker(Theme.accent, 1.1) : Theme.accent
                                            Layout.alignment: Qt.AlignVCenter

                                            UiIcon {
                                                anchors.centerIn: parent
                                                name: "plus"
                                                size: 12
                                                color: "#ffffff"
                                            }
                                        }

                                        Text {
                                            text: qsTr("Add pack to exclude...")
                                            color: Theme.textMuted
                                            font.pixelSize: 13
                                            Layout.fillWidth: true
                                            verticalAlignment: Text.AlignVCenter
                                        }
                                    }

                                    MouseArea {
                                        id: addMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            packDropdownPopup.openDropdown(addFooterItem)
                                        }
                                    }
                                }

                                ScrollBar.vertical: ScrollBar {
                                    policy: ScrollBar.AsNeeded
                                }
                            }
                        }

                        // Dropdown popup with Search TextField
                        Popup {
                            id: packDropdownPopup
                            parent: Overlay.overlay
                            width: Math.min(280, Math.max(220, excludedPacksBox.width))
                            height: Math.min(260, Math.max(80, filteredAvailableList.length * 28 + 52))
                            padding: 6
                            modal: false
                            focus: true
                            closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

                            property var availableList: []
                            property string filterText: ""
                            readonly property var filteredAvailableList: {
                                if (!availableList || availableList.length === 0) return []
                                var q = filterText.trim().toLowerCase()
                                if (!q) return availableList
                                return availableList.filter(function(name) {
                                    return name.toLowerCase().indexOf(q) !== -1
                                })
                            }

                            function openDropdown(anchorItem) {
                                if (settingsHandler) {
                                    availableList = settingsHandler.getAvailablePacks()
                                } else {
                                    availableList = []
                                }
                                filterText = ""
                                if (dropdownSearchField) {
                                    dropdownSearchField.text = ""
                                }
                                var pos = anchorItem.mapToItem(Overlay.overlay, 0, anchorItem.height)
                                x = Math.min(pos.x, Overlay.overlay.width - width - 8)
                                y = Math.min(pos.y + 4, Overlay.overlay.height - height - 8)
                                open()
                                Qt.callLater(function() {
                                    if (dropdownSearchField) dropdownSearchField.forceActiveFocus()
                                })
                            }

                            background: Rectangle {
                                color: Theme.bgCard
                                border.color: Theme.borderDivider
                                border.width: 1
                                radius: 8
                            }

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 4

                                // Search TextField
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 30
                                    radius: 6
                                    color: Theme.bgInput
                                    border.color: dropdownSearchField.activeFocus ? Theme.accent : Theme.borderDivider
                                    border.width: 1

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        spacing: 6

                                        UiIcon {
                                            name: "search"
                                            size: 11
                                            color: Theme.textMuted
                                        }

                                        TextInput {
                                            id: dropdownSearchField
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            verticalAlignment: TextInput.AlignVCenter
                                            color: Theme.textPrimary
                                            font.pixelSize: 12
                                            clip: true
                                            text: packDropdownPopup.filterText
                                            onTextChanged: packDropdownPopup.filterText = text

                                            Text {
                                                text: qsTr("Search pack...")
                                                color: Theme.textMuted
                                                font.pixelSize: 12
                                                visible: !dropdownSearchField.text && !dropdownSearchField.activeFocus
                                                anchors.verticalCenter: parent.verticalCenter
                                            }
                                        }

                                        UiIcon {
                                            name: "close"
                                            size: 12
                                            color: Theme.textMuted
                                            visible: Boolean(dropdownSearchField.text)
                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    dropdownSearchField.text = ""
                                                    dropdownSearchField.forceActiveFocus()
                                                }
                                            }
                                        }
                                    }
                                }

                                // Dropdown ListView
                                ListView {
                                    id: dropdownList
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    clip: true
                                    model: packDropdownPopup.filteredAvailableList
                                    boundsBehavior: Flickable.StopAtBounds
                                    spacing: 2

                                    delegate: Rectangle {
                                        width: dropdownList.width
                                        height: 28
                                        color: dropItemMouse.containsMouse ? Theme.bgItemHover : "transparent"
                                        radius: 4

                                        Text {
                                            anchors.fill: parent
                                            anchors.leftMargin: 8
                                            anchors.rightMargin: 8
                                            verticalAlignment: Text.AlignVCenter
                                            text: modelData
                                            color: Theme.textPrimary
                                            font.pixelSize: 12
                                            elide: Text.ElideRight
                                        }

                                        MouseArea {
                                            id: dropItemMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (settingsHandler) {
                                                    settingsHandler.addExcludedPack(modelData)
                                                }
                                                packDropdownPopup.close()
                                            }
                                        }
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        visible: packDropdownPopup.filteredAvailableList.length === 0
                                        text: packDropdownPopup.availableList.length === 0 ? qsTr("No packs available") : qsTr("No matching packs")
                                        font.pixelSize: 11
                                        color: Theme.textMuted
                                    }

                                    ScrollBar.vertical: ScrollBar {
                                        policy: ScrollBar.AsNeeded
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // --- 3. Profile Section ---
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: profileLayout.implicitHeight + 60
                color: Theme.bgCard
                radius: 20
                border.color: Theme.borderCard; border.width: 1

                ColumnLayout {
                    id: profileLayout
                    anchors.fill: parent
                    anchors.margins: 30
                    spacing: 24

                    Text { text: qsTr("Profile"); font.bold: true; font.pixelSize: 18; color: Theme.textPrimary }

                    // Profile Actions & Image (Moved)
                    RowLayout {
                        id: profileImageRow
                        Layout.fillWidth: true
                        spacing: 20
                        property string profileImageSource: (settingsHandler && settingsHandler.getProfileImage()) ? settingsHandler.getProfileImage() : ""
                        Connections {
                            target: settingsHandler
                            function onSettingsChanged() {
                                profileImageRow.profileImageSource = (settingsHandler && settingsHandler.getProfileImage()) ? settingsHandler.getProfileImage() : ""
                            }
                        }
                        
                        Rectangle {
                            id: profileImageRect
                            width: 80; height: 80
                            color: Theme.bgButton
                            border.color: Theme.borderCard
                            clip: true
                            property bool hoverActive: false
                            
                            Image {
                                id: profileImageSettings
                                anchors.fill: parent
                                source: profileImageRow.profileImageSource ? ("file:///" + profileImageRow.profileImageSource.replace(/\\/g, '/')) : ""
                                fillMode: Image.PreserveAspectCrop
                                visible: source != ""
                            }
                            
                            Text {
                                anchors.centerIn: parent
                                text: qsTr("No\nImg")
                                font.pixelSize: 10
                                horizontalAlignment: Text.AlignHCenter
                                visible: profileImageSettings.status !== Image.Ready
                            }
                            
                            // Hover overlay: open file dialog on click
                            Rectangle {
                                anchors.fill: parent
                                color: Theme.shadowNormal
                                visible: profileImageRect.hoverActive
                                
                                UiIcon {
                                    anchors.centerIn: parent
                                    name: "image"
                                    color: Theme.overlayText
                                    size: 24
                                }
                            }

                            // Small clear (✕) button on hover, top-right
                            Rectangle {
                                id: profileImageClearButton
                                width: 22; height: 22
                                radius: 11
                                color: clearProfileImageMouse.containsMouse ? Theme.bgButton : Theme.bgHover
                                border.color: Theme.borderCard
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.topMargin: 4
                                anchors.rightMargin: 4
                                visible: profileImageRect.hoverActive && profileImageSettings.visible
                                z: 200

                                UiIcon {
                                    anchors.centerIn: parent
                                    name: "close"
                                    size: 12
                                    color: Theme.textSecondary
                                }

                                MouseArea {
                                    id: clearProfileImageMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (settingsHandler) settingsHandler.setProfileImage("")
                                    }
                                    onEntered: profileImageRect.hoverActive = true
                                    onExited: profileImageRect.hoverActive = profileImageMouse.containsMouse || clearProfileImageMouse.containsMouse
                                }
                            }
                            
                            MouseArea {
                                id: profileImageMouse
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                hoverEnabled: true
                                onEntered: profileImageRect.hoverActive = true
                                onExited: profileImageRect.hoverActive = profileImageMouse.containsMouse || clearProfileImageMouse.containsMouse
                                onClicked: fileDialog.open()
                            }
                        }
                        
                        ColumnLayout {
                            id: profileInfoLayout
                            
                            property var profileData: profileHandler ? profileHandler.getProfile() : {"connected": false}
                            
                            Connections {
                                target: profileHandler
                                function onProfileChanged() {
                                    profileInfoLayout.profileData = profileHandler.getProfile()
                                }
                            }
                            
                            ColumnLayout {
                                visible: profileInfoLayout.profileData.connected
                                spacing: 2
                                
                                Text {
                                    text: profileInfoLayout.profileData.name || qsTr("Unknown")
                                    font.pixelSize: 18
                                    font.bold: true
                                    color: Theme.textPrimary
                                }
                                RowLayout {
                                    spacing: 12
                                    Text {
                                        text: qsTr("ID: %1").arg(profileInfoLayout.profileData.user_code || qsTr("Unknown"))
                                        font.pixelSize: 13
                                        color: Theme.textSecondary
                                    }
                                    Text {
                                        text: qsTr("PTT: %1").arg(profileInfoLayout.profileData.rating !== undefined && profileInfoLayout.profileData.rating >= 0 ? (profileInfoLayout.profileData.rating / 1000).toFixed(3) : "-")
                                        font.pixelSize: 13
                                        color: Theme.textSecondary
                                    }
                                }
                                
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.maximumWidth: 320
                                    Layout.preferredHeight: 70
                                    color: Theme.bgCard
                                    border.color: profileDescArea.activeFocus ? Theme.browserDesc : Theme.borderCard
                                    radius: 4

                                    TextEdit {
                                        id: profileDescArea
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        text: settingsHandler ? settingsHandler.getProfileDescription() : ""
                                        font.pixelSize: 13
                                        color: Theme.textSecondary
                                        wrapMode: TextEdit.Wrap
                                        selectByMouse: true
                                        
                                        Text {
                                            text: qsTr("Write a short description (max 120 chars)...")
                                            color: Theme.textFaint
                                            font.pixelSize: 13
                                            visible: !profileDescArea.text
                                        }

                                        onTextChanged: {
                                            if (text.length > 120) {
                                                var cursor = cursorPosition;
                                                text = text.substring(0, 120);
                                                cursorPosition = cursor > 120 ? 120 : cursor;
                                            }
                                        }
                                        onActiveFocusChanged: {
                                            if (!activeFocus && settingsHandler) {
                                                settingsHandler.setProfileDescription(text)
                                            }
                                        }
                                    }
                                }
                            }
                            
                            Item {
                                Layout.preferredHeight: profileInfoLayout.profileData.connected ? 10 : 0
                            }
                        }
                        
                        FileDialog {
                            id: fileDialog
                            title: qsTr("Select Profile Image")
                            nameFilters: [qsTr("Image files (*.png *.jpg *.jpeg *.webp)")]
                            onAccepted: if (settingsHandler) settingsHandler.setProfileImage(fileDialog.selectedFile)
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

                    // Privacy Options
                    Text { text: qsTr("Privacy"); font.bold: true; color: Theme.textPrimary }
                    ColumnLayout {
                        spacing: 10
                        RowLayout {
                            spacing: 30
                            ThemedCheckBox {
                                text: qsTr("Show Name")
                                checked: settingsHandler ? settingsHandler.getShowName() : true
                                onCheckedChanged: if (settingsHandler) settingsHandler.setShowName(checked)
                            }
                            ThemedCheckBox {
                                text: qsTr("Show Friend Code")
                                checked: settingsHandler ? settingsHandler.getShowFriendCode() : false
                                onCheckedChanged: if (settingsHandler) settingsHandler.setShowFriendCode(checked)
                            }
                            ThemedCheckBox {
                                text: qsTr("Show Potential")
                                checked: settingsHandler ? settingsHandler.getShowPotential() : false
                                onCheckedChanged: if (settingsHandler) settingsHandler.setShowPotential(checked)
                            }
                        }
                        ThemedCheckBox {
                            text: qsTr("Show Description")
                            checked: settingsHandler ? settingsHandler.getShowDescription() : true
                            onCheckedChanged: if (settingsHandler) settingsHandler.setShowDescription(checked)
                        }
                        ThemedCheckBox {
                            id: showPlayCountTimeCheckBox
                            text: qsTr("Show Play Count & Play Time")
                            checked: settingsHandler ? settingsHandler.getShowPlayCountTime() : true
                            onCheckedChanged: if (settingsHandler) settingsHandler.setShowPlayCountTime(checked)
                        }
                        
                        // Play Stats Difficulty Filter
                        RowLayout {
                            id: playStatsDiffFilterRow
                            Layout.leftMargin: 20
                            visible: showPlayCountTimeCheckBox.checked
                            
                            property bool pstChecked: true
                            property bool prsChecked: true
                            property bool ftrChecked: true
                            property bool etrChecked: true
                            property bool bydChecked: true
                            property bool isOff: false

                            function loadFromConfig() {
                                if (!settingsHandler) return
                                var raw = settingsHandler.getPlayStatsDiffFilter()
                                if (raw === "all") {
                                    pstChecked = prsChecked = ftrChecked = etrChecked = bydChecked = true
                                    isOff = false
                                } else if (raw === "off") {
                                    pstChecked = prsChecked = ftrChecked = etrChecked = bydChecked = true
                                    isOff = true
                                } else {
                                    isOff = false
                                    var parts = raw ? raw.split(",") : []
                                    pstChecked = parts.indexOf("pst") >= 0
                                    prsChecked = parts.indexOf("prs") >= 0
                                    ftrChecked = parts.indexOf("ftr") >= 0
                                    etrChecked = parts.indexOf("etr") >= 0
                                    bydChecked = parts.indexOf("byd") >= 0
                                }
                                updateAllState()
                            }

                            function applyToConfig() {
                                if (!settingsHandler) return
                                if (isOff) {
                                    settingsHandler.setPlayStatsDiffFilter("off")
                                } else {
                                    var parts = []
                                    if (pstChecked) parts.push("pst")
                                    if (prsChecked) parts.push("prs")
                                    if (ftrChecked) parts.push("ftr")
                                    if (etrChecked) parts.push("etr")
                                    if (bydChecked) parts.push("byd")

                                    if (parts.length === 5) {
                                        settingsHandler.setPlayStatsDiffFilter("all")
                                    } else if (parts.length === 0) {
                                        settingsHandler.setPlayStatsDiffFilter("off")
                                    } else {
                                        settingsHandler.setPlayStatsDiffFilter(parts.join(","))
                                    }
                                }
                                if (typeof statsHandler !== "undefined") statsHandler.refreshStats()
                            }

                            function updateAllState() {
                                if (isOff) {
                                    playStatsAllCheck.checkState = Qt.Unchecked
                                } else {
                                    var count =
                                        (pstChecked ? 1 : 0) +
                                        (prsChecked ? 1 : 0) +
                                        (ftrChecked ? 1 : 0) +
                                        (etrChecked ? 1 : 0) +
                                        (bydChecked ? 1 : 0)
                                    if (count === 0) {
                                        playStatsAllCheck.checkState = Qt.Unchecked
                                    } else {
                                        playStatsAllCheck.checkState = (count === 5) ? Qt.Checked : Qt.PartiallyChecked
                                    }
                                }
                            }

                            Component.onCompleted: loadFromConfig()

                            spacing: 10
                            Text { text: qsTr("Difficulty Filter:"); color: Theme.textPrimary }

                            ThemedCheckBox {
                                id: playStatsAllCheck
                                // Bound (not assigned) so a live language switch re-translates it.
                                text: checkState === Qt.Unchecked ? qsTr("Off") : qsTr("On")
                                tristate: true
                                onClicked: {
                                    if (playStatsDiffFilterRow.isOff) {
                                        // turn on (all checked)
                                        playStatsDiffFilterRow.isOff = false
                                        playStatsDiffFilterRow.pstChecked = true
                                        playStatsDiffFilterRow.prsChecked = true
                                        playStatsDiffFilterRow.ftrChecked = true
                                        playStatsDiffFilterRow.etrChecked = true
                                        playStatsDiffFilterRow.bydChecked = true
                                    } else {
                                        var count = (playStatsDiffFilterRow.pstChecked ? 1 : 0) +
                                                    (playStatsDiffFilterRow.prsChecked ? 1 : 0) +
                                                    (playStatsDiffFilterRow.ftrChecked ? 1 : 0) +
                                                    (playStatsDiffFilterRow.etrChecked ? 1 : 0) +
                                                    (playStatsDiffFilterRow.bydChecked ? 1 : 0)
                                        if (count === 5) {
                                            // all checked -> turn off
                                            playStatsDiffFilterRow.isOff = true
                                        } else {
                                            // partial -> check all
                                            playStatsDiffFilterRow.isOff = false
                                            playStatsDiffFilterRow.pstChecked = true
                                            playStatsDiffFilterRow.prsChecked = true
                                            playStatsDiffFilterRow.ftrChecked = true
                                            playStatsDiffFilterRow.etrChecked = true
                                            playStatsDiffFilterRow.bydChecked = true
                                        }
                                    }
                                    playStatsDiffFilterRow.applyToConfig()
                                    playStatsDiffFilterRow.updateAllState()
                                }
                            }

                            ThemedCheckBox {
                                text: "PST"
                                checked: playStatsDiffFilterRow.pstChecked
                                enabled: !playStatsDiffFilterRow.isOff
                                onToggled: {
                                    playStatsDiffFilterRow.pstChecked = checked
                                    playStatsDiffFilterRow.applyToConfig()
                                    playStatsDiffFilterRow.updateAllState()
                                }
                            }
                            ThemedCheckBox {
                                text: "PRS"
                                checked: playStatsDiffFilterRow.prsChecked
                                enabled: !playStatsDiffFilterRow.isOff
                                onToggled: {
                                    playStatsDiffFilterRow.prsChecked = checked
                                    playStatsDiffFilterRow.applyToConfig()
                                    playStatsDiffFilterRow.updateAllState()
                                }
                            }
                            ThemedCheckBox {
                                text: "FTR"
                                checked: playStatsDiffFilterRow.ftrChecked
                                enabled: !playStatsDiffFilterRow.isOff
                                onToggled: {
                                    playStatsDiffFilterRow.ftrChecked = checked
                                    playStatsDiffFilterRow.applyToConfig()
                                    playStatsDiffFilterRow.updateAllState()
                                }
                            }
                            ThemedCheckBox {
                                text: "ETR"
                                checked: playStatsDiffFilterRow.etrChecked
                                enabled: !playStatsDiffFilterRow.isOff
                                onToggled: {
                                    playStatsDiffFilterRow.etrChecked = checked
                                    playStatsDiffFilterRow.applyToConfig()
                                    playStatsDiffFilterRow.updateAllState()
                                }
                            }
                            ThemedCheckBox {
                                text: "BYD"
                                checked: playStatsDiffFilterRow.bydChecked
                                enabled: !playStatsDiffFilterRow.isOff
                                onToggled: {
                                    playStatsDiffFilterRow.bydChecked = checked
                                    playStatsDiffFilterRow.applyToConfig()
                                    playStatsDiffFilterRow.updateAllState()
                                }
                            }
                        }
                        
                        ThemedCheckBox {
                            text: qsTr("Show Play Count in Most Played")
                            checked: settingsHandler ? settingsHandler.getShowPlayCountMostPlayed() : true
                            onCheckedChanged: if (settingsHandler) settingsHandler.setShowPlayCountMostPlayed(checked)
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }
                    
                    // Most Played Order
                    Text { text: qsTr("Most Played Order"); font.bold: true; color: Theme.textPrimary }
                    
                    ColumnLayout {
                        spacing: 15
                        
                        // Grouping Criteria
                        RowLayout {
                            spacing: 10
                            Text { text: qsTr("Grouping Criteria:"); color: Theme.textPrimary }
                            ThemedRadioButton {
                                text: qsTr("By Song")
                                checked: settingsHandler ? settingsHandler.getGroupingCriteria() === 'song' : true
                                onToggled: if(checked && settingsHandler) settingsHandler.setGroupingCriteria('song')
                            }
                            ThemedRadioButton {
                                text: qsTr("By Chart")
                                checked: settingsHandler ? settingsHandler.getGroupingCriteria() === 'chart' : false
                                onToggled: if(checked && settingsHandler) settingsHandler.setGroupingCriteria('chart')
                            }
                        }
                        
                        // Difficulty Filter
                        RowLayout {
                            id: diffFilterRow
                            // 개별 난이도 체크 상태를 로컬로 관리
                            property bool pstChecked: true
                            property bool prsChecked: true
                            property bool ftrChecked: true
                            property bool etrChecked: true
                            property bool bydChecked: true

                            // 설정에서 초기값 로드
                            function loadFromConfig() {
                                if (!settingsHandler) return
                                var raw = settingsHandler.getDifficultyFilter()
                                if (raw === "all") {
                                    pstChecked = prsChecked = ftrChecked = etrChecked = bydChecked = true
                                } else {
                                    var parts = raw ? raw.split(",") : []
                                    pstChecked = parts.indexOf("pst") >= 0
                                    prsChecked = parts.indexOf("prs") >= 0
                                    ftrChecked = parts.indexOf("ftr") >= 0
                                    etrChecked = parts.indexOf("etr") >= 0
                                    bydChecked = parts.indexOf("byd") >= 0
                                }
                                updateAllState()
                            }

                            // 현재 체크 상태를 config 문자열로 반영
                            function applyToConfig() {
                                if (!settingsHandler) return
                                var parts = []
                                if (pstChecked) parts.push("pst")
                                if (prsChecked) parts.push("prs")
                                if (ftrChecked) parts.push("ftr")
                                if (etrChecked) parts.push("etr")
                                if (bydChecked) parts.push("byd")

                                if (parts.length === 5) {
                                    settingsHandler.setDifficultyFilter("all")
                                } else if (parts.length === 0) {
                                    // 아무 난이도도 선택되지 않은 상태는 빈 문자열로 저장
                                    settingsHandler.setDifficultyFilter("")
                                } else {
                                    settingsHandler.setDifficultyFilter(parts.join(","))
                                }
                            }

                            function updateAllState() {
                                var count =
                                    (pstChecked ? 1 : 0) +
                                    (prsChecked ? 1 : 0) +
                                    (ftrChecked ? 1 : 0) +
                                    (etrChecked ? 1 : 0) +
                                    (bydChecked ? 1 : 0)
                                if (count === 0)
                                    allCheck.checkState = Qt.Unchecked
                                else if (count === 5)
                                    allCheck.checkState = Qt.Checked
                                else
                                    allCheck.checkState = Qt.PartiallyChecked
                            }

                            Component.onCompleted: loadFromConfig()

                            spacing: 10
                            Text { text: qsTr("Difficulty Filter:"); color: Theme.textPrimary }

                            // All 체크박스: pst/prs/ftr/etr/byd 상태에 따라 삼진(check / partial / unchecked)
                            ThemedCheckBox {
                                id: allCheck
                                text: qsTr("All")
                                tristate: true
                                onClicked: {
                                    // 현재 개별 난이도 상태 기준으로 토글:
                                    // 5개 모두 체크 상태이면 모두 해제, 그 외(0개 또는 일부 체크)는 모두 선택
                                    var count =
                                        (diffFilterRow.pstChecked ? 1 : 0) +
                                        (diffFilterRow.prsChecked ? 1 : 0) +
                                        (diffFilterRow.ftrChecked ? 1 : 0) +
                                        (diffFilterRow.etrChecked ? 1 : 0) +
                                        (diffFilterRow.bydChecked ? 1 : 0)
                                    var makeChecked = !(count === 5)
                                    diffFilterRow.pstChecked = makeChecked
                                    diffFilterRow.prsChecked = makeChecked
                                    diffFilterRow.ftrChecked = makeChecked
                                    diffFilterRow.etrChecked = makeChecked
                                    diffFilterRow.bydChecked = makeChecked
                                    diffFilterRow.applyToConfig()
                                    diffFilterRow.updateAllState()
                                }
                            }

                            ThemedCheckBox {
                                text: "PST"
                                checked: diffFilterRow.pstChecked
                                onToggled: {
                                    diffFilterRow.pstChecked = checked
                                    diffFilterRow.applyToConfig()
                                    diffFilterRow.updateAllState()
                                }
                            }
                            ThemedCheckBox {
                                text: "PRS"
                                checked: diffFilterRow.prsChecked
                                onToggled: {
                                    diffFilterRow.prsChecked = checked
                                    diffFilterRow.applyToConfig()
                                    diffFilterRow.updateAllState()
                                }
                            }
                            ThemedCheckBox {
                                text: "FTR"
                                checked: diffFilterRow.ftrChecked
                                onToggled: {
                                    diffFilterRow.ftrChecked = checked
                                    diffFilterRow.applyToConfig()
                                    diffFilterRow.updateAllState()
                                }
                            }
                            ThemedCheckBox {
                                text: "ETR"
                                checked: diffFilterRow.etrChecked
                                onToggled: {
                                    diffFilterRow.etrChecked = checked
                                    diffFilterRow.applyToConfig()
                                    diffFilterRow.updateAllState()
                                }
                            }
                            ThemedCheckBox {
                                text: "BYD"
                                checked: diffFilterRow.bydChecked
                                onToggled: {
                                    diffFilterRow.bydChecked = checked
                                    diffFilterRow.applyToConfig()
                                    diffFilterRow.updateAllState()
                                }
                            }
                        }

                        // Aggregation scope (Most Played count: total vs this year)
                        RowLayout {
                            spacing: 10
                            Text { text: qsTr("Aggregation Scope:"); color: Theme.textPrimary }
                            ThemedRadioButton {
                                text: qsTr("Total plays")
                                checked: settingsHandler ? settingsHandler.getMostPlayedScope() === 'total' : true
                                onToggled: if(checked && settingsHandler) settingsHandler.setMostPlayedScope('total')
                            }
                            ThemedRadioButton {
                                text: qsTr("This year plays")
                                checked: settingsHandler ? settingsHandler.getMostPlayedScope() === 'this_year' : false
                                onToggled: if(checked && settingsHandler) settingsHandler.setMostPlayedScope('this_year')
                            }
                        }
                    }
                }
            }
        }
    }

        Basic.ScrollBar {
            id: settingsVerticalBar
            z: 10
            anchors.top: parent.top
            anchors.topMargin: scrollView.topPadding
            anchors.bottom: parent.bottom
            anchors.bottomMargin: scrollView.bottomPadding
            anchors.right: parent.right
            anchors.rightMargin: 4
            width: 10

            policy: ScrollBar.AlwaysOn
            size: scrollView.contentItem ? scrollView.contentItem.visibleArea.heightRatio : 1
            position: scrollView.contentItem ? scrollView.contentItem.visibleArea.yPosition : 0

            onPositionChanged: {
                if (pressed && scrollView.contentItem)
                    scrollView.contentItem.contentY = position * scrollView.contentItem.contentHeight
            }

            property bool showScrollbar: (scrollView.contentItem && scrollView.contentItem.moving)
                                          || settingsHideTimer.running
                                          || settingsVerticalBar.hovered
                                          || settingsVerticalBar.pressed
            hoverEnabled: true
            active: true

            Timer { id: settingsHideTimer; interval: 1000 }
            Connections {
                target: scrollView.contentItem
                function onMovingChanged() {
                    if (!scrollView.contentItem.moving)
                        settingsHideTimer.restart()
                }
            }
            onPressedChanged: {
                if (!pressed && scrollView.contentItem && !scrollView.contentItem.moving)
                    settingsHideTimer.restart()
            }

            opacity: showScrollbar ? 1.0 : 0.0
            Behavior on opacity { NumberAnimation { duration: 200 } }

            background: Rectangle { color: "transparent" }
            contentItem: Rectangle {
                implicitWidth: 6
                implicitHeight: 100
                radius: 3
                color: Theme.scrollbar
                opacity: settingsVerticalBar.pressed ? 1.0 : (settingsVerticalBar.hovered ? 1.0 : 0.6)
            }
        }
    }
}
