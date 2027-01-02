pragma ComponentBehavior: Bound
import QtQuick

// Follow a local parent immediately. Only an off-board issue, the fields
// view or the create-child action needs the Jira reader and its forms.
Loader {
    id: root
    active: false
    visible: false
    signal openTask(string id)
    readonly property RelatedIssueDialog dialog: root.item as RelatedIssueDialog

    function start(id, issue, createNow, allFields) {
        if (!id || !issue?.key || root.dialog?.visible || root.dialog?.creator) return;
        if (!createNow && issue.localId) {
            root.openTask(issue.localId);
            return;
        }
        root.active = true;
        root.dialog?.start(id, issue, createNow, allFields);
    }

    function close() {
        if (root.dialog?.visible) root.dialog.close();
    }

    sourceComponent: RelatedIssueDialog {
        onOpenTask: id => root.openTask(id)
    }
}
