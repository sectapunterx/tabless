pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import TodoCpp

// Browse the same expanded month as the calendar. A palette hit on a
// series opens this chooser restricted to that series. A hit on an
// exception opens just the exception, even if it moved to another month.
Popup {
    id: root
    objectName: "calendar-meetings"
    parent: Overlay.overlay
    anchors.centerIn: Overlay.overlay
    modal: true
    focus: true
    padding: Theme.inset
    margins: Theme.spSm
    width: Theme.popupWidth(Theme.px(590), Overlay.overlay)
    height: Theme.popupHeight(Theme.px(500), Overlay.overlay)
    background: ModalSurface {}
    Overlay.modal: ModalScrim {}
    PopupArrival { popup: root }

    signal chosen(var item, bool preferWeek)
    property date anchorDay: AppController.selectedDate
    property string seriesId: ""
    property string seriesTitle: ""
    property var records: []
    Connections {
        target: AppController
        function onActiveProfileChanged() { if (root.visible) root.close(); }
        function onCalendarTimeZoneChanged() { if (root.visible) root._load(); }
    }
    readonly property var matches: {
        const words = query.text.trim().toLowerCase().split(/\s+/).filter(Boolean);
        if (!words.length) return root.records;
        return root.records.filter(row => words.every(w => row.search.includes(w)));
    }
    readonly property date firstDay: new Date(anchorDay.getFullYear(), anchorDay.getMonth(), 1)
    readonly property date lastDay: new Date(anchorDay.getFullYear(), anchorDay.getMonth() + 1, 0)
    CalendarCoverage {
        id: coverage
        active: root.visible
        fromDay: root.firstDay
        lastDay: root.lastDay
    }

    function begin() {
        root.seriesId = "";
        root.seriesTitle = "";
        query.clear();
        root.anchorDay = AppController.selectedDate;
        root._load();
        root.open();
    }
    function openEntry(eventId) {
        const entry = AppController.eventById(eventId);
        if (!entry.id) { root._changed(); return; }
        if (!entry.rrule) {
            const item = AppController.resolveEventOccurrence(entry.id, entry.originalDate || entry.date);
            if (!item.id) { root._changed(); return; }
            root.chosen(item, true);
            return;
        }
        root.seriesId = eventId;
        root.seriesTitle = entry.title;
        query.clear();
        root.anchorDay = entry.date > AppController.selectedDate ? entry.date : AppController.selectedDate;
        root._load();
        if (!root.records.length) {
            root.anchorDay = entry.date;
            root._load();
        }
        root.open();
    }
    function _changed() {
        AppController.showToast(I18n.t("calendar.resultChanged"));
        if (root.visible) root._load();
    }
    function _load() {
        const rows = AppController.eventOccurrences(root.firstDay, root.lastDay);
        const data = [];
        const profiles = {}, sources = new Map(), repeated = new Set(), labels = new Set();
        for (const p of AppController.profiles) profiles[p.id] = p.name;
        for (const entry of [...AppController.profiles, ...AppController.calendarSubscriptions]) {
            if (labels.has(entry.name)) repeated.add(entry.name);
            labels.add(entry.name);
        }
        for (const o of rows) {
            if (root.seriesId && o.masterId !== root.seriesId) continue;
            if (!sources.has(o.id)) sources.set(o.id, AppController.subscriptionNameOf(o.id));
            const feed = sources.get(o.id);
            const label = feed || profiles[o.profileId] || I18n.t("calendar.shared");
            const sub = feed && repeated.has(label)
                ? AppController.calendarSubscriptions.find(s => o.id.startsWith("sub:" + s.id + ":")) : null;
            const qualifier = sub ? sub.user || sub.id : o.profileId;
            const source = repeated.has(label) && qualifier ? label + " · " + qualifier : label;
            const iso = Qt.formatDate(o.date, "yyyy-MM-dd");
            const last = o.endDate && o.endDate > o.date ? I18n.fmtDate(o.endDate, "weekdayDay") : "";
            const clock = o.allDay ? I18n.t("event.allDay") + (last ? " → " + last : "")
                : Theme.fmtHour(o.start) + "–" + (last ? last + " " : "") + Theme.fmtHour(o.end);
            const zone = o.srcTz ? Theme.fmtHour(o.srcStart) + " " + o.srcTz : "";
            const date = I18n.fmtDate(o.date, "weekdayDay");
            const subtitle = [date, clock, source, zone, o.location, o.attendees].filter(Boolean).join(" · ");
            const search = [o.title, iso, subtitle, o.guestDetails, o.organizer, o.context, o.notes].join(" ").toLowerCase();
            data.push({item: o, sub: subtitle, search: search});
        }
        data.sort((a, b) => a.item.date - b.item.date || a.item.start - b.item.start
                            || a.item.title.localeCompare(b.item.title));
        root.records = data;
        root._selectNearest();
    }
    function _selectNearest() {
        let i = root.matches.findIndex(r => r.item.date >= root.anchorDay);
        if (i < 0 && root.matches.length) i = root.matches.length - 1;
        results.currentIndex = i;
        if (i >= 0) results.positionViewAtIndex(i, ListView.Contain);
    }
    function _show(day) {
        root.anchorDay = day;
        root._load();
        query.forceActiveFocus();
    }
    function _step(months) {
        root._show(new Date(root.anchorDay.getFullYear(), root.anchorDay.getMonth() + months, 1));
    }
    function _move(by) {
        if (results.count) results.currentIndex = Math.min(results.count - 1, Math.max(0, results.currentIndex + by));
    }
    function _choose(index) {
        if (index < 0 || index >= root.matches.length) return;
        const old = root.matches[index].item;
        const next = AppController.resolveEventOccurrence(old.id, old.occurrenceDate);
        if (!next.id || old.id !== next.id || old.profileId !== next.profileId || old.title !== next.title
            || old.date.getTime() !== next.date.getTime() || old.start !== next.start || old.end !== next.end
            || old.taskId !== next.taskId || old.allDay !== next.allDay
            || Number(old.endDate || 0) !== Number(next.endDate || 0)) {
            root._changed();
            return;
        }
        const week = !!root.seriesId;
        root.close();
        root.chosen(next, week);
    }
    onOpened: {
        root._selectNearest();
        query.forceActiveFocus();
    }
    onClosed: { picker.close(); root.records = []; query.clear(); }

    contentItem: ColumnLayout {
        spacing: Theme.spSm
        RowLayout {
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: root.seriesTitle || I18n.t("calendar.findMeeting")
                color: Theme.text
                font.pixelSize: Theme.fsLg
                font.weight: Theme.fwHeading
            }
            PillButton { small: true; text: I18n.t("common.close"); onClicked: root.close() }
        }
        TextField {
            id: query
            objectName: "calendar-meeting-query"
            Layout.fillWidth: true
            ContextMenu.menu: TextEditMenu { editor: query }
            placeholderText: I18n.t("calendar.findPlaceholder")
            Accessible.name: placeholderText
            color: Theme.text
            placeholderTextColor: Theme.textMuted
            font.pixelSize: Theme.fsMd
            selectByMouse: true
            background: Rectangle {
                radius: Theme.radiusMd
                color: Theme.panel
                border.color: query.activeFocus ? Theme.accent : Theme.border
            }
            onTextChanged: {
                if (root.visible) results.currentIndex = root.matches.length ? 0 : -1;
            }
            Keys.onUpPressed: root._move(-1)
            Keys.onDownPressed: root._move(1)
            Keys.onPressed: event => {
                if (event.key === Qt.Key_PageUp || event.key === Qt.Key_PageDown) {
                    root._step(event.key === Qt.Key_PageUp ? -1 : 1);
                    event.accepted = true;
                }
            }
            onAccepted: root._choose(results.currentIndex)
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spXs
            PillButton { small: true; text: "‹"; actionHint: I18n.t("month.prev"); onClicked: root._step(-1) }
            PillButton {
                small: true
                text: I18n.monthName(root.anchorDay.getMonth()) + " " + root.anchorDay.getFullYear() + " ▾"
                onClicked: picker.openAt(root.anchorDay, root.parent)
            }
            PillButton { small: true; text: "›"; actionHint: I18n.t("month.next"); onClicked: root._step(1) }
            Text {
                Layout.fillWidth: true
                elide: Text.ElideRight
                color: Theme.textMuted
                font.pixelSize: Theme.fsSm
                text: I18n.t("calendar.resultCount").arg(root.matches.length)
            }
        }
        Text {
            visible: !!coverage.notice
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: coverage.notice ? coverage.notice.text : ""
            color: Theme.warning
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
        }
        ListView {
            id: results
            objectName: "calendar-meeting-results"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: root.matches
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ThinScrollBar {}
            Text {
                visible: !results.count
                anchors.centerIn: parent
                width: results.width
                horizontalAlignment: Text.AlignHCenter
                text: I18n.t("calendar.noMatch")
                color: Theme.textMuted
                font.pixelSize: Theme.fsMd
                wrapMode: Text.Wrap
            }
            delegate: Rectangle {
                id: row
                required property int index
                required property var modelData
                width: results.width
                height: rowText.implicitHeight + 2 * Theme.spSm
                radius: Theme.radiusMd
                color: row.ListView.isCurrentItem ? Theme.panel3 : rowHit.hovered ? Theme.panel : "transparent"
                border.width: row.ListView.isCurrentItem ? 1 : 0
                border.color: Theme.focusRing
                Column {
                    id: rowText
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: Theme.spSm
                    spacing: Theme.sp2xs
                    Text {
                        width: parent.width
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        text: row.modelData.item.title
                        font.pixelSize: Theme.fsMd
                        color: Theme.text
                    }
                    Text {
                        width: parent.width
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        text: row.modelData.sub
                        font.pixelSize: Theme.fsSm
                        color: Theme.textMuted
                    }
                }
                ClickArea {
                    id: rowHit
                    label: row.modelData.item.title + " · " + row.modelData.sub
                    onActivated: root._choose(row.index)
                }
            }
        }
    }

    DatePickerPopup {
        id: picker
        parent: Overlay.overlay
        anchors.centerIn: Overlay.overlay
        allowTyping: true
        onPicked: day => root._show(day)
    }
}
