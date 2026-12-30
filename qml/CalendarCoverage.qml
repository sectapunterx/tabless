pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// The bounds are the request's original instants. A timezone change or a
// delayed reply over midnight must not extend the claimed coverage.
QtObject {
    id: root
    property bool active: false
    property var sources: AppController.calendarSubscriptions
    property var fromDay
    property var lastDay
    property date now: new Date()
    property Timer clock: Timer {
        repeat: true
        interval: 60000
        running: root.active && root.sources.length > 0 && AppController.appActive
        onTriggered: root.now = new Date()
    }
    onActiveChanged: if (active) root.now = new Date()
    property Connections wake: Connections {
        target: AppController
        function onAppActiveChanged() { if (root.active && AppController.appActive) root.now = new Date(); }
    }

    readonly property var notice: {
        if (!root.active || !root.fromDay || !root.lastDay || !root.fromDay.getFullYear || !root.lastDay.getFullYear) return null;
        const from = new Date(root.fromDay.getFullYear(), root.fromDay.getMonth(), root.fromDay.getDate());
        const until = new Date(root.lastDay.getFullYear(), root.lastDay.getMonth(), root.lastDay.getDate() + 1);
        let partial = null;
        for (const source of root.sources) {
            const last = source.lastSync ? new Date(source.lastSync) : null;
            if (!last || !Number.isFinite(last.getTime()))
                return {source, text: I18n.t("calendar.notSynced").arg(source.name), canRefresh: true};
            const interval = Math.max(1, Number(source.effectiveMinutes || source.minutes || 15));
            if (source.error || source.cached || last > root.now.getTime() + 60000
                || root.now.getTime() - last.getTime() > (interval + 1) * 60000) {
                const label = I18n.fmtDateTime(last, "dayMonthYear");
                return {source, text: I18n.t("calendar.lastGood").arg(source.name).arg(label), canRefresh: true};
            }
            if (source.kind === "outlook" || source.kind === "caldav") {
                const first = new Date(source.coverageFrom);
                const end = new Date(source.coverageUntil);
                if (!Number.isFinite(first.getTime()) || !Number.isFinite(end.getTime()) || end <= first)
                    return {source, text: I18n.t("calendar.notSynced").arg(source.name), canRefresh: true};
                if (from < first || until > end)
                    partial = {source, text: I18n.t("calendar.partial").arg(source.name).arg(I18n.fmtDateTime(first, "dayMonthYear"))
                               .arg(I18n.fmtDateTime(end, "dayMonthYear")), canRefresh: false};
            }
        }
        return partial;
    }
}
