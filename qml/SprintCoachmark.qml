import QtQuick
import TodoCpp

// The first Jira sprint end shown in the calendar (coach mark), under its
// "S 14 ends" mark: it comes from Jira, how many of the user's cards are in
// it, and that it moves nothing. Use the same scoped list as the marker so
// concurrent sprints with the same name cannot share a result by accident.
CoachMark {
    id: root
    markId: "sprint"

    // AppController.coachMark: {id, key, name, state, end, tasks}
    property var hint: ({})
    signal showSprint(string key, string name, Item anchor)
    readonly property string _key: String(root.hint.key || "")
    readonly property string _name: String(root.hint.name || "")
    readonly property string _end: root.hint.end ? I18n.fmtDate(new Date(root.hint.end), "longDay") : ""

    title: I18n.t("coach.sprint.title").arg(root._name).arg(root._end)
    body: I18n.t("coach.sprint.body").arg(Number(root.hint.tasks || 0))
    secondaryText: root._key && Number(root.hint.tasks) > 0 ? I18n.t("coach.sprint.show") : ""
    onPrimaryClicked: root.finish()
    onSecondaryClicked: {
        if (root.secondaryText)
            root.finish(function () { root.showSprint(root._key, root._name, root.anchor); });
    }
}
