pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp

// The same reading serves embedded, historical and live requests.
// A direct visit to a single failure can show its excerpt immediately.
ColumnLayout {
    id: root
    objectName: "task-ci"
    spacing: Theme.spSm

    property string taskId: ""
    property int rev: 0
    // On a live review the task shows the short entry. Only the CI tab
    // instantiates job and log data, and only on demand.
    property bool summaryInEntry: false
    property bool inspectFailure: false
    property string inspectedRun: ""
    property bool detailsOpen: false

    readonly property var ci: root.rev >= 0 && root.taskId.length > 0 && AppController.mrRevision >= 0
        ? AppController.ciOf(root.taskId) : ({})
    readonly property string ciState: String(root.ci.state || "")
    readonly property color stateColor: root.cached || !root.ciState ? Theme.textMuted
             : root.ciState === "failed" ? Theme.signalUrgent : root.ciState === "success" ? Theme.success : Theme.text
    readonly property bool canFindLog: !!root.logJob && !!root.logText && root.visible
    function searchLog() {
        if (root.canFindLog) logFind.open();
    }
    readonly property string runKey: String(root.ci.key || "")
    readonly property var target: root.taskId && AppController.mrRevision >= 0
        && AppController.reviewPollingRevision >= 0 && AppController.pausedFeatures.length >= 0
        ? AppController.reviewTarget(root.taskId) : ({})
    readonly property string targetKey: String(root.target.key || "")
    readonly property var polling: (root.visible || root.summaryInEntry) && root.targetKey && AppController.mrRevision >= 0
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
        ? I18n.t("ci.checked").arg(I18n.fmtDateTime(new Date(root.checked), "dayMonth")) : root.ciState ? I18n.t("ci.saved") : ""
    property bool expired: true
    onSummaryInEntryChanged: Qt.callLater(root.checkAge)
    function checkAge() {
        expiry.stop();
        const left = root.validTime(root.checked) ? new Date(root.checked).getTime() + 300000 - Date.now() : 0;
        root.expired = left <= 0 || left > 300000;
        if ((root.visible || root.summaryInEntry) && !root.expired) {
            expiry.interval = left;
            expiry.start();
        }
    }
    Timer { id: expiry; onTriggered: root.expired = true }
    onCheckedChanged: root.checkAge()
    readonly property bool cached: root.expired || root.ci.stale === true ||
                                   (root.targetKey.length > 0 && (!root.target.canReadCi || !!root.polling.error ||
                                                                  root.validTime(root.polling.retryAt)))
    function pollingDetail() {
        const stats = root.polling;
        if (!root.targetKey || !root.target.open) return "";
        const parts = [];
        if (root.target.canReadCi && root.detailsOpen) {
            if (stats.queued) parts.push(I18n.t("ci.queueSize").arg(stats.queueSize).arg(stats.slotSecs));
            else parts.push(I18n.t("ci.outsideQueue"));
            if (stats.intervalSecs >= 0) parts.push(I18n.t("ci.measuredInterval").arg(stats.intervalSecs));
            if (stats.elapsedMs >= 0) parts.push(I18n.t("ci.measuredTime").arg(stats.elapsedMs));
        }
        if (stats.error) parts.push(stats.error);
        if (root.validTime(stats.retryAt)) parts.push(I18n.t("ci.backoff").arg(I18n.fmtDateTime(new Date(stats.retryAt), "dayMonth")));
        return parts.join(" · ");
    }
    signal accessRequested(string row)
    readonly property var access: {
        if (!root.visible || !root.targetKey) return {};
        const account = root.target.canReadCi ? {} : IntegrationActivity.reviewAccount(root.taskId, root.target.provider || "");
        const retryable = root.ciState === "failed" && !root.jobsError
            && root.jobs.some(job => job.hasLog === true && job.retryable !== false);
        return IntegrationActivity.ciAccess(AppController, root.target, account, retryable);
    }
    readonly property bool busy: root.target.ciBusy === true
    property string feedback: ""
    property bool commandError: false
    property bool historyOpen: false
    readonly property var history: root.taskId && root.visible && AppController.mrRevision >= 0
        ? AppController.ciHistory(root.taskId) : []
    visible: !root.summaryInEntry && (root.ciState.length > 0 || (root.target.open === true && root.target.canReadCi === true))
    onTargetKeyChanged: {
        root.feedback = "";
        root.historyOpen = false;
        root.detailsOpen = false;
        retryDialog.close();
    }
    // Seen once: the CI feature hint (FeatureHintHost) is moot.
    onVisibleChanged: {
        root.checkAge();
        if (!root.visible) return;
        AppController.noteFeatureUsed("ciPanel");
        Qt.callLater(root._autoLoad);
    }
    Component.onCompleted: if (root.visible) AppController.noteFeatureUsed("ciPanel")

    property var jobs: []
    // Keep a single selectable log below its own job, even in a large
    // pipeline. Moving to another page never starts a fetch or a retry.
    readonly property int jobsPerPage: 12
    property int firstJob: 0
    readonly property int throughJob: Math.min(root.firstJob + root.jobsPerPage, root.jobs.length)
    function showPage(first) {
        if (first < 0 || first >= root.jobs.length || first === root.firstJob) return;
        root.logJob = "";
        root.logText = "";
        root.logError = "";
        root.logLoading = false;
        root.firstJob = first;
    }
    function jobTime(seconds) {
        const s = Math.max(0, Math.round(Number(seconds || 0)));
        return s >= 3600 ? I18n.fmtMinutes(Math.floor(s / 60))
             : s >= 60 ? I18n.t("ci.dur.ms").arg(Math.floor(s / 60)).arg(s % 60)
             : I18n.t("ci.dur.s").arg(s);
    }
    property string jobsError: ""
    property bool jobsLoading: false
    property string logJob: ""
    property string logText: ""
    property string logError: ""
    property bool logLoading: false
    readonly property var _openJob: {
        for (let i = 0; i < root.jobs.length; i++) if (root.jobs[i].id === root.logJob) return root.jobs[i];
        return ({});
    }

    onTaskIdChanged: { root._reset(); Qt.callLater(root._autoLoad); }
    onRunKeyChanged: { root._reset(); retryDialog.close(); Qt.callLater(root._autoLoad); }
    // A failed run's jobs, once (the controller answers again from memory).
    function _autoLoad() {
        if (!root.visible || !root.ci.hasRef) return;
        if (root.ciState !== "failed" && !(root.inspectFailure && root.ciState === "running")) return;
        if (root.jobs.length > 0) { root.inspectSingleJob(); return; }
        if (root.jobsLoading || root.jobsError.length > 0) return;
        root.loadJobs();
    }
    // This is a read on an explicitly opened pipeline, never a retry.
    // Avoid re-opening an excerpt the user has already folded.
    function inspectSingleJob() {
        if (!root.inspectFailure || !root.visible || root.jobs.length !== 1 || !root.runKey
                || root.logJob || root.jobsError || root.inspectedRun === root.runKey
                || root.ciState !== "failed" || !root.target.canReadCi) return;
        const job = root.jobs[0];
        if (!job.hasLog && !job.summary) return;
        root.inspectedRun = root.runKey;
        root.openLog(job);
    }
    function _reset() {
        // A dismissed excerpt stays closed for this visit. Returning to the
        // same failed run starts a new visit even in a reused list popover.
        root.inspectedRun = "";
        root.firstJob = 0;
        root.jobs = [];
        root.jobsError = "";
        root.jobsLoading = false;
        root.logJob = "";
        root.logText = "";
        root.logError = "";
        root.logLoading = false;
    }
    function loadJobs() {
        root.jobsLoading = true;
        root.jobsError = "";
        AppController.fetchCiJobs(root.taskId);
    }
    function openLog(job) {
        if (root.logJob === job.id) {
            root.logJob = "";   // A slow read can also be folded. Ignore its late answer.
            root.logLoading = false;
            root.logText = "";
            root.logError = "";
            return;
        }
        root.logJob = job.id;
        root.logLoading = false;
        root.logText = "";
        root.logError = "";
        if (!job.hasLog) return;
        root.logLoading = true;
        AppController.fetchCiLog(root.taskId, job.id);
    }

    Connections {
        target: AppController
        function onCiCommandFinished(taskId, targetKey, message, ok) {
            if (taskId !== root.taskId || targetKey !== root.targetKey) return;
            root.feedback = message;
            root.commandError = !ok;
            if (ok) {
                root._reset();
                Qt.callLater(root._autoLoad);
            }
        }
        function onCiJobsLoaded(taskId: string, jobs: var, error: string) {
            if (taskId !== root.taskId) return;
            if (root.ciState.length > 0 && root.ciState !== "failed" && root.ciState !== "running") return;
            if (root.logJob) {
                const index = Array.from(jobs).findIndex(job => job.id === root.logJob);
                if (index < 0) root._reset();
                else root.firstJob = Math.floor(index / root.jobsPerPage) * root.jobsPerPage;
            } else if (root.firstJob >= jobs.length) root.firstJob = 0;
            root.jobsLoading = false;
            root.jobs = jobs;
            root.jobsError = error;
            if (!error) Qt.callLater(root.inspectSingleJob);
        }
        function onCiLogLoaded(taskId, jobId, text, error) {
            if (taskId !== root.taskId || jobId !== root.logJob) return;
            root.logLoading = false;
            root.logText = text;
            root.logError = error;
        }
    }

    SmallDialog {
        id: retryDialog
        objectName: "ci-retry-confirm"
        property var job: ({})
        property string key: ""
        property string targetId: ""
        property string task: ""
        title: I18n.t("ci.retryTitle").arg(String(job.name || ""))
        eyebrow: [root.target.account, root.target.url].filter(Boolean).join(" · ")
        fact: [root.target.branch, root.ci.sha, job.stage, "#" + (job.id || "")].filter(Boolean).join(" · ")
              + "\n" + I18n.t("ci.environment").arg(String(job.environment || I18n.t("ci.unspecified")))
              + "\n" + I18n.t(root.ci.gitlab ? "ci.riskGitlab" : "ci.riskGithub")
        onOpened: cancelRetry.forceActiveFocus(Qt.TabFocusReason)
        onAccepted: retryDialog.close()
        buttons: [
            PillButton {
                id: cancelRetry
                text: I18n.t("common.cancel")
                primary: true
                onClicked: retryDialog.close()
            },
            PillButton {
                objectName: "ci-retry-send"
                text: I18n.t("ci.retry")
                enabled: !root.busy && !root.target.retryNeedsRead && retryDialog.key === root.runKey
                         && retryDialog.task === root.taskId && retryDialog.targetId === root.targetKey && root.target.canRetry === true
                onClicked: {
                    retryDialog.close();
                    AppController.ciCommand(retryDialog.task, retryDialog.targetId, retryDialog.key, "retry", String(retryDialog.job.id))
                }
            }
        ]
    }

    // Identify the failing run and keep operational detail out of the way.
    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.spSm
        Icon {
            visible: !!root.ciState && root.ciState !== "unknown"
            name: root.ciState === "failed" ? "close" : root.ciState === "success" ? "check"
                  : root.ciState === "running" ? "progress" : "ring"
            color: root.stateColor
            size: Theme.fsMd
            Accessible.ignored: true
        }
        Text {
            objectName: "task-ci-state"
            Layout.minimumWidth: 0
            Layout.fillWidth: true
            text: (root.cached && root.ciState && root.ciState !== "unknown" ? I18n.t("ci.lastKnown") + " · " : "")
                  + I18n.t("ci.state." + (root.ciState || "unknown"))
                  + (root.ci.pipeline ? " · #" + root.ci.pipeline : "")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: root.stateColor
            font.family: Theme.fontUi
            font.pixelSize: root.inspectFailure ? Theme.fsLg : Theme.fsMd
            font.weight: Theme.fwHeading
        }
        // Always there with a request: the run's link, else the request's
        // pipelines / checks page (GitLab keeps no link without web_url).
        Text {
            objectName: "task-ci-open"
            visible: String(root.ci.url || "").length > 0
            textFormat: Text.PlainText
            text: I18n.t(root.ci.gitlab ? "ci.short.pipeline" : "ci.short.checks")
            color: openCA.hovered ? Theme.text : Theme.link
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.underline: true
            ClickArea {
                id: openCA
                label: parent.text
                tip: label + "\n" + root.ci.url
                onActivated: AppController.openExternalLink(root.ci.url)
            }
        }
    }

    Rectangle {
        objectName: "task-ci-progress"
        visible: root.ciState === "running" && Number(root.ci.total) > 0
        Layout.fillWidth: true
        implicitHeight: Theme.px(4)
        color: Theme.panel3
        radius: Theme.radiusXs
        Rectangle {
            height: parent.height
            width: parent.width * Math.min(1, Math.max(0, Number(root.ci.done || 0)) / Math.max(1, Number(root.ci.total || 1)))
            color: root.cached ? Theme.textMuted : Theme.accent
            radius: parent.radius
        }
    }

    GridLayout {
        id: actions
        readonly property bool together: root.width >= Theme.px(166) + details.implicitWidth
                + checks.implicitWidth + 2 * Theme.spSm
        columns: actions.together ? 3 : 2
        columnSpacing: Theme.spSm
        rowSpacing: Theme.spXs
        visible: root.targetKey.length > 0 || !!root.ci.requestUrl || checks.visible
        Layout.fillWidth: true
        Text {
            Layout.column: 0
            Layout.row: 0
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: [
                root.ci.sha,
                root.ciState === "running" && Number(root.ci.total) > 0
                    ? I18n.t("ci.pop.progress").arg(root.ci.done || 0).arg(root.ci.total) : "",
                root.checkedLabel
            ].filter(Boolean).join(" · ")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: root.cached ? Theme.warning : Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
        }
        GridLayout {
            id: checks
            columns: root.width >= refresh.implicitWidth + (watch.visible ? watch.implicitWidth + columnSpacing : 0) ? 2 : 1
            Layout.row: actions.together ? 0 : 1
            Layout.column: actions.together ? 1 : 0
            Layout.columnSpan: actions.together ? 1 : 2
            visible: root.target.canReadCi === true
            rowSpacing: Theme.spXs
            columnSpacing: Theme.spSm
            PillButton {
                id: refresh
                objectName: "task-ci-refresh"
                small: true
                enabled: !root.busy
                text: I18n.t(root.busy ? "ci.checking" : "ci.refresh")
                onClicked: AppController.ciCommand(root.taskId, root.targetKey, root.runKey, "refresh", "")
            }
            PillButton {
                id: watch
                objectName: "task-ci-watch"
                small: true
                selected: !!root.target.watching
                actionHint: text + "\n" + I18n.t("ci.priority")
                visible: root.target.watch === true && (root.target.watching || root.detailsOpen || root.ciState === "running" || root.ciState === "unknown" || !root.ciState)
                enabled: !root.busy
                text: I18n.t(root.target.watching ? "ci.unwatch" : "ci.watch")
                onClicked: AppController.ciCommand(root.taskId, root.targetKey, root.runKey, root.target.watching ? "stop" : "watch", "")
            }
        }
        PillButton {
            id: details
            Layout.row: 0
            Layout.column: actions.together ? 2 : 1
            objectName: "task-ci-details"
            small: true
            selected: root.detailsOpen
            text: I18n.t("review.details") + (root.detailsOpen ? " ▴" : " ▾")
            onClicked: root.detailsOpen = !root.detailsOpen
        }
    }
    Text {
        visible: root.detailsOpen
        Layout.fillWidth: true
        text: [root.target.profileName, root.target.account, root.access.noSource ? root.target.project : root.target.url || root.target.project || root.ci.requestUrl,
               root.target.branch].filter(Boolean).join(" · ")
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
    }
    WriteAccessHint {
        objectName: "task-ci-access"
        visible: !!root.access.text
        message: root.access.text || ""
        actionName: "task-ci-access-settings"
        actionText: !root.access.row || AppController.currentView === "settings" ? ""
            : root.access.row.startsWith("int-write-ci-") ? I18n.t("ci.retrySettings")
            : root.access.row.startsWith("int-ci-") ? I18n.t("ci.readSettings")
            : IntegrationActivity.connectionAction(root.access.row)
        actionEnabled: !root.busy
        onConfigure: if (root.access.row && !root.busy) root.accessRequested(root.access.row)
    }
    Text {
        objectName: "task-ci-polling"
        Layout.fillWidth: true
        visible: text.length > 0 && (root.detailsOpen || !root.target.canReadCi || !!root.polling.error || root.validTime(root.polling.retryAt))
        text: root.pollingDetail()
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: root.polling.error || root.validTime(root.polling.retryAt) ? Theme.warning : Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
    }
    Text {
        Layout.fillWidth: true
        visible: text.length > 0 && !root.busy
        text: root.target.retryNeedsRead ? I18n.t("ci.verifyRetry") : root.feedback
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: root.commandError || root.target.retryNeedsRead ? Theme.danger : Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }

    Text {
        visible: root.jobsLoading
        textFormat: Text.PlainText
        text: I18n.t("ci.loading")
        color: Theme.textDim
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }
    Text {
        objectName: "task-ci-jobs-error"
        visible: root.jobsError.length > 0
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: I18n.t("ci.jobsUnavailable") + " · " + root.jobsError
        wrapMode: Text.Wrap
        color: Theme.warning
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }

    // The single editor below follows the selected job. No stack of old
    // logs is retained when a different job or a new pipeline is selected.
    property Item openRow: null
    Repeater {
        model: root.jobs.length <= root.jobsPerPage ? root.jobs
               : Array.from(root.jobs).slice(root.firstJob, root.throughJob)
        delegate: ColumnLayout {
            id: jobRow
            required property var modelData
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: Theme.spXs
            readonly property bool open: root.logJob === jobRow.modelData.id
            readonly property bool readable: jobRow.modelData.hasLog !== false
                                             || String(jobRow.modelData.summary || "").length > 0
            readonly property string name: String(modelData.name || "")
                    + (modelData.stage && modelData.stage !== modelData.name ? " · " + modelData.stage : "")
            onOpenChanged: {
                if (open) root.openRow = jobRow;
                else if (root.openRow === jobRow) root.openRow = null;
            }
            Component.onCompleted: if (open) root.openRow = jobRow
            GridLayout {
                objectName: "task-ci-job-" + jobRow.modelData.id
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: root.width >= Theme.px(180) + jobActions.implicitWidth ? 2 : 1
                rowSpacing: Theme.spXs
                columnSpacing: Theme.spSm
                RowLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: Theme.spXs
                    Icon {
                        name: "close"
                        color: Theme.danger
                        size: Theme.fsSm
                        Accessible.ignored: true
                    }
                    Text {
                        objectName: "task-ci-job-name-" + jobRow.modelData.id
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: jobRow.name
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        color: nameArea.hovered ? Theme.link : Theme.textStrong
                        font.family: Theme.fontUi
                        font.weight: Theme.fwTitle
                        font.pixelSize: Theme.fsSm
                        ClickArea {
                            id: nameArea
                            enabled: jobRow.readable
                            activeFocusOnTab: false
                            label: jobCA.label
                            tip: jobRow.name
                            onActivated: root.openLog(jobRow.modelData)
                        }
                    }
                    Text {
                        visible: Number(jobRow.modelData.seconds || 0) > 0
                        textFormat: Text.PlainText
                        text: root.jobTime(jobRow.modelData.seconds)
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                        font.features: Theme.tabularNums
                    }
                }
                RowLayout {
                    id: jobActions
                    spacing: Theme.spSm
                    // A check read by gh may have only a link to its result.
                    Text {
                        objectName: "task-ci-job-link"
                        readonly property string url: String(jobRow.modelData.url || "")
                        visible: !jobRow.readable && url.length > 0
                        textFormat: Text.PlainText
                        text: I18n.t("ci.pop.open")
                        color: linkCA.hovered ? Theme.text : Theme.link
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        font.underline: true
                        ClickArea {
                            id: linkCA
                            label: I18n.t("ci.openJob") + " · " + jobRow.modelData.name
                            onActivated: AppController.openExternalLink(parent.url)
                        }
                    }
                    Text {
                        visible: jobRow.readable
                        textFormat: Text.PlainText
                        text: !jobRow.modelData.hasLog ? I18n.t("review.details") + (jobRow.open ? " ▾" : " ▸")
                              : I18n.t(jobRow.open ? "ci.panel.logOpen" : "ci.panel.log")
                        color: jobCA.hovered ? Theme.text : Theme.link
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        ClickArea {
                            id: jobCA
                            objectName: "task-ci-job-open"
                            label: I18n.t(jobRow.open ? "ci.closeDetails" : "ci.openDetails").arg(jobRow.modelData.name)
                            onActivated: root.openLog(jobRow.modelData)
                        }
                    }
                    PillButton {
                        objectName: "task-ci-retry-" + jobRow.modelData.id
                        visible: root.target.canRetry === true && jobRow.modelData.hasLog === true && jobRow.modelData.retryable !== false
                        small: true
                        enabled: !root.busy && !root.target.retryNeedsRead
                        text: I18n.t("ci.retry")
                        actionHint: I18n.t("ci.retryTitle").arg(jobRow.modelData.name)
                        onClicked: {
                            retryDialog.task = root.taskId;
                            retryDialog.key = root.runKey;
                            retryDialog.targetId = root.targetKey;
                            retryDialog.job = jobRow.modelData;
                            retryDialog.open();
                        }
                    }
                }
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        visible: root.jobs.length > root.jobsPerPage
        IconButton {
            objectName: "task-ci-jobs-prev"
            label: I18n.t("ci.previousJobs")
            enabled: root.firstJob > 0
            glyph: "←"
            onActivated: root.showPage(root.firstJob - root.jobsPerPage)
        }
        Text {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: I18n.t("ci.jobsPage").arg(root.firstJob + 1).arg(root.throughJob).arg(root.jobs.length)
            textFormat: Text.PlainText
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        IconButton {
            objectName: "task-ci-jobs-next"
            label: I18n.t("ci.nextJobs")
            enabled: root.throughJob < root.jobs.length
            glyph: "→"
            onActivated: root.showPage(root.throughJob)
        }
    }

    Text {
        objectName: "task-ci-passed-hidden"
        readonly property int passed: Number(root.ci.passed || 0)
        visible: root.ciState === "failed" && root.jobs.length > 0 && passed > 0 && (!root.inspectFailure || root.detailsOpen)
        textFormat: Text.PlainText
        text: I18n.count(passed, "ci.panel.passedHidden")
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
    }

    // The first diagnostic with nearby lines and the log's end.
    ColumnLayout {
        objectName: "task-ci-log"
        parent: root.openRow || root
        visible: root.logJob.length > 0
        Layout.fillWidth: true
        spacing: Theme.spXs
        SelectableText {
            visible: !!root._openJob.summary
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: String(root._openJob.summary || "")
            textFormat: TextEdit.PlainText
            wrapMode: TextEdit.Wrap
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        Text {
            visible: root.logText.length > 0 && (!root.inspectFailure || root.detailsOpen || root.jobs.length > 1)
            Layout.fillWidth: true
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            text: root.inspectFailure && !root.detailsOpen
                ? (root.jobs.length > 1 ? root._openJob.name + " · " : "") + I18n.t("ci.short.log")
                : String(root._openJob.name || "") + " · " + I18n.t("ci.logExcerpt")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
        }
        Text {
            visible: root.logLoading
            textFormat: Text.PlainText
            text: I18n.t("ci.loadingLog")
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        Text {
            objectName: "task-ci-log-unavailable"
            visible: !root.logLoading && root.logText.length === 0
                     && (root._openJob.hasLog !== false || (!!root._openJob.url && !root._openJob.summary))
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: root._openJob.hasLog === false ? I18n.t("ci.logElsewhere")
                  : root.logError ? I18n.t("ci.logUnavailable") + " " + root.logError : I18n.t("ci.logEmpty")
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        Rectangle {
            visible: root.logText.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(Theme.px(root.inspectFailure ? 234 : 320), Math.max(Theme.px(56), logTextArea.contentHeight) + 2 * Theme.spSm)
            radius: Theme.radiusSm
            color: Theme.codeBg
            border.width: 1
            border.color: Theme.border
            Flickable {
                id: logView
                objectName: "task-ci-log-view"
                anchors.fill: parent
                anchors.margins: Theme.spSm
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                contentWidth: width
                contentHeight: logTextArea.contentHeight
                QQC.ScrollBar.vertical: ThinScrollBar {}
                // Keep the text verbatim for multi-line selection, Ctrl+A,
                // copying and search. Only the decoration is coloured.
                SelectableText {
                    id: logTextArea
                    objectName: "task-ci-log-lines"
                    width: Math.max(0, logView.width - Theme.spMd)
                    text: root.logJob ? root.logText : ""
                    textFormat: TextEdit.PlainText
                    color: Theme.code
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fsSm
                    wrapMode: TextEdit.Wrap
                    selectionColor: Theme.segmentSelected
                    selectedTextColor: Theme.segmentSelectedText
                    readonly property int errorOffset: {
                        let at = 0;
                        for (const row of text.split("\n")) {
                            if (AppController.isCiErrorLine(row)) return at;
                            at += row.length + 1;
                        }
                        return -1;
                    }
                    function reveal() {
                        if (!text || !visible) return;
                        const low = Math.max(0, contentHeight - logView.height);
                        const line = errorOffset >= 0 && errorOffset <= length ? positionToRectangle(errorOffset) : null;
                        logView.contentY = line ? Math.min(low, Math.max(0, line.y - 2 * line.height)) : low;
                    }
                    onTextChanged: {
                        if (logFind.opened) logFind.close();
                        Qt.callLater(reveal);
                    }
                    Keys.onShortcutOverride: event => {
                        if (event.matches(StandardKey.Find)) event.accepted = true;
                    }
                    Keys.onPressed: event => {
                        if (event.matches(StandardKey.Find)) { event.accepted = true; logFind.open(); }
                    }
                    CodeHighlighter {
                        target: logTextArea.textDocument // qmllint disable missing-type
                        language: "log"
                        palette: Theme.codePalette
                    }
                    Rectangle {
                        readonly property rect line: logTextArea.errorOffset >= 0 && logTextArea.errorOffset <= logTextArea.length
                                        && logTextArea.contentHeight > 0
                            ? logTextArea.positionToRectangle(logTextArea.errorOffset) : Qt.rect(0,0,0,0)
                        z: -1
                        y: line.y
                        width: parent.width
                        height: line.height
                        color: Theme.withAlpha(Theme.danger, 0.13)
                    }
                }
            }
            NoteFindBar {
                id: logFind
                objectName: "task-ci-log-find"
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: Theme.spSm
                editor: logTextArea
                flickable: logView
            }
        }
        Flow {
            visible: root.logText.length > 0 || String(root._openJob.url || "").length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: childrenRect.height
            spacing: Theme.spMd
            IconButton {
                objectName: "task-ci-log-search"
                visible: root.canFindLog
                restColor: "transparent"
                border.width: 0
                label: I18n.t("ci.findLog") + "  " + AppController.keyText("Ctrl+F")
                onActivated: root.searchLog()
                Icon { anchors.centerIn: parent; name: "search"; size: Theme.fsSm; color: Theme.textMuted }
            }
            Text {
                objectName: "task-ci-log-copy"
                visible: root.logText.length > 0
                textFormat: Text.PlainText
                text: I18n.t("ci.copyLog")
                color: copyCA.hovered ? Theme.text : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.underline: true
                ClickArea {
                    id: copyCA
                    label: parent.text
                    onActivated: {
                        AppController.copyToClipboard(root.logText);
                        AppController.toast(I18n.t("ci.logCopied"));
                    }
                }
            }
            Text {
                objectName: "task-ci-log-browser"
                visible: String(root._openJob.url || "").length > 0
                textFormat: Text.PlainText
                text: I18n.t("ci.short.job")
                color: browserCA.hovered ? Theme.text : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.underline: true
                ClickArea {
                    id: browserCA
                    label: I18n.t("ci.openJob") + " · " + String(root._openJob.name || "")
                    onActivated: AppController.openExternalLink(root._openJob.url)
                }
            }
            Text {
                visible: root.detailsOpen && !!root.ci.gitlab && !!root._openJob.url && root.width >= Theme.px(400)
                textFormat: Text.PlainText
                text: I18n.t("ci.raw")
                color: rawCA.hovered ? Theme.text : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.underline: true
                ClickArea {
                    id: rawCA
                    label: parent.text
                    onActivated: AppController.openExternalLink(String(root._openJob.url).split(/[?#]/)[0].replace(/\/$/, "") + "/raw")
                }
            }
        }
    }

    PillButton {
        objectName: "task-ci-history"
        visible: root.history.length > 0
        small: true
        text: I18n.t("ci.previous")
        selected: root.historyOpen
        onClicked: root.historyOpen = !root.historyOpen
    }
    Repeater {
        model: root.historyOpen ? root.history : []
        delegate: Text {
            id: earlier
            required property var modelData
            Layout.fillWidth: true
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            text: [I18n.fmtDateTime(new Date(earlier.modelData.at), "dayMonth"),
                   I18n.t("ci.state." + earlier.modelData.state),
                   earlier.modelData.pipeline ? "#" + earlier.modelData.pipeline : "",
                   String(earlier.modelData.run || "").slice(0, 9)].filter(Boolean).join(" · ")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
        }
    }
}
