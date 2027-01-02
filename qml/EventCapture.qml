pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "EventRule.js" as EventRule
import "Reschedule.js" as Resched

// A new meeting from one line (X-Dlg-Event, DG-120): "Ретро спринта пт 16:00
// на 1 ч каждые 2 недели". The same reading as the quick input; what it
// understood shows as chips under the line. Enter saves, Ctrl+Enter also
// opens the event for details. Closing keeps a local draft, never an event.
//
// Ctrl Alt E opens it on the next free hour; a click or a drag on the
// calendar opens it on that slot, which the line can still override.
Popup {
    PopupArrival { popup: root }
    id: root
    objectName: "event-capture"
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    padding: 0
    width: Theme.popupWidth(Theme.px(554), Overlay.overlay)
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    readonly property bool _compact: width < Theme.px(440) || (!!Overlay.overlay && Overlay.overlay.height < Theme.px(490))
    anchors.centerIn: Overlay.overlay
    Overlay.modal: ModalScrim {}

    signal created(string id, bool openDetails)

    // The slot it was opened on: { date, start, end } (hours).
    property var slot: ({ date: new Date(), start: 9, end: 10 })
    readonly property string _draftKey: "capture/new-event"
    property string _owner: ""
    property bool _restored: false
    property string _error: ""
    function _keepDraft() {
        draftTimer.stop();
        if (!root._owner) return;
        // Store a calendar date, not an instant that changes day on a trip.
        AppController.saveCaptureDraft(root._owner, {
            text: input.text, date: Qt.formatDate(root.slot.date, "yyyy-MM-dd"),
            start: root.slot.start, end: root.slot.end
        }, root._draftKey);
    }
    Timer { id: draftTimer; interval: 500; onTriggered: root._keepDraft() }
    onAboutToHide: {
        const picker = datePickerHost.item as DatePickerPopup;
        if (picker && picker.visible) picker.close();
        datePickerHost.active = false;
        root._keepDraft();
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            if (root.visible && root._owner && root._owner !== AppController.activeProfileId) root.close();
        }
        function onFlushEditorsRequested() { if (root.visible) root._keepDraft(); }
        function onCalendarTimeZoneChanged() { if (root.visible) { root._reparse(); root._refreshPlan(); } }
    }
    // Set, not bound: the tint re-formats the text document, which re-ran a
    // binding on input.text — 44 "Binding loop detected" per few lines,
    // shown verbatim in Report a problem (EYE-25). Quick capture does the same.
    property var parsed: root.read("")
    // The recognised words as offsets into the line, for the tint.
    property var marks: []
    // The line the marks were read from. The tint's re-format fires
    // textChanged again with the same text; reading it again handed the
    // highlighter a new array while it was still taking the last one — a
    // "Binding loop" on spans at every keystroke (b-23).
    property string _readText: ""
    function _reparse() {
        root._readText = input.text;
        root.parsed = root.read(input.text);
        root.marks = root.markWords(input.text, root.parsed.words);
    }
    onSlotChanged: root._reparse()

    function openAt(draft) {
        if (root.visible) { input.forceActiveFocus(); return; }
        root._owner = AppController.activeProfileId;
        root._error = "";
        const saved = AppController.captureDraftFor(root._owner, root._draftKey);
        root._restored = !!saved.text;
        // A click on a day or a dragged slot explicitly chooses a new time.
        // Reopening via the general command resumes on the original date,
        // including the reference day for expressions such as "tomorrow".
        let d = draft || {};
        if (root._restored && !draft) {
            const date = Date.fromLocaleDateString(Qt.locale("C"), String(saved.date || ""), "yyyy-MM-dd");
            if (root._valid(date) && saved.start >= 0 && saved.start < 24 && saved.end > saved.start)
                d = { date: date, start: saved.start, end: saved.end };
        }
        const day = d.date && d.date.getFullYear ? d.date : AppController.selectedDate;
        let start = d.start !== undefined ? Number(d.start) : AppController.nextFreeSlot(day, 1);
        // Late in the evening the free-slot search falls back to 23:00, a
        // slot already begun (IDIOT-CAL-8): from now, rounded up, instead;
        // the end may run into the next day.
        const now = new Date();
        if (d.start === undefined && day.toDateString() === now.toDateString()) {
            const step = Math.max(1, Theme.snapMinutes) / 60;
            start = Math.min(24 - step, Math.max(start, Math.ceil((now.getHours() + now.getMinutes() / 60) / step) * step));
        }
        const end = d.end !== undefined && Number(d.end) > start ? Number(d.end) : start + 1;
        root.slot = { date: day, start: start, end: end };
        input.text = saved.text || "";
        input.cursorPosition = input.length;
        root.open();
        input.forceActiveFocus();
    }

    function _valid(d) { return !!d && !!d.getTime && !isNaN(d.getTime()); }
    function _hours(d) { return d.getHours() + d.getMinutes() / 60; }
    // The line → { title, date, start, end, rule }.
    function read(raw) {
        const x = EventRule.extract(raw);
        // Read against the slot's day: a bare "14:00" stays on it.
        const sd = root.slot.date;
        const ref = new Date(sd.getFullYear(), sd.getMonth(), sd.getDate(), 0, 0, 1);
        const p = String(x.text).length > 0 ? AppController.captureParse(x.text, ref, []) : ({});
        const out = {
            title: x.text,
            date: root.slot.date,
            start: root.slot.start,
            end: root.slot.end,
            rule: x.rule || EventRule.fromChrono(p.recurrence),
            // "15:00 EST", "по Москве": the meeting is kept there (A6-7).
            tz: "",
            fromLine: false,
            timeWords: "",
            words: [x.ruleText, x.lengthText]
        };
        if (root._valid(p.when)) {
            out.date = new Date(p.when.getFullYear(), p.when.getMonth(), p.when.getDate());
            out.fromLine = true;
            if (p.whenHasTime) {
                const len = root.slot.end - root.slot.start;
                out.tz = String(p.whenTz || "");
                out.start = root._hours(p.when);
                out.end = out.start + len;
                if (root._valid(p.whenEnd)) {
                    // An end at or before the start is the next morning
                    // (IDIOT-CAL-11): "22:00-01:00" lost its end for an hour.
                    let e = root._hours(p.whenEnd);
                    const nextDay = p.whenEnd.getDate() !== p.when.getDate() || e <= out.start;
                    if (nextDay && e > 0) e += 24;
                    else if (e === 0) e = 24;
                    out.end = e;
                }
            }
        }
        // "каждую среду" with no day of its own starts on the first Wednesday,
        // not on the slot's day, which is no Wednesday (EYE-24).
        if (!out.fromLine && out.rule) out.date = EventRule.firstOn(out.rule, out.date);
        if (x.minutes > 0) out.end = out.start + x.minutes / 60;
        // "напомни в 14:30" (APP-319): the event keeps it as minutes before
        // its start, as the editor's "At a time…" does; after the start it is
        // left out.
        out.remindLead = -1;
        if (root._valid(p.remind)) {
            const st = new Date(out.date.getFullYear(), out.date.getMonth(), out.date.getDate(),
                                Math.floor(out.start), Math.round((out.start % 1) * 60));
            const lead = Math.round((st.getTime() - p.remind.getTime()) / 60000);
            if (lead >= 0) out.remindLead = lead;
        }
        // captureParse also extracts task keys, priorities, mentions and
        // labels. A standalone meeting has no such fields. Retain the original
        // words and remove only the time or reminder the meeting will store.
        let cursor = 0, title = "";
        for (const span of p.spans || []) {
            if (!(span.kind === "when" && out.fromLine || span.kind === "remind" && out.remindLead >= 0)) continue;
            const word = String(span.text || "");
            if (!word) continue;
            const at = root._wordAt(x.text, word, cursor);
            if (at < 0) continue;
            title += x.text.slice(cursor, at) + " ";
            cursor = at + word.length;
            out.words.push(word);
            if (span.kind === "when") out.timeWords = word;
        }
        if (cursor > 0) {
            title = (title + x.text.slice(cursor)).replace(/\s+/g, " ").trim();
            out.title = title.replace(/\s+[-—–,]$|^[-—–,]\s+/g, "").trim() || x.text;
        }
        // Past midnight the meeting ends on the next day, as the editor stores
        // it, instead of being cut at 24:00 (IDIOT-CAL-11).
        if (out.end > 24) {
            out.end = Math.min(out.end - 24, out.start);
            out.endDate = new Date(out.date.getFullYear(), out.date.getMonth(), out.date.getDate() + 1);
        }
        return out;
    }
    function _wordAt(text, word, start) {
        if (!word) return -1;
        let at = text.indexOf(word, start || 0);
        while (at > 0 && /[#@+]/.test(text[at - 1])) at = text.indexOf(word, at + word.length);
        return at;
    }
    function _editWords(words) {
        if (input.inputMethodComposing || !root.opened) return;
        const at = root._wordAt(input.text, words);
        input.forceActiveFocus(Qt.TabFocusReason);
        if (at >= 0) input.select(at, at + words.length);
    }
    function _editWhen() {
        if (!root.opened || input.inputMethodComposing) return;
        const r = root.parsed;
        if (r.fromLine) { root._editWords(r.timeWords); return; }
        datePickerHost.active = true;
        const picker = datePickerHost.item as DatePickerPopup;
        picker.openAt(new Date(r.date.getFullYear(), r.date.getMonth(), r.date.getDate(), 0, Math.round(r.start * 60)), null, true);
    }
    Loader {
        id: datePickerHost
        active: false
        visible: false
        sourceComponent: DatePickerPopup {
            objectName: "event-capture-picker"
            parent: input.Overlay.overlay
            anchors.centerIn: parent
            allowTyping: true
            withTimes: true
            requireTime: true
            onPickedAt: (value, timed) => {
                if (!timed || !root.opened || root._owner !== AppController.activeProfileId || root.parsed.fromLine) return;
                const start = root._hours(value);
                root.slot = {date: Resched.dayOf(value), start: start, end: start + root.slot.end - root.slot.start};
                root._error = "";
                if (input.text.trim()) draftTimer.restart();
            }
            onClosed: if (root.opened) input.forceActiveFocus(Qt.TabFocusReason)
        }
    }
    function markWords(raw, ws0) {
        const low = String(raw || "").toLowerCase();
        const out = [];
        const ws = ws0 || [];
        for (let i = 0; i < ws.length; i++) {
            const w = String(ws[i] || "").toLowerCase();
            if (w.length === 0) continue;
            const at = root._wordAt(low, w);
            if (at >= 0) out.push({ start: at, end: at + w.length, kind: i === 0 ? "repeat" : (i === 1 ? "length" : "when") });
        }
        return out;
    }
    // Share the planner's slices with scheduling. Recompute just once per
    // calendar day, including the next day's slice for an overnight meeting.
    property int _revision: 0
    readonly property real _planDay: root.visible && root._valid(root.parsed.date)
        ? Resched.dayOf(root.parsed.date).getTime() : NaN
    readonly property real _endDay: root.visible && root._valid(root.parsed.endDate)
        ? Resched.dayOf(root.parsed.endDate).getTime() : NaN
    function _refreshPlan() { if (root.visible) ++root._revision; }
    component BusyWatch: Connections {
        enabled: root.visible
        function onDataChanged() { Qt.callLater(root._refreshPlan); }
        function onModelReset() { Qt.callLater(root._refreshPlan); }
        function onRowsInserted() { Qt.callLater(root._refreshPlan); }
        function onRowsRemoved() { Qt.callLater(root._refreshPlan); }
    }
    BusyWatch { target: AppController.events }
    BusyWatch { target: AppController.tasks }
    readonly property var _occupied: {
        root._revision;
        return isNaN(root._planDay) ? [] : Resched.busyBlocks(AppController, new Date(root._planDay), []);
    }
    readonly property var _nextOccupied: {
        root._revision;
        return isNaN(root._endDay) ? [] : Resched.busyBlocks(AppController, new Date(root._endDay), []);
    }
    readonly property string _clash: {
        if (!root.visible) return "";
        const r = root.parsed;
        const first = Resched.firstConflict(root._occupied, r.start, r.endDate ? 24 : r.end);
        const overlap = first || (r.endDate && Resched.firstConflict(root._nextOccupied, 0, r.end));
        return overlap ? String(overlap.title || I18n.t("datePicker.busy")) : "";
    }
    function whenText(r) {
        const local = I18n.fmtDate(r.date, "weekdayDay") + " · " + AppController.eventHourLabel(r.start)
               + "–" + (r.endDate ? I18n.fmtDate(r.endDate, "weekdayDay") + " · " : "") + AppController.eventHourLabel(r.end);
        // The hour where it was said, beside the local one (A6-4).
        if (!r.tz || AppController.isLocalZone(r.tz)) return local;
        return local + " · " + Theme.fmtHour(AppController.zoneHour(r.date, r.start, r.tz)) + " " + AppController.zoneName(r.tz);
    }

    function submit(openDetails) {
        if (!root.visible || !root._owner || root._owner !== AppController.activeProfileId || input.inputMethodComposing) return;
        const r = root.parsed;
        if (r.title.length === 0) return;
        if (root._restored) {
            const end = r.endDate || r.date;
            const until = new Date(end.getFullYear(), end.getMonth(), end.getDate(), 0, Math.round(r.end * 60));
            if (until.getTime() <= Date.now()) {
                root._error = I18n.t("event.capture.expired");
                input.forceActiveFocus();
                return;
            }
        }
        const d = AppController.newEventDraft(r.start, r.date);
        d.title = r.title;
        d.type = "none";
        d.start = r.start;
        d.end = r.end;
        d.date = r.date;
        d.endDate = r.endDate || r.date;
        d.rrule = r.rule;
        d.tz = r.tz || "";
        if (r.remindLead >= 0) d.reminderMinutes = r.remindLead;
        AppController.saveEvent(d);
        if (!AppController.eventById(d.id).id) {
            root._error = I18n.t("event.capture.failed");
            return;
        }
        draftTimer.stop();
        AppController.saveCaptureDraft(root._owner, {}, root._draftKey);
        root._owner = "";
        root.close();
        root.created(d.id, !!openDetails);
    }

    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: 0
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Theme.spXl
            Layout.rightMargin: Theme.spLg
            Layout.topMargin: Theme.spMd
            spacing: Theme.spMd
            Icon { name: "calendar"; size: Theme.fsLg; color: Theme.accentStrong }
            Text {
                Layout.fillWidth: true
                text: I18n.t("event.capture.heading")
                font.pixelSize: Theme.fsMd
                font.weight: Theme.fwHeading
                color: Theme.text
                elide: Text.ElideRight
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }
            Text {
                visible: root._owner.length > 0 && AppController.profiles.length > 1
                Layout.maximumWidth: root.width * .42
                textFormat: Text.PlainText
                text: visible ? AppController.profileById(root._owner).name || root._owner : ""
                elide: Text.ElideRight
                color: Theme.textMuted
                font.pixelSize: Theme.fsSm
                Accessible.name: I18n.t("capture.inProfile").arg(text)
            }
            IconButton {
                objectName: "event-capture-close"
                glyph: "×"
                label: I18n.t("common.close")
                onActivated: root.close()
            }
        }
        // A one-line text area, not a field: only a text document can colour
        // the words it understood (R3-064, X-Dlg-Event).
        ScrollView {
            Layout.fillWidth: true
            Layout.topMargin: Theme.spSm
            Layout.leftMargin: Theme.spXl; Layout.rightMargin: Theme.spXl
            Layout.preferredHeight: Math.min(input.implicitHeight, Theme.rowH * (root._compact ? 2 : 3))
            clip: true
            TextArea {
                id: input
                Keys.onPressed: (event) => {
                    if (input.inputMethodComposing) return;
                    if (DesktopKeys.atEdge(input, event)) return;
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        event.accepted = true;
                        if (!event.isAutoRepeat) root.submit(event.modifiers & Qt.ControlModifier);
                    }
                }
                objectName: "event-capture-input"
                leftPadding: 0; rightPadding: 0
                topPadding: Theme.spSm; bottomPadding: Theme.spMd
                placeholderText: I18n.t("event.capture.ph")
                color: Theme.text
                placeholderTextColor: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsLg
                font.weight: Theme.fwBody
                wrapMode: TextEdit.Wrap
                textFormat: TextEdit.PlainText
                selectByMouse: true
                Accessible.name: I18n.t("event.capture.ph")
                background: Rectangle {
                    anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                    height: 1
                    color: Theme.borderStrong
                }
                ContextMenu.menu: TextEditMenu { editor: input }
                // A paste keeps to one line.
                onTextChanged: {
                    if (input.text.indexOf("\n") >= 0) { input.text = input.text.replace(/\n+/g, " "); return; }
                    if (input.text === root._readText) return;
                    root._reparse();
                    root._error = "";
                    if (root.visible) {
                        if (!input.text.trim()) root._restored = false;
                        draftTimer.restart();
                    }
                }
                SpanHighlighter {
                    target: input.textDocument
                    spans: root.marks
                    colors: ({ when: Theme.info, repeat: Theme.info, length: Theme.info })
                }
            }
        }
        Text {
            objectName: "event-capture-feedback"
            visible: root._restored || !!root._error
            Layout.fillWidth: true
            Layout.leftMargin: Theme.spLg; Layout.rightMargin: Theme.spLg
            Layout.topMargin: Theme.spSm
            text: root._error || I18n.t("capture.draftResumed")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: root._error ? Theme.warning : Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        Flow {
            id: facts
            Layout.fillWidth: true
            Layout.margins: Theme.spLg
            Layout.topMargin: Theme.spMd
            spacing: Theme.spSm
            component Chip: Rectangle {
                id: chip
                property string label: ""
                property string value: ""
                property string action: ""
                property string iconName: "pen"
                signal activated()
                implicitWidth: Math.min(facts.width, chipRow.implicitWidth + 2 * Theme.spMd)
                implicitHeight: Math.max(Theme.chipH, chipRow.implicitHeight + 2 * Theme.spXs)
                radius: Theme.radiusMd
                color: chipHit.hovered || chipHit.keyboardFocused ? Theme.workFill : Theme.panel2
                border.width: 1
                border.color: chipHit.hovered || chipHit.keyboardFocused ? Theme.workEdge : Theme.border
                RowLayout {
                    id: chipRow
                    anchors.centerIn: parent
                    width: Math.max(0, chip.width - 2 * Theme.spMd)
                    spacing: Theme.spSm
                    Text { text: chip.label; color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm }
                    Text {
                        Layout.fillWidth: true
                        text: chip.value
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        font.weight: Theme.fwTitle
                    }
                    Icon {
                        visible: !!chip.action
                        name: chip.iconName
                        size: Theme.fsSm
                        color: chipHit.hovered ? Theme.accentStrong : Theme.textMuted
                    }
                }
                ClickArea {
                    id: chipHit
                    enabled: !!chip.action && !input.inputMethodComposing
                    label: chip.label + " · " + chip.value
                    Accessible.description: chip.action
                    tip: chip.action
                    onActivated: chip.activated()
                }
            }
            Chip {
                objectName: "event-capture-when"
                label: I18n.t("event.capture.when")
                value: root.whenText(root.parsed)
                iconName: root.parsed.fromLine ? "pen" : "chevron-down"
                action: I18n.t(root.parsed.fromLine ? "event.capture.editTiming" : "event.capture.pickTime")
                onActivated: root._editWhen()
            }
            Text {
                objectName: "event-capture-clash"
                visible: root._clash.length > 0
                width: Math.min(facts.width, implicitWidth)
                height: Math.max(Theme.chipH, implicitHeight)
                maximumLineCount: 2
                wrapMode: Text.Wrap
                elide: Text.ElideRight
                verticalAlignment: Text.AlignVCenter
                textFormat: Text.PlainText
                text: I18n.t("schedule.clash").arg(root._clash)
                color: Style.urgency ? Theme.warning : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
            Chip {
                objectName: "event-capture-repeat"
                visible: root.parsed.rule.length > 0
                label: I18n.t("event.capture.repeat")
                value: EventRule.describe(root.parsed.rule, root.parsed.date, I18n)
                action: I18n.t("event.capture.editRepeat")
                onActivated: root._editWords(root.parsed.words[0] || root.parsed.timeWords)
            }
        }
        GridLayout {
            id: actions
            Layout.fillWidth: true
            Layout.leftMargin: Theme.spLg
            Layout.rightMargin: Theme.spLg
            Layout.bottomMargin: Theme.spLg
            readonly property bool singleRow: width >= hint.implicitWidth + edit.implicitWidth + save.implicitWidth + 2 * Theme.spMd
            columns: singleRow ? 2 : 1
            columnSpacing: Theme.spMd
            rowSpacing: Theme.spSm
            Text {
                id: hint
                objectName: "event-capture-keys-hint"
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t("event.capture.hints")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }
            Flow {
                Layout.fillWidth: !actions.singleRow
                layoutDirection: Qt.RightToLeft
                spacing: Theme.spSm
                PillButton {
                    id: save
                    objectName: "event-capture-save"
                    text: I18n.t("event.capture.create")
                    keyHint: AppController.keyText("Enter")
                    enabled: root.parsed.title.length > 0
                    primary: true
                    onClicked: root.submit(false)
                }
                PillButton {
                    id: edit
                    objectName: "event-capture-edit"
                    text: I18n.t("event.capture.createOpen")
                    keyHint: AppController.keyText("Ctrl+Enter")
                    enabled: root.parsed.title.length > 0
                    onClicked: root.submit(true)
                }
            }
        }
    }
}
