pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp

// These are independent review cards explicitly linked to this task. Each
// keeps its own draft and approval scope. No Jira field is changed by a link.
ColumnLayout {
    id: root
    objectName: "related-reviews"
    required property string taskId
    required property var reviews
    signal openTask(string id)
    property bool expanded: false
    readonly property int shownCount: root.expanded ? root.reviews.length : Math.min(2, root.reviews.length)
    function displayedLinks() {
        return root.reviews.slice(0, root.shownCount).map(row => ({linkId:row.linkId, target:row.target}));
    }
    property var viewer: null
    Component { id: reader; ReviewDialog { originTask: root.taskId } }
    visible: root.reviews.length > 0
    spacing: Theme.spMd

    onTaskIdChanged: {
        root.expanded = false;
        if (root.viewer && root.viewer.visible) root.viewer.close();
    }
    function current(link) {
        const owner = AppController.activeProfileId;
        if (!link || !link.reviewTarget || link.reviewTarget.profile !== owner || !root.taskId) return false;
        const live = AppController.reviewTarget(link.target);
        return live.open && live.connected && !live.multipleLinks &&
            live.returnAddress === link.reviewTarget.returnAddress &&
            AppController.taskRelations(root.taskId).some(item => item.linkId === link.linkId &&
                item.kind === "related" && item.target === link.target && item.review && !item.done);
    }
    function inspect(link, section, point, thread) {
        if (!root.current(link) || (point && (!WorkContext.current(point) || point.ref.id !== link.target))) {
            AppController.showToast(I18n.t("work.changed"));
            return;
        }
        if (!root.viewer) root.viewer = reader.createObject(root);
        if (point) root.viewer.continueWork(point);
        else root.viewer.start(link.target, thread || "", section === "ci", section === "conversation");
    }

    Repeater {
        // A refresh should not replace the controls under the cursor.
        model: root.shownCount
        delegate: ReviewEntry {
            id: entry
            required property int index
            readonly property var sourceLink: root.reviews[entry.index] || ({})
            objectName: "related-review-" + entry.taskId
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            taskId: entry.sourceLink.target || ""
            target: entry.sourceLink.reviewTarget || ({})
            relatedTitle: entry.sourceLink.title || WorkContext.reviewKey(entry.target)
            shortProject: {
                const suffix = entry.project.split("/").pop();
                return suffix && !root.reviews.some(row => row.target !== entry.taskId &&
                       String(row.reviewTarget.project || "").split("/").pop() === suffix &&
                       row.reviewTarget.project !== entry.project) ? suffix : "";
            }
            linkInHeader: true
            readonly property var ci: AppController.mrRevision >= 0 ? AppController.ciOf(entry.taskId) : ({})
            CiObservation {
                id: observation
                active: entry.visible
                taskId: entry.taskId
                target: entry.target
                ci: entry.ci
            }
            cached: observation.cached
            ciState: String(entry.ci.state || "")
            ciText: entry.ciState === "unknown" ? I18n.t("ci.short.pending")
                     : entry.ciState ? I18n.t("ci.state." + entry.ciState) : ""
            ciHint: [entry.ciText, entry.ci.sha, observation.checkedLabel].filter(Boolean).join(" · ")
            onRequested: section => root.inspect(entry.sourceLink, section, null)
            onDraftRequested: point => root.inspect(entry.sourceLink, "", point)
            onCardRequested: if (root.current(entry.sourceLink)) root.openTask(entry.taskId)
            onUnlinkRequested: if (root.current(entry.sourceLink)) AppController.removeRelatedLink(root.taskId, entry.sourceLink.linkId)
        }
    }
    QuietButton {
        visible: root.reviews.length > 2
        text: root.expanded ? I18n.t("work.lessReviews") : I18n.t("work.moreReviews").arg(root.reviews.length - 2)
        onActivated: root.expanded = !root.expanded
    }
}
