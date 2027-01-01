pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// One freshness policy for a pipeline, its review and a linked ticket.
// Reading an existing observation does not schedule an API request.
QtObject {
    id: root
    required property string taskId
    required property var target
    required property var ci
    required property bool active
    readonly property string targetKey: String(root.target.key || "")
    readonly property var polling: root.active && root.targetKey && AppController.mrRevision >= 0
        && AppController.reviewPollingRevision >= 0 && AppController.pausedFeatures.length >= 0
        ? AppController.ciPolling(root.taskId) : ({})
    function validTime(value) {
        return !!value && !isNaN(new Date(value).getTime());
    }
    readonly property var checked: {
        const values = [root.polling.checked, root.ci.observedAt, root.target.seenAt].filter(root.validTime);
        return values.length ? values.reduce((a, b) => new Date(a) > new Date(b) ? a : b) : null;
    }
    // Expire the label once. This never triggers an extra background read.
    readonly property string checkedLabel: root.validTime(root.checked)
        ? I18n.t("ci.checked").arg(I18n.fmtDateTime(new Date(root.checked), "dayMonth")) : root.ci.state ? I18n.t("ci.saved") : ""
    property bool expired: true
    property bool ready: false
    Component.onCompleted: {
        root.ready = true;
        root.checkAge();
    }
    onActiveChanged: if (root.ready) root.checkAge()
    function checkAge() {
        root.expiry.stop();
        const left = root.validTime(root.checked) ? new Date(root.checked).getTime() + 300000 - Date.now() : 0;
        root.expired = left <= 0 || left > 300000;
        if (root.active && !root.expired) {
            root.expiry.interval = left;
            root.expiry.start();
        }
    }
    readonly property Timer expiry: Timer { onTriggered: root.expired = true }
    onCheckedChanged: if (root.ready) root.checkAge()
    readonly property bool cached: root.expired || root.ci.stale === true ||
                                   (root.targetKey.length > 0 && (!root.target.canReadCi || !!root.polling.error ||
                                                                  root.validTime(root.polling.retryAt)))
}
