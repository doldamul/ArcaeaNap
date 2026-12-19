// recap_ui.qml
// Recap window (Recap_Spec section 3): full-bleed 560x700 Winter Night slide card (`captureArea`,
// the only part saved as a 1120x1400 PNG) with hover-reactive overlay controls above and below.
import QtQuick
import QtQuick.Controls
import QtQuick.Window

Window {
    id: recapWindow
    objectName: "recapWindow"
    width: 560
    height: 700
    minimumWidth: 560
    maximumWidth: 560
    minimumHeight: 700
    maximumHeight: 700
    title: usesMacCocoaWindow ? "" : qsTr("Recap")
    color: Theme.recapBg100

    flags: usesAppWindowTitleBar ? (Qt.Dialog | Qt.WindowCloseButtonHint | Qt.WindowTitleHint) : (Qt.Dialog | Qt.WindowCloseButtonHint | Qt.WindowTitleHint | Qt.ExpandedClientAreaHint | Qt.NoTitleBarBackgroundHint)

    // Not pinned above the main window.
    transientParent: null

    property QtObject nativeBridge: recapNativeBridge
    property bool isNativeBridgeReady: nativeBridge ? nativeBridge.available : false

    property real safeAreaTop: usesMacCocoaWindow ? (nativeBridge ? nativeBridge.safeAreaTop : 0) : 0
    property real titleBarHeight: usesAppWindowTitleBar
        ? (nativeBridge && nativeBridge.height > 0 ? nativeBridge.height : 32)
        : (usesMacCocoaWindow ? (safeAreaTop > 0 ? safeAreaTop : 28) : Math.max(32, safeAreaTop + 12))
    property real titleBarLeftInset: usesAppWindowTitleBar
        ? (nativeBridge ? nativeBridge.leftInset : 0)
        : (usesMacCocoaWindow && nativeBridge ? nativeBridge.safeAreaLeft : 0)
    property real titleBarRightInset: usesAppWindowTitleBar
        ? (nativeBridge ? nativeBridge.rightInset : 0)
        : (usesMacCocoaWindow && nativeBridge ? nativeBridge.safeAreaRight : 0)
    readonly property real progressLeftMargin: usesMacCocoaWindow
        ? Math.max(titleBarLeftInset + 14, 78)
        : Math.max(titleBarLeftInset + 16, 20)
    readonly property real progressRightMargin: usesAppWindowTitleBar
        ? Math.max(titleBarRightInset + 14, 56)
        : Math.max(titleBarRightInset + 16, 20)

    // --- slides -------------------------------------------------------------------------------
    property var slides: []
    readonly property int slideCount: slides ? slides.length : 0
    property int currentIndex: 0
    readonly property int fadeDuration: 200
    property bool frontIsA: true
    property bool nameVisible: true
    property bool brandVisible: true
    property bool potentialVisible: true
    property bool excludeMemoryArchive: true
    property bool excludeArcaea: true
    readonly property bool onPackSlide: slides && slides[currentIndex] ? slides[currentIndex].key === "topPack" : false
    readonly property bool bottomHovered: bottomHover.hovered || logoToggle.hovered || potentialToggle.hovered || nameToggle.hovered || saveMouse.containsMouse
        || memoryArchiveToggle.hovered || arcaeaToggle.hovered
    readonly property var coverSlide: {
        for (var i = 0; i < slideCount; i++) {
            if (slides[i] && slides[i].key === "cover") return slides[i]
        }
        return null
    }
    readonly property var typeSlide: {
        for (var i = 0; i < slideCount; i++) {
            if (slides[i] && slides[i].key === "type") return slides[i]
        }
        return null
    }
    readonly property int recapYear: coverSlide && coverSlide.year ? Number(coverSlide.year) : new Date().getFullYear()
    readonly property string playerName: coverSlide && coverSlide.name ? String(coverSlide.name) : ""
    readonly property string playerTypeKey: typeSlide && typeSlide.typeKey ? String(typeSlide.typeKey) : ""

    // Snow clock: one time value shared by both slides, stopped while hidden, minimised or saving
    // (the saved image shows the frame of the moment it was taken).
    property real snowTime: 0
    property bool saving: false
    readonly property bool snowRunning: recapWindow.visible && recapWindow.visibility !== Window.Minimized && !saving

    FrameAnimation {
        running: recapWindow.snowRunning
        onTriggered: recapWindow.snowTime += Math.min(frameTime, 0.05)
    }

    // Incoming slide fades 0->1 above the outgoing slide (which stays at opacity 1 until done),
    // preventing SrcOver background bleed-through during crossfade.
    NumberAnimation {
        id: slideFadeAnim
        property: "opacity"
        from: 0
        to: 1
        duration: recapWindow.fadeDuration
        onFinished: {
            var back = recapWindow.frontIsA ? slotB : slotA
            back.opacity = 0
        }
    }

    function snapFade() {
        if (slideFadeAnim.running) slideFadeAnim.stop()
        var front = frontIsA ? slotA : slotB
        var back = frontIsA ? slotB : slotA
        front.z = 1
        front.opacity = 1
        back.z = 0
        back.opacity = 0
    }

    function reload() {
        if (slideFadeAnim.running) slideFadeAnim.stop()
        var built = (typeof recapHandler !== "undefined" && recapHandler) ? recapHandler.buildSlides() : []
        slides = built ? built : []
        currentIndex = 0
        frontIsA = true
        slotA.slide = slideCount > 0 ? slides[0] : ({})
        slotA.z = 1
        slotA.opacity = 1
        slotB.slide = ({})
        slotB.z = 0
        slotB.opacity = 0
    }

    function goTo(index) {
        if (saving) return
        if (index < 0 || index >= slideCount || index === currentIndex) return
        if (slideFadeAnim.running) snapFade()
        var outgoing = frontIsA ? slotA : slotB
        var incoming = frontIsA ? slotB : slotA
        currentIndex = index
        frontIsA = !frontIsA
        outgoing.z = 0
        outgoing.opacity = 1
        incoming.slide = slides[index]
        incoming.z = 1
        incoming.opacity = 0
        slideFadeAnim.target = incoming
        slideFadeAnim.start()
    }
    function next() { goTo(currentIndex + 1) }
    function prev() { goTo(currentIndex - 1) }

    // --- save (Recap_Spec section 9) ----------------------------------------------------------
    function saveCurrentSlide() {
        if (saving || slideCount === 0 || typeof recapHandler === "undefined" || !recapHandler) return
        snapFade()
        saving = true
        var path = recapHandler.nextSavePath(currentIndex + 1)
        var dpr = Screen.devicePixelRatio > 0 ? Screen.devicePixelRatio : 1
        var targetSize = Qt.size(Math.round(1120 / dpr), Math.round(1400 / dpr))
        var started = captureArea.grabToImage(function(result) {
            var ok = result.saveToFile(path) && recapHandler.finishSave(path)
            saving = false
            saveToast.show(ok)
        }, targetSize)
        if (!started) {
            saving = false
            saveToast.show(false)
        }
    }
    function openSaveFolder() {
        if (typeof recapHandler !== "undefined" && recapHandler) recapHandler.openSaveFolder()
    }

    // --- window frame (always dark chrome to match the Winter Night full-bleed card) ----------
    MouseArea {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: Math.max(recapWindow.titleBarHeight, 44)
        acceptedButtons: Qt.LeftButton
        enabled: !usesAppWindowTitleBar
        z: 10
        onPressed: recapWindow.startSystemMove()
    }
    property bool isBridgeAttached: false

    function ensureBridgeAttached() {
        if ((!isBridgeAttached || (nativeBridge && !nativeBridge.available)) && visible) {
            bridgeManager.attachBridgeStyle(recapNativeBridge, recapWindow, 2)
            isBridgeAttached = true
        }
    }

    Component.onCompleted: {
        reload()
        if (visible) {
            ensureBridgeAttached()
        }
    }

    onVisibleChanged: {
        if (visible) {
            ensureBridgeAttached()
            keyScope.forceActiveFocus()
            if (isNativeBridgeReady && nativeBridge) {
                nativeBridge.setDarkMode(true)
                nativeBridge.refreshMetrics()
                updateNativeDragRegions()
                if (typeof nativeBridge.resetHoverState === "function") {
                    nativeBridge.resetHoverState()
                }
            }
        }
    }

    onClosing: function(close) {
        recapWindow.hide()
        close.accepted = true
    }

    Connections {
        target: nativeBridge
        function onAvailableChanged() {
            if (isNativeBridgeReady && nativeBridge) {
                nativeBridge.setDarkMode(true)
                if (usesAppWindowTitleBar) {
                    recapWindow.width = 560
                    recapWindow.height = 700
                }
            }
        }
        function onMetricsChanged() {
            Qt.callLater(recapWindow.updateNativeDragRegions)
        }
    }

    Connections {
        target: Theme
        function onIsDarkModeChanged() {
            if (nativeBridge) nativeBridge.setDarkMode(true)
        }
    }

    function updateNativeDragRegions() {
        if (!usesAppWindowTitleBar || !isNativeBridgeReady) return
        const tbH = Math.round(recapWindow.titleBarHeight)
        const dragLeft = Math.round(recapWindow.titleBarLeftInset)
        const dragRight = Math.max(dragLeft, Math.round(recapWindow.width - recapWindow.titleBarRightInset))
        const pLeft = Math.max(dragLeft, Math.floor(progressBarLayer.x))
        const pRight = Math.min(dragRight, Math.ceil(progressBarLayer.x + progressBarLayer.width))
        const pTop = Math.max(0, Math.floor(progressBarLayer.y))
        const pBottom = Math.min(tbH, Math.ceil(progressBarLayer.y + progressBarLayer.height))
        const dragRects = []
        if (pLeft > dragLeft && tbH > 0) {
            dragRects.push({ x: dragLeft, y: 0, width: pLeft - dragLeft, height: tbH })
        }
        if (dragRight > pRight && tbH > 0) {
            dragRects.push({ x: pRight, y: 0, width: dragRight - pRight, height: tbH })
        }
        if (pRight > pLeft && pTop > 0) {
            dragRects.push({ x: pLeft, y: 0, width: pRight - pLeft, height: pTop })
        }
        if (pRight > pLeft && tbH > pBottom) {
            dragRects.push({ x: pLeft, y: pBottom, width: pRight - pLeft, height: tbH - pBottom })
        }
        if (nativeBridge) {
            nativeBridge.setDragRectangles(dragRects)
        }
    }
    onWidthChanged: { Qt.callLater(updateNativeDragRegions) }
    onHeightChanged: { Qt.callLater(updateNativeDragRegions) }

    // --- jacket preload -----------------------------------------------------------------------
    // Every song slide's jacket is read off the GUI thread when the window opens and held here,
    // so that a slide never fades in without it. URL, source size and fill mode (all part of the
    // pixmap cache key) match the slide's images, which therefore take them from the cache.
    Item {
        visible: false
        Repeater {
            model: recapWindow.slides.filter(function(s) { return s && s.arcaeaId })
            delegate: Item {
                required property var modelData
                readonly property int difficulty: modelData.difficulty === undefined ? 2 : modelData.difficulty
                Image {
                    objectName: "preloadedJacket"
                    source: slotA.jacketSourceFor(parent.modelData.arcaeaId, parent.difficulty)
                    sourceSize: Qt.size(slotA.jacketSize * 2, slotA.jacketSize * 2)
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                }
                Image {  // the blurred backdrop's copy
                    objectName: "preloadedBackdrop"
                    source: slotA.jacketSourceFor(parent.modelData.arcaeaId, parent.difficulty)
                    sourceSize: Qt.size(128, 128)
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                }
            }
        }
    }

    // --- keys and wheel: <- -> or scrolling move, Esc closes ----------------------------------
    Item {
        id: keyScope
        anchors.fill: parent
        focus: true
        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Left) {
                recapWindow.prev()
                event.accepted = true
            } else if (event.key === Qt.Key_Right) {
                recapWindow.next()
                event.accepted = true
            } else if (event.key === Qt.Key_Escape) {
                recapWindow.close()
                event.accepted = true
            }
        }

        // Scrolling down or left goes forward. A mouse notch (120, no pixel delta) moves one slide
        // each; a trackpad (pixel deltas) or high-resolution wheel moves one slide per gesture.
        WheelHandler {
            id: slideWheel
            property real travelled: 0
            property bool spent: false
            target: null
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: function(event) {
                var x = event.angleDelta.x
                var y = event.angleDelta.y
                var delta = Math.abs(x) > Math.abs(y) ? x : y
                if (delta === 0) return
                var notch = event.pixelDelta.x === 0 && event.pixelDelta.y === 0 && Math.abs(delta) >= 120
                if (!notch) {
                    wheelIdle.restart()
                    if (spent) return
                    travelled += delta
                    if (Math.abs(travelled) < 120) return
                    delta = travelled
                    spent = true
                }
                travelled = 0
                if (delta < 0) recapWindow.next()
                else recapWindow.prev()
            }

            property Timer idleTimer: Timer {
                id: wheelIdle
                interval: 200
                onTriggered: {
                    slideWheel.travelled = 0
                    slideWheel.spent = false
                }
            }
        }
    }

    // --- full-bleed slide area (the only part captured when saving) ---------------------------
    Item {
        id: captureArea
        objectName: "captureArea"
        anchors.fill: parent

        // Current and next slide crossfade (200 ms): incoming fades 0->1 above outgoing.
        RecapSlide {
            id: slotA
            objectName: "recapSlideSlot"
            anchors.fill: parent
            z: 1
            year: recapWindow.recapYear
            playerName: recapWindow.playerName
            playerTypeKey: recapWindow.playerTypeKey
            nameVisible: recapWindow.nameVisible
            brandVisible: recapWindow.brandVisible
            potentialVisible: recapWindow.potentialVisible
            excludeMemoryArchive: recapWindow.excludeMemoryArchive
            excludeArcaea: recapWindow.excludeArcaea
            hideFooterOverlay: recapWindow.bottomHovered && !recapWindow.saving
            animateFooter: !recapWindow.saving
            snowTime: visible ? recapWindow.snowTime : 0
            opacity: 1
            visible: opacity > 0
        }
        RecapSlide {
            id: slotB
            objectName: "recapSlideSlot"
            anchors.fill: parent
            z: 0
            year: recapWindow.recapYear
            playerName: recapWindow.playerName
            playerTypeKey: recapWindow.playerTypeKey
            nameVisible: recapWindow.nameVisible
            brandVisible: recapWindow.brandVisible
            potentialVisible: recapWindow.potentialVisible
            excludeMemoryArchive: recapWindow.excludeMemoryArchive
            excludeArcaea: recapWindow.excludeArcaea
            hideFooterOverlay: recapWindow.bottomHovered && !recapWindow.saving
            animateFooter: !recapWindow.saving
            snowTime: visible ? recapWindow.snowTime : 0
            opacity: 0
            visible: opacity > 0
        }
    }

    // --- hover arrows at the slide's sides (not part of the image) ----------------------------
    Item {
        id: arrowLayer
        anchors.fill: parent
        z: 12
        HoverHandler { id: windowHover }

        component NavArrow: Item {
            id: arrow
            property string icon: ""
            property bool enabledNav: true
            signal activated()
            width: 44
            height: 64
            anchors.verticalCenter: parent.verticalCenter
            opacity: !enabledNav ? 0
                : (arrowMouse.containsMouse ? 0.95
                    : (windowHover.hovered ? 0.30 : 0))
            visible: enabledNav
            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
            UiIcon {
                anchors.centerIn: parent
                name: arrow.icon
                size: 24
                color: Theme.recapText
            }
            MouseArea {
                id: arrowMouse
                anchors.fill: parent
                hoverEnabled: true
                enabled: arrow.enabledNav
                cursorShape: Qt.PointingHandCursor
                onClicked: arrow.activated()
            }
        }

        NavArrow {
            objectName: "prevArrow"
            anchors.left: parent.left
            anchors.leftMargin: 6
            icon: "chevron_left"
            enabledNav: recapWindow.currentIndex > 0
            onActivated: recapWindow.prev()
        }
        NavArrow {
            objectName: "nextArrow"
            anchors.right: parent.right
            anchors.rightMargin: 6
            icon: "chevron_right"
            enabledNav: recapWindow.currentIndex < recapWindow.slideCount - 1
            onActivated: recapWindow.next()
        }
    }

    // --- top progress bar overlay inside the title-bar spare space ----------------------------
    // macOS: right of traffic lights; Windows: left of close button. Translucent when idle,
    // crisp when hovered; not part of the saved image.
    Item {
        id: progressBarLayer
        objectName: "progressBarLayer"
        property int hoveredDot: -1
        readonly property bool barHovered: progressHover.hovered || hoveredDot >= 0
        x: recapWindow.progressLeftMargin
        width: Math.max(0, parent.width - recapWindow.progressLeftMargin - recapWindow.progressRightMargin)
        height: 16
        y: Math.round((recapWindow.titleBarHeight - height) / 2)
        z: 15
        onXChanged: Qt.callLater(recapWindow.updateNativeDragRegions)
        onWidthChanged: Qt.callLater(recapWindow.updateNativeDragRegions)
        HoverHandler { id: progressHover }
        opacity: barHovered ? 0.95 : 0.32
        Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

        Row {
            id: progressRow
            anchors.fill: parent
            spacing: 5
            readonly property real dotWidth: recapWindow.slideCount > 0
                ? (width - spacing * (recapWindow.slideCount - 1)) / recapWindow.slideCount : 0
            Repeater {
                model: recapWindow.slideCount
                delegate: Item {
                    required property int index
                    readonly property int dotIndex: index
                    objectName: "progressDot"
                    width: progressRow.dotWidth
                    height: parent.height
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        height: 3
                        radius: 1.5
                        color: index === recapWindow.currentIndex ? Theme.recapProgressActive
                            : (dotMouse.containsMouse ? Theme.recapProgressHover : Theme.recapProgressBg)
                        Behavior on color { ColorAnimation { duration: 150 } }
                    }
                    MouseArea {
                        id: dotMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: progressBarLayer.hoveredDot = index
                        onExited: if (progressBarLayer.hoveredDot === index) progressBarLayer.hoveredDot = -1
                        onClicked: recapWindow.goTo(index)
                    }
                }
            }
        }
    }

    // --- bottom hover controls (same row as slide footer; not part of the image) --------------
    Item {
        id: bottomBarLayer
        objectName: "bottomBarLayer"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: recapWindow.onPackSlide ? 150 : 86
        z: 15
        HoverHandler { id: bottomHover }

        // Soft bottom scrim fades in while hovering the bottom zone.
        Rectangle {
            anchors.fill: parent
            opacity: recapWindow.bottomHovered ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
            gradient: Gradient {
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 1.0; color: Theme.recapOverlayScrim }
            }
        }

        component FooterToggle: Item {
            id: toggleRoot
            property bool checked: true
            property string label: ""
            readonly property bool hovered: toggleMouse.containsMouse
            signal toggled()

            width: toggleRow.implicitWidth + 4
            height: 32
            opacity: recapWindow.bottomHovered ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
            transform: Translate {
                y: recapWindow.bottomHovered ? 0 : 4
                Behavior on y { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
            }

            Row {
                id: toggleRow
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Rectangle {
                    width: 16
                    height: 16
                    radius: 4
                    anchors.verticalCenter: parent.verticalCenter
                    color: toggleRoot.checked ? Theme.recapCheckFill : "transparent"
                    border.width: 1.5
                    border.color: toggleRoot.checked ? Theme.recapCheckFill : Theme.recapCheckBorder
                    Behavior on color { ColorAnimation { duration: 150 } }
                    Behavior on border.color { ColorAnimation { duration: 150 } }

                    UiIcon {
                        anchors.centerIn: parent
                        name: "check"
                        size: 11
                        color: Theme.recapCheckGlyph
                        visible: toggleRoot.checked
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: toggleRoot.label
                    color: Theme.recapOverlayText
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                }
            }

            MouseArea {
                id: toggleMouse
                anchors.fill: parent
                enabled: recapWindow.bottomHovered
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: toggleRoot.toggled()
            }
        }

        // Left: "Name" and "Potential" toggles cover the left footer nickname area on hover.
        Row {
            id: leftToggleRow
            anchors.left: parent.left
            anchors.leftMargin: 56
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 33
            spacing: 14

            FooterToggle {
                id: nameToggle
                objectName: "nameToggle"
                checked: recapWindow.nameVisible
                label: qsTr("Name")
                onToggled: recapWindow.nameVisible = !recapWindow.nameVisible
            }

            FooterToggle {
                id: potentialToggle
                objectName: "potentialToggle"
                visible: recapWindow.currentIndex === 0  // the potential only appears on the cover
                checked: recapWindow.potentialVisible
                label: qsTr("Potential")
                onToggled: recapWindow.potentialVisible = !recapWindow.potentialVisible
            }
        }

        // Pack slide only: pack exclusion options stacked above the "Name" toggle.
        Column {
            anchors.left: parent.left
            anchors.leftMargin: 56
            anchors.bottom: leftToggleRow.top
            visible: recapWindow.onPackSlide

            FooterToggle {
                id: memoryArchiveToggle
                objectName: "excludeMemoryArchiveToggle"
                checked: recapWindow.excludeMemoryArchive
                label: qsTr("Exclude Memory Archive")
                onToggled: recapWindow.excludeMemoryArchive = !recapWindow.excludeMemoryArchive
            }

            FooterToggle {
                id: arcaeaToggle
                objectName: "excludeArcaeaToggle"
                checked: recapWindow.excludeArcaea
                label: qsTr("Exclude Arcaea")
                onToggled: recapWindow.excludeArcaea = !recapWindow.excludeArcaea
            }
        }

        // Center: image save icon button on the same row as the footer.
        // Idle shows only the faint icon; bottom hover smoothly reveals the button surface.
        Rectangle {
            id: saveButton
            objectName: "saveButton"
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 33
            width: 32
            height: 32
            radius: 8
            border.width: 1
            color: recapWindow.saving ? "transparent"
                : (saveMouse.containsMouse ? Theme.recapSaveActiveBg
                    : (recapWindow.bottomHovered ? Theme.recapSaveHoverBg : "transparent"))
            border.color: recapWindow.saving ? "transparent"
                : (saveMouse.containsMouse ? Theme.recapSaveActiveBorder
                    : (recapWindow.bottomHovered ? Theme.recapSaveHoverBorder : "transparent"))
            Behavior on color { ColorAnimation { duration: 200 } }
            Behavior on border.color { ColorAnimation { duration: 200 } }

            UiIcon {
                objectName: "saveButtonIcon"
                anchors.centerIn: parent
                name: "image_down"
                size: 17
                opacity: recapWindow.saving ? 0.4 : 1.0
                color: (saveMouse.containsMouse && !recapWindow.saving) ? Theme.recapText
                    : (recapWindow.bottomHovered ? Theme.recapSaveHoverIcon : Theme.recapSaveIdleIcon)
                Behavior on color { ColorAnimation { duration: 200 } }
            }

            MouseArea {
                id: saveMouse
                anchors.fill: parent
                hoverEnabled: true
                enabled: !recapWindow.saving
                cursorShape: Qt.PointingHandCursor
                onClicked: recapWindow.saveCurrentSlide()
            }
        }

        // Right: "Logo" toggle covers "ArcaeaNap Recap <year>" on bottom hover.
        FooterToggle {
            id: logoToggle
            objectName: "logoToggle"
            anchors.right: parent.right
            anchors.rightMargin: 56
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 33
            checked: recapWindow.brandVisible
            label: qsTr("Logo")
            onToggled: recapWindow.brandVisible = !recapWindow.brandVisible
        }
    }

    // Save result: "Saved · Copied to clipboard [Open folder]" (the only place with Open folder).
    Rectangle {
        id: saveToast
        objectName: "saveToast"
        property bool shown: false
        property bool succeeded: true
        function show(ok) {
            succeeded = ok
            shown = true
            if (toastHover.hovered) toastTimer.stop()
            else toastTimer.restart()
        }
        z: 20
        anchors.horizontalCenter: parent.horizontalCenter
        y: recapWindow.height - height - 88
        width: toastRow.implicitWidth + 32
        height: toastRow.implicitHeight + 18
        radius: height / 2
        color: Theme.overlayDark
        border.color: Theme.recapTileBorder
        border.width: 1
        opacity: shown ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 180 } }

        HoverHandler {
            id: toastHover
            onHoveredChanged: {
                if (hovered) toastTimer.stop()
                else if (saveToast.shown) toastTimer.restart()
            }
        }

        Timer {
            id: toastTimer
            objectName: "saveToastTimer"
            interval: 5000
            onTriggered: if (!toastHover.hovered) saveToast.shown = false
        }

        Row {
            id: toastRow
            anchors.centerIn: parent
            spacing: 14
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: saveToast.succeeded ? qsTr("Saved · Copied to clipboard") : qsTr("Could not save the image")
                color: Theme.overlayText
                font.pixelSize: 13
                font.weight: Font.DemiBold
            }
            Text {
                objectName: "openFolderButton"
                anchors.verticalCenter: parent.verticalCenter
                visible: saveToast.succeeded
                text: qsTr("Open folder")
                color: Theme.overlayText
                font.pixelSize: 13
                font.weight: Font.Bold
                font.underline: true
                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -6
                    cursorShape: Qt.PointingHandCursor
                    onClicked: recapWindow.openSaveFolder()
                }
            }
        }
    }
}
