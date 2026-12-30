import QtQuick
import TodoCpp

// The preflight checks status and filter membership. A locally cached
// assignee may have changed and is not part of that response.
TrackerWriteAskDialog {
    id: root
    objectName: "trackerPushConfirm"
    outside: true
    title: I18n.t("tracker.notMine.outside").arg(root.tracker)
    fact: I18n.t("tracker.notMine.body").arg(root.key).arg(root.tracker) + "\n"
          + (root.issueTitle ? root.issueTitle + "\n" : "") + [root.from, root.to].filter(Boolean).join(" → ")
}
