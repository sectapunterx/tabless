pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// The timer's sessions (APP-251), under the document's Time: each run with
// its day and hours, editable when a timer was forgotten on or off, and a
// session added by hand. What was tracked before sessions existed is one line
// with no date. Facts only: no ratio, no advice, no worklog to a tracker.
ColumnLayout {
    id: root
    objectName: "task-doc-sessions"

    property string taskId: ""
    property int rev: 0

    readonly property var sessions: root.rev >= 0 && root.taskId.length > 0 ? AppController.taskSessions(root.taskId) : []
    property bool _open: false
    // The session being edited ("" = none, "new" = adding one).
    property string _editId: ""

    spacing: Theme.spXs

    function _hm(d) { return I18n.fmtTime(d); }
    function _span(s) {
        if (s.undated) return I18n.t("local.sessions.before");
        return I18n.fmtDate(s.start, "dayMonth") + " " + root._hm(s.start) + "–" + root._hm(s.end);
    }
    // "9:00-10:30" or "8 Oct 9:00-10:30", read like the input.
    function _apply(text, sessionId, noteText) {
        const m = String(text).trim().match(/^(.*?)\s*(\d{1,2}[:.]\d{2})\s*[-–]\s*(\d{1,2}[:.]\d{2})$/);
        if (!m) return false;
        let day = new Date();
        if (m[1].length > 0) {
            const r = AppController.parseDateTime(m[1], new Date());
            if (!r || !r.ok) return false;
            day = r.start;
        }
        const at = (hm) => {
            const p = hm.replace(".", ":").split(":");
            return new Date(day.getFullYear(), day.getMonth(), day.getDate(), parseInt(p[0]), parseInt(p[1]));
        };
        const start = at(m[2]);
        let end = at(m[3]);
        if (end <= start) end = new Date(end.getTime() + 86400000);  // over midnight
        const note = String(noteText || "").trim();
        return sessionId === "new" ? AppController.addTaskSession(root.taskId, start, end, note)
                                   : AppController.updateTaskSession(root.taskId, sessionId, start, end, note);
    }
    function _export(fmt) {
        const now = new Date();
        const from = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 30);
        const out = AppController.exportTimesheet(fmt, from, now, false);
        AppController.copyToClipboard(out);
        AppController.showToast(I18n.t("local.sessions.exported").arg(fmt.toUpperCase()));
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
            ColumnLayout {
                visible: root._editId !== ses.modelData.id
                Layout.fillWidth: true
                spacing: 0
                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: root._span(ses.modelData)
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.features: Theme.tabularNums
                    font.pixelSize: Theme.fsXs
                    ClickArea {
                        enabled: !ses.modelData.undated
                        label: parent.text
                        tip: I18n.t("local.sessions.editTip")
                        onActivated: root._editId = ses.modelData.id
                    }
                }
                Text {
                    visible: String(ses.modelData.note || "").length > 0
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    text: String(ses.modelData.note || "")
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Math.max(9, Theme.fsXs - 1)
                }
            }
            ColumnLayout {
                visible: root._editId === ses.modelData.id
                Layout.fillWidth: true
                spacing: Theme.sp2xs
                DesktopField {
                    id: editSpanField
                    Layout.fillWidth: true
                    text: ses.modelData.undated ? "" : I18n.fmtDate(ses.modelData.start, "dayMonth") + " " + root._hm(ses.modelData.start) + "-" + root._hm(ses.modelData.end)
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    color: Theme.text
                    padding: 0
                    leftPadding: Theme.spXs
                    background: Rectangle { radius: Theme.radiusSm; color: Theme.panel2; border.width: 1; border.color: Theme.focusRing }
                    onVisibleChanged: if (visible) { forceActiveFocus(); selectAll(); }
                    onAccepted: if (root._apply(editSpanField.text, ses.modelData.id, editNoteField.text)) root._editId = ""
                    Keys.onEscapePressed: root._editId = ""
                }
                DesktopField {
                    id: editNoteField
                    Layout.fillWidth: true
                    text: String(ses.modelData.note || "")
                    placeholderText: I18n.t("local.sessions.notePh")
                    placeholderTextColor: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    color: Theme.text
                    padding: 0
                    leftPadding: Theme.spXs
                    background: Rectangle { radius: Theme.radiusSm; color: Theme.panel2; border.width: 1; border.color: Theme.border }
                    onAccepted: if (root._apply(editSpanField.text, ses.modelData.id, editNoteField.text)) root._editId = ""
                    Keys.onEscapePressed: root._editId = ""
                }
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
                textFormat: Text.PlainText
                text: "×"
                color: Theme.textDim
                font.pixelSize: Theme.fsSm
                ClickArea {
                    label: I18n.t("local.sessions.remove")
                    onActivated: AppController.removeTaskSession(root.taskId, ses.modelData.id)
                }
            }
        }
    }

    RowLayout {
        visible: root._open && root._editId !== "new"
        Layout.fillWidth: true
        spacing: Theme.spSm
        Text {
            objectName: "task-doc-session-add"
            textFormat: Text.PlainText
            text: "+ " + I18n.t("local.sessions.add")
            color: addCA.hovered ? Theme.text : Theme.textDim
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            ClickArea { id: addCA; label: parent.text; onActivated: root._editId = "new" }
        }
        Item { Layout.fillWidth: true }
        Text {
            objectName: "task-doc-session-export-csv"
            visible: root.sessions.length > 0
            textFormat: Text.PlainText
            text: I18n.t("local.sessions.exportCsv")
            color: csvCA.hovered ? Theme.text : Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            ClickArea { id: csvCA; label: parent.text; onActivated: root._export("csv") }
        }
        Text {
            objectName: "task-doc-session-export-md"
            visible: root.sessions.length > 0
            textFormat: Text.PlainText
            text: I18n.t("local.sessions.exportMd")
            color: mdCA.hovered ? Theme.text : Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            ClickArea { id: mdCA; label: parent.text; onActivated: root._export("markdown") }
        }
    }
    ColumnLayout {
        visible: root._editId === "new"
        Layout.fillWidth: true
        spacing: Theme.sp2xs
        DesktopField {
            id: newField
            objectName: "task-doc-session-new"
            Layout.fillWidth: true
            placeholderText: I18n.t("local.sessions.ph")
            placeholderTextColor: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            color: Theme.text
            leftPadding: Theme.spXs
            background: Rectangle { radius: Theme.radiusSm; color: Theme.panel2; border.width: 1; border.color: Theme.focusRing }
            onVisibleChanged: if (visible) { text = ""; newNoteField.text = ""; forceActiveFocus(); }
            onAccepted: if (root._apply(newField.text, "new", newNoteField.text)) root._editId = ""
            Keys.onEscapePressed: root._editId = ""
        }
        DesktopField {
            id: newNoteField
            objectName: "task-doc-session-new-note"
            Layout.fillWidth: true
            placeholderText: I18n.t("local.sessions.notePh")
            placeholderTextColor: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            color: Theme.text
            leftPadding: Theme.spXs
            background: Rectangle { radius: Theme.radiusSm; color: Theme.panel2; border.width: 1; border.color: Theme.border }
            onAccepted: if (root._apply(newField.text, "new", newNoteField.text)) root._editId = ""
            Keys.onEscapePressed: root._editId = ""
        }
    }
}
