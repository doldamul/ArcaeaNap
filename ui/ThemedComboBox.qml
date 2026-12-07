import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Controls.Basic as Basic
import QtQuick.Effects

// Value/label dropdown with the app's dropdown styling (same look as the Statistics Grid
// header dropdowns, without their sort-direction toggle).
Basic.ComboBox {
    id: comboRoot
    property var optionLabels: []
    property var optionValues: []
    property string selectedValue: ""
    signal optionSelected(string value)

    model: optionLabels
    height: 30
    implicitHeight: 30
    font.pixelSize: 12
    font.weight: Font.DemiBold

    TextMetrics {
        id: longestTextMetrics
        font: comboRoot.font
    }

    property real maxOptionTextWidth: 0

    function updateMaxOptionTextWidth() {
        var labels = comboRoot.optionLabels || []
        var maxW = 0
        for (var i = 0; i < labels.length; ++i) {
            longestTextMetrics.text = String(labels[i] || "")
            maxW = Math.max(maxW, Math.ceil(Math.max(longestTextMetrics.advanceWidth, longestTextMetrics.boundingRect.width)))
        }
        comboRoot.maxOptionTextWidth = maxW
    }

    onOptionLabelsChanged: updateMaxOptionTextWidth()
    onFontChanged: updateMaxOptionTextWidth()
    Component.onCompleted: updateMaxOptionTextWidth()

    // Field: text left padding(10) + chevron area(22); popup items: paddings(20) + gap(8) + check(12) + popup padding(8) + slack(4)
    implicitWidth: Math.max(96, comboRoot.maxOptionTextWidth + 32)
    readonly property real popupMinWidth: comboRoot.maxOptionTextWidth + 52

    Binding {
        target: comboRoot
        property: "currentIndex"
        value: {
            var idx = (comboRoot.optionValues || []).indexOf(comboRoot.selectedValue)
            return idx >= 0 ? idx : 0
        }
    }

    onActivated: function(index) {
        var vals = comboRoot.optionValues || []
        if (index >= 0 && index < vals.length) {
            comboRoot.optionSelected(String(vals[index]))
        }
    }

    background: Rectangle {
        color: comboRoot.hovered ? Theme.dropdownFieldBgHover : Theme.dropdownFieldBg
        border.width: 1
        border.color: comboRoot.popup.visible ? Theme.dropdownFieldBorderOpen : Theme.dropdownFieldBorder
        radius: 8
    }

    contentItem: Text {
        text: comboRoot.displayText
        font: comboRoot.font
        color: Theme.dropdownText
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
        leftPadding: 10
        rightPadding: 22
    }

    indicator: UiIcon {
        x: comboRoot.width - width - 8
        y: (comboRoot.height - height) / 2
        name: "chevron_down"
        size: 10
        color: Theme.dropdownChevron
        rotation: comboRoot.popup.visible ? 180 : 0
        Behavior on rotation {
            NumberAnimation { duration: 120; easing.type: Easing.OutQuad }
        }
    }

    delegate: ItemDelegate {
        id: comboDelegateItem
        width: ListView.view ? ListView.view.width : (Math.max(comboRoot.width, comboRoot.popupMinWidth) - 8)
        height: 30
        leftPadding: 10
        rightPadding: 10
        topPadding: 0
        bottomPadding: 0
        highlighted: comboRoot.highlightedIndex === index

        readonly property bool isSelected: index === comboRoot.currentIndex

        contentItem: RowLayout {
            spacing: 8

            Text {
                Layout.fillWidth: true
                text: modelData
                color: comboDelegateItem.isSelected ? Theme.dropdownItemSelectedText : Theme.dropdownText
                font.pixelSize: comboRoot.font.pixelSize
                font.weight: comboDelegateItem.isSelected ? Font.DemiBold : Font.Normal
                elide: Text.ElideRight
                verticalAlignment: Text.AlignVCenter
            }

            UiIcon {
                visible: comboDelegateItem.isSelected
                name: "check"
                color: Theme.dropdownItemSelectedText
                size: 12
            }
        }

        background: Rectangle {
            radius: 6
            color: comboDelegateItem.isSelected
                ? Theme.dropdownItemSelectedBg
                : ((comboDelegateItem.hovered || comboDelegateItem.highlighted) ? Theme.dropdownItemHoverBg : "transparent")
        }
    }

    popup: Popup {
        y: comboRoot.height + 4
        width: Math.max(comboRoot.width, comboRoot.popupMinWidth)
        implicitHeight: contentItem.implicitHeight + 8
        padding: 4

        enter: Transition {
            NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: 120; easing.type: Easing.OutQuad }
            NumberAnimation { property: "y"; from: comboRoot.height; to: comboRoot.height + 4; duration: 120; easing.type: Easing.OutQuad }
        }
        exit: Transition {
            NumberAnimation { property: "opacity"; from: 1.0; to: 0.0; duration: 80 }
        }

        contentItem: ListView {
            clip: true
            implicitHeight: contentHeight
            model: comboRoot.popup.visible ? comboRoot.delegateModel : null
            currentIndex: comboRoot.highlightedIndex
            interactive: false
        }

        background: Item {
            Rectangle {
                id: comboPopupBgRect
                anchors.fill: parent
                color: Theme.dropdownPopupBg
                border.color: Theme.dropdownPopupBorder
                border.width: 1
                radius: 10
                visible: false
            }

            MultiEffect {
                source: comboPopupBgRect
                anchors.fill: comboPopupBgRect
                shadowEnabled: true
                shadowHorizontalOffset: 0
                shadowVerticalOffset: 4
                blurMax: 32
                shadowBlur: 0.375
                shadowColor: Theme.dropdownShadow
            }
        }
    }
}
