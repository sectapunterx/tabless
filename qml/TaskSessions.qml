pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp

// The timer's sessions (APP-251), under the document's Time: each run with
// its day and hours, editable when a timer was forgotten on or off, and a
// session added by hand. What was tracked before sessions existed is one line
// with no date. Only completed, dated sessions can be submitted to Jira.
ColumnLayout {
    id: root
    objectName: "task-doc-sessions"

    property string taskId: ""
    property int rev: 0

    readonly property var sessions: root.rev >= 0 && root.taskId.length > 0 ? AppController.taskSessions(root.taskId, root._open) : []
    property bool _open: false
    // The session being edited ("" = none, "new" = adding one).
    property string _editId: ""
    readonly property var sources: root._open && root.taskId && root.rev >= 0 && AppController.mrRevision >= 0
        ? AppController.worklogSources(root.taskId) : []
    onTaskIdChanged: {
        worklog.close();
        root._open = false;
        root._editId = "";
    }

    WorklogDialog { id: worklog }

    Connections {
        target: root.Window.window
        ignoreUnknownSignals: true
        function onJournalRequested(id) { if (root.taskId === id) root._open = true; }
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { worklog.close(); root._editId = ""; root._open = false; }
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
        implicitHeight: togRow.implicitHeight
        Row {
            id: togRow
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
        ClickArea { id: togCA; label: I18n.count(root.sessions.length, "local.sessions.count"); onActivated: root._open = !root._open }
    }

    Repeater {
        model: root._open ? root.sessions : []
        delegate: RowLayout {
            id: ses
            required property var modelData
            required property int index
            objectName: "task-doc-session-" + ses.index
            Layout.fillWidth: true
            spacing: Theme.spSm
            Text {
                visible: root._editId !== ses.modelData.id
                Layout.fillWidth: true
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: root._labelSpan(ses.modelData) + (ses.modelData.overlaps ? " · " + I18n.t("local.sessions.overlap") : "")
                wrapMode: Text.Wrap
                color: ses.modelData.overlaps ? Theme.signalNow : Theme.textMuted
                font.family: Theme.fontUi
                font.features: Theme.tabularNums
                font.pixelSize: Theme.fsXs
                ClickArea {
                    enabled: !ses.modelData.undated && !ses.modelData.worklogPending
                    label: parent.text
                    tip: I18n.t("local.sessions.editTip")
                    onActivated: root._editId = ses.modelData.id
                }
            }
            DesktopField {
                visible: root._editId === ses.modelData.id
                Layout.fillWidth: true
                text: ses.modelData.undated ? "" : root._span(ses.modelData)
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                color: Theme.text
                padding: 0
                leftPadding: Theme.spXs
                background: Rectangle { radius: Theme.radiusSm; color: Theme.panel2; border.width: 1; border.color: Theme.focusRing }
                onVisibleChanged: if (visible) { forceActiveFocus(); selectAll(); }
                onAccepted: if (root._apply(text, ses.modelData.id)) root._editId = ""
                Keys.onEscapePressed: root._editId = ""
            }
            Text {
                textFormat: Text.PlainText
                text: I18n.fmtMinutes(Math.round(ses.modelData.seconds / 60))
                color: Theme.textDim
                font.family: Theme.fontUi
                font.features: Theme.tabularNums
                font.pixelSize: Theme.fsXs
            }
            Text {
                objectName: "task-session-jira-" + ses.index
                visible: !ses.modelData.undated && root.sources.length > 0
                textFormat: Text.PlainText
                text: ses.modelData.worklogPending ? "Jira ?" : ses.modelData.worklogSeconds > 0 ? "Jira ✓" : "Jira…"
                color: jiraAction.hovered ? Theme.text : Theme.accent
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                ClickArea {
                    id: jiraAction
                    label: I18n.t("worklog.title")
                    tip: ses.modelData.worklogPending ? I18n.t("worklog.pending") : I18n.t("worklog.title")
                    onActivated: worklog.show(root.taskId, ses.modelData, root.sources)
                }
            }
            Text {
                textFormat: Text.PlainText
                text: "×"
                color: Theme.textDim
                font.pixelSize: Theme.fsSm
                ClickArea {
                    enabled: !ses.modelData.worklogPending
                    label: I18n.t("local.sessions.remove")
                    tip: ses.modelData.worklogSeconds > 0 ? I18n.t("worklog.localOnly") : label
                    onActivated: AppController.removeTaskSession(root.taskId, ses.modelData.id)
                }
            }
        }
    }

    Text {
        objectName: "task-doc-session-add"
        visible: (root._open || !root.sessions.length) && root._editId === ""
        textFormat: Text.PlainText
        text: "+ " + I18n.t("local.sessions.add")
        color: addCA.hovered ? Theme.text : Theme.textDim
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
        ClickArea { id: addCA; label: parent.text; onActivated: { root._open = true; root._editId = "new"; } }
    }
    DesktopField {
        id: newField
        objectName: "task-doc-session-new"
        visible: root._editId === "new"
        Layout.fillWidth: true
        placeholderText: I18n.t("local.sessions.ph")
        placeholderTextColor: Theme.textDim
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
        color: Theme.text
        leftPadding: Theme.spXs
        background: Rectangle { radius: Theme.radiusSm; color: Theme.panel2; border.width: 1; border.color: Theme.focusRing }
        onVisibleChanged: if (visible) { text = ""; forceActiveFocus(); }
        onAccepted: if (root._apply(text, "new")) root._editId = ""
        Keys.onEscapePressed: root._editId = ""
    }
}
