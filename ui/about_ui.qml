import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Basic as Basic
import QtQuick.Layouts
import QtQuick.Window

Window {
    id: aboutWindow
    width: 480
    // The final height is locked once after the About data has been assigned.
    // Keep a valid initial size while the window is still hidden.
    height: 480
    minimumWidth: 480
    maximumWidth: 480
    title: usesMacCocoaWindow ? "" : qsTr("About")
    color: Theme.bgCard
    transientParent: null
    flags: usesAppWindowTitleBar ? (Qt.Dialog | Qt.WindowCloseButtonHint | Qt.WindowTitleHint) : (Qt.Dialog | Qt.ExpandedClientAreaHint | Qt.NoTitleBarBackgroundHint)

    property QtObject nativeBridge: aboutNativeBridge
    property bool isNativeBridgeReady: nativeBridge ? nativeBridge.available : false

    property real safeAreaTop: usesMacCocoaWindow ? (nativeBridge ? nativeBridge.safeAreaTop : 0) : 0
    property real titleBarHeight: usesAppWindowTitleBar ? (nativeBridge ? nativeBridge.height : 0) : 52

    MouseArea {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: titleBarHeight
        acceptedButtons: Qt.LeftButton
        z: 999
        onPressed: aboutWindow.startSystemMove()
    }
    Component.onCompleted: {
        bridgeManager.attachBridgeStyle(aboutNativeBridge, aboutWindow, 1)
    }

    Connections {
        target: nativeBridge
        function onAvailableChanged() {
            if (isNativeBridgeReady && nativeBridge) {
                nativeBridge.setDarkMode(Theme.isDarkMode)
                if (usesAppWindowTitleBar) {
                    aboutWindow.width = 480
                }
            }
        }
        function onMetricsChanged() {
            Qt.callLater(aboutWindow.updateNativeDragRegions);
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
        const dragRects = [{ x: 0, y: 0, width: aboutWindow.width, height: titleBarHeight }];
        if (nativeBridge) {
            nativeBridge.setDragRectangles(dragRects);
        }
    }
    onWidthChanged: { Qt.callLater(updateNativeDragRegions); }
    onHeightChanged: { Qt.callLater(updateNativeDragRegions); }

    property string appTitle: "ArcaeaNap"
    property string appVersion: ""
    property string appLicense: ""
    property string repositoryUrl: ""
    property string appLogoSource: ""
    property string buildDate: ""
    property string websiteUrl: ""
    property string privacyPolicyUrl: ""
    property string termsOfServiceUrl: ""
    property var openSourceItems: []
    signal openOssRequested()

    readonly property string updatePhase: updateHandler ? updateHandler.phase : ""
    readonly property bool hasNewVersion: updatePhase === "available" || updatePhase === "downloading"
                                          || updatePhase === "downloaded"
    readonly property string releaseNotes: !updateHandler ? ""
        : (typeof appLanguage !== "undefined" && appLanguage && appLanguage.language === "ko"
           ? updateHandler.releaseNotesKo : updateHandler.releaseNotesEn)
    readonly property bool hasNotes: releaseNotes !== ""
    // Open by default only when there is a new version; the user's toggle wins until the window closes.
    property var userOpen: undefined
    readonly property bool notesOpen: hasNotes && (userOpen !== undefined ? userOpen : hasNewVersion)
    onVisibleChanged: if (!visible) { userOpen = undefined; notesFlick.contentY = 0 }
    onReleaseNotesChanged: notesFlick.contentY = 0

    function formatBytes(b) {
        if (b < 0) return "?"
        var u = ["B", "KB", "MB", "GB"], i = 0, v = b
        while (v >= 1024 && i < u.length - 1) { v /= 1024; i++ }
        return v.toFixed(1) + u[i]
    }
    property bool windowSizeLocked: false
    property bool windowSizeLockScheduled: false

    function lockInitialWindowSize() {
        if (windowSizeLocked || windowSizeLockScheduled)
            return

        windowSizeLockScheduled = true
        // ColumnLayout completes its first measurement after the Window has
        // been shown. Defer two layout turns so implicitHeight is final.
        Qt.callLater(function() {
            Qt.callLater(function() {
                if (windowSizeLocked)
                    return

                // contentCol.implicitHeight + anchors.margins (top 48 + bottom 24) = 72, plus safe buffer
                // At least 488 so that the open release notes get a readable height.
                var targetHeight = Math.max(488, Math.ceil(contentCol.implicitHeight + 96))

                windowSizeLocked = true
                height = targetHeight
                minimumHeight = targetHeight
                maximumHeight = targetHeight
            })
        })
    }

    ColumnLayout {
        id: contentCol
        anchors.fill: parent
        anchors.topMargin: 48
        anchors.bottomMargin: 24
        anchors.leftMargin: 24
        anchors.rightMargin: 24
        spacing: 20

            // Branding Section
            Row {
                Layout.fillWidth: true
                spacing: 16

                Image {
                    width: 80
                    height: 80
                    source: aboutWindow.appLogoSource
                    visible: source !== ""
                    fillMode: Image.PreserveAspectFit
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 0
                    Text {
                        text: aboutWindow.appTitle
                        font.pixelSize: 50
                        font.bold: true
                        color: Theme.textTitle
                    }
                    Text {
                        text: qsTr("Version %1").arg(aboutWindow.appVersion)
                        font.pixelSize: 18
                        color: Theme.textSecondary
                    }
                }
            }

            // Metadata Section
            Column {
                Layout.fillWidth: true
                spacing: 4

                Text {
                    width: parent.width
                    text: qsTr("Build Date: %1").arg(aboutWindow.buildDate)
                    font.pixelSize: 14
                    color: Theme.textSecondary
                }
                Text {
                    width: parent.width
                    text: qsTr("Author: %1").arg("doldamul")
                    font.pixelSize: 14
                    color: Theme.textSecondary
                }
                Text {
                    width: parent.width
                    textFormat: Text.RichText
                    text: qsTr("Repository: %1").arg("<a href=\"" + aboutWindow.repositoryUrl + "\">" + aboutWindow.repositoryUrl + "</a>")
                    font.pixelSize: 14
                    color: Theme.textSecondary
                    linkColor: Theme.accent
                    wrapMode: Text.WrapAnywhere
                    onLinkActivated: link => Qt.openUrlExternally(link)
                }
            }

            // Update card: state and action in one header, release notes below. The window keeps its
            // size: the open card covers the footer instead.
            Item {
                id: cardSlot
                Layout.fillWidth: true
                Layout.preferredHeight: cardHeader.height + 2
                z: 1

                Rectangle {
                    id: updateCard
                    objectName: "updateCard"
                    width: parent.width
                    height: cardHeader.height + 2 + notesBox.height
                    radius: 10
                    color: Theme.bgCapsule
                    border.color: Theme.borderCard

                    Item {
                        id: cardHeader
                        x: 1
                        y: 1
                        width: parent.width - 2
                        height: Math.max(56, headerText.implicitHeight + 18)

                        MouseArea {
                            anchors.left: parent.left
                            anchors.right: actionButton.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            enabled: aboutWindow.hasNotes
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: aboutWindow.userOpen = !aboutWindow.notesOpen
                        }
                        UiIcon {
                            x: 11
                            anchors.verticalCenter: parent.verticalCenter
                            visible: aboutWindow.hasNotes
                            name: "chevron_down"
                            size: 14
                            color: Theme.textSecondary
                            rotation: aboutWindow.notesOpen ? 0 : -90
                            Behavior on rotation { NumberAnimation { duration: 180 } }
                        }
                        Column {
                            id: headerText
                            anchors.left: parent.left
                            anchors.leftMargin: aboutWindow.hasNotes ? 35 : 12
                            anchors.right: actionButton.left
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            Text {
                                objectName: "updateTitle"
                                width: parent.width
                                wrapMode: Text.Wrap
                                font.pixelSize: 14
                                font.bold: true
                                color: aboutWindow.hasNewVersion ? Theme.accent : Theme.textTitle
                                text: {
                                    var v = updateHandler ? updateHandler.latestVersion : ""
                                    switch (aboutWindow.updatePhase) {
                                    case "checking": return qsTr("Checking for updates…")
                                    case "available": return qsTr("Update v%1").arg(v)
                                    case "downloading": return qsTr("Downloading v%1").arg(v)
                                    case "downloaded": return qsTr("v%1 is ready to install").arg(v)
                                    case "installing": return qsTr("Installing…")
                                    case "not-available": return qsTr("You're up to date")
                                    case "error": return v !== "" ? qsTr("Couldn't update") : qsTr("Couldn't check for updates")
                                    default: return qsTr("Not checked for updates yet")
                                    }
                                }
                            }
                            Text {
                                objectName: "updateSubtitle"
                                width: parent.width
                                visible: text !== ""
                                wrapMode: Text.Wrap
                                maximumLineCount: 2
                                elide: Text.ElideRight
                                font.pixelSize: 12
                                color: Theme.textSecondary
                                text: {
                                    if (!updateHandler) return ""
                                    switch (aboutWindow.updatePhase) {
                                    case "available":
                                        return updateHandler.releaseDate !== "" ? qsTr("Released %1").arg(updateHandler.releaseDate) : ""
                                    case "downloading":
                                        return updateHandler.progressPercent + "%  ·  "
                                             + aboutWindow.formatBytes(updateHandler.transferredBytes) + " / "
                                             + aboutWindow.formatBytes(updateHandler.totalBytes) + "  ·  "
                                             + aboutWindow.formatBytes(updateHandler.bytesPerSecond) + "/s"
                                    case "downloaded":
                                        return updateHandler.isFrozen ? qsTr("The app will close and reopen")
                                             : qsTr("In-app install isn't supported in dev builds. Use 'Show in Folder' to install manually.")
                                    case "installing": return qsTr("The app will restart shortly")
                                    case "not-available": return qsTr("What's new in v%1").arg(updateHandler.latestVersion)
                                    case "error": return updateHandler.message
                                    default: return ""
                                    }
                                }
                            }
                        }
                        Basic.Button {
                            id: actionButton
                            objectName: "updateAction"
                            // Filled only when there is something to do now.
                            readonly property bool primary: aboutWindow.updatePhase === "available"
                                || (aboutWindow.updatePhase === "downloaded" && !!updateHandler && updateHandler.isFrozen)
                            anchors.right: parent.right
                            anchors.rightMargin: 11
                            anchors.verticalCenter: parent.verticalCenter
                            enabled: aboutWindow.updatePhase !== "checking" && aboutWindow.updatePhase !== "installing"
                            text: {
                                switch (aboutWindow.updatePhase) {
                                case "available": return qsTr("Download")
                                case "downloading": return qsTr("Cancel")
                                case "downloaded":
                                    return updateHandler && updateHandler.isFrozen ? qsTr("Install & Restart") : qsTr("Show in Folder")
                                case "installing": return qsTr("Installing…")
                                case "error": return qsTr("Try Again")
                                default: return qsTr("Check for Updates")
                                }
                            }
                            onClicked: {
                                if (!updateHandler) return
                                switch (aboutWindow.updatePhase) {
                                case "available": updateHandler.downloadUpdate(); break
                                case "downloading": updateHandler.cancelDownload(); break
                                case "downloaded":
                                    if (updateHandler.isFrozen) updateHandler.installUpdate()
                                    else updateHandler.revealDownload()
                                    break
                                default: updateHandler.checkForUpdates()
                                }
                            }
                            hoverEnabled: true
                            background: Rectangle {
                                radius: 6
                                color: actionButton.primary
                                       ? (actionButton.hovered ? Theme.accentHover : Theme.accent)
                                       : (!actionButton.enabled ? Theme.bgInput
                                          : (actionButton.down || actionButton.hovered ? Theme.bgHover : Theme.bgButton))
                                border.color: actionButton.primary ? color : Theme.borderCard
                            }
                            contentItem: Text {
                                text: actionButton.text
                                font.bold: actionButton.primary
                                color: actionButton.primary ? Theme.bgCard
                                     : (actionButton.enabled ? Theme.textPrimary : Theme.textDisabled)
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                        }
                        Rectangle {
                            visible: aboutWindow.updatePhase === "downloading"
                            anchors.bottom: parent.bottom
                            height: 3
                            width: parent.width * ((updateHandler ? updateHandler.progressPercent : 0) / 100.0)
                            color: Theme.accent
                        }
                    }

                    Item {
                        id: notesBox
                        x: 1
                        y: cardHeader.y + cardHeader.height
                        width: parent.width - 2
                        height: aboutWindow.notesOpen
                                ? Math.max(0, aboutWindow.height - 22 - (contentCol.y + cardSlot.y) - cardHeader.height - 2) : 0
                        visible: height > 0
                        clip: true
                        Behavior on height {
                            enabled: aboutWindow.visible
                            NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                        }

                        Rectangle { width: parent.width; height: 1; color: Theme.borderCard }

                        Flickable {
                            id: notesFlick
                            objectName: "notesFlick"
                            anchors.fill: parent
                            anchors.topMargin: 1
                            anchors.bottomMargin: 4
                            clip: true
                            contentWidth: width
                            contentHeight: notesColumn.height + 16
                            boundsBehavior: Flickable.StopAtBounds

                            Column {
                                id: notesColumn
                                x: 14
                                y: 8
                                width: parent.width - 30
                                spacing: 10

                                Text {
                                    objectName: "releaseNotes"
                                    width: parent.width
                                    textFormat: Text.MarkdownText
                                    text: aboutWindow.releaseNotes
                                    wrapMode: Text.Wrap
                                    font.pixelSize: 13
                                    lineHeight: 1.15
                                    color: Theme.textPrimary
                                    linkColor: Theme.accent
                                    onLinkActivated: link => { if (link.startsWith("https://")) Qt.openUrlExternally(link) }
                                }
                                Row {
                                    spacing: 16
                                    Text {
                                        textFormat: Text.StyledText
                                        text: "<a href=\"go\">" + qsTr("View on GitHub") + "</a>"
                                        font.pixelSize: 13
                                        linkColor: Theme.accent
                                        onLinkActivated: { if (updateHandler) Qt.openUrlExternally(updateHandler.releaseUrl) }
                                    }
                                    Text {
                                        visible: aboutWindow.updatePhase === "downloaded" && !!updateHandler && updateHandler.isFrozen
                                        textFormat: Text.StyledText
                                        text: "<a href=\"go\">" + qsTr("Show in Folder") + "</a>"
                                        font.pixelSize: 13
                                        linkColor: Theme.accent
                                        onLinkActivated: { if (updateHandler) updateHandler.revealDownload() }
                                    }
                                }
                            }
                        }

                        // Same look and auto-hide as the other custom scroll bars (settings, filter popup).
                        Basic.ScrollBar {
                            id: notesBar
                            objectName: "notesScrollBar"
                            z: 10
                            anchors.top: notesFlick.top
                            anchors.bottom: notesFlick.bottom
                            anchors.right: parent.right
                            anchors.rightMargin: 4
                            width: 10
                            visible: size < 1

                            policy: ScrollBar.AlwaysOn
                            size: notesFlick.visibleArea.heightRatio

                            Binding {
                                target: notesBar
                                property: "position"
                                value: notesFlick.visibleArea.yPosition
                                when: !notesBar.pressed
                            }
                            onPositionChanged: {
                                if (pressed) notesFlick.contentY = position * notesFlick.contentHeight
                            }

                            property bool showScrollbar: notesFlick.moving || notesHideTimer.running || notesBar.hovered || notesBar.pressed
                            hoverEnabled: true
                            active: true

                            Timer { id: notesHideTimer; interval: 1000 }
                            Connections {
                                target: notesFlick
                                function onContentYChanged() { notesHideTimer.restart() }
                                // Flash once when the notes open, so a long body reads as scrollable.
                                function onHeightChanged() { notesHideTimer.restart() }
                            }
                            onPressedChanged: { if (!pressed) notesHideTimer.restart() }

                            opacity: showScrollbar ? 1.0 : 0.0
                            Behavior on opacity { NumberAnimation { duration: 200 } }

                            background: Rectangle { color: "transparent" }
                            contentItem: Rectangle {
                                implicitWidth: 6
                                implicitHeight: 100
                                radius: 3
                                color: Theme.scrollbar
                                opacity: notesBar.pressed ? 1.0 : (notesBar.hovered ? 1.0 : 0.6)
                            }
                        }
                    }
                }
            }

            Item { Layout.fillHeight: true }

            // Footer: hidden while the release notes cover it.
            ColumnLayout {
                objectName: "aboutFooter"
                Layout.fillWidth: true
                spacing: 20
                enabled: !aboutWindow.notesOpen
                opacity: aboutWindow.notesOpen ? 0 : 1
                Behavior on opacity { NumberAnimation { duration: 150 } }

            // Open Source Licenses Button
            Basic.Button {
                Layout.alignment: Qt.AlignHCenter
                text: qsTr("Third-Party Licenses & Notices")
                height: 36
                onClicked: aboutWindow.openOssRequested()
                hoverEnabled: true
                background: Rectangle {
                    radius: 6
                    color: !parent.enabled ? Theme.bgInput
                          : (parent.down ? Theme.accentHover
                          : (parent.hovered ? Theme.bgHover : Theme.bgButton))
                    border.color: Theme.borderCard
                }
                contentItem: Text {
                    text: parent.text
                    color: parent.enabled ? Theme.textPrimary : Theme.textDisabled
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
            }

            // Copyright Section
            Text {
                Layout.fillWidth: true
                text: qsTr("Arcaea and all related assets are the property of lowiro.\nAll rights reserved.")
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
                font.pixelSize: 12
                color: Theme.textMuted
                lineHeight: 1.2
            }

            // Bottom Links
            Row {
                Layout.alignment: Qt.AlignHCenter
                spacing: 24

                Item {
                    implicitWidth: homepageLinkRow.implicitWidth
                    implicitHeight: homepageLinkRow.implicitHeight
                    Row {
                        id: homepageLinkRow
                        spacing: 4
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: qsTr("Homepage")
                            font.pixelSize: 13
                            color: homepageMouseArea.containsMouse ? Theme.textTitle : Theme.textSecondary
                            font.underline: homepageMouseArea.containsMouse
                        }
                        UiIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "external_link"
                            size: 13
                            color: homepageMouseArea.containsMouse ? Theme.textTitle : Theme.textSecondary
                        }
                    }
                    MouseArea {
                        id: homepageMouseArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Qt.openUrlExternally(aboutWindow.websiteUrl)
                    }
                }

                Item {
                    implicitWidth: privacyLinkRow.implicitWidth
                    implicitHeight: privacyLinkRow.implicitHeight
                    Row {
                        id: privacyLinkRow
                        spacing: 4
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: qsTr("Privacy Policy")
                            font.pixelSize: 13
                            color: privacyMouseArea.containsMouse ? Theme.textTitle : Theme.textSecondary
                            font.underline: privacyMouseArea.containsMouse
                        }
                        UiIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "external_link"
                            size: 13
                            color: privacyMouseArea.containsMouse ? Theme.textTitle : Theme.textSecondary
                        }
                    }
                    MouseArea {
                        id: privacyMouseArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Qt.openUrlExternally(aboutWindow.privacyPolicyUrl)
                    }
                }

                Item {
                    implicitWidth: termsLinkRow.implicitWidth
                    implicitHeight: termsLinkRow.implicitHeight
                    Row {
                        id: termsLinkRow
                        spacing: 4
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: qsTr("Terms of Service")
                            font.pixelSize: 13
                            color: termsMouseArea.containsMouse ? Theme.textTitle : Theme.textSecondary
                            font.underline: termsMouseArea.containsMouse
                        }
                        UiIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "external_link"
                            size: 13
                            color: termsMouseArea.containsMouse ? Theme.textTitle : Theme.textSecondary
                        }
                    }
                    MouseArea {
                        id: termsMouseArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Qt.openUrlExternally(aboutWindow.termsOfServiceUrl)
                    }
                }
            }
            }
    }
}
