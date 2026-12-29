pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import TodoCpp

// Sentry is read-only. The group survives offline, and an event is read
// explicitly. Only a decision the user chooses goes into their own notes.
ColumnLayout {
    id: root
    objectName: "sentry-event"
    property string taskId: ""
    property int revision: 0
    signal recordDecision(string key, string note)
    spacing: Theme.spSm

    readonly property var target: root.revision >= 0 && root.taskId && AppController.mrRevision >= 0
        ? AppController.sentryTarget(root.taskId) : ({})
    readonly property string targetKey: String(root.target.key || "")
    readonly property string group: String(root.target.shortId || root.target.groupId || "")
    readonly property bool busy: root.target.busy === true
    readonly property bool enabledRead: root.target.enabled === true
    property var incident: ({})
    property string failure: ""
    property bool expanded: false
    readonly property var frames: root.incident.frames || []
    function reset() {
        root.incident = {};
        root.failure = "";
        root.expanded = false;
        if (decision) decision.currentIndex = 0;
    }
    onTargetKeyChanged: root.reset()
    onEnabledReadChanged: if (!root.enabledRead) root.reset()
    Connections {
        target: AppController
        function onSentryEventReady(taskId, targetKey, event, error) {
            if (taskId !== root.taskId || targetKey !== root.targetKey) return;
            root.reset();
            root.failure = error;
            if (!error && root.enabledRead) root.incident = event;
        }
    }

    function when(iso) {
        const d = new Date(String(iso || ""));
        return isNaN(d.getTime()) ? "" : Qt.formatDateTime(d, "yyyy-MM-dd hh:mm:ss");
    }

    component Line: Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }

    Line {
        color: Theme.text
        font.weight: Theme.fwTitle
        text: ["Sentry", root.target.project, root.group, I18n.t("sentry.readOnly")].filter(Boolean).join(" · ")
    }
    Line {
        visible: text.length > 0
        text: [root.target.count ? I18n.t("sentry.events").arg(root.target.count) : "",
               root.target.users ? I18n.t("sentry.users").arg(root.target.users) : "",
               root.target.seen ? I18n.t("sentry.lastSeen").arg(root.when(root.target.seen)) : ""].filter(Boolean).join(" · ")
    }
    PillButton {
        objectName: "sentry-read-event"
        visible: root.enabledRead
        enabled: !root.busy
        text: I18n.t(root.busy ? "sentry.loading" : root.incident.eventId ? "sentry.refresh" : "sentry.open")
        onClicked: {
            root.reset();
            AppController.fetchSentryEvent(root.taskId, root.targetKey);
        }
    }
    Line {
        visible: !root.enabledRead || !!root.failure
        color: root.failure ? Theme.danger : Theme.textMuted
        text: root.failure || I18n.t("sentry.mismatch")
    }
    ColumnLayout {
        Layout.fillWidth: true
        visible: !!root.incident.eventId && root.enabledRead
        spacing: Theme.spXs
        Line {
            text: [root.incident.type, root.incident.environment,
                   root.incident.release || I18n.t("sentry.noRelease"), root.when(root.incident.seen)].filter(Boolean).join(" · ")
            color: Theme.text
        }
        Line {
            text: [root.incident.eventId, I18n.t("sentry.checked").arg(root.when(root.incident.checked))].join(" · ")
        }
        Line {
            objectName: "sentry-frames"
            visible: root.frames.length > 0
            text: (root.expanded ? root.frames : root.frames.slice(0, 3)).join("\n")
            font.family: Theme.fontMono
            color: Theme.text
        }
        PillButton {
            small: true
            visible: root.frames.length > 3
            text: I18n.t(root.expanded ? "sentry.collapse" : "sentry.expand")
            onClicked: root.expanded = !root.expanded
        }
        AppComboBox {
            id: decision
            objectName: "sentry-decision"
            Layout.fillWidth: true
            model: [I18n.t("sentry.decision"), I18n.t("sentry.investigate"), I18n.t("sentry.watch"), I18n.t("sentry.fixed"), I18n.t("sentry.ignore")]
            currentIndex: 0
        }
        PillButton {
            objectName: "sentry-record"
            visible: decision.currentIndex > 0
            text: I18n.t("sentry.record")
            onClicked: {
                const facts = [root.group, root.incident.eventId, root.incident.release, root.incident.environment, root.when(root.incident.seen)]
                    .filter(Boolean).map(s => String(s).replace(/[\x60\r\n]/g, " ")).join(" · ");
                root.recordDecision(root.targetKey, "Sentry \x60" + facts + "\x60 · " + decision.currentText);
                decision.currentIndex = 0;
            }
        }
    }
}
