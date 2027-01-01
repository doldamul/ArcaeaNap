import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import QtQuick.Effects

Item {
    id: homeRoot
    anchors.fill: parent

    // [변경 1] ScrollView 추가 (여백 및 스크롤 담당)

    // Stats data fetched from backend
    property var difficultyStatsData: []
    property string groupingCriteriaKey: "song"
    property string aggregationScopeKey: "all_time"
    readonly property string groupingCriteriaLabel: groupingCriteriaKey === "chart" ? qsTr("Chart") : qsTr("Song")
    // Year of the "this year" counts on screen. They reset at 00:00 UTC, so the PC's calendar year can differ.
    property int countYear: statsHandler ? statsHandler.getCountYear() : new Date().getFullYear()
    readonly property string aggregationScopeLabel: aggregationScopeKey === "this_year" ? countYear.toString() : qsTr("All time")
    
    // Cache migration state - prevents image load errors during migration
    property bool isMigrating: false

    // Real-time thumbnail updates when background hydration completes
    property int thumbnailVersion: statsHandler ? statsHandler.thumbnailVersion : 0

    // Profile data from account_connections.json
    property var profileData: ({})

    // Profile image path (refreshed on settingsChanged so Home reflects Settings changes)
    property string profileImagePath: (settingsHandler && settingsHandler.getProfileImage()) ? settingsHandler.getProfileImage() : ""

    // Profile privacy options
    property bool showFriendCodeInProfile: settingsHandler ? settingsHandler.getShowFriendCode() : true
    property bool showPotentialInProfile: settingsHandler ? settingsHandler.getShowPotential() : false
    property bool showNameInProfile: settingsHandler ? settingsHandler.getShowName() : true
    property bool showDescriptionInProfile: settingsHandler ? settingsHandler.getShowDescription() : true
    property string profileDescriptionText: settingsHandler ? settingsHandler.getProfileDescription() : ""
    property bool showPlayCountTime: settingsHandler ? settingsHandler.getShowPlayCountTime() : true
    property bool showPlayCountMostPlayed: settingsHandler ? settingsHandler.getShowPlayCountMostPlayed() : true
    property bool isProfileInfoEmpty: !showNameInProfile && 
                                      !showFriendCodeInProfile && 
                                      !showPotentialInProfile && 
                                      !showDescriptionInProfile && 
                                      !showPlayCountTime
    readonly property var appWindow: ApplicationWindow.window
    readonly property string titleFontFamily: (appWindow && appWindow.titleFontFamily)
        ? appWindow.titleFontFamily
        : ((typeof embeddedTitleFontFamily === "string" && embeddedTitleFontFamily.length > 0) ? embeddedTitleFontFamily : ((appWindow && appWindow.font && appWindow.font.family) ? appWindow.font.family : ((typeof embeddedBaseUiFontFamily === "string" && embeddedBaseUiFontFamily.length > 0) ? embeddedBaseUiFontFamily : "Segoe UI")))

    function loadProfile() {
        if (profileHandler) {
            profileData = profileHandler.getProfile() || {}
        }
    }

    Connections {
        target: statsHandler
        function onStatsChanged() {
            playCountText.text = statsHandler.getTotalPlayCount()
            playTimeText.text = statsHandler.getTotalPlayTime()
            difficultyStatsData = statsHandler.getDifficultyStats()
            updateTop10()
        }
    }

    Connections {
        target: profileHandler
        function onProfileChanged() {
            loadProfile()
        }
    }
    
    // Refresh thumbnail paths after cache migration & reflect settings changes
    Connections {
        target: settingsHandler
        function onCacheMigrationStarting() {
            homeRoot.isMigrating = true
        }
        function onCacheMigrationFinished(error) {
            homeRoot.isMigrating = false
            if (error === "") {
                updateTop10()
            }
        }
        function onProfileDisplayChanged() {
            profileImagePath = (settingsHandler && settingsHandler.getProfileImage()) ? settingsHandler.getProfileImage() : ""
            homeRoot.showFriendCodeInProfile = settingsHandler ? settingsHandler.getShowFriendCode() : homeRoot.showFriendCodeInProfile
            homeRoot.showPotentialInProfile = settingsHandler ? settingsHandler.getShowPotential() : homeRoot.showPotentialInProfile
            homeRoot.showNameInProfile = settingsHandler ? settingsHandler.getShowName() : homeRoot.showNameInProfile
            homeRoot.showDescriptionInProfile = settingsHandler ? settingsHandler.getShowDescription() : homeRoot.showDescriptionInProfile
            homeRoot.profileDescriptionText = settingsHandler ? settingsHandler.getProfileDescription() : homeRoot.profileDescriptionText
            homeRoot.showPlayCountTime = settingsHandler ? settingsHandler.getShowPlayCountTime() : homeRoot.showPlayCountTime
            homeRoot.showPlayCountMostPlayed = settingsHandler ? settingsHandler.getShowPlayCountMostPlayed() : homeRoot.showPlayCountMostPlayed
        }
        function onMostPlayedOrderChanged() {
            homeRoot.groupingCriteriaKey = (settingsHandler && settingsHandler.getGroupingCriteria() === 'chart') ? 'chart' : 'song'
            homeRoot.aggregationScopeKey = (settingsHandler && settingsHandler.getMostPlayedScope() === 'this_year') ? 'this_year' : 'all_time'
            updateTop10()
        }
        function onSongTitleLanguageChanged() {
            updateTop10()
        }
        function onUiLanguageChanged() {
            updateTop10()
        }
    }
    
    property bool _initialStatsHydrated: false
    property var _pendingTop10Items: []
    property int _pendingTop10Index: 0

    function updateTop10() {
        top10PumpTimer.stop()
        _pendingTop10Items = []
        _pendingTop10Index = 0
        countYear = statsHandler.getCountYear()
        var top10 = statsHandler.getMostPlayed()
        songModel.clear()
        for (var i = 0; i < top10.length; i++) {
            songModel.append(top10[i])
        }
    }

    Timer {
        id: top10PumpTimer
        interval: 8
        repeat: true
        onTriggered: {
            if (homeRoot._pendingTop10Index >= homeRoot._pendingTop10Items.length) {
                top10PumpTimer.stop()
                homeRoot._pendingTop10Items = []
                homeRoot._pendingTop10Index = 0
                return
            }
            var step = (homeRoot._pendingTop10Index < 3) ? 1 : 4
            var end = Math.min(homeRoot._pendingTop10Index + step, homeRoot._pendingTop10Items.length)
            for (var i = homeRoot._pendingTop10Index; i < end; i++) {
                songModel.append(homeRoot._pendingTop10Items[i])
            }
            homeRoot._pendingTop10Index = end
            if (homeRoot._pendingTop10Index >= homeRoot._pendingTop10Items.length) {
                top10PumpTimer.stop()
                homeRoot._pendingTop10Items = []
                homeRoot._pendingTop10Index = 0
                homeRoot._markHomeComplete()
            }
        }
    }

    function _hydrateInitialHomeStats() {
        if (_initialStatsHydrated || !statsHandler) return
        _initialStatsHydrated = true
        playCountText.text = statsHandler.getTotalPlayCount()
        playTimeText.text = statsHandler.getTotalPlayTime()
        difficultyStatsData = statsHandler.getDifficultyStats()
        Qt.callLater(function() {
            if (!statsHandler) return
            countYear = statsHandler.getCountYear()
            var top10 = statsHandler.getMostPlayed()
            songModel.clear()
            _pendingTop10Items = top10 || []
            _pendingTop10Index = 0
            if (_pendingTop10Items.length > 0) {
                top10PumpTimer.start()
            } else {
                homeRoot._markHomeComplete()
            }
        })
    }

    // Perf timeline (no-op unless ARCAEANAP_PERF=1): the deferred home content is complete.
    property bool _perfHomeMarked: false
    function _markHomeComplete() {
        if (_perfHomeMarked || typeof perfTrace === "undefined" || !perfTrace) return
        _perfHomeMarked = true
        perfTrace.mark("home_complete")
    }

    Connections {
        target: homeRoot.appWindow
        function onIsMainRenderedChanged() {
            if (homeRoot.appWindow && homeRoot.appWindow.isMainRendered) {
                Qt.callLater(homeRoot._hydrateInitialHomeStats)
            }
        }
    }
    
    Component.onCompleted: {
        if (typeof perfTrace !== "undefined" && perfTrace) perfTrace.mark("home_qml_completed")
        loadProfile()
        if (settingsHandler) {
            homeRoot.showFriendCodeInProfile = settingsHandler.getShowFriendCode()
            homeRoot.showPotentialInProfile = settingsHandler.getShowPotential()
            homeRoot.showNameInProfile = settingsHandler.getShowName()
            homeRoot.showDescriptionInProfile = settingsHandler.getShowDescription()
            homeRoot.profileDescriptionText = settingsHandler.getProfileDescription()
            homeRoot.showPlayCountTime = settingsHandler.getShowPlayCountTime()
            homeRoot.showPlayCountMostPlayed = settingsHandler.getShowPlayCountMostPlayed()
            homeRoot.groupingCriteriaKey = (settingsHandler.getGroupingCriteria() === 'chart') ? 'chart' : 'song'
            homeRoot.aggregationScopeKey = (settingsHandler.getMostPlayedScope() === 'this_year') ? 'this_year' : 'all_time'
        }
        if (statsHandler) {
            if (homeRoot.appWindow && !homeRoot.appWindow.isMainRendered) {
                playCountText.text = statsHandler.getTotalPlayCount()
                playTimeText.text = statsHandler.getTotalPlayTime()
            } else {
                Qt.callLater(function() {
                    if (statsHandler) {
                        _initialStatsHydrated = true
                        playCountText.text = statsHandler.getTotalPlayCount()
                        playTimeText.text = statsHandler.getTotalPlayTime()
                        difficultyStatsData = statsHandler.getDifficultyStats()
                        updateTop10()
                    }
                })
            }
        }
    }

    ScrollView {
        id: scrollView
        anchors.fill: parent
        
        contentWidth: availableWidth
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ScrollBar.vertical.policy: ScrollBar.AlwaysOff
        clip: true

        // Outer scrolling stays off while the mobile (narrow) view is disabled.
        // Without this, macOS trackpads rubber-band the whole tab even when content fits.
        function _disableScroll() {
            if (contentItem) {
                contentItem.interactive = false
                contentItem.boundsBehavior = Flickable.StopAtBounds
                if (contentItem.contentY !== 0) contentItem.contentY = 0
            }
        }
        Component.onCompleted: _disableScroll()
        onContentItemChanged: _disableScroll()

        // [핵심] 상하좌우 여백 40px 통일
        padding: 40 

        // [변경 2] GridLayout 도입 (반응형 배치 및 여백 채우기)
        GridLayout {
            id: mainGrid
            
            // 너비: 여백을 뺀 내부 공간
            width: scrollView.availableWidth
            
            // 높이: 내용물 크기 vs 화면 높이(여백 제외) 중 큰 값
            height: Math.max(implicitHeight, scrollView.height - 80)
            
            // 900px 기준으로 1열/2열 변경
            property bool isNarrow: homeRoot.width < 900
            columns: isNarrow ? 1 : 2
            
            columnSpacing: 30
            rowSpacing: 30

            // --- 2. 왼쪽: 플레이어 프로필 카드 ---
            Rectangle {
                id: profileCardRect
                // [변경 3] 반응형 레이아웃 속성 적용
                Layout.fillWidth: true
                // 화면이 넓을 땐 높이 꽉 채움, 좁을 땐 고정 높이
                Layout.fillHeight: !mainGrid.isNarrow

                // 가중치 6 (6:4 비율)
                Layout.preferredWidth: 6
                Layout.preferredHeight: mainGrid.isNarrow ? 600 : -1

                color: Theme.bgCard
                radius: 30
                
                // 그림자 효과 흉내 (border 이용)
                border.color: Theme.borderCard
                border.width: 1

                RowLayout {
                    z: 2
                    anchors.fill: parent
                    spacing: -16

                    // 정보 텍스트 영역
                    Item {
                        Layout.fillHeight: true
                        Layout.fillWidth: true
                        
                        ColumnLayout {
                            id: profileInfoCol
                            anchors.centerIn: parent
                            width: parent.width * 0.8
                            spacing: 15

                            Text {
                                text: qsTr("PLAYER PROFILE")
                                color: Theme.textLight
                                font.pixelSize: 12
                                font.letterSpacing: 1.5
                                visible: homeRoot.showNameInProfile || homeRoot.showDescriptionInProfile
                            }

                            Text {
                                text: profileData.connected ? (profileData.name || "—") : "—"
                                color: Theme.textTitle
                                font.pixelSize: 42
                                font.bold: true
                                visible: homeRoot.showNameInProfile
                            }
                            
                            // 닉네임이 숨겨졌을 때 표시되는 Description 텍스트 (Bold)
                            Text {
                                text: homeRoot.profileDescriptionText
                                color: Theme.textTitle
                                font.pixelSize: 20
                                font.bold: true
                                Layout.fillWidth: true
                                Layout.maximumWidth: profileCardRect.width * 0.36
                                wrapMode: Text.Wrap
                                maximumLineCount: 4
                                clip: true
                                visible: !homeRoot.showNameInProfile && homeRoot.showDescriptionInProfile && text !== ""
                            }

                            Text {
                                text: profileData.connected && profileData.user_code
                                      ? qsTr("ID: %1").arg(profileData.formattedUserCode || "")
                                      : ""
                                color: Theme.textLight
                                font.pixelSize: 16
                                visible: profileData.connected && profileData.user_code && homeRoot.showFriendCodeInProfile
                            }
                            
                            // 닉네임이 보일 때 표시되는 Description 텍스트 (Regular)
                            Text {
                                text: homeRoot.profileDescriptionText
                                color: Theme.textSecondary
                                font.pixelSize: 18
                                Layout.fillWidth: true
                                Layout.maximumWidth: profileCardRect.width * 0.36
                                wrapMode: Text.Wrap
                                maximumLineCount: 4
                                clip: true
                                visible: homeRoot.showNameInProfile && homeRoot.showDescriptionInProfile && text !== ""
                            }
                            
                            Item {
                                height: 20
                                visible: homeRoot.showPotentialInProfile && !(homeRoot.showNameInProfile && homeRoot.showDescriptionInProfile && homeRoot.profileDescriptionText !== "")
                            } // Spacer
                            
                            Text {
                                text: qsTr("POTENTIAL")
                                color: Theme.textLight
                                font.pixelSize: 12
                                font.letterSpacing: 1.5
                                visible: homeRoot.showPotentialInProfile
                            }
                            
                            Column {
                                id: potentialContainer
                                spacing: 2
                                visible: homeRoot.showPotentialInProfile
                                
                                property bool hasRating: profileData.connected && profileData.rating !== null && profileData.rating !== undefined
                                property color colorTheme: hasRating
                                    ? Theme.getPotentialColor(profileData.rating)
                                    : Theme.textLight
                                property int starCount: (profileData.connected && profileData.potentialStars) ? profileData.potentialStars : 0

                                // Rating Value (floating directly on background)
                                Text {
                                    text: potentialContainer.hasRating ? (profileData.rating / 1000).toFixed(3) : "—"
                                    color: potentialContainer.hasRating ? Theme.textPotential : Theme.textLight
                                    font.pixelSize: 42
                                    font.bold: true
                                }

                                // Stars inside a small pill-shaped border
                                Rectangle {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    visible: potentialContainer.starCount > 0
                                    
                                    width: starsRow.implicitWidth + 24
                                    height: starsRow.implicitHeight + 8
                                    radius: 3 // 곡률 확 줄임
                                    color: "transparent"
                                    border.color: Qt.rgba(Qt.color(potentialContainer.colorTheme).r, Qt.color(potentialContainer.colorTheme).g, Qt.color(potentialContainer.colorTheme).b, 0.4)
                                    border.width: 1.5
                                    
                                    // Subtle tint inside
                                    Rectangle {
                                        anchors.fill: parent
                                        anchors.margins: 1.5
                                        radius: 1.5
                                        color: Qt.rgba(Qt.color(potentialContainer.colorTheme).r, Qt.color(potentialContainer.colorTheme).g, Qt.color(potentialContainer.colorTheme).b, 0.05)
                                    }

                                    layer.enabled: potentialContainer.starCount > 0
                                    layer.effect: MultiEffect {
                                        shadowEnabled: true
                                        shadowColor: Qt.rgba(Qt.color(potentialContainer.colorTheme).r, Qt.color(potentialContainer.colorTheme).g, Qt.color(potentialContainer.colorTheme).b, 0.2)
                                        shadowBlur: 8
                                    }

                                    Row {
                                        id: starsRow
                                        anchors.centerIn: parent
                                        spacing: 4
                                        
                                        Repeater {
                                            model: potentialContainer.starCount
                                            UiIcon {
                                                name: "star_filled"
                                                color: potentialContainer.colorTheme
                                                size: 14
                                                
                                                layer.enabled: potentialContainer.starCount > 0
                                                layer.effect: MultiEffect {
                                                    shadowEnabled: true
                                                    shadowColor: Qt.rgba(Qt.color(potentialContainer.colorTheme).r, Qt.color(potentialContainer.colorTheme).g, Qt.color(potentialContainer.colorTheme).b, 0.5)
                                                    shadowBlur: 4
                                                    shadowHorizontalOffset: 0
                                                    shadowVerticalOffset: 0
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                            
                            Item { height: 10 }

                            // Stats & Difficulty Group (3-Column Layout for alignment)
                            RowLayout {
                                Layout.fillWidth: false
                                Layout.alignment: Qt.AlignLeft
                                spacing: 20
                                visible: homeRoot.showPlayCountTime
                                
                                // --- COLUMN 1: Play Count (Right-aligned) ---
                                ColumnLayout {
                                    spacing: 16
                                    
                                    // Header (fixed height for alignment)
                                    Item {
                                        Layout.preferredHeight: 40
                                        // Use implicit width from child Column so it contributes to parent width
                                        implicitWidth: headerCol1.implicitWidth
                                        
                                        Column {
                                            id: headerCol1
                                            anchors.right: parent.right
                                            anchors.verticalCenter: parent.verticalCenter
                                            spacing: 5
                                            Text { 
                                                text: qsTr("PLAY COUNT") 
                                                color: Theme.textLight 
                                                font.pixelSize: 10 
                                                font.bold: true
                                                font.letterSpacing: 1.0
                                                anchors.right: parent.right
                                            }
                                            Text { 
                                                id: playCountText
                                                text: "0" 
                                                color: Theme.textPrimary 
                                                font.pixelSize: 20 
                                                font.bold: true 
                                                anchors.right: parent.right
                                            }
                                        }
                                    }
                                    
                                    // Spacer between header and list
                                    Item { Layout.preferredHeight: 0 }
                                    
                                    // List items
                                    Repeater {
                                        model: difficultyStatsData
                                        Text {
                                            Layout.alignment: Qt.AlignRight
                                            Layout.preferredHeight: 22
                                            verticalAlignment: Text.AlignVCenter
                                            text: modelData.count
                                            font.pixelSize: 15
                                            color: Theme.textMuted
                                        }
                                    }
                                }
                                
                                // --- COLUMN 2: Divider & Pills (Center-aligned) ---
                                ColumnLayout {
                                    spacing: 16
                                    
                                    // Divider (matches header height)
                                    Item {
                                        Layout.preferredWidth: 50
                                        Layout.preferredHeight: 40
                                        Rectangle { 
                                            width: 1; height: 30; color: Theme.borderDivider 
                                            anchors.centerIn: parent
                                        }
                                    }
                                    
                                    // Spacer between header and list
                                    Item { Layout.preferredHeight: 0 }
                                    
                                    // Difficulty Text
                                    Repeater {
                                        model: difficultyStatsData
                                        Text {
                                            Layout.preferredHeight: 22
                                            Layout.alignment: Qt.AlignHCenter
                                            verticalAlignment: Text.AlignVCenter
                                            horizontalAlignment: Text.AlignHCenter
                                            text: modelData.name
                                            color: Theme.getDiffColor(modelData.difficulty)
                                            font.bold: true
                                            font.pixelSize: 14
                                        }
                                    }
                                }
                                
                                // --- COLUMN 3: Play Time (Left-aligned) ---
                                ColumnLayout {
                                    spacing: 16
                                    
                                    // Header (fixed height for alignment)
                                    Item {
                                        Layout.preferredHeight: 40
                                        // Use implicit width from child Column so it contributes to parent width
                                        implicitWidth: headerCol3.implicitWidth
                                        
                                        Column {
                                            id: headerCol3
                                            anchors.left: parent.left
                                            anchors.verticalCenter: parent.verticalCenter
                                            spacing: 5
                                            Text { 
                                                text: qsTr("PLAY TIME") 
                                                color: Theme.textLight 
                                                font.pixelSize: 10 
                                                font.bold: true
                                                font.letterSpacing: 1.0
                                            }
                                            Text { 
                                                id: playTimeText
                                                text: qsTr("%1h %2m").arg(0).arg(0) 
                                                color: Theme.textPrimary 
                                                font.pixelSize: 20 
                                                font.bold: true 
                                            }
                                        }
                                    }
                                    
                                    // Spacer between header and list
                                    Item { Layout.preferredHeight: 0 }
                                    
                                    // List items
                                    Repeater {
                                        model: difficultyStatsData
                                        Text {
                                            Layout.alignment: Qt.AlignLeft
                                            Layout.preferredHeight: 22
                                            verticalAlignment: Text.AlignVCenter
                                            text: modelData.time
                                            font.pixelSize: 15
                                            color: Theme.textMuted
                                        }
                                    }
                                }
                            }

                        }
                    }
                }

                // 프로필 이미지 영역: 패널 너비 60% (또는 조건부 100%), 우측 정렬 오버레이
                Item {
                    id: profileImageClipArea
                    anchors.right: profileCardRect.right
                    anchors.top: profileCardRect.top
                    anchors.topMargin: 1
                    anchors.bottom: profileCardRect.bottom
                    anchors.bottomMargin: 1
                    width: homeRoot.isProfileInfoEmpty ? profileCardRect.width : profileCardRect.width * 0.6
                    z: 1
                    clip: true

                    // 프로필 이미지: 마스크 레이어는 이미지 경로 설정 여부(안정 상태)만 따른다 (QML 원칙 8).
                    // 로딩 중에는 이미지 opacity만 0이 되어 빈 마스크가 그려진다.
                    MaskedImageLayer {
                        id: profileImageLayer
                        anchors.fill: parent
                        active: profileImagePath !== ""
                        maskThresholdMin: 0.5
                        maskSpreadAtMin: 1.0
                        // Rounded mask + 좌우 페이드 그라데이션 분기 처리
                        maskData: [
                            // 기존의 비대칭형 그라데이션 마스크 (텍스트가 있을 때)
                            Rectangle {
                                id: standardMaskRect
                                anchors.fill: parent
                                radius: 30
                                antialiasing: true
                                smooth: true
                                opacity: homeRoot.isProfileInfoEmpty ? 0 : 1

                                // 프로필 텍스트 영역 침범 너비를 동적으로 계산하여 그라데이션 위치 자동 확장
                                property real overlapRatio: {
                                    if (!profileInfoCol) return 0;
                                    var textEnd = profileCardRect.width * 0.1 + profileInfoCol.implicitWidth;
                                    var imageStart = profileCardRect.width * 0.4;
                                    var overlap = textEnd - imageStart;
                                    return overlap / profileImageClipArea.width;
                                }
                            
                                property real fadeEndRatio: {
                                    // 텍스트 끝나는 지점에서 좀 더 넉넉한 여유(약 12% 가량)를 두고 100% 선명해지도록 설정
                                    var end = Math.max(0.2, standardMaskRect.overlapRatio + 0.12); 
                                    return Math.min(0.85, end);
                                }
                                property real fullyOpaqueRatio: {
                                    // 꼬리를 0.15 비율(전체 너비의 약 15%)까지 더 길게 빼서 극도로 완만하게 연장합니다.
                                    return Math.min(0.92, standardMaskRect.fadeEndRatio + 0.15);
                                }

                                gradient: Gradient {
                                    orientation: Gradient.Horizontal
                                
                                    // 초중반에 미리 선명도(알파값)를 끌어올려 끝단에서 튀는 현상을 막는 Ease-Out 형태의 곡선입니다.
                                    GradientStop { position: 0;                                  color: "transparent" } // 0%
                                    GradientStop { position: standardMaskRect.fadeEndRatio * 0.10;       color: Theme.mask10 } // 10% (기존 5%보다 진하게)
                                    GradientStop { position: standardMaskRect.fadeEndRatio * 0.20;       color: Theme.borderOverlay } // 20%
                                    GradientStop { position: standardMaskRect.fadeEndRatio * 0.35;       color: Theme.mask35 } // 35%
                                    GradientStop { position: standardMaskRect.fadeEndRatio * 0.50;       color: Theme.mask50 } // 50% (기존 30%에서 대폭 끌어올림)
                                    GradientStop { position: standardMaskRect.fadeEndRatio * 0.65;       color: Theme.mask65 } // 65%
                                    GradientStop { position: standardMaskRect.fadeEndRatio * 0.80;       color: Theme.mask80 } // 80%
                                    GradientStop { position: standardMaskRect.fadeEndRatio * 0.90;       color: Theme.mask88 } // 88%
                                    GradientStop { position: standardMaskRect.fadeEndRatio;              color: Theme.mask90 } // 90% (연장 구간 초입에 이미 거의 다 선명해짐)
                                
                                    // 연장 꼬리 구간: 이미 90%까지 도달해 있으므로, 남은 10%의 투명도만 아주 얕고 길게 펴발라 끝이 튀는 현상을 방지
                                    GradientStop { position: standardMaskRect.fadeEndRatio + (standardMaskRect.fullyOpaqueRatio - standardMaskRect.fadeEndRatio) * 0.2; color: Theme.mask92 } // 92%
                                    GradientStop { position: standardMaskRect.fadeEndRatio + (standardMaskRect.fullyOpaqueRatio - standardMaskRect.fadeEndRatio) * 0.4; color: Theme.mask94 } // 94%
                                    GradientStop { position: standardMaskRect.fadeEndRatio + (standardMaskRect.fullyOpaqueRatio - standardMaskRect.fadeEndRatio) * 0.6; color: Theme.mask96 } // 96%
                                    GradientStop { position: standardMaskRect.fadeEndRatio + (standardMaskRect.fullyOpaqueRatio - standardMaskRect.fadeEndRatio) * 0.8; color: Theme.mask98 } // 98%
                                    GradientStop { position: standardMaskRect.fullyOpaqueRatio;                                                         color: Theme.mask100 } // 100% 완전 선명
                                
                                    // 우측 코너 페이드: 시각적으로 완전히 투명해진 것처럼 보이지만,
                                    // 너무 일찍 이미지가 사라져버리는 현상을 막기 위해 끝단 투명도를 0%가 아닌 5~10% 수준으로 살짝 남깁니다.
                                    GradientStop { position: 0.920;                              color: Theme.mask100 } // 100% 선명
                                    GradientStop { position: 0.950;                              color: Theme.mask70 } // 70%
                                    GradientStop { position: 0.975;                              color: Theme.mask40 } // 40%
                                    GradientStop { position: 1.000;                              color: Theme.mask10 } // 약 10% 불투명 (거의 투명하게 보이지만 형태의 끝단까지 형체가 유지됨)
                                }
                            },

                            // 신규 대칭형 그라데이션 마스크 (텍스트가 없을 때)
                            Rectangle {
                                id: symmetricMaskRect
                                anchors.fill: parent
                                radius: 30
                                antialiasing: true
                                smooth: true
                                opacity: homeRoot.isProfileInfoEmpty ? 1 : 0

                                gradient: Gradient {
                                    orientation: Gradient.Horizontal
                                
                                    // 좌측의 짧은 페이드 (절반으로 줄임)
                                    GradientStop { position: 0.000;                              color: Theme.mask10 }
                                    GradientStop { position: 0.0125;                             color: Theme.mask40 }
                                    GradientStop { position: 0.025;                              color: Theme.mask70 }
                                    GradientStop { position: 0.040;                              color: Theme.mask100 }
                                
                                    // 우측의 짧은 페이드 (절반으로 줄임)
                                    GradientStop { position: 0.960;                              color: Theme.mask100 }
                                    GradientStop { position: 0.975;                              color: Theme.mask70 }
                                    GradientStop { position: 0.9875;                             color: Theme.mask40 }
                                    GradientStop { position: 1.000;                              color: Theme.mask10 }
                                }
                            }
                        ]

                        // 세로 꽉 채움 우선: 높이=영역 높이, 너비=비율에 따라 확장 (중앙 정렬해 넘치는 부분 clip)
                        Item {
                            id: profileImageInner
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: profileImageHome.status === Image.Ready && profileImageHome.implicitHeight > 0
                                ? Math.max(profileImageClipArea.width, profileImageClipArea.height * profileImageHome.implicitWidth / profileImageHome.implicitHeight)
                                : profileImageClipArea.width

                            Image {
                                id: profileImageHome
                                anchors.fill: parent
                                asynchronous: true
                                cache: true
                                source: profileImagePath ? ("file:///" + profileImagePath.replace(/\\/g, '/')) : ""
                                fillMode: Image.PreserveAspectFit
                                mipmap: true
                                smooth: true
                                retainWhileLoading: true
                                // Hidden while loading by opacity; the mask layers do not follow it.
                                opacity: status === Image.Ready ? 1 : 0
                            }

                            Rectangle {
                                anchors.fill: parent
                                color: "transparent"
                                visible: profileImagePath !== "" && profileImageHome.status !== Image.Ready
                            }
                        }
                    }
                }
            }

            // --- 3. 오른쪽: Most Played 리스트 ---
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: !mainGrid.isNarrow

                // 가중치 4 (6:4 비율)
                Layout.preferredWidth: 4
                Layout.preferredHeight: mainGrid.isNarrow ? 600 : -1
                
                color: Theme.bgCard
                radius: 30
                border.color: Theme.borderCard
                border.width: 1

                ColumnLayout {
                    anchors.fill: parent
                    anchors.topMargin: 30
                    anchors.leftMargin: 30
                    anchors.rightMargin: 30
                    anchors.bottomMargin: 10
                    spacing: 20

                    // 헤더
                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: qsTr("Most Played")
                            color: Theme.textTitle
                            font.pixelSize: 22
                            font.bold: true
                        }
                        Text {
                            text: qsTr("Top 10 - %1 • %2").arg(homeRoot.groupingCriteriaLabel).arg(homeRoot.aggregationScopeLabel)
                            color: Theme.textLight
                            font.pixelSize: 14
                            Layout.alignment: Qt.AlignLeft
                        }
                    }

                    // 리스트 영역 + 비어 있을 때 오버레이
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        // 리스트 뷰
                        ListView {
                            id: mostPlayedList
                            anchors.fill: parent
                            clip: true
                            model: songModel
                            spacing: 2

                            delegate: RowLayout {
                                width: ListView.view.width
                                spacing: 4

                            // Calculate rank-specific properties
                            readonly property bool isRank1: index === 0
                            readonly property bool isRank2: index === 1
                            readonly property bool isRank3: index === 2
                            readonly property bool isTop3: index < 3
                            
                            // Dynamic sizes
                            readonly property int rowHeight: isRank1 ? 70 : (isRank2 ? 66 : (isRank3 ? 63 : 60))
                            readonly property int thumbSize: isRank1 ? 64 : (isRank2 ? 58 : (isRank3 ? 54 : 50))
                            readonly property real rankFontSize: isRank1 ? 22 : (isRank2 ? 20 : 18)
                            readonly property real titleFontSize: isRank1 ? 24 : (isRank2 ? 21 : (isRank3 ? 18 : 16))
                            readonly property real playCountFontSize: isRank1 ? 26 : (isRank2 ? 23 : (isRank3 ? 20 : 18))
                            
                            // Colors
                            readonly property string playCountColor: isRank1 ? Theme.rankGold : (isRank2 ? Theme.rankSilver : (isRank3 ? Theme.rankBronze : Theme.rankPurple))
                            readonly property string rankDiamondBgColor: isRank1 ? Theme.diamondBg1 : (isRank2 ? Theme.diamondBg2 : Theme.diamondBg3)
                            readonly property string rankDiamondBorderColor: isRank1 ? Theme.diamondBorder1 : (isRank2 ? Theme.diamondBorder2 : Theme.diamondBorder3)
                            readonly property string rankNumberColor: isTop3 ? "white" : Theme.textLight
                            readonly property string titleColor: Theme.textPrimary
                            readonly property string artistColor: Theme.textMuted
                            readonly property string playsLabelColor: Theme.textLight
                            
                            height: rowHeight

                            // Rank Indicator Container
                            Item {
                                Layout.preferredWidth: 40
                                Layout.preferredHeight: 40
                                Layout.alignment: Qt.AlignVCenter
                                
                                // Diamond Background for top 3
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: isRank1 ? 28 : (isRank2 ? 26 : 24)
                                    height: width
                                    rotation: 45
                                    visible: isTop3
                                    
                                    color: rankDiamondBgColor
                                    
                                    border.color: rankDiamondBorderColor
                                    border.width: 1
                                    
                                    layer.enabled: isTop3
                                    layer.effect: MultiEffect {
                                        shadowEnabled: true
                                        shadowColor: Theme.shadowLight
                                        shadowBlur: 4
                                        shadowHorizontalOffset: 1
                                        shadowVerticalOffset: 1
                                    }
                                }

                                // Rank Number
                                Text {
                                    anchors.centerIn: parent
                                    text: index + 1
                                    color: rankNumberColor
                                    font.pixelSize: rankFontSize
                                    font.bold: isTop3
                                    
                                    // Add shadow to text for better visibility on metallic backgrounds
                                    layer.enabled: isTop3
                                    layer.effect: MultiEffect {
                                        shadowEnabled: true
                                        shadowColor: Theme.shadowNormal
                                        shadowBlur: 0.5
                                        shadowHorizontalOffset: 0.5
                                        shadowVerticalOffset: 0.5
                                    }
                                }
                            }

                            // Spacing
                            Item { width: 6 }

                            // Thumbnail Container (fixed width for center alignment)
                            Item {
                                Layout.preferredWidth: 64  // Max thumbnail size for alignment
                                Layout.preferredHeight: rowHeight
                                
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: thumbSize; height: thumbSize
                                    color: "transparent"
                                    
                                    // Actual Image (No masking/rounding)
                                    Image {
                                        id: thumbnailImage
                                        anchors.fill: parent
                                        asynchronous: true
                                        cache: true
                                        source: {
                                            var _v = homeRoot.thumbnailVersion;
                                            return (statsHandler && !homeRoot.isMigrating)
                                                ? ((model.thumbnailDifficulty !== undefined)
                                                    ? statsHandler.getThumbnailPathForDifficulty(model.arcaeaId, model.thumbnailDifficulty)
                                                    : (model.difficultyName
                                                    ? statsHandler.getThumbnailPathForDifficulty(model.arcaeaId, model.difficulty)
                                                    : statsHandler.getThumbnailPath(model.arcaeaId)))
                                                : ""
                                        }
                                        fillMode: Image.PreserveAspectCrop
                                        mipmap: true
                                        antialiasing: true
                                        smooth: true // Keep smooth scaling for image quality, user likely meant edge AA
                                        sourceSize: Qt.size(Math.ceil(thumbSize * Theme.screenDpr), Math.ceil(thumbSize * Theme.screenDpr))
                                        visible: status === Image.Ready
                                    }
                                    
                                    // Placeholder / border
                                    Rectangle {
                                        anchors.fill: parent
                                        color: "transparent"
                                        visible: thumbnailImage.status !== Image.Ready
                                        z: -1
                                    }
                                }
                            }

                            // Dynamic spacing to align text start position
                            Item { 
                                Layout.preferredWidth: (thumbSize - 50) / 2
                            }

                            // Song Info
                            Column {
                                Layout.fillWidth: true
                                Row {
                                    width: parent.width
                                    spacing: 8
                                    Text {
                                        id: titleLabel
                                        width: Math.min(implicitWidth, parent.width - (diffLabel.visible ? diffLabel.implicitWidth + 8 : 0))
                                        text: model.title
                                        font.family: homeRoot.titleFontFamily
                                        font.bold: true
                                        font.pixelSize: titleFontSize
                                        color: titleColor
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        id: diffLabel
                                        text: model.difficultyName || ""
                                        font.pixelSize: 13
                                        font.bold: true
                                        color: Theme.getDiffColor(model.diffColorTag || (model.thumbnailDifficulty !== undefined ? model.thumbnailDifficulty : model.difficulty))
                                        visible: !!model.difficultyName
                                        anchors.bottom: titleLabel.bottom
                                        anchors.bottomMargin: 2
                                    }
                                }
                                Text {
                                    text: model.artist
                                    font.family: homeRoot.titleFontFamily
                                    color: artistColor
                                    font.pixelSize: 12
                                    elide: Text.ElideRight
                                    width: parent.width
                                }
                            }

                            // Play Count
                            Column {
                                Layout.alignment: Qt.AlignRight | Qt.AlignVCenter 
                                visible: homeRoot.showPlayCountMostPlayed

                                Text {
                                    text: qsTr("%1", "playCountNumber").arg(model.playCount)
                                    color: playCountColor
                                    font.bold: true
                                    font.pixelSize: playCountFontSize
                                    anchors.right: parent.right 
                                }
                                Text {
                                    text: qsTr("plays", "playCountLabel")
                                    color: playsLabelColor
                                    font.pixelSize: 12
                                    anchors.right: parent.right
                                }
                            }
                        }
                    }

                    // Most Played 비어 있을 때 중앙 오버레이 안내
                    Rectangle {
                        id: emptyOverlay
                        anchors.fill: parent
                        color: "transparent"
                        visible: songModel.count === 0
                        z: 10

                        Column {
                            anchors.centerIn: parent
                            spacing: 12
                            width: emptyOverlay.width - 40

                            Text {
                                text: qsTr("No Most Played Data")
                                font.pixelSize: 22
                                font.bold: true
                                color: Theme.textLight
                                horizontalAlignment: Text.AlignHCenter
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: Math.min(implicitWidth, parent.width)
                                wrapMode: Text.Wrap
                            }
                            Text {
                                text: qsTr("Adjust Difficulty Filter or play some charts to see statistics here.")
                                font.pixelSize: 14
                                color: Theme.textDimmed
                                horizontalAlignment: Text.AlignHCenter
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: Math.min(implicitWidth, parent.width)
                                wrapMode: Text.Wrap
                            }
                        }
                    }
                }
            }
        }
    }
    }

    // --- 목업 데이터 모델 ---
    ListModel {
        id: songModel
        // Data populated from statsHandler
    }
}
