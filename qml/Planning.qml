pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// All views share the same active-profile graph. Inspecting, linking and
// finishing work never moves another task or changes its schedule.
QtObject {
    id: root
    readonly property TaskPlanIndex index: TaskPlanIndex { controller: AppController }
    readonly property int revision: root.index.revision
    function summary(id) {
        return root.revision >= 0 && id ? root.index.summary(id) : {};
    }
    function inspect(id) {
        return root.revision >= 0 && id ? root.index.inspect(id) : {};
    }
    function needs(hint) {
        return hint.waits ? I18n.t("plan.waits").arg(hint.key) + (hint.waits > 1 ? " +" + (hint.waits - 1) : "") : "";
    }
    function blocks(hint) {
        if (!hint.blocks) return "";
        return hint.blocks === 1 && hint.afterKey ? I18n.t("plan.blocksKey").arg(hint.afterKey)
            : I18n.count(hint.blocks, "plan.blocks");
    }
    function label(hint) {
        if (!hint.waits && !hint.blocks) return "";
        return [needs(hint), blocks(hint)].filter(Boolean).join(" · ");
    }
    function shortLabel(hint) {
        return [hint.waits ? I18n.t("plan.waits").arg(hint.waits) : "",
                hint.blocks ? I18n.t("plan.blocksKey").arg(hint.blocks) : ""].filter(Boolean).join(" · ");
    }
    function description(hint) {
        const prior = hint.waits ? needs(hint) + " · " + hint.title : "";
        const later = hint.blocks ? blocks(hint) + (hint.blocks === 1 ? " · " + hint.afterTitle : "") : "";
        return [prior, later].filter(Boolean).join("\n");
    }
    function title(row) { return [row.key, row.title].filter(Boolean).join(" · "); }
    function chain(flow) {
        if (!(flow.chainSize > 1)) return "";
        const time = flow.chainMinutes > 0 ? I18n.fmtMinutes(flow.chainMinutes) : "";
        return [I18n.t("plan.through").arg(flow.key || flow.id), I18n.count(flow.chainSize, "plan.chain"), time,
                flow.unknown ? I18n.t("plan.unknown").arg(flow.unknown) : "",
                flow.exhaustedCount ? I18n.t("plan.exhausted").arg(flow.exhaustedCount) : ""].filter(Boolean).join(" · ");
    }
    // Show one result after a batch. Snapshot the tasks actually unblocked
    // at that moment. Removing another link later must not invent a release.
    property var _pending: []
    property var _finished: []
    property var _available: []
    readonly property var available: {
        if (!root._available.length || root.revision < 0) return [];
        const ids = root._finished.filter(ref => WorkContext.history.valid(ref)).map(ref => ref.id);
        const available = new Set(root._available.filter(ref => WorkContext.history.valid(ref)).map(ref => ref.id));
        return root.index.released(ids).filter(row => available.has(row.id));
    }
    function dismiss() {
        collect.stop();
        root._pending = [];
        root._available = [];
        root._finished = [];
    }
    onRevisionChanged: {
        // Once undo, removal or a new blocker has withdrawn an offer, a
        // later edit must not bring that offer back out of nowhere.
        if (!root._available.length) return;
        const remaining = new Set(root.available.map(row => row.id));
        if (remaining.size !== root._available.length)
            root._available = root._available.filter(ref => remaining.has(ref.id));
    }
    readonly property Timer collect: Timer {
        interval: 0
        onTriggered: {
            const batch = root._pending;
            root._pending = [];
            root._finished = batch.filter(ref => WorkContext.history.valid(ref));
            root._available = root.index.released(root._finished.map(ref => ref.id))
                .map(row => WorkContext.history.identify("task", row.id));
        }
    }
    readonly property Connections actions: Connections {
        target: AppController
        function onActiveProfileChanged() { root.dismiss(); }
        function onDependencyCompleted(taskId) {
            root._pending.push(WorkContext.history.identify("task", taskId));
            root.collect.restart();
        }
    }
}
