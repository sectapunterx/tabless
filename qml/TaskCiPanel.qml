pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp

// CI of a merge / pull request in the task document (APP-318):
// "CI · пайплайн #88412   Открыть ↗", the jobs that failed ("✕ test-linux
// лог ▸") and, a click on one, the end of its log, which can be copied or
// opened in the browser; "7 джоб прошли · скрыты". The reading is ciOf's,
// the card's and the PR row's too (dogfood 2026-10-22); the jobs are asked
// once a run when the document shows a failed one, and kept by the
// controller. Grey words; the only colour is the red ✕ of a failure.
ColumnLayout {
    id: root
    objectName: "task-ci"
    spacing: Theme.spXs

    property string taskId: ""
    property int rev: 0

    readonly property var ci: root.rev >= 0 && root.taskId.length > 0 && AppController.mrRevision >= 0
        ? AppController.ciOf(root.taskId) : ({})
    readonly property string ciState: String(root.ci.state || "")
    readonly property string runKey: String(root.ci.key || "")
    readonly property var target: root.taskId && AppController.mrRevision >= 0
        && AppController.reviewPollingRevision >= 0 && AppController.pausedFeatures.length >= 0
        ? AppController.reviewTarget(root.taskId) : ({})
    readonly property string targetKey: String(root.target.key || "")
    readonly property var polling: root.visible && root.targetKey && AppController.mrRevision >= 0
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
    property bool expired: true
    function checkAge() {
        expiry.stop();
        const left = root.validTime(root.checked) ? new Date(root.checked).getTime() + 300000 - Date.now() : 0;
        root.expired = left <= 0 || left > 300000;
        if (root.visible && !root.expired) {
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
        if (!root.target.canReadCi) parts.push(I18n.t("ci.offlineReading"));
        else if (stats.queued) parts.push(I18n.t("ci.queueSize").arg(stats.queueSize).arg(stats.slotSecs));
        else parts.push(I18n.t("ci.outsideQueue"));
        if (stats.intervalSecs >= 0) parts.push(I18n.t("ci.measuredInterval").arg(stats.intervalSecs));
        if (stats.elapsedMs >= 0) parts.push(I18n.t("ci.measuredTime").arg(stats.elapsedMs));
        if (stats.error) parts.push(stats.error);
        if (root.validTime(stats.retryAt)) parts.push(I18n.t("ci.backoff").arg(I18n.fmtDateTime(new Date(stats.retryAt), "dayMonth")));
        return parts.join(" · ");
    }
    readonly property bool busy: root.target.ciBusy === true
    property string feedback: ""
    property bool commandError: false
    property bool historyOpen: false
    readonly property var history: root.taskId && root.visible && AppController.mrRevision >= 0
        ? AppController.ciHistory(root.taskId) : []
    visible: root.ciState.length > 0 || (root.target.open === true && root.target.canReadCi === true)
    onTargetKeyChanged: {
        root.feedback = "";
        root.historyOpen = false;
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
        if (!root.visible || root.ciState !== "failed" || !root.ci.hasRef) return;
        if (root.jobs.length > 0 || root.jobsLoading || root.jobsError.length > 0) return;
        root.loadJobs();
    }
    function _reset() {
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
        if (root.logJob === job.id && !root.logLoading) {
            root.logJob = "";   // a second click folds it
            return;
        }
        root.logJob = job.id;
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
            if (root.ciState.length > 0 && root.ciState !== "failed") return;
            if (root.logJob && !Array.from(jobs).some(job => job.id === root.logJob)) root._reset();
            root.jobsLoading = false;
            root.jobs = jobs;
            root.jobsError = error;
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
                enabled: !root.busy && retryDialog.key === root.runKey && retryDialog.targetId === root.targetKey && root.target.canRetry === true
                onClicked: {
                    retryDialog.close();
                    AppController.ciCommand(retryDialog.task, retryDialog.targetId, retryDialog.key, "retry", String(retryDialog.job.id))
                }
            }
        ]
    }

    // "CI · пайплайн #88412                Открыть ↗"
    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.spSm
        Text {
            objectName: "task-ci-state"
            Layout.fillWidth: true
            text: (root.cached && root.ciState ? I18n.t("ci.lastKnown") + " · " : "")
                  + I18n.t("ci.state." + (root.ciState || "unknown"))
                  + (root.ci.pipeline ? " · #" + root.ci.pipeline : "") + (root.ci.sha ? " · " + root.ci.sha : "")
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.weight: Theme.fwTitle
        }
        // Always there with a request: the run's link, else the request's
        // pipelines / checks page (GitLab keeps no link without web_url).
        Text {
            objectName: "task-ci-open"
            visible: String(root.ci.url || "").length > 0
            textFormat: Text.PlainText
            text: I18n.t("ci.pop.open")
            color: openCA.hovered ? Theme.text : Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.underline: true
            ClickArea { id: openCA; label: parent.text; onActivated: AppController.openExternalLink(root.ci.url) }
        }
    }

    Text {
        visible: root.targetKey.length > 0 || !!root.ci.requestUrl
        Layout.fillWidth: true
        text: [root.target.profileName, root.target.account, root.target.url || root.target.project || root.ci.requestUrl, root.target.branch,
                root.validTime(root.checked)
                ? I18n.t("ci.checked").arg(I18n.fmtDateTime(new Date(root.checked), "dayMonth"))
                : I18n.t("ci.saved")].filter(Boolean).join(" · ")
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
    }
    Text {
        objectName: "task-ci-polling"
        Layout.fillWidth: true
        visible: text.length > 0
        text: root.pollingDetail()
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: root.polling.error || root.validTime(root.polling.retryAt) ? Theme.warning : Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
    }
    RowLayout {
        Layout.fillWidth: true
        visible: root.target.canReadCi === true
        spacing: Theme.spSm
        PillButton {
            objectName: "task-ci-refresh"
            enabled: !root.busy
            text: I18n.t(root.busy ? "ci.checking" : "ci.refresh")
            onClicked: AppController.ciCommand(root.taskId, root.targetKey, root.runKey, "refresh", "")
        }
        PillButton {
            objectName: "task-ci-watch"
            visible: root.target.watch === true
            enabled: !root.busy
            text: I18n.t(root.target.watching ? "ci.unwatch" : "ci.watch")
            onClicked: AppController.ciCommand(root.taskId, root.targetKey, root.runKey, root.target.watching ? "stop" : "watch", "")
        }
        Item { Layout.fillWidth: true }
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
        wrapMode: Text.WordWrap
        color: Theme.textDim
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }

    Repeater {
        model: root.jobs
        delegate: ColumnLayout {
            id: jobRow
            required property var modelData
            Layout.fillWidth: true
            spacing: Theme.sp2xs
            readonly property bool open: root.logJob === jobRow.modelData.id
            // Something to unfold under it: a log, or the check's own words.
            readonly property bool readable: jobRow.modelData.hasLog !== false
                                             || String(jobRow.modelData.summary || "").length > 0
            RowLayout {
                objectName: "task-ci-job-" + jobRow.modelData.id
                Layout.fillWidth: true
                spacing: Theme.spXs
                Text {
                    textFormat: Text.PlainText
                    text: "✕"
                    color: Theme.danger
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    Accessible.ignored: true
                }
                Text {
                    Layout.fillWidth: true
                    text: jobRow.modelData.name + (String(jobRow.modelData.stage || "").length ? "  · " + jobRow.modelData.stage : "")
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                Text {
                    visible: Number(jobRow.modelData.seconds || 0) > 0
                    textFormat: Text.PlainText
                    text: I18n.fmtMinutes(Math.max(1, Math.round(Number(jobRow.modelData.seconds) / 60)))
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    font.features: Theme.tabularNums
                }
                // A check read by `gh pr checks` has no log here and no
                // words of its own: its page, "Открыть ↗" (dogfood 2026-10-22).
                Text {
                    objectName: "task-ci-job-link"
                    readonly property string url: String(jobRow.modelData.url || "")
                    visible: !jobRow.readable && url.length > 0
                    textFormat: Text.PlainText
                    text: I18n.t("ci.pop.open")
                    color: linkCA.hovered ? Theme.text : Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    font.underline: true
                    ClickArea { id: linkCA; label: jobRow.modelData.name; onActivated: AppController.openExternalLink(parent.url) }
                }
                // "лог ▸": the end of this job's log, here.
                Text {
                    visible: root.target.canRetry === true && jobRow.modelData.hasLog === true && jobRow.modelData.retryable !== false
                    objectName: "task-ci-retry-" + jobRow.modelData.id
                    text: I18n.t("ci.retry")
                    textFormat: Text.PlainText
                    color: retryArea.hovered ? Theme.text : Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    ClickArea {
                        id: retryArea
                        enabled: !root.busy
                        label: I18n.t("ci.retryTitle").arg(jobRow.modelData.name)
                        onActivated: {
                            retryDialog.task = root.taskId;
                            retryDialog.key = root.runKey;
                            retryDialog.targetId = root.targetKey;
                            retryDialog.job = jobRow.modelData;
                            retryDialog.open();
                        }
                    }
                }
                Text {
                    visible: jobRow.readable
                    textFormat: Text.PlainText
                    text: I18n.t(jobRow.open ? "ci.panel.logOpen" : "ci.panel.log")
                    color: jobCA.hovered || jobRow.open ? Theme.text : Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    ClickArea {
                        id: jobCA
                        objectName: "task-ci-job-open"
                        label: jobRow.modelData.name
                        onActivated: root.openLog(jobRow.modelData)
                    }
                }
            }
            // A check run's own words (GitHub), before its log.
            Text {
                visible: jobRow.open && String(jobRow.modelData.summary || "").length > 0
                Layout.fillWidth: true
                Layout.leftMargin: Theme.spLg
                text: jobRow.modelData.summary || ""
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                maximumLineCount: 8
                elide: Text.ElideRight
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
        }
    }

    Text {
        objectName: "task-ci-passed-hidden"
        readonly property int passed: Number(root.ci.passed || 0)
        visible: root.ciState === "failed" && root.jobs.length > 0 && passed > 0
        textFormat: Text.PlainText
        text: I18n.count(passed, "ci.panel.passedHidden")
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
    }

    // The first diagnostic with nearby lines and the log's end.
    ColumnLayout {
        objectName: "task-ci-log"
        visible: root.logJob.length > 0
        Layout.fillWidth: true
        spacing: Theme.spXs
        Text {
            visible: root.logText.length > 0
            Layout.fillWidth: true
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            text: String(root._openJob.name || "") + " · " + I18n.t("ci.logExcerpt")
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
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            textFormat: Text.PlainText
            text: root._openJob.hasLog === false ? I18n.t("ci.logElsewhere") : root.logError.length > 0 ? I18n.t("ci.logUnavailable") : I18n.t("ci.logEmpty")
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        Rectangle {
            visible: root.logText.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(Theme.px(320), logList.contentHeight + 2 * Theme.spSm)
            radius: Theme.radiusSm
            color: Theme.codeBg
            border.width: 1
            border.color: Theme.border
            ListView {
                id: logList
                objectName: "task-ci-log-lines"
                anchors.fill: parent
                anchors.margins: Theme.spSm
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: root.logText.length > 0 ? root.logText.split("\n") : []
                // Start where the failure begins. The last line is often just
                // the runner's cleanup message or a generic exit code.
                onModelChanged: Qt.callLater(function() {
                    if (!logList.model || !logList.count) return;
                    const first = logList.model.findIndex(line => AppController.isCiErrorLine(line));
                    if (first < 0) logList.positionViewAtEnd();
                    else logList.positionViewAtIndex(Math.max(0, first - 2), ListView.Beginning);
                })
                QQC.ScrollBar.vertical: ThinScrollBar {}
                delegate: Text {
                    required property string modelData
                    width: logList.width
                    text: modelData
                    textFormat: Text.PlainText
                    wrapMode: Text.WrapAnywhere
                    color: AppController.isCiErrorLine(modelData) ? Theme.danger : Theme.code
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fsXs
                }
            }
        }
        RowLayout {
            visible: root.logText.length > 0 || String(root._openJob.url || "").length > 0
            spacing: Theme.spLg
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
                text: I18n.t("ci.openJob")
                color: browserCA.hovered ? Theme.text : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.underline: true
                ClickArea { id: browserCA; label: parent.text; onActivated: AppController.openExternalLink(root._openJob.url) }
            }
        }
    }
}
