pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "TaskDates.js" as TaskDates
import TodoCpp

// A reminder to self said in a capture line (dogfood 2026-10-22): "напомни
// мне позвонить в банк завтра в 15:00". Shared by quick capture and the
// Ctrl N editor: under the field it says what Enter will make — a bell,
// "Напоминание · when" and the title in quotes — and, with no time said,
// offers the times: Enter takes the first (in an hour, or the next working
// day's start when the hour would end after work), ↓ steps into the row
// where 1 2 3 and the arrows pick. Digits typed in the line stay text: the
// row takes them only after ↓. Changing type is an explicit choice.
//
// The owner keeps the focus in its field and hands its keys here first
// (handleKey); `submitRequested` asks it to create, with choiceKey() picked.
ColumnLayout {
    id: rc
    objectName: "reminder-capture"
    spacing: Theme.spSm

    // The line as typed, and the chip words taken back with ×.
    property string text: ""
    property var rejected: []
    // A user choice, also restored from a profile-scoped draft.
    property date reference: new Date()
    property string readText: ""
    property bool reviewTime: false
    property bool forContact: false
    property bool dismissed: false
    // ↓ moved into the choice row: digits, arrows and Enter pick there.
    property bool choosing: false
    property int choiceIndex: 0
    property var info: ({ found: false })

    readonly property bool active: !!rc.info.found && !rc.dismissed
    readonly property bool asking: rc.active && !rc.info.timed
    readonly property var options: rc.info.options || []
    readonly property string title: String(rc.info.title || "")

    signal submitRequested()

    visible: !!rc.info.found

    onTextChanged: readTimer.restart()
    onRejectedChanged: rc.refresh()
    Timer { id: readTimer; interval: 80; repeat: false; onTriggered: rc.refresh() }

    // A relative preview can move by a minute while typing. A day change,
    // waking from sleep or a different start of work needs another look.
    function differentMoment(a: var, b: var): bool {
        if (rc._valid(a) !== rc._valid(b)) return true;
        return rc._valid(a) && (!rc._sameDay(a, b) || Math.abs(a - b) >= 120000);
    }
    function previewAt() {
        if (!rc.active || rc.info.timed) return rc.info.at;
        const o = rc.options[rc.choosing ? rc.choiceIndex : 0];
        return o ? o.at : null;
    }
    // Reads the line now (a submit must not act on what it read 80 ms ago).
    function refresh(now) {
        readTimer.stop();
        const was = rc.choiceKey();
        const previousAt = rc.previewAt();
        const past = !!rc.info.past;
        const pending = rc.reviewTime;
        const activeBefore = rc.active;
        const sameText = rc.readText === rc.text;
        rc.reference = now || new Date();
        rc.readText = rc.text;
        rc.info = AppController.reminderCapture(rc.text, rc.reference, rc.rejected);
        if (!sameText) rc.reviewTime = false;
        else if (activeBefore && rc.active) {
            if (rc.choosing && was && rc.asking) rc.restoreChoice(was);
            rc.reviewTime = pending || rc.choiceKey() !== was || past !== !!rc.info.past
                                    || rc.differentMoment(previousAt, rc.previewAt());
        }
        if (!rc.info.found) {
            rc.dismissed = false;
            rc.choosing = false;
        }
        if (!rc.asking) rc.choosing = false;
        rc.choiceIndex = Math.max(0, Math.min(rc.choiceIndex, rc.options.length - 1));
    }
    function restoreChoice(key) {
        if (!key || !rc.asking) return;
        const i = rc.options.findIndex(o => o.key === key);
        rc.reviewTime = i < 0;
        rc.choosing = i >= 0;
        rc.choiceIndex = Math.max(0, i);
    }
    function confirmPreview() {
        if (rc.info.expired) return false;
        if (!rc.reviewTime) return true;
        rc.reviewTime = false;
        return false;
    }
    function reset() {
        rc.readText = "";
        rc.reviewTime = false;
        rc.dismissed = false;
        rc.choosing = false;
        rc.choiceIndex = 0;
        rc.info = ({ found: false });
    }
    // The option Enter takes: the one under the cursor in the row, else the
    // first (the default).
    function choiceKey() {
        if (!rc.asking || rc.options.length === 0) return "";
        return rc.options[rc.choosing ? rc.choiceIndex : 0].key;
    }
    // The task to save: the line without the phrase, flagged as a reminder.
    function draft() {
        return AppController.reminderDraft(rc.text, rc.reference, rc.choiceKey(), rc.rejected);
    }
    function pick(i) {
        if (i < 0 || i >= rc.options.length) return;
        rc.choosing = true;
        rc.choiceIndex = i;
        rc.reviewTime = false;
        rc.submitRequested();
    }

    // The field's keys, before its own handling; true when taken.
    function handleKey(e) {
        if (!rc.active) return false;
        const mods = e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.ShiftModifier | Qt.MetaModifier);
        if (rc.choosing) {
            if (mods === 0 && rc.options.length && (e.key === Qt.Key_Left || e.key === Qt.Key_Right)) {
                const n = rc.options.length;
                rc.choiceIndex = (rc.choiceIndex + (e.key === Qt.Key_Right ? 1 : n - 1)) % n;
                e.accepted = true;
                return true;
            }
            // Esc mid-choice goes back to the line; the next one closes.
            if (e.key === Qt.Key_Escape || (e.key === Qt.Key_Up && mods === 0)) {
                rc.choosing = false;
                e.accepted = true;
                return true;
            }
            if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && mods === 0) {
                e.accepted = true;
                if (!e.isAutoRepeat) rc.submitRequested();
                return true;
            }
            if (mods === 0 && e.key >= Qt.Key_1 && e.key <= Qt.Key_9 && e.key - Qt.Key_0 < rc.options.length) {
                e.accepted = true;
                if (!e.isAutoRepeat) rc.pick(e.key - Qt.Key_0);
                return true;
            }
            // Anything else is typing: back to the line, the key goes on.
            rc.choosing = false;
            return false;
        }
        if (e.key === Qt.Key_Down && mods === 0 && rc.asking && rc.options.length) {
            rc.choosing = true;
            rc.choiceIndex = 0;
            e.accepted = true;
            return true;
        }
        return false;
    }

    // ── words ──
    function _valid(d: var): bool { return !!(d && d.getTime && !isNaN(d.getTime())); }
    function _sameDay(a: date, b: date): bool {
        return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
    }
    // "завтра, 23 окт · 15:00", "15:00" today.
    function whenText(d) {
        if (!rc._valid(d)) return "";
        const now = new Date();
        const tomorrow = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
        if (rc._sameDay(d, now)) return I18n.fmtTime(d);
        const day = rc._sameDay(d, tomorrow) ? I18n.t("quick.day.tomorrow") + ", " + I18n.fmtDate(d, "dayMonth")
                                             : I18n.fmtDate(d, "weekdayDay");
        return day + " · " + I18n.fmtTime(d);
    }
    // "Через час · 14:40", "Завтра · 09:00", "пн, 26 окт · 09:00".
    function optionText(o) {
        if (!o) return "";
        if (o.key === "none") return I18n.t("self.opt.none");
        const at = I18n.fmtTime(o.at);
        if (o.key === "nextDay") {
            const now = new Date();
            const tomorrow = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
            // Before the start of work (the night) the next start is today's.
            const name = rc._sameDay(o.at, now) ? I18n.t("common.today")
                       : rc._sameDay(o.at, tomorrow) ? I18n.t("self.opt.nextDay") : I18n.fmtDate(o.at, "weekdayDay");
            return name + " · " + at;
        }
        return I18n.t("self.opt." + o.key) + " · " + at;
    }
    // What the toast says it made.
    function summaryText(d) {
        const timing = rc._valid(d.remindAt) ? I18n.t("self.done").arg(rc.whenText(d.remindAt)) : I18n.t("self.done.noTime");
        return d.recurrence ? timing + " · " + I18n.t("self.onDone").arg(TaskDates.recurrenceText(d.recurrence)) : timing;
    }

    // Show the actual result before the alternative. Keep a full-width
    // summary under the time on narrow columns and at larger UI scales.
    Item {
        id: reading
        objectName: "reminder-preview"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        readonly property real natural: bell.width + chipRow.spacing + Math.ceil(timeMetrics.advanceWidth) + 2 * Theme.spMd
        readonly property bool wrapSummary: width < Theme.px(450) || natural + kindAction.width + Theme.px(145) > width
        readonly property bool wrapButton: rc.active && width - kindAction.width - Theme.spMd < Theme.px(148)
        readonly property real rowHeight: Math.max(rc.active ? chip.height : 0, wrapButton ? 0 : kindAction.height,
            !wrapSummary && rc.active ? subject.height : 0)
        implicitHeight: rowHeight + (wrapSummary && rc.active ? subject.height + Theme.spSm : 0)
            + (wrapButton ? kindAction.height + Theme.spSm : 0)
        TextMetrics { id: timeMetrics; text: timing.text; font: timing.font }
        Rectangle {
            id: chip
            objectName: "reminder-chip"
            visible: rc.active
            width: Math.min(reading.natural, Math.max(0, reading.width - (reading.wrapButton ? 0 : kindAction.width + Theme.spMd)))
            y: Math.round((reading.rowHeight - height) / 2)
            implicitHeight: Math.max(Theme.chipH, chipRow.implicitHeight + 2 * Theme.spXs)
            radius: Theme.radiusMd
            color: Theme.accentSoft
            Row {
                id: chipRow
                anchors.centerIn: parent
                spacing: Theme.spSm
                Icon { id: bell; name: "bell"; size: Theme.iconSize - 3; color: Theme.accentStrong; anchors.verticalCenter: parent.verticalCenter }
                Text {
                    id: timing
                    objectName: "reminder-chip-text"
                    width: Math.max(1, chipRow.parent.width - bell.width - chipRow.spacing - 2 * Theme.spMd)
                    wrapMode: Text.Wrap
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: I18n.t(rc.forContact ? "capture.row.contact" : "self.chip") + (rc.info.timed ? " · " + rc.whenText(rc.info.at)
                                                              + (rc.info.past ? " · " + I18n.t("capture.past") : "") : "")
                    color: Theme.accentStrong
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    font.features: Theme.tabularNums
                }
            }
        }
        Text {
            id: subject
            objectName: "reminder-title"
            visible: rc.active
            x: reading.wrapSummary ? 0 : chip.width + Theme.spMd
            y: reading.wrapSummary ? reading.rowHeight + Theme.spSm : Math.round((reading.rowHeight - height) / 2)
            width: reading.wrapSummary ? reading.width : Math.max(0, reading.width - x - kindAction.width - Theme.spMd)
            text: rc.title.length > 0 ? I18n.t("quick.quote").arg(rc.title) : I18n.t("self.empty")
            textFormat: Text.PlainText
            color: rc.title.length ? Theme.textMuted : Theme.text
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        PillButton {
            id: kindAction
            objectName: "reminder-type"
            x: reading.wrapButton || !rc.active ? 0 : Math.max(0, reading.width - width)
            y: reading.wrapButton ? subject.y + subject.height + Theme.spSm : Math.round((reading.rowHeight - height) / 2)
            small: true
            text: I18n.t(rc.active ? "self.asTask" : "self.asReminder")
            onClicked: {
                rc.choosing = false;
                rc.dismissed = !rc.dismissed;
            }
        }
    }

    Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        visible: rc.active && !!rc.info.recurrence
        text: visible ? I18n.t("self.onDone").arg(TaskDates.recurrenceText(rc.info.recurrence)) : ""
        wrapMode: Text.WordWrap
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }

    Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        visible: rc.active && !!rc.info.expired
        text: I18n.t("self.expired")
        wrapMode: Text.WordWrap
        color: Theme.accentStrong
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }

    // ── no time said: the choices ──
    Text {
        visible: rc.asking
        textFormat: Text.PlainText
        text: I18n.t("self.ask")
        color: Theme.text
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }
    Flow {
        objectName: "reminder-options"
        visible: rc.asking
        Layout.fillWidth: true
        spacing: Theme.spSm
        Repeater {
            model: rc.asking ? rc.options : []
            delegate: PillButton {
                id: opt
                required property var modelData
                required property int index
                objectName: "reminder-opt-" + opt.modelData.key
                small: true
                // The one Enter takes: the default, or the one ← → reached.
                selected: opt.index === (rc.choosing ? rc.choiceIndex : 0)
                text: rc.optionText(opt.modelData)
                keyHint: rc.choosing && opt.index > 0 ? String(opt.index) : opt.selected ? "↵" : ""
                onClicked: rc.pick(opt.index)
            }
        }
    }

    // The keys, said where they work.
    Text {
        objectName: "reminder-keys"
        visible: rc.active && (rc.choosing || rc.asking)
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: rc.choosing ? I18n.t("self.hint.picking")
                          : I18n.t("self.hint.pick")
        color: Theme.textDim
        wrapMode: Text.Wrap
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
    }
}
