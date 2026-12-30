pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp

// Crisp live-style miniature preview of every Workspace Studio element.
// Lets users recognize widgets visually before placing them onto the canvas.
Rectangle {
    id: root
    property string widgetType: ""
    objectName: "ws-preview-" + root.widgetType

    implicitHeight: Theme.px(74)
    radius: Theme.radiusMd
    color: Theme.bg
    border.width: 1
    border.color: Theme.border
    clip: true

    readonly property color tintSoft: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
    readonly property color tintMid: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.34)
    readonly property color cardFill: Theme.surfaceCard
    readonly property color lineSoft: Qt.rgba(Theme.textDim.r, Theme.textDim.g, Theme.textDim.b, 0.30)
    readonly property color lineStrong: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.72)

    Loader {
        anchors.fill: parent
        anchors.margins: Theme.spSm
        sourceComponent: {
            switch (root.widgetType) {
            case "statusColumn": return pvStatusColumn;
            case "queryList":    return pvQueryList;
            case "miniBoard":    return pvMiniBoard;
            case "pinnedTask":   return pvPinnedTask;
            case "quickAdd":     return pvQuickAdd;
            case "inProgress":   return pvInProgress;
            case "deadlines":    return pvDeadlines;
            case "dayPlan":      return pvDayPlan;
            case "clock":        return pvClock;
            case "focusTimer":   return pvFocusTimer;
            case "miniCalendar": return pvMiniCalendar;
            case "pulse":        return pvPulse;
            case "progressRing": return pvProgressRing;
            case "gitStatus":    return pvGitStatus;
            case "scratchpad":   return pvScratchpad;
            case "note":         return pvNote;
            case "waits":        return pvWaits;
            case "people":       return pvPeople;
            case "actionButton": return pvActionButton;
            case "quickLinks":   return pvQuickLinks;
            case "banner":       return pvBanner;
            case "imageWidget":  return pvImageWidget;
            case "divider":      return pvDivider;
            default:             return pvBanner;
            }
        }
    }

    Component {
        id: pvStatusColumn
        ColumnLayout {
            spacing: Theme.spXs
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spXs
                Rectangle { Layout.preferredWidth: 6; Layout.preferredHeight: 6; radius: 3; color: Theme.accent }
                Rectangle { Layout.preferredWidth: 48; Layout.preferredHeight: 5; radius: 2; color: root.lineStrong }
                Item { Layout.fillWidth: true }
                Rectangle { Layout.preferredWidth: 14; Layout.preferredHeight: 9; radius: 4; color: root.tintSoft }
            }
            Repeater {
                model: 2
                delegate: Rectangle {
                    id: stCard
                    required property int index
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 4
                    color: root.cardFill
                    border.width: 1
                    border.color: Theme.border
                    RowLayout {
                        anchors.fill: parent; anchors.margins: Theme.spXs; spacing: Theme.px(5)
                        Rectangle { Layout.preferredWidth: 4; Layout.preferredHeight: 4; radius: 2; color: stCard.index === 0 ? Theme.warning : Theme.accent }
                        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 4; radius: 2; color: root.lineStrong }
                        Rectangle { Layout.preferredWidth: 18; Layout.preferredHeight: 4; radius: 2; color: root.lineSoft }
                    }
                }
            }
        }
    }

    Component {
        id: pvQueryList
        ColumnLayout {
            spacing: Theme.spXs
            Rectangle {
                Layout.fillWidth: true; Layout.preferredHeight: 14; radius: 4
                color: root.cardFill; border.width: 1; border.color: root.tintMid
                RowLayout {
                    anchors.fill: parent; anchors.leftMargin: Theme.px(5); anchors.rightMargin: Theme.px(5); spacing: Theme.spXs
                    Icon { name: "search"; size: 9; color: Theme.accentStrong }
                    Text {
                        textFormat: Text.PlainText; text: "is:open"
                        color: Theme.textDim; font.family: Theme.fontMono; font.pixelSize: Theme.px(8)
                    }
                    Item { Layout.fillWidth: true }
                }
            }
            Repeater {
                model: 3
                delegate: RowLayout {
                    id: qRow
                    required property int index
                    Layout.fillWidth: true; spacing: Theme.px(5)
                    Rectangle { Layout.preferredWidth: 5; Layout.preferredHeight: 5; radius: 2; color: qRow.index === 0 ? Theme.danger : Theme.accent }
                    Rectangle { Layout.preferredWidth: qRow.index === 1 ? 66 : 92; Layout.preferredHeight: 4; radius: 2; color: root.lineStrong }
                    Item { Layout.fillWidth: true }
                    Rectangle { Layout.preferredWidth: 18; Layout.preferredHeight: 4; radius: 2; color: root.tintSoft }
                }
            }
        }
    }

    Component {
        id: pvMiniBoard
        RowLayout {
            spacing: Theme.spXs
            Repeater {
                model: 3
                delegate: Rectangle {
                    id: mbCol
                    required property int index
                    Layout.fillWidth: true; Layout.fillHeight: true
                    radius: 4; color: root.cardFill; border.width: 1; border.color: Theme.border
                    ColumnLayout {
                        anchors.fill: parent; anchors.margins: Theme.spXs; spacing: Theme.px(3)
                        Rectangle {
                            Layout.preferredWidth: 24; Layout.preferredHeight: 4; radius: 2
                            color: mbCol.index === 1 ? Theme.accent : (mbCol.index === 2 ? Theme.success : Theme.textDim)
                        }
                        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 11; radius: 3; color: root.tintSoft }
                        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 11; radius: 3; color: root.lineSoft; visible: mbCol.index !== 2 }
                        Item { Layout.fillHeight: true }
                    }
                }
            }
        }
    }

    Component {
        id: pvPinnedTask
        Rectangle {
            radius: 5; color: root.cardFill; border.width: 1; border.color: root.tintMid
            ColumnLayout {
                anchors.fill: parent; anchors.margins: Theme.spSm; spacing: Theme.spXs
                RowLayout {
                    Layout.fillWidth: true; spacing: Theme.spXs
                    Rectangle {
                        Layout.preferredWidth: 28; Layout.preferredHeight: 10; radius: 3; color: root.tintSoft
                        Text { anchors.centerIn: parent; textFormat: Text.PlainText; text: "APP-42"; color: Theme.accentStrong; font.family: Theme.fontMono; font.pixelSize: Theme.px(7) }
                    }
                    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 5; radius: 2; color: root.lineStrong }
                    Icon { name: "flag"; size: 10; color: Theme.warning }
                }
                RowLayout {
                    Layout.fillWidth: true; spacing: Theme.spXs
                    Rectangle { Layout.preferredWidth: 52; Layout.preferredHeight: 4; radius: 2; color: root.lineSoft }
                    Item { Layout.fillWidth: true }
                    Rectangle {
                        Layout.preferredWidth: 34; Layout.preferredHeight: 13; radius: 6; color: Theme.accent
                        Text { anchors.centerIn: parent; textFormat: Text.PlainText; text: "00:24"; color: Theme.bg; font.family: Theme.fontMono; font.pixelSize: Theme.px(7); font.weight: Theme.fwHeading }
                    }
                }
            }
        }
    }

    Component {
        id: pvQuickAdd
        ColumnLayout {
            spacing: Theme.px(5)
            Item { Layout.fillHeight: true }
            Rectangle {
                Layout.fillWidth: true; Layout.preferredHeight: 22; radius: 5
                color: root.cardFill; border.width: 1; border.color: Theme.border
                RowLayout {
                    anchors.fill: parent; anchors.leftMargin: Theme.spSm; anchors.rightMargin: Theme.spXs; spacing: Theme.px(5)
                    Icon { name: "plus"; size: 10; color: Theme.accent }
                    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 4; radius: 2; color: root.lineSoft }
                    Rectangle { Layout.preferredWidth: 20; Layout.preferredHeight: 12; radius: 3; color: Theme.accent }
                }
            }
            RowLayout {
                spacing: Theme.spXs
                Rectangle { Layout.preferredWidth: 22; Layout.preferredHeight: 8; radius: 3; color: root.tintSoft }
                Rectangle { Layout.preferredWidth: 16; Layout.preferredHeight: 8; radius: 3; color: root.lineSoft }
                Item { Layout.fillWidth: true }
            }
            Item { Layout.fillHeight: true }
        }
    }

    Component {
        id: pvInProgress
        ColumnLayout {
            spacing: Theme.spXs
            RowLayout {
                Layout.fillWidth: true; spacing: Theme.spXs
                Icon { name: "bolt"; size: 10; color: Theme.accent }
                Rectangle { Layout.preferredWidth: 52; Layout.preferredHeight: 5; radius: 2; color: root.lineStrong }
                Item { Layout.fillWidth: true }
            }
            Repeater {
                model: 2
                delegate: RowLayout {
                    id: ipRow
                    required property int index
                    Layout.fillWidth: true; spacing: Theme.px(5)
                    Rectangle { Layout.preferredWidth: 3; Layout.preferredHeight: 14; radius: 1.5; color: ipRow.index === 0 ? Theme.accent : Theme.success }
                    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 12; radius: 3; color: root.cardFill; border.width: 1; border.color: Theme.border }
                }
            }
        }
    }

    Component {
        id: pvDeadlines
        ColumnLayout {
            spacing: Theme.spXs
            RowLayout {
                Layout.fillWidth: true; spacing: Theme.spXs
                Icon { name: "bell"; size: 10; color: Theme.danger }
                Rectangle { Layout.preferredWidth: 44; Layout.preferredHeight: 5; radius: 2; color: root.lineStrong }
                Item { Layout.fillWidth: true }
            }
            Repeater {
                model: 2
                delegate: RowLayout {
                    id: dlRow
                    required property int index
                    Layout.fillWidth: true; spacing: Theme.px(5)
                    Rectangle {
                        Layout.preferredWidth: 24; Layout.preferredHeight: 10; radius: 3
                        color: dlRow.index === 0 ? Qt.rgba(Theme.danger.r, Theme.danger.g, Theme.danger.b, 0.22) : Qt.rgba(Theme.warning.r, Theme.warning.g, Theme.warning.b, 0.22)
                    }
                    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 5; radius: 2; color: root.lineStrong }
                }
            }
        }
    }

    Component {
        id: pvDayPlan
        ColumnLayout {
            spacing: Theme.px(3)
            RowLayout {
                Layout.fillWidth: true; spacing: Theme.px(5)
                Text { textFormat: Text.PlainText; text: "09:30"; color: Theme.textDim; font.family: Theme.fontMono; font.pixelSize: Theme.px(8) }
                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 12; radius: 3; color: root.tintSoft; border.width: 1; border.color: root.tintMid }
            }
            RowLayout {
                Layout.fillWidth: true; spacing: Theme.px(5)
                Text { textFormat: Text.PlainText; text: "11:00"; color: Theme.accentStrong; font.family: Theme.fontMono; font.pixelSize: Theme.px(8) }
                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 15; radius: 3; color: root.cardFill; border.width: 1; border.color: Theme.accent }
            }
            RowLayout {
                Layout.fillWidth: true; spacing: Theme.px(5)
                Text { textFormat: Text.PlainText; text: "14:00"; color: Theme.textDim; font.family: Theme.fontMono; font.pixelSize: Theme.px(8) }
                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 10; radius: 3; color: root.lineSoft }
            }
        }
    }

    Component {
        id: pvClock
        ColumnLayout {
            spacing: Theme.sp2xs
            Item { Layout.fillHeight: true }
            Text {
                Layout.alignment: Qt.AlignHCenter
                textFormat: Text.PlainText
                text: "14:25"
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: Theme.px(20)
                font.weight: Theme.fwHeading
            }
            Rectangle { Layout.alignment: Qt.AlignHCenter; Layout.preferredWidth: 54; Layout.preferredHeight: 4; radius: 2; color: root.tintMid }
            Item { Layout.fillHeight: true }
        }
    }

    Component {
        id: pvFocusTimer
        RowLayout {
            spacing: Theme.spMd
            Rectangle {
                Layout.preferredWidth: 34; Layout.preferredHeight: 34; radius: 17
                color: "transparent"; border.width: 3; border.color: Theme.accent
                Icon { anchors.centerIn: parent; name: "timer"; size: 14; color: Theme.accentStrong }
            }
            ColumnLayout {
                Layout.fillWidth: true; spacing: Theme.px(3)
                Text { textFormat: Text.PlainText; text: "00:25:00"; color: Theme.text; font.family: Theme.fontMono; font.pixelSize: Theme.fsXs; font.weight: Theme.fwHeading }
                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 4; radius: 2; color: root.lineSoft }
            }
        }
    }

    Component {
        id: pvMiniCalendar
        ColumnLayout {
            spacing: Theme.spXs
            RowLayout {
                Layout.fillWidth: true
                Rectangle { Layout.preferredWidth: 42; Layout.preferredHeight: 4; radius: 2; color: root.lineStrong }
                Item { Layout.fillWidth: true }
                Rectangle { Layout.preferredWidth: 12; Layout.preferredHeight: 4; radius: 2; color: root.lineSoft }
            }
            RowLayout {
                Layout.fillWidth: true; Layout.fillHeight: true; spacing: Theme.px(3)
                Repeater {
                    model: 7
                    delegate: Rectangle {
                        id: mcDay
                        required property int index
                        Layout.fillWidth: true; Layout.fillHeight: true; radius: 3
                        color: mcDay.index === 3 ? Theme.accent : root.cardFill
                        border.width: 1; border.color: mcDay.index === 3 ? Theme.accent : Theme.border
                        Rectangle {
                            anchors.centerIn: parent; width: 4; height: 4; radius: 2
                            color: mcDay.index === 3 ? Theme.bg : (mcDay.index % 2 === 0 ? Theme.accent : root.lineSoft)
                        }
                    }
                }
            }
        }
    }

    Component {
        id: pvPulse
        RowLayout {
            spacing: Theme.spXs
            Repeater {
                model: [
                    { v: "3", c: Theme.accent },
                    { v: "9", c: Theme.success },
                    { v: I18n.fmtMinutes(45), c: Theme.warning }
                ]
                delegate: Rectangle {
                    id: pStat
                    required property var modelData
                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 4
                    color: root.cardFill; border.width: 1; border.color: Theme.border
                    ColumnLayout {
                        anchors.centerIn: parent; spacing: Theme.sp2xs
                        Text { textFormat: Text.PlainText; text: String(pStat.modelData.v); color: pStat.modelData.c; font.family: Theme.fontMono; font.pixelSize: Theme.px(11); font.weight: Theme.fwHeading; Layout.alignment: Qt.AlignHCenter }
                        Rectangle { Layout.preferredWidth: 18; Layout.preferredHeight: 3; radius: 1.5; color: root.lineSoft; Layout.alignment: Qt.AlignHCenter }
                    }
                }
            }
        }
    }

    Component {
        id: pvProgressRing
        RowLayout {
            spacing: Theme.spMd
            Item {
                Layout.preferredWidth: 38; Layout.preferredHeight: 38
                Rectangle { anchors.fill: parent; radius: 19; color: "transparent"; border.width: 4; border.color: root.lineSoft }
                Rectangle {
                    width: 38; height: 38; radius: 19
                    color: "transparent"; border.width: 4; border.color: Theme.success
                    opacity: 0.9
                }
                Text { anchors.centerIn: parent; textFormat: Text.PlainText; text: "4/5"; color: Theme.text; font.family: Theme.fontMono; font.pixelSize: Theme.px(9); font.weight: Theme.fwHeading }
            }
            ColumnLayout {
                Layout.fillWidth: true; spacing: Theme.spXs
                Rectangle { Layout.preferredWidth: 52; Layout.preferredHeight: 5; radius: 2; color: root.lineStrong }
                Rectangle { Layout.preferredWidth: 34; Layout.preferredHeight: 4; radius: 2; color: root.lineSoft }
            }
        }
    }

    Component {
        id: pvGitStatus
        RowLayout {
            spacing: Theme.spSm
            Icon { name: "branch"; size: 14; color: Theme.success }
            ColumnLayout {
                Layout.fillWidth: true; spacing: Theme.px(3)
                Text { textFormat: Text.PlainText; text: "main  ✓"; color: Theme.text; font.family: Theme.fontMono; font.pixelSize: Theme.px(10); font.weight: Theme.fwTitle }
                Rectangle { Layout.preferredWidth: 64; Layout.preferredHeight: 4; radius: 2; color: root.lineSoft }
            }
            Rectangle { Layout.preferredWidth: 22; Layout.preferredHeight: 14; radius: 4; color: root.tintSoft }
        }
    }

    Component {
        id: pvScratchpad
        Rectangle {
            radius: 4; color: root.cardFill; border.width: 1; border.color: Theme.border
            ColumnLayout {
                anchors.fill: parent; anchors.margins: Theme.spSm; spacing: Theme.spXs
                Rectangle { Layout.preferredWidth: 70; Layout.preferredHeight: 4; radius: 2; color: root.lineStrong }
                Rectangle { Layout.preferredWidth: 98; Layout.preferredHeight: 4; radius: 2; color: root.lineSoft }
                Rectangle { Layout.preferredWidth: 52; Layout.preferredHeight: 4; radius: 2; color: root.tintMid }
                Item { Layout.fillHeight: true }
            }
        }
    }

    Component {
        id: pvNote
        ColumnLayout {
            spacing: Theme.spXs
            RowLayout {
                spacing: Theme.spXs
                Icon { name: "doc"; size: 10; color: Theme.accent }
                Rectangle { Layout.preferredWidth: 64; Layout.preferredHeight: 5; radius: 2; color: root.lineStrong }
                Item { Layout.fillWidth: true }
            }
            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 4; radius: 2; color: root.lineSoft }
            Rectangle { Layout.preferredWidth: 88; Layout.preferredHeight: 4; radius: 2; color: root.lineSoft }
            Rectangle { Layout.preferredWidth: 56; Layout.preferredHeight: 4; radius: 2; color: root.lineSoft }
        }
    }

    Component {
        id: pvWaits
        ColumnLayout {
            spacing: Theme.spXs
            Repeater {
                model: 2
                delegate: RowLayout {
                    id: wRow
                    required property int index
                    Layout.fillWidth: true; spacing: Theme.spXs
                    Icon { name: "clock"; size: 9; color: Theme.warning }
                    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 5; radius: 2; color: root.lineStrong }
                    Text { textFormat: Text.PlainText; text: I18n.t("tm.keep.days").arg(wRow.index === 0 ? 3 : 1); color: Theme.warning; font.family: Theme.fontMono; font.pixelSize: Theme.px(8) }
                }
            }
        }
    }

    Component {
        id: pvPeople
        ColumnLayout {
            spacing: Theme.px(5)
            Repeater {
                model: 2
                delegate: RowLayout {
                    id: pplRow
                    required property int index
                    Layout.fillWidth: true; spacing: Theme.spSm
                    Rectangle { Layout.preferredWidth: 14; Layout.preferredHeight: 14; radius: 7; color: pplRow.index === 0 ? root.tintMid : root.lineSoft }
                    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 5; radius: 2; color: root.lineStrong }
                    Rectangle { Layout.preferredWidth: 16; Layout.preferredHeight: 9; radius: 4; color: root.tintSoft }
                }
            }
        }
    }

    Component {
        id: pvActionButton
        Item {
            Rectangle {
                anchors.centerIn: parent
                width: Math.min(parent.width, Theme.px(110)); height: 24; radius: 6
                color: Theme.accent
                RowLayout {
                    anchors.centerIn: parent; spacing: Theme.px(5)
                    Icon { name: "bolt"; size: 11; color: Theme.bg }
                    Text { textFormat: Text.PlainText; text: I18n.t("ws.act.newTask"); color: Theme.bg; font.family: Theme.fontUi; font.pixelSize: Theme.px(10); font.weight: Theme.fwHeading }
                }
            }
        }
    }

    Component {
        id: pvQuickLinks
        Flow {
            spacing: Theme.spXs
            Repeater {
                model: ["sidebar.today", "siderail.board", "siderail.notes", "siderail.docs"].map(key => I18n.t(key))
                delegate: Rectangle {
                    id: qlChip
                    required property string modelData
                    width: lbl.implicitWidth + 12; height: 18; radius: 5
                    color: root.cardFill; border.width: 1; border.color: root.tintMid
                    Text {
                        id: lbl
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: qlChip.modelData
                        color: Theme.accentStrong
                        font.family: Theme.fontUi; font.pixelSize: Theme.px(9)
                    }
                }
            }
        }
    }

    Component {
        id: pvBanner
        Rectangle {
            radius: 4; color: root.tintSoft; border.width: 1; border.color: root.tintMid
            ColumnLayout {
                anchors.fill: parent; anchors.margins: Theme.px(7); spacing: Theme.spXs
                Rectangle { Layout.preferredWidth: 76; Layout.preferredHeight: 6; radius: 3; color: Theme.accentStrong }
                Rectangle { Layout.preferredWidth: 104; Layout.preferredHeight: 4; radius: 2; color: root.lineStrong }
            }
        }
    }

    Component {
        id: pvImageWidget
        Rectangle {
            radius: 4; color: root.cardFill; border.width: 1; border.color: Theme.border
            Item {
                anchors.fill: parent
                Rectangle {
                    anchors.centerIn: parent; width: 28; height: 22; radius: 4
                    color: root.tintSoft; border.width: 1; border.color: root.tintMid
                    Icon { anchors.centerIn: parent; name: "sun"; size: 13; color: Theme.accentStrong }
                }
            }
        }
    }

    Component {
        id: pvDivider
        Item {
            RowLayout {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width; spacing: Theme.spSm
                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 2; color: root.lineSoft }
                Text { textFormat: Text.PlainText; text: I18n.t("docs.field.section"); color: Theme.textDim; font.family: Theme.fontMono; font.pixelSize: Theme.px(8) }
                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 2; color: root.lineSoft }
            }
        }
    }
}
