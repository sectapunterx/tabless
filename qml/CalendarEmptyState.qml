pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp
import "QueryWords.js" as QueryWords

// A filtered, partly loaded or hidden calendar is not a free day. Share the
// decision between all three zoom levels, including the keyboard path.
EmptyState {
    id: prompt
    required property string periodTitle
    required property var layers
    required property string sourceWarning
    required property string searchText
    required property var priorities
    required property string action
    readonly property bool hiddenLayers: ["meetings", "timed", "deadlines", "reminders"].some(k => prompt.layers[k] === false)
    readonly property var selected: Object.keys(prompt.priorities).filter(key => prompt.priorities[key])
    readonly property string query: prompt.searchText.replace(/(^|\s)is:open(?=\s|$)/gi, " ").trim()
    readonly property bool searching: prompt.query.length > 0 || prompt.selected.length > 0
    signal clearRequested()
    signal actionRequested(bool showLayers)

    title: prompt.hiddenLayers ? I18n.t("calendar.empty.filtered")
         : prompt.sourceWarning ? I18n.t("calendar.empty.incomplete")
         : prompt.searching ? I18n.t("view.empty.noMatchFor").arg(QueryWords.label(prompt.query, prompt.selected))
         : prompt.periodTitle
    line: prompt.hiddenLayers ? I18n.t("calendar.empty.layers")
        : prompt.sourceWarning ? prompt.sourceWarning
        : prompt.searching ? I18n.t("view.empty.resetFilter")
        : prompt.action || I18n.keyHint("task.schedule", "calendar.empty.hint", "calendar.empty.drag")
    lineLink: prompt.hiddenLayers || (!prompt.sourceWarning && (prompt.searching || prompt.action.length > 0))
    onLineActivated: {
        if (prompt.hiddenLayers) prompt.actionRequested(true);
        else if (prompt.searching) prompt.clearRequested();
        else prompt.actionRequested(false);
    }
}
