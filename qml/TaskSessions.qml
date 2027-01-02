pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp
import "TaskFormDraft.js" as Form

// The timer's sessions (APP-251), under the document's Time: each run with
// its day and hours, editable when a timer was forgotten on or off, and a
// session added by hand. What was tracked before sessions existed is one line
// with no date. Only completed, dated sessions can be submitted to Jira.
ColumnLayout {
    id: root
    objectName: "task-doc-sessions"

    property string taskId: ""
    property int rev: 0
    signal revealRequested(Item field)

    readonly property var sessions: root.rev >= 0 && root.taskId.length > 0 ? AppController.taskSessions(root.taskId, root._open) : []
    property bool _open: false
    // The session being edited ("" = none, "new" = adding one).
    property string _editId: ""
    property var _form: null
    property Item manualHost: null
    property string _original: ""
    property string _revision: ""
    readonly property var _selected: root._editId && root._editId !== "new"
                                       ? root.sessions.find(s => s.id === root._editId) || null : null
    readonly property bool _changed: !!root._editId && root._editId !== "new"
                                      && root._revision !== root._stamp(root._selected)
    function _stamp(session) {
        return session ? JSON.stringify([session.id, session.start, session.end,
            session.worklogSeconds || 0, !!session.worklogPending]) : "";
    }
    function beginEdit(id) {
        if (root._editId || !root.taskId) return;
        const selected = id === "new" ? null : root.sessions.find(s => s.id === id);
        if (id !== "new" && (!selected || selected.undated || selected.worklogPending)) return;
        const form = Form.context(AppController, root.taskId, "session", id);
        if (!form) return;
        const draft = Form.snapshot(AppController, form);
        root._open = true;
        root._original = selected ? root._span(selected) : "";
        root._revision = draft.origin || root._stamp(selected);
        root._editId = id;
        newField.text = draft.text || root._original;
        root._form = form;
        newField.forceActiveFocus();
        root.revealRequested(sessionForm);
        if (draft.text) newField.cursorPosition = newField.length;
        else newField.selectAll();
    }
    function stash() {
        stashTimer.stop();
        if (!root._form || !newField) return;
        Form.store(AppController, root._form, newField.text === root._original ? "" : newField.text, root._revision);
    }
    function finish(keep) {
        if (!root._editId) return false;
        if (keep) root.stash();
        else Form.clear(AppController, root._form);
        root._form = null;
        newField.focus = false;
        root._editId = "";
        newField.clear();
        return true;
    }
    function handleBack() {
        if (!root._editId) return false;
        root.dismiss(true);
        return true;
    }
    function dismiss(keep) {
        const id = root._editId;
        root.finish(keep);
        if (id !== "new") {
            for (let i = 0; i < sessionRows.count; ++i) {
                const row = sessionRows.itemAt(i) as SessionRow;
                if (row && row.modelData.id === id && row.returnFocus()) return;
            }
        }
        if (addCA.visible) {
            addCA.forceActiveFocus(Qt.OtherFocusReason);
            root.revealRequested(addCA);
        }
    }
    function submit() {
        if (!root._form || newField.inputMethodComposing || !Form.current(AppController, root._form)) return;
        if (root._changed) return;
        if (!root._apply(newField.text, root._editId)) {
            newField.forceActiveFocus();
            return;
        }
        root.dismiss(false);
    }
    Timer { id: stashTimer; interval: 450; onTriggered: root.stash() }
    Component.onDestruction: root.stash()
    Connections { target: Qt.application; function onAboutToQuit() { root.stash(); } }
    readonly property var sources: root._open && root.taskId && root.rev >= 0 && AppController.mrRevision >= 0
        ? AppController.worklogSources(root.taskId) : []
    onTaskIdChanged: {
        if (root.worklog) root.worklog.close();
        root.finish(true);
        root._open = false;
    }
    onVisibleChanged: if (!visible && root._editId) root.finish(true)

    readonly property WorklogDialog worklog: worklogLoader.item as WorklogDialog
    Loader {
        id: worklogLoader
        active: false
        visible: false
        source: "WorklogDialog.qml"
    }

    Connections {
        target: root.Window.window
        ignoreUnknownSignals: true
        function onJournalRequested(id) { if (root.taskId === id) root._open = true; }
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { if (root.worklog) root.worklog.close(); root.finish(true); root._open = false; }
    }

    spacing: Theme.spXs

    function _day(d) { return Qt.formatDate(d, "yyyy-MM-dd"); }
    function _hm(d) { return I18n.fmtTime(d); }
    function _labelSpan(s) {
        if (s.undated) return I18n.t("local.sessions.before");
        return I18n.fmtDateTime(s.start, "dayMonthYear") + "–"
            + (root._day(s.start) === root._day(s.end) ? I18n.fmtTime(s.end) : I18n.fmtDateTime(s.end, "dayMonthYear"));
    }
    // The edit field uses unambiguous ISO day keys and the selected clock.
    function _span(s) {
        if (s.undated) return I18n.t("local.sessions.before");
        const otherDay = root._day(s.start) === root._day(s.end) ? "" : root._day(s.end) + " ";
        return root._day(s.start) + " " + root._hm(s.start) + "–" + otherDay + root._hm(s.end);
    }
    function _apply(text, sessionId) {
        if (root._save(text, sessionId)) return true;
        AppController.showToast(I18n.t("local.sessions.invalid"));
        return false;
    }
    function _isoDay(iso) {
        const parts = iso.split("-").map(Number);
        const date = new Date(parts[0], parts[1] - 1, parts[2]);
        return root._day(date) === iso ? date : new Date(NaN);
    }
    function _save(text, sessionId) {
        const m = String(text).trim().match(/^(.*?)\s*(\d{1,2}[:.]\d{2}(?:\s*[ap]m)?)\s*[-–]\s*(?:(\d{4}-\d\d-\d\d)\s+)?(\d{1,2}[:.]\d{2}(?:\s*[ap]m)?)$/i);
        if (!m) return false;
        const old = sessionId === "new" ? null : root.sessions.find(s => s.id === sessionId);
        if (sessionId !== "new" && !old) return false;
        if (old && root._span(old) === String(text).trim()) return true; // Keep original sub-minute precision.
        let day = old && !old.undated ? old.start : new Date();
        if (m[1]) {
            if (/^\d{4}-\d\d-\d\d$/.test(m[1])) day = root._isoDay(m[1]);
            else {
                const r = AppController.parseDateTime(m[1], new Date());
                if (!r || !r.ok) return false;
                day = r.start;
            }
        }
        const at = (date, hm, offset) => {
            const suffix = hm.slice(-2).toLowerCase();
            const p = hm.replace(/\s*[ap]m$/i, "").replace(".", ":").split(":").map(Number);
            if (suffix === "am" || suffix === "pm") {
                if (p[0] < 1 || p[0] > 12) return null;
                p[0] = p[0] % 12 + (suffix === "pm" ? 12 : 0);
            }
            if (p[0] > 23 || p[1] > 59 || isNaN(date.getTime())) return null;
            const result = new Date(date.getFullYear(), date.getMonth(), date.getDate() + offset, p[0], p[1]);
            return result.getHours() === p[0] && result.getMinutes() === p[1] ? result : null;
        };
        const start = at(day, m[2], 0);
        const endDay = m[3] ? root._isoDay(m[3]) : day;
        let end = at(endDay, m[4], 0);
        if (!start || !end) return false;
        if (!m[3] && end < start) end = at(day, m[4], 1); // Next local day, including DST changes.
        if (!end || end <= start) return false;
        return sessionId === "new" ? AppController.addTaskSession(root.taskId, start, end)
                                   : AppController.updateTaskSession(root.taskId, sessionId, start, end);
    }

    Item {
        objectName: "task-doc-sessions-toggle"
        visible: root.sessions.length > 0 || root._open
        implicitWidth: togRow.implicitWidth
        implicitHeight: Math.max(Theme.px(24), togRow.implicitHeight)
        Row {
            id: togRow
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.sp2xs
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                name: root._open ? "chevron-down" : "chevron-right"
                size: Theme.iconSize - 2
                color: togCA.hovered ? Theme.text : Theme.textDim
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: I18n.count(root.sessions.length, "local.sessions.count")
                color: togCA.hovered ? Theme.text : Theme.textDim
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
        }
        ClickArea {
            id: togCA
            label: I18n.count(root.sessions.length, "local.sessions.count")
            onActivated: {
                if (root._open) root.finish(true);
                root._open = !root._open;
            }
        }
    }

    Repeater {
        id: sessionRows
        model: root._open ? root.sessions : []
        delegate: SessionRow {}
    }
    component SessionRow: RowLayout {
        id: ses
        required property var modelData
        required property int index
        objectName: "task-doc-session-" + ses.index
        function returnFocus(): bool {
            if (!ses.visible || !editTime.enabled) return false;
            editTime.forceActiveFocus(Qt.OtherFocusReason);
            root.revealRequested(ses);
            return true;
        }
        Layout.fillWidth: true
        spacing: Theme.spSm
        Text {
            objectName: "task-session-span-" + ses.index
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.minimumHeight: Theme.px(24)
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: root._labelSpan(ses.modelData) + (ses.modelData.overlaps ? " · " + I18n.t("local.sessions.overlap") : "")
            wrapMode: Text.Wrap
            color: ses.modelData.overlaps ? Theme.signalNow : Theme.textMuted
            font.family: Theme.fontUi
            font.features: Theme.tabularNums
            font.pixelSize: Theme.fsXs
            ClickArea {
                id: editTime
                enabled: !root._editId && !ses.modelData.undated && !ses.modelData.worklogPending
                label: parent.text
                tip: I18n.t("local.sessions.editTip")
                onActivated: root.beginEdit(ses.modelData.id)
            }
        }
        Text {
            textFormat: Text.PlainText
            text: ses.modelData.seconds % 60 ? I18n.fmtElapsed(ses.modelData.seconds)
                                              : I18n.fmtMinutes(ses.modelData.seconds / 60)
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.features: Theme.tabularNums
            font.pixelSize: Theme.fsXs
        }
        Text {
            objectName: "task-session-jira-" + ses.index
            Layout.minimumHeight: Theme.px(24)
            verticalAlignment: Text.AlignVCenter
            visible: !root._editId && !ses.modelData.undated && root.sources.length > 0
            textFormat: Text.PlainText
            text: ses.modelData.worklogPending ? "Jira ?" : ses.modelData.worklogSeconds > 0 ? "Jira ✓" : "Jira…"
            color: jiraAction.hovered ? Theme.text : Theme.accent
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            ClickArea {
                id: jiraAction
                label: I18n.t("worklog.title")
                tip: ses.modelData.worklogPending ? I18n.t("worklog.pending") : I18n.t("worklog.title")
                    onActivated: {
                        worklogLoader.active = true;
                        if (root.worklog) root.worklog.show(root.taskId, ses.modelData, root.sources);
                    }
            }
        }
        Text {
            visible: !root._editId
            Layout.minimumHeight: Theme.px(24)
            Layout.minimumWidth: Theme.px(24)
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            text: "×"
            color: removeCA.hovered || removeCA.keyboardFocused ? Theme.danger : Theme.textMuted
            font.pixelSize: Theme.fsSm
            ClickArea {
                id: removeCA
                enabled: !ses.modelData.worklogPending
                label: I18n.t("local.sessions.remove")
                tip: ses.modelData.worklogSeconds > 0 ? I18n.t("worklog.localOnly") : label
                onActivated: AppController.removeTaskSession(root.taskId, ses.modelData.id)
            }
        }
    }

    Text {
        parent: root.manualHost || root
        objectName: "task-doc-session-add"
        Layout.minimumHeight: Theme.px(28)
        verticalAlignment: Text.AlignVCenter
        visible: root.visible && root._editId === ""
        textFormat: Text.PlainText
        text: "+ " + I18n.t(root.manualHost ? "local.sessions.manual" : "local.sessions.add")
        color: addCA.hovered || addCA.keyboardFocused ? Theme.text : Theme.textMuted
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        ClickArea { id: addCA; label: I18n.t("local.sessions.add"); tip: label; onActivated: root.beginEdit("new") }
    }
    GridLayout {
        id: sessionForm
        objectName: "task-session-form"
        Layout.fillWidth: true
        visible: !!root._editId
        columns: root.width >= Theme.px(520) && !root._changed ? 2 : 1
        rowSpacing: Theme.spXs
        columnSpacing: Theme.spSm
        onHeightChanged: if (visible && root._editId) root.revealRequested(sessionForm)
        DesktopField {
            id: newField
            objectName: root._editId === "new" ? "task-doc-session-new" : "task-doc-session-edit"
            visible: !!root._editId
            Layout.fillWidth: true
            Accessible.name: root._editId === "new" ? I18n.t("local.sessions.add") : I18n.t("local.sessions.editTip")
            placeholderText: I18n.t("local.sessions.ph")
            placeholderTextColor: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            color: Theme.text
            leftPadding: Theme.spXs
            background: Rectangle { radius: Theme.radiusSm; color: Theme.panel2; border.width: 1; border.color: Theme.focusRing }
            onTextChanged: if (root._form && !inputMethodComposing) stashTimer.restart()
            onActiveFocusChanged: if (!activeFocus) root.stash()
            onAccepted: root.submit()
            Keys.onEscapePressed: root.handleBack()
        }
        Text {
            Layout.fillWidth: true
            visible: root._changed
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            text: I18n.t("ticket.session.changed")
            color: Theme.warning
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        RowLayout {
            visible: !!root._editId
            Layout.fillWidth: sessionForm.columns === 1
            spacing: Theme.spXs
            PillButton {
                objectName: "task-session-submit"
                small: true
                primary: true
                text: I18n.t(root._changed ? "ticket.session.new" : "common.save")
                enabled: !!newField.text.trim()
                onClicked: {
                    if (root._changed && Form.current(AppController, root._form)) {
                        if (root._apply(newField.text, "new")) root.dismiss(false);
                    } else root.submit();
                }
            }
            PillButton {
                small: true
                text: I18n.t("common.cancel")
                onClicked: root.dismiss(false)
            }
        }
    }
}
