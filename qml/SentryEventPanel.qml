pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import TodoCpp

// Sentry is read-only. The group survives offline, and an event is read
// explicitly. Only a decision the user chooses goes into their own notes.
ColumnLayout {
    id: root
    objectName: "sentry-event"
    property var api: AppController
    property string taskId: ""
    property int revision: 0
    signal recordDecision(string key, string note)
    spacing: Theme.spSm

    readonly property var target: root.api && root.revision >= 0 && root.taskId && root.api.mrRevision >= 0
        && root.api.pausedFeatures.length >= 0 && root.api.activeProfileId !== undefined && !!root.api.appSettings
        ? root.api.sentryTarget(root.taskId) : ({})
    readonly property string targetKey: String(root.target.key || "")
    readonly property string group: String(root.target.shortId || root.target.groupId || "")
    readonly property bool busy: root.target.busy === true
    readonly property bool enabledRead: !!root.targetKey && root.target.enabled === true
    property var incident: ({})
    property string failure: ""
    property bool expanded: false
    property string requested: ""
    readonly property var frames: root.incident.frames || []
    function keepFocus() {
        const focus = root.Window.activeFocusItem;
        for (let item = focus; item; item = item.parent) {
            if (item !== root) continue;
            Qt.callLater(() => {
                if (!root || !root.visible || !focus || root.Window.activeFocusItem !== focus || focus.visible) return;
                const next = root.enabledRead ? readEvent : connection;
                if (next.visible && next.enabled) next.forceActiveFocus(Qt.TabFocusReason);
            });
            break;
        }
    }
    function reset() {
        root.keepFocus();
        root.incident = {};
        root.failure = "";
        root.requested = "";
        root.expanded = false;
        if (decision) decision.currentIndex = 0;
    }
    function read() {
        if (!root.enabledRead || root.busy || root.requested) return;
        const now = root.api.sentryTarget(root.taskId);
        if (!now.enabled || now.busy || now.key !== root.targetKey) return;
        root.failure = "";
        root.requested = root.targetKey;
        root.api.fetchSentryEvent(root.taskId, root.targetKey);
    }
    function record() {
        if (root.busy || root.requested || !root.incident.eventId || decision.currentIndex <= 0) return;
        const now = root.api.sentryTarget(root.taskId);
        if (!now.enabled || now.key !== root.targetKey || now.busy) return;
        const facts = [root.group, root.incident.eventId, root.incident.release, root.incident.environment, root.when(root.incident.seen)]
            .filter(Boolean).map(s => String(s).replace(/[\x60\r\n]/g, " ")).join(" · ");
        root.recordDecision(root.targetKey, "Sentry \x60" + facts + "\x60 · " + decision.currentText);
        decision.currentIndex = 0;
        decision.forceActiveFocus(Qt.TabFocusReason);
    }
    onTaskIdChanged: root.reset()
    onTargetKeyChanged: root.reset()
    onEnabledReadChanged: {
        if (!root.enabledRead) root.reset();
        else root.keepFocus();
    }
    Connections {
        target: root.api
        function onActiveProfileChanged() { root.reset(); }
        function onSentryEventReady(taskId, targetKey, event, error) {
            if (taskId !== root.taskId || targetKey !== root.targetKey || targetKey !== root.requested || !root.enabledRead) return;
            root.requested = "";
            if (error || !event || !event.eventId) {
                root.failure = error || I18n.t("sentry.mismatch");
                return;
            }
            if (root.incident.eventId !== event.eventId) root.reset();
            root.failure = "";
            root.incident = event;
        }
    }

    function hasCount(value) {
        return value !== undefined && value !== null && String(value).trim() !== "";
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
        font.pixelSize: Theme.fsMd
        text: ["Sentry", root.target.project, root.group, I18n.t("sentry.readOnly")].filter(Boolean).join(" · ")
    }
    Line {
        visible: text.length > 0
        text: [root.hasCount(root.target.count) ? I18n.t("sentry.events").arg(root.target.count) : "",
               root.hasCount(root.target.users) ? I18n.t("sentry.users").arg(root.target.users) : "",
               root.when(root.target.seen) && root.when(root.target.seen) !== root.when(root.incident.seen)
                   ? I18n.t("sentry.lastSeen").arg(root.when(root.target.seen)) : ""].filter(Boolean).join(" · ")
    }
    PillButton {
        id: readEvent
        objectName: "sentry-read-event"
        visible: root.enabledRead
        primary: !root.incident.eventId && !root.busy && !root.requested
        enabled: !root.busy && !root.requested
        text: I18n.t(root.busy || root.requested ? "sentry.loading" : root.failure ? "sync.retry" : root.incident.eventId ? "sentry.refresh" : "sentry.open")
        onClicked: root.read()
    }
    Line {
        objectName: "sentry-event-error"
        visible: !root.enabledRead || !!root.failure
        color: root.failure ? Theme.danger : Theme.textMuted
        text: root.failure || I18n.t("sentry.mismatch")
    }
    PillButton {
        id: connection
        objectName: "sentry-settings"
        visible: !root.enabledRead
        text: I18n.t("sentry.connection")
        onClicked: root.api.trackerSettingsRequested("sentry", "int-card-sentry")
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
            text: [root.incident.eventId, root.when(root.incident.checked) ? I18n.t("sentry.checked").arg(root.when(root.incident.checked)) : ""]
                .filter(Boolean).join(" · ")
        }
        Rectangle {
            visible: root.frames.length > 0
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            color: Theme.panel2
            radius: Theme.radiusMd
            implicitHeight: trace.implicitHeight + 2 * Theme.spMd
            SelectableText {
                id: trace
                objectName: "sentry-frames"
                width: Math.max(0, parent.width - 2 * Theme.spMd)
                x: Theme.spMd
                y: Theme.spMd
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.Wrap
                font.pixelSize: Theme.fsSm
                text: (root.expanded ? root.frames : root.frames.slice(0, 3)).join("\n")
                font.family: Theme.fontMono
                color: Theme.text
            }
        }
        PillButton {
            small: true
            objectName: "sentry-frames-toggle"
            visible: root.frames.length > 3
            text: I18n.t(root.expanded ? "sentry.collapse" : "sentry.expand") + (root.expanded ? "" : " · " + root.frames.length)
            onClicked: root.expanded = !root.expanded
        }
        GridLayout {
            Layout.fillWidth: true
            columns: root.width < Theme.px(520) ? 1 : 2
            columnSpacing: Theme.spSm
            rowSpacing: Theme.spSm
            AppComboBox {
                id: decision
                objectName: "sentry-decision"
                Accessible.name: I18n.t("sentry.decision")
                enabled: !root.busy && !root.requested
                Layout.fillWidth: true
                model: [I18n.t("sentry.decision"), I18n.t("sentry.investigate"), I18n.t("sentry.watch"), I18n.t("sentry.fixed"), I18n.t("sentry.ignore")]
                currentIndex: 0
            }
            PillButton {
                objectName: "sentry-record"
                primary: true
                visible: decision.currentIndex > 0
                text: I18n.t("sentry.record")
                enabled: !root.busy && !root.requested
                onClicked: root.record()
            }
        }
    }
}
