pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp
import "Segments.js" as Seg
import "Reschedule.js" as Resched

// Keyboard navigation and hidden calendar lenses need no menu rows. Resolve
// the requested occurrence before allocating either menu, then keep both
// available for the next invocation and the duration submenu's return path.
Loader {
    id: host
    active: false
    visible: false
    required property string viewName
    required property SeriesScopeDialog scopePrompt
    property string resizeKeys: ""
    property bool viewActive: true
    onViewActiveChanged: if (!host.viewActive && host.popup) host.popup.invalidate()
    signal openRequested(var event, string initialField)
    readonly property OccurrenceActions popup: host.item as OccurrenceActions
    readonly property bool showing: !!host.popup && (host.popup.visible || host.popup.lengthsMenu.visible)

    function stale() {
        if (host.popup) host.popup.invalidate();
        AppController.showToast(I18n.t("calendar.resultChanged"));
        return null;
    }
    function lookup(id, date) {
        const event = Resched.valid(date) ? AppController.resolveEventOccurrence(id, date) : AppController.eventById(id);
        return event && event.id === id ? event : null;
    }
    function handleKey(keyEvent, id, date, anchor) {
        if (keyEvent.key !== Qt.Key_Menu && !AppController.keyMatches("board.cardMenu", keyEvent.key,
                keyEvent.modifiers, keyEvent.text, keyEvent.nativeScanCode)) return;
        keyEvent.accepted = true;
        if (!keyEvent.isAutoRepeat) host.showFor(id, date, anchor);
    }
    function showFor(id, date, anchor) {
        if (!host.viewActive || !id) return false;
        if (typeof date === "string" && date.length) date = new Date(date + "T00:00:00");
        const event = host.lookup(id, date);
        if (!event || (!Resched.valid(date) && (event.rrule || event.masterId))) { host.stale(); return false; }
        host.active = true;
        const menu = host.popup;
        if (!menu) return false;
        menu.target = { owner: AppController.activeProfileId, event, date, stamp: JSON.stringify(event) };
        if (anchor && menu.parent) {
            const point = anchor.mapToItem(menu.parent, 0, Math.min(anchor.height, Theme.chipH));
            menu.popup(point.x, point.y);
        } else menu.popup();
        return true;
    }

    sourceComponent: OccurrenceActions {}
    component OccurrenceActions: AppMenu {
        id: root
        parent: host.parent
        objectName: host.viewName + "-event-menu"

        // A queued action or a scope answer must still address this
        // profile and the original day of this occurrence.
        property var target: null
        readonly property var occurrence: root.target ? root.target.event : null
        readonly property bool series: !!root.occurrence && !!root.occurrence.masterId
        readonly property bool readOnly: !root.occurrence || AppController.isSubscriptionEvent(root.occurrence.id)
        readonly property bool resizable: !root.readOnly && !root.occurrence.allDay && !Seg.multiDay(root.occurrence)
        readonly property Connections invalidation: Connections {
            target: AppController
            function onActiveProfileChanged() { root.invalidate(); }
            function onCalendarTimeZoneChanged() { root.invalidate(); }
        }
        function invalidate() {
            root.target = null;
            if (lengths && lengths.visible) lengths.close();
            if (root.visible) root.close();
        }
        function current(expected, edit) {
            if (!expected || expected !== root.target || expected.owner !== AppController.activeProfileId) return null;
            const event = host.lookup(expected.event.id, expected.date);
            if (!event || expected.stamp !== JSON.stringify(event)) return host.stale();
            if (edit && AppController.isSubscriptionEvent(event.id)) return null;
            return event;
        }
        function openEvent(initialField) {
            const event = root.current(root.target, !!initialField);
            if (event) host.openRequested(event, initialField || "");
        }
        function setLength(hours) {
            const event = root.current(root.target, true);
            if (!event || !root.resizable || !isFinite(hours) || hours <= 0 || event.start + hours > 24) return;
            host.scopePrompt.reviewResize(event, event.start, event.start + hours, null);
        }
        function duplicate(expected) {
            const event = root.current(expected, true);
            if (!event) return;
            const draft = AppController.newEventDraft(event.start, event.date);
            for (const k of ["title", "type", "attendees", "taskId", "profileId", "context", "location", "notes", "url",
                             "reminderMinutes", "conferenceUrl", "tz"]) {
                if (event[k] !== undefined) draft[k] = event[k];
            }
            draft.end = event.end;
            if (Resched.valid(event.endDate)) draft.endDate = event.endDate;
            draft.allDay = !!event.allDay;
            AppController.saveEvent(draft);
        }
        function removeEvent(expected, chooseScope) {
            const event = root.current(expected, true);
            if (!event) return;
            if (!event.masterId) {
                AppController.deleteEvent(event.id);
                return;
            }
            const original = event.occurrenceDate || event.originalDate;
            if (!Resched.valid(original)) { host.stale(); return; }
            if (!chooseScope) {
                AppController.deleteOccurrence(event.masterId, original, "this");
                return;
            }
            host.scopePrompt.ask("delete", scope => {
                if (root.current(expected, true)) AppController.deleteOccurrence(event.masterId, original, scope);
            }, null, event.title + " · " + I18n.fmtDate(event.date, "dayMonthYear"));
        }

        AppMenuItem {
            enabled: false
            contentItem: Text {
                textFormat: Text.PlainText
                text: root.occurrence ? root.occurrence.title + " · " + I18n.fmtDate(root.occurrence.date, "weekdayDay") + " "
                    + (root.occurrence.allDay ? I18n.t("event.allDay")
                        : Theme.fmtHour(root.occurrence.start) + "–" + Theme.fmtHour(root.occurrence.end)) : ""
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                leftPadding: Theme.spXl
                rightPadding: Theme.spXl
                elide: Text.ElideRight
            }
        }
        AppMenuItem {
            objectName: root.objectName + "-open"
            text: I18n.t("calmenu.open")
            keyText: I18n.shortcut("board.open")
            onTriggered: root.openEvent("")
        }
        AppMenuItem {
            objectName: root.objectName + "-join"
            visible: !!root.occurrence && String(root.occurrence.joinUrl || "").trim().length > 0
            height: visible ? implicitHeight : 0
            text: I18n.t("calmenu.join")
            onTriggered: {
                const event = root.current(root.target, false);
                const url = event ? String(event.joinUrl || "").trim() : "";
                if (url) AppController.openExternalLink(/^[a-z]+:\/\//i.test(url) ? url : "https://" + url);
            }
        }
        AppMenuSeparator { visible: !root.readOnly }
        AppMenuItem {
            objectName: root.objectName + "-move"
            text: I18n.t("calmenu.move")
            visible: !root.readOnly
            height: visible ? implicitHeight : 0
            onTriggered: root.openEvent("when")
        }
        AppMenuItem {
            id: chooseLength
            objectName: root.objectName + "-length"
            text: I18n.t("calmenu.length")
            visible: root.resizable
            height: visible ? implicitHeight : 0
            keyText: host.resizeKeys
            listProvider: () => lengths
            onTriggered: {
                const expected = root.target;
                Qt.callLater(() => { if (root.current(expected, true)) lengths.showChoices(root); });
            }
        }
        AppMenuItem {
            objectName: root.objectName + "-duplicate"
            text: I18n.t("calmenu.duplicate")
            visible: !root.readOnly
            height: visible ? implicitHeight : 0
            onTriggered: Qt.callLater(root.duplicate, root.target)
        }
        AppMenuItem {
            objectName: root.objectName + "-link"
            text: I18n.t(root.occurrence && root.occurrence.taskId ? "event.row.task" : "calmenu.linkTask")
            visible: !root.readOnly
            height: visible ? implicitHeight : 0
            onTriggered: root.openEvent("task")
        }
        AppMenuSeparator { visible: !root.readOnly }
        AppMenuItem {
            objectName: root.objectName + "-delete"
            text: I18n.t(root.series ? "calmenu.deleteOne" : "calmenu.delete")
            danger: true
            visible: !root.readOnly
            height: visible ? implicitHeight : 0
            onTriggered: Qt.callLater(root.removeEvent, root.target, false)
        }
        AppMenuItem {
            objectName: root.objectName + "-delete-series"
            visible: !root.readOnly && root.series
            height: visible ? implicitHeight : 0
            text: I18n.t("calmenu.deleteSeries")
            danger: true
            onTriggered: Qt.callLater(root.removeEvent, root.target, true)
        }

        readonly property AppMenu lengthsMenu: AppMenu {
            id: lengths
            parent: root.parent
            objectName: root.objectName + "-lengths"
            backOnLeft: true
            onBack: if (root.current(root.target, true)) root.resumeChoice(chooseLength)
            Instantiator {
                model: [0.25, 0.5, 0.75, 1, 1.5, 2]
                delegate: AppMenuItem {
                    required property real modelData
                    text: I18n.fmtMinutes(modelData * 60)
                    enabled: root.resizable && root.occurrence.start + modelData <= 24
                    checkable: true
                    checked: !!root.occurrence && Math.abs(root.occurrence.end - root.occurrence.start - modelData) < 1e-6
                    onTriggered: root.setLength(modelData)
                }
                onObjectAdded: (index, object) => lengths.insertItem(index, object)
                onObjectRemoved: (index, object) => lengths.removeItem(object)
            }
        }
    }
}
