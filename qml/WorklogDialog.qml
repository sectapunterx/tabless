pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp

QQC.Popup {
    id: root
    objectName: "worklog-dialog"
    modal: true
    focus: true
    anchors.centerIn: QQC.Overlay.overlay
    QQC.Overlay.modal: ModalScrim {}
    width: Theme.popupWidth(Theme.px(590), QQC.Overlay.overlay)
    height: Theme.popupHeight(Math.min(Theme.px(560), body.implicitHeight + 2 * padding), QQC.Overlay.overlay)
    padding: Theme.inset
    closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutside
    background: ModalSurface {}
    PopupArrival { popup: root }

    property string taskId: ""
    property string owner: ""
    property var session: ({})
    property var sources: []
    property var source: ({})
    property var preview: ({})
    property string feedback: ""
    property bool busy: false
    readonly property string actor: [root.preview.actor, root.preview.viewer].filter((s, i, a) => s && a.indexOf(s) === i).join(" · ")
    function site(url) {
        return String(url || "").split("/browse/")[0].replace(/^https?:\/\/(?:[^/]*@)?/i, "");
    }
    readonly property string interval: String(root.preview.localStart || "") + " – " + String(root.preview.localEnd || "")
    readonly property string start: "Jira · " + String(root.preview.started || "") + " " + String(root.preview.zone || "")
    readonly property bool needsPermission: !!root.source.active && !root.source.write
        && (!root.source.writeBlock || root.source.writeBlock === "worklog.off")
    // A linked Jira issue may belong to a different account than this task.
    readonly property var access: {
        const s = root.source;
        if (!s.address) return {};
        if (root.needsPermission) return {row:"int-write-worklog-jira"};
        if (s.active && s.writeBlock !== "worklog.paused") return {};
        const account = s.taskId && AppController.appSettingsJson.length >= 0 ? AppController.taskTrackerConnection(s.taskId) : {};
        if (account.missing) return {text:I18n.t("worklog.copy")};
        if (s.gone) return {text:I18n.t("taskcard.gone.tip")};
        if (s.outsideFilter) return {text:I18n.t("worklog.outside")};
        const row = !s.active ? IntegrationActivity.sourceRow(AppController, "jira", account) : "";
        if (row) return {text:IntegrationActivity.connectionReason(row, "Jira"), row:row};
        const pause = IntegrationActivity.postingPause(AppController, "jira", false);
        if (pause) return {text:IntegrationActivity.pauseReason(pause, "Jira"), row:"int-card-jira"};
        if (s.writeBlock === "worklog.paused") return {text:I18n.t(s.writeBlock), row:"int-card-jira"};
        return {text:I18n.t("ticket.worklog.unavailable")};
    }
    readonly property bool canSend: root.visible && root.owner === AppController.activeProfileId
                                       && !root.busy && !!root.source.active && !!root.source.write
                                       && !!root.preview.consent && root.preview.seconds > 0
    function duration(seconds) {
        const d = Number(seconds || 0);
        const pad = x => String(x).padStart(2, "0");
        return pad(Math.floor(d / 3600)) + ":" + pad(Math.floor(d / 60) % 60) + ":" + pad(d % 60);
    }
    function localInterval(start, end) {
        const seconds = start.getSeconds() || end.getSeconds();
        const clock = d => seconds ? Qt.formatTime(d, Theme.twelveHour ? "h:mm:ss AP" : "HH:mm:ss") : I18n.fmtTime(d);
        const first = I18n.fmtDate(start, "dayMonthYear") + ", " + clock(start);
        return start.toDateString() === end.toDateString() ? first + "–" + clock(end)
            : first + " – " + I18n.fmtDate(end, "dayMonthYear") + ", " + clock(end);
    }
    function show(task: string, row: var, options: var) {
        if (!task || !row || !row.id || !options || !options.length || root.visible) return;
        root.owner = AppController.activeProfileId;
        root.taskId = task;
        root.session = row;
        root.sources = Array.from(options);
        root.busy = false;
        root.selectSource(root.sources.length === 1 ? 0 : -1);
        root.open();
    }
    function selectSource(index) {
        if (root.busy) return;
        confirmation.close();
        root.source = root.sources[index] || ({});
        sourceBox.currentIndex = index;
        root.preview = ({});
        root.feedback = !root.source.address ? "" : root.access.text ? root.access.text
            : root.session.worklogPending ? I18n.t("worklog.pending")
            : root.source.writeBlock ? I18n.t(root.source.writeBlock)
            : root.needsPermission ? I18n.t("worklog.off") : "";
        if (scroll.contentItem) scroll.contentItem.contentY = 0;
    }
    function request(consent) {
        if (!root.visible || root.owner !== AppController.activeProfileId || root.busy || !root.source.active
            || (consent && (!root.canSend || consent !== root.preview.consent))) return;
        const selected = AppController.worklogSources(root.taskId).filter(s => s.address === root.source.address);
        const row = AppController.taskSessions(root.taskId).find(item => item.id === root.session.id);
        if (selected.length !== 1 || !selected[0].active || (consent && !selected[0].write)
            || !row || row.start.getTime() !== root.session.start.getTime() || row.end.getTime() !== root.session.end.getTime()) {
            root.preview = ({});
            root.feedback = I18n.t("worklog.changed");
            return;
        }
        root.busy = true;
        root.preview = ({});
        root.feedback = "";
        AppController.worklogAction(root.taskId, root.session.id, root.source.address, consent);
    }
    onOpened: (sourceBox.visible ? sourceBox : checkButton.enabled ? checkButton : closeButton).forceActiveFocus(Qt.TabFocusReason)
    onClosed: {
        confirmation.close();
        root.preview = ({});
        root.feedback = "";
        root.busy = false;
        root.owner = "";
        root.taskId = "";
        root.source = ({});
        root.session = ({});
        root.sources = [];
    }
    Connections {
        target: AppController
        enabled: root.visible
        function onActiveProfileChanged() { confirmation.close(); root.close(); }
        function onWorklogResult(task, sessionId, address, preview, message) {
            if (!root.busy || root.owner !== AppController.activeProfileId || task !== root.taskId
                || sessionId !== root.session.id || address !== root.source.address) return;
            confirmation.close();
            root.busy = false;
            root.preview = preview;
            root.feedback = message;
            const matches = AppController.worklogSources(root.taskId).filter(s => s.address === address);
            if (matches.length === 1) root.source = matches[0];
            else {
                root.source = ({});
                root.preview = ({});
                root.feedback = I18n.t("worklog.changed");
            }
            const current = AppController.taskSessions(root.taskId).find(row => row.id === sessionId);
            if (current) root.session = current;
        }
    }

    SmallDialog {
        id: confirmation
        objectName: "worklog-confirm"
        title: I18n.t("worklog.confirm").arg(root.duration(root.preview.seconds)).arg(root.source.issue || "")
        eyebrow: String(root.source.url || "")
        fact: root.actor + "\n" + root.interval + "\n" + root.start + "\n" + I18n.t("worklog.leave")
        onOpened: cancel.forceActiveFocus(Qt.TabFocusReason)
        onAccepted: confirmation.close()
        buttons: [
            PillButton {
                id: cancel
                text: I18n.t("common.cancel")
                onClicked: confirmation.close()
            },
            PillButton {
                objectName: "worklog-confirm-send"
                primary: true
                text: I18n.t("worklog.title")
                enabled: root.canSend
                onClicked: {
                    if (!root.canSend || !confirmation.opened) return;
                    confirmation.close();
                    root.request(root.preview.consent);
                }
            }
        ]
    }
    component Caption: Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        color: Theme.textMuted
        wrapMode: Text.Wrap
    }

    contentItem: ColumnLayout {
        id: body
        spacing: Theme.spMd
        RowLayout {
            Layout.fillWidth: true
            TicketSource { provider: "jira" }
            Caption { text: I18n.t("worklog.title"); font.pixelSize: Theme.fsLg; font.weight: Theme.fwHeading; color: Theme.text }
            PillButton { id: closeButton; small: true; text: I18n.t("review.close"); onClicked: root.close() }
        }
        AppComboBox {
            id: sourceBox
            objectName: "worklog-source"
            Accessible.name: I18n.t("ticket.worklog.source")
            visible: root.sources.length > 1
            Layout.fillWidth: true
            enabled: !root.busy
            model: root.sources.map(s => {
                return [s.issue, root.site(s.url), s.title].filter(Boolean).join(" · ");
            })
            displayText: currentIndex < 0 ? I18n.t("ticket.worklog.choose") : currentText
            onActivated: index => { if (index >= 0) root.selectSource(index); }
        }
        QQC.ScrollView {
            id: scroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: facts.implicitHeight
            contentHeight: facts.implicitHeight
            QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
            clip: true
            contentWidth: availableWidth
            ColumnLayout {
                id: facts
                width: scroll.availableWidth
                spacing: Theme.spSm
                Caption {
                    visible: !!root.source.address && root.sources.length === 1
                    text: [root.source.issue, root.source.title].filter(Boolean).join(" · ")
                    color: Theme.text
                    font.pixelSize: Theme.fsMd
                    font.weight: Theme.fwTitle
                }
                Caption {
                    visible: !!root.source.url && root.sources.length === 1
                    text: root.site(root.source.url)
                    maximumLineCount: 1
                    elide: Text.ElideMiddle
                    wrapMode: Text.NoWrap
                    HoverHandler { id: siteHover }
                    QQC.ToolTip.visible: siteHover.hovered
                    QQC.ToolTip.text: String(root.source.url || "")
                }
                Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Theme.border }
                Caption {
                    color: Theme.text
                    font.pixelSize: Theme.fsMd
                    font.weight: Theme.fwTitle
                    font.features: Theme.tabularNums
                    text: !root.session.id ? "" : I18n.t("worklog.session").arg(root.duration(root.session.seconds))
                }
                Caption {
                    text: !root.session.id ? "" : root.localInterval(root.session.start, root.session.end)
                }
                Caption {
                    visible: root.session.worklogSeconds > 0
                    text: !visible ? "" : I18n.t("worklog.receipts").arg(root.duration(root.session.worklogSeconds))
                        .arg((root.session.worklogIds || []).join(", "))
                }
                Caption {
                    visible: !!root.preview.viewer
                    text: !visible ? "" : root.actor + "\n" + I18n.t("worklog.balance")
                          .arg(root.duration(root.preview.duration - root.preview.uncovered))
                          .arg(root.duration(root.preview.uncovered))
                }
                Caption {
                    visible: root.preview.seconds > 0
                    color: Theme.text
                    font.pixelSize: Theme.fsMd
                    font.weight: Theme.fwTitle
                    font.features: Theme.tabularNums
                    text: I18n.t("worklog.next").arg(root.duration(root.preview.seconds))
                }
                Caption {
                    visible: root.preview.seconds > 0
                    text: visible ? root.interval + "\n" + root.start : ""
                }
                Caption {
                    objectName: "worklog-feedback"
                    visible: root.feedback.length > 0
                    color: Theme.text
                    text: root.feedback
                }
            }
        }
        Flow {
            Layout.fillWidth: true
            layoutDirection: Qt.RightToLeft
            spacing: Theme.spXs
            PillButton {
                objectName: "worklog-settings"
                visible: !!root.access.row
                enabled: !root.busy
                text: !root.access.row || root.needsPermission ? I18n.t("ticket.worklog.settings")
                    : IntegrationActivity.connectionAction(root.access.row)
                onClicked: {
                    const row = root.access.row;
                    if (!row || root.busy) return;
                    root.close();
                    AppController.trackerSettingsRequested("jira", row);
                }
            }
            PillButton {
                id: checkButton
                objectName: "worklog-check"
                visible: !!root.source.active
                text: I18n.t(root.busy ? "worklog.checking" : "worklog.check")
                enabled: !root.busy && !!root.source.active
                primary: !root.canSend && !root.needsPermission && !root.source.writeBlock
                onClicked: root.request("")
            }
            PillButton {
                objectName: "worklog-send"
                text: I18n.t("worklog.send") + "…"
                primary: true
                visible: root.canSend
                onClicked: confirmation.open()
            }
        }
    }
}
