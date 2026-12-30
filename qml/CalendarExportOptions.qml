pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import TodoCpp

// This state belongs to one open transfer sheet. Every reopening starts
// with just the current profile, selected month and no guest details.
ColumnLayout {
    id: root
    objectName: "calendar-export-options"
    spacing: Theme.spXs
    property string profileId: ""
    property date fromDay
    property date lastDay
    property var feedIds: []
    readonly property bool everyone: includeLocal.checked && allProfiles.checked
    signal changed()

    function start() {
        const d = AppController.selectedDate;
        root.fromDay = new Date(d.getFullYear(), d.getMonth(), 1);
        root.lastDay = new Date(d.getFullYear(), d.getMonth() + 1, 0);
        root.feedIds = [];
        includeLocal.checked = true;
        allProfiles.checked = false;
        details.checked = false;
        limitDates.checked = true;
    }
    function options() {
        const o = {profileId: root.profileId, local: includeLocal.checked, allProfiles: root.everyone,
                   subscriptionIds: root.feedIds, details: details.checked};
        if (limitDates.checked) {
            o.from = Qt.formatDate(root.fromDay, "yyyy-MM-dd");
            o.to = Qt.formatDate(root.lastDay, "yyyy-MM-dd");
        }
        return o;
    }
    function focusRange() { limitDates.forceActiveFocus(Qt.TabFocusReason); }
    function closePicker() { if (picker.visible) picker.close(); }
    function pickDate(first) {
        picker.first = first;
        picker.openAt(first ? root.fromDay : root.lastDay, root.Overlay.overlay);
    }
    component Option: AppSwitch {
        id: option
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        contentItem: Text {
            leftPadding: option.indicator.width + option.spacing
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            text: option.text
            font: option.font
            color: option.enabled ? Theme.text : Theme.textDim
        }
    }
    Option {
        id: limitDates
        objectName: "calendar-export-range"
        text: I18n.t(checked ? "ics.review.range" : "ics.review.allDates")
        onToggled: root.changed()
    }
    Flow {
        Layout.fillWidth: true
        Layout.leftMargin: root.width >= Theme.px(330) ? limitDates.indicator.width + limitDates.spacing : 0
        Layout.bottomMargin: Theme.spXs
        visible: limitDates.checked
        spacing: Theme.spSm
        PillButton {
            id: fromButton
            objectName: "calendar-export-from"
            small: true
            actionHint: I18n.t("calendar.rangeFrom").arg(I18n.fmtDate(root.fromDay, "dayMonthYear"))
            text: actionHint + " ▾"
            onClicked: root.pickDate(true)
            DatePickerPopup {
                id: picker
                property bool first: true
                parent: Overlay.overlay
                anchors.centerIn: Overlay.overlay
                allowTyping: true
                onClosed: if (root.visible) (picker.first ? fromButton : toButton).forceActiveFocus(Qt.TabFocusReason)
                onPicked: day => {
                    if (picker.first) root.fromDay = day;
                    else root.lastDay = day;
                    root.changed();
                }
            }
        }
        PillButton {
            id: toButton
            objectName: "calendar-export-to"
            small: true
            actionHint: I18n.t("calendar.rangeTo").arg(I18n.fmtDate(root.lastDay, "dayMonthYear"))
            text: I18n.t("calendar.rangeThrough").arg(I18n.fmtDate(root.lastDay, "dayMonthYear")) + " ▾"
            onClicked: root.pickDate(false)
        }
    }
    Option {
        id: includeLocal
        objectName: "calendar-export-local"
        text: I18n.t("ics.review.workspace").arg(AppController.profileById(root.profileId).name || root.profileId)
        onToggled: {
            if (!checked) allProfiles.checked = false;
            root.changed();
        }
    }
    Option {
        id: allProfiles
        objectName: "calendar-export-everyone"
        visible: includeLocal.checked
        Layout.leftMargin: root.width >= Theme.px(330) ? includeLocal.indicator.width + includeLocal.spacing : 0
        text: I18n.t("ics.review.all")
        onToggled: root.changed()
    }
    Text {
        Layout.fillWidth: true
        visible: AppController.calendarSubscriptions.length > 0
        text: I18n.t("ics.review.feeds")
        color: Theme.textMuted
        font.pixelSize: Theme.fsSm
        wrapMode: Text.Wrap
    }
    Repeater {
        model: AppController.calendarSubscriptions
        delegate: Option {
            id: feed
            required property var modelData
            text: modelData.name + " · " + modelData.kind
                  + (AppController.calendarSubscriptions.filter(s => s.name === feed.modelData.name).length > 1
                     ? " · " + modelData.id : "")
                  + (modelData.lastSync ? " · " + I18n.fmtDateTime(new Date(modelData.lastSync), "dayMonthYear") : "")
            checked: root.feedIds.includes(modelData.id)
            onToggled: {
                root.feedIds = checked ? root.feedIds.concat([modelData.id]) : root.feedIds.filter(id => id !== feed.modelData.id);
                root.changed();
            }
        }
    }
    CalendarCoverage {
        id: coverage
        active: root.visible && root.feedIds.length > 0 && limitDates.checked
        sources: AppController.calendarSubscriptions.filter(s => root.feedIds.includes(s.id))
        fromDay: root.fromDay
        lastDay: root.lastDay
    }
    Text {
        Layout.fillWidth: true
        visible: !!coverage.notice
        textFormat: Text.PlainText
        text: coverage.notice ? coverage.notice.text : ""
        color: Theme.warning
        font.pixelSize: Theme.fsSm
        wrapMode: Text.Wrap
    }
    Option {
        id: details
        objectName: "calendar-export-details"
        text: I18n.t("ics.review.details")
        onToggled: root.changed()
    }
}
