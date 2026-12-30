pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "KeyRules.js" as KeyRules
import "TaskDates.js" as TaskDates
import "Reschedule.js" as Resched

// The day's summary (APP-190, X-Dlg-Recap "Итог дня"), from the end-of-day
// check in Settings → Safety net, or from the palette at any time:
//
//   Итог дня · чт, 8 окт
//   Закрыто 2 · в таймере 4 ч 10 мин · осталось разобрать 2
//   Оформление заказа: таймаут 10 с · ждёт платёжки
//   [Завтра] [Ближайшее окно] [Когда-нибудь] [Снять с плана]
//   Таймер «…» ещё идёт — остановить?
//
// Only facts. Nothing is moved, rescheduled or stopped on its own: a
// selected row has its four choices, a reviewed row its own Undo.
Popup {
    PopupArrival { popup: root }
    id: root
    objectName: "end-of-day"
    modal: true
    Overlay.modal: ModalScrim {}
    focus: true
    anchors.centerIn: Overlay.overlay
    parent: Overlay.overlay
    padding: 0
    // Wide enough for a row's four answers on one line (A2-30).
    width: Theme.popupWidth(Theme.px(678), Overlay.overlay)
    // Never taller than the window (A1-10, A2-30, A3-4): the leftovers
    // scroll between the facts and the timer line.
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

    property var summary: ({ closed: [], carryOver: [], timers: [] })
    // Seconds on the timer today; read with the summary.
    property int trackedSeconds: 0
    // Keep the original order while the review is open. A plan moved to
    // tomorrow drops out of the live summary unless its deadline is still due.
    property var _sessionRows: null
    readonly property var carryRows: root._sessionRows || root.summary.carryOver || []
    readonly property int remaining: root.carryRows.filter(r => !root.carried[r.id]).length
    readonly property var timerRows: root.summary.timers || []
    readonly property int closedCount: (root.summary.closed || []).length
    readonly property bool empty: root.closedCount === 0 && root.carryRows.length === 0
                                  && root.timerRows.length === 0 && root.trackedSeconds <= 0

    signal taskActivated(string id)
    signal journalRequested(string id)
    Connections {
        target: AppController
        function onActiveProfileChanged() { if (root.visible) root.close(); }
    }

    // The leftover under the keyboard (A2-31): j / k walk them, t / w / s / c
    // carry it, Enter opens it.
    property int cursor: 0
    // Keep a separate serial per action. Passing zero to undoEntry would
    // reverse whatever happened last, even if it belongs to a different task.
    property var carried: ({})
    property var _serials: ({})

    property string owner: ""
    property string notice: ""
    function validTarget(id) {
        if (!root.visible || (root.owner && root.owner !== AppController.activeProfileId)) return false;
        const index = root.carryRows.findIndex(r => r.id === id);
        const row = index < 0 ? null : carryRep.itemAt(index) as CarryRow;
        const t = AppController.taskById(id);
        const old = row && row.task;
        const due = task => Resched.valid(task.dueAt) ? task.dueAt.getTime() : null;
        if (t.id && old && old.status === t.status && old.someday === t.someday && old.title === t.title
                && due(old) === due(t) && old.dueHasTime === t.dueHasTime
                && Resched.planStamp(old) === Resched.planStamp(t)
                && Resched.sameDay(root.summary.date, AppController.today)) return true;
        const reviewed = root.carryRows.filter(r => root.carried[r.id]);
        root._read();
        root._sessionRows = reviewed.concat((root.summary.carryOver || []).filter(r => !root.carried[r.id]));
        root.notice = I18n.t("eod.changed");
        root.selectRow(root.carryRows.findIndex(r => !root.carried[r.id]));
        return false;
    }
    function stopTimer(timer) {
        if (!timer || !root.visible || (root.owner && root.owner !== AppController.activeProfileId)) return;
        const current = AppController.endOfDaySummary().timers.find(t => t.id === timer.id && t.profileId === timer.profileId);
        if (!current || !Resched.valid(timer.since) || current.since.getTime() !== timer.since.getTime()) {
            root.notice = I18n.t("today.timerChanged");
        } else {
            AppController.stopTaskTimer(timer.id, timer.profileId);
            root.notice = "";
        }
        root._read();
    }
    function _read() {
        root.summary = AppController.endOfDaySummary();
        root.trackedSeconds = Number(root.summary.trackedSeconds || 0);
    }
    function carry(id, mode) {
        if (root.carried[id] || !root.validTarget(id)) return;
        root.notice = "";
        const before = AppController.undoSerialForToast();
        if (AppController.carryTasks([id], mode) <= 0) {
            root.notice = I18n.t(mode === "window" ? "eod.noWindow" : "eod.changed");
            return;
        }
        const serial = AppController.undoSerialForToast();
        const c = Object.assign({}, root.carried);
        c[id] = mode;
        root.carried = c;
        const serials = Object.assign({}, root._serials);
        serials[id] = serial !== before ? serial : 0;
        root._serials = serials;
        root._read();
        const next = root.carryRows.findIndex((r, i) => i > root.cursor && !root.carried[r.id]);
        root.selectRow(next >= 0 ? next : root.carryRows.findIndex(r => !root.carried[r.id]));
    }
    function undoCarry(id) {
        if (!root.validTarget(id)) return;
        const serial = root._serials[id];
        if (!serial || !AppController.undoEntry(serial)) {
            root.notice = I18n.t("eod.undoExpired");
            const next = Object.assign({}, root._serials);
            delete next[id];
            root._serials = next;
            return;
        }
        root.notice = "";
        const c = Object.assign({}, root.carried);
        delete c[id];
        root.carried = c;
        root._read();
        root.selectRow(root.carryRows.findIndex(r => r.id === id));
    }
    function showNow() {
        if (root.visible) return;
        root.owner = AppController.activeProfileId;
        root.notice = "";
        root.carried = {};
        root._serials = {};
        root.cursor = 0;
        root._read();
        root._sessionRows = root.summary.carryOver || [];
        carryFlick.contentY = 0;
        root.open();
    }
    function selectRow(index) {
        root.cursor = index;
        root.contentItem.forceActiveFocus();
        root.revealCurrent();
        Qt.callLater(root.revealCurrent);
    }
    function revealCurrent() {
        if (root.cursor >= 0) root.reveal(carryRep.itemAt(root.cursor));
    }
    // Keeps `item` (inside the list) on the screen.
    function reveal(item) {
        if (!item) return;
        const p = item.mapToItem(carryCol, 0, 0);
        if (p.y < carryFlick.contentY) carryFlick.contentY = p.y;
        else if (p.y + item.height > carryFlick.contentY + carryFlick.height)
            carryFlick.contentY = Math.min(p.y + item.height - carryFlick.height, Math.max(0, carryFlick.contentHeight - carryFlick.height));
    }
    function moveCursor(d) {
        for (let i = root.cursor + d; i >= 0 && i < root.carryRows.length; i += d) {
            if (root.carried[root.carryRows[i].id]) continue;
            root.selectRow(i);
            return;
        }
    }
    readonly property var _keyModes: ({ "t": "tomorrow", "w": "window", "s": "someday", "c": "clear" })
    function _keyOf(e) {
        if (e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return "";
        return KeyRules.latinOf(e.text);
    }
    function _ours(e) {
        const k = root._keyOf(e);
        return (k.length === 1 && root._keyModes[k] !== undefined)
            || e.key === Qt.Key_Up || e.key === Qt.Key_Down
            || AppController.keyMatches("board.cursorDown", e.key, e.modifiers, e.text, e.nativeScanCode)
            || AppController.keyMatches("board.cursorUp", e.key, e.modifiers, e.text, e.nativeScanCode);
    }

    function factsLine() {
        const parts = [I18n.t("eod.fact.closed").arg(root.closedCount)];
        if (root.trackedSeconds >= 60)
            parts.push(I18n.t("eod.fact.timer").arg(I18n.fmtMinutes(Math.round(root.trackedSeconds / 60))));
        if ((root.summary.overlaps || []).length > 0) {
            parts.push(I18n.t("eod.elapsed").arg(I18n.fmtMinutes(Math.round(root.summary.elapsedSeconds / 60))));
        }
        parts.push(I18n.t("eod.remaining").arg(root.remaining));
        return parts.join(" · ");
    }
    function _statusOf(t) {
        if (!t || !t.id) return "";
        const sts = AppController.statuses;
        for (let i = 0; i < sts.length; i++)
            if (sts[i].id === t.status) return String(sts[i].name);
        return "";
    }
    function openTask(id) {
        root.close();
        root.taskActivated(id);
    }

    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: 0
        focus: true
        Keys.onShortcutOverride: (e) => { if (root._ours(e)) e.accepted = true; }
        Keys.onPressed: (e) => {
            const k = root._keyOf(e);
            // ↓ ↑ in either keymap, and the keymap's own down / up (j k in Vim).
            if (e.key === Qt.Key_Down || AppController.keyMatches("board.cursorDown", e.key, e.modifiers, e.text, e.nativeScanCode)) { root.moveCursor(1); e.accepted = true; return; }
            if (e.key === Qt.Key_Up || AppController.keyMatches("board.cursorUp", e.key, e.modifiers, e.text, e.nativeScanCode)) { root.moveCursor(-1); e.accepted = true; return; }
            const row = root.carryRows[root.cursor];
            if (!row || root.carried[row.id]) return;
            if (k.length === 1 && root._keyModes[k] !== undefined) {
                if (!e.isAutoRepeat) root.carry(row.id, root._keyModes[k]);
                e.accepted = true;
                return;
            }
            if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                root.openTask(row.id);
                e.accepted = true;
            }
        }

        Text {
            objectName: "end-of-day-title"
            Layout.topMargin: Theme.inset
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("eod.title").arg(I18n.fmtDate(root.summary.date || new Date(), "weekdayDay"))
            color: Theme.text
            font.family: Theme.fontDisplay
            font.pixelSize: Theme.fs2xl
            font.weight: Theme.fwHeading
            wrapMode: Text.Wrap
        }
        Text {
            objectName: "end-of-day-facts"
            Layout.topMargin: Theme.spXs
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: root.empty ? I18n.t("eod.empty") : root.factsLine()
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            wrapMode: Text.Wrap
        }

        ListView {
            id: overlaps
            objectName: "end-of-day-overlaps"
            Layout.fillWidth: true
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.topMargin: Theme.spXs
            Layout.preferredHeight: Math.min(count, root.parent && root.parent.height < Theme.px(440) ? 1 : 3) * Theme.px(26)
            visible: count > 0
            model: root.summary.overlaps || []
            clip: true
            ScrollBar.vertical: ThinScrollBar {}
            delegate: Text {
                id: overlap
                required property var modelData
                required property int index
                objectName: "end-of-day-overlap-" + index
                width: overlaps.width - Theme.spMd
                height: Theme.px(26)
                verticalAlignment: Text.AlignVCenter
                textFormat: Text.PlainText
                elide: Text.ElideRight
                text: I18n.t("local.sessions.overlap") + " · " + I18n.fmtTime(modelData.start)
                      + "–" + I18n.fmtTime(modelData.end) + " · " + modelData.id + " " + modelData.title
                color: Theme.signalNow
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                ClickArea {
                    label: overlap.text
                    onActivated: {
                        root.close();
                        root.journalRequested(overlap.modelData.id);
                    }
                }
            }
        }

        Flickable {
            id: carryFlick
            objectName: "end-of-day-scroll"
            visible: root.carryRows.length > 0
            Layout.topMargin: Theme.spLg
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: carryCol.implicitHeight
            Layout.minimumHeight: Math.min(carryCol.implicitHeight, Theme.px(70))
            contentWidth: width
            contentHeight: carryCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ThinScrollBar {}
            Column {
                id: carryCol
                objectName: "end-of-day-carryOver"
                x: Theme.inset
                width: carryFlick.width - 2 * Theme.inset
                spacing: Theme.spXs
                Repeater {
                    id: carryRep
                    model: root.carryRows
                    delegate: CarryRow {}
                    component CarryRow: Rectangle {
                        id: taskRow
                        required property var modelData
                        required property int index
                        // Both carry and undo re-read the summary. Keep the original row
                        // order while showing the new dates of the task.
                        readonly property var task: root.summary && taskRow.modelData.id
                                                    ? AppController.taskById(taskRow.modelData.id) : ({})
                        readonly property bool afterDue: {
                            const t = taskRow.task;
                            if (!t || !t.scheduledAt || !t.dueAt) return false;
                            const day = TaskDates.daysFrom(t.scheduledAt, t.dueAt);
                            return day > 0 || (day === 0 && !!t.scheduledHasTime && !!t.dueHasTime
                                              && new Date(t.scheduledAt).getTime() > new Date(t.dueAt).getTime());
                        }
                        readonly property string mode: root.carried[taskRow.modelData.id] || ""
                        readonly property bool reviewed: taskRow.mode.length > 0
                        readonly property bool current: !taskRow.reviewed && root.cursor === taskRow.index
                        readonly property string due: TaskDates.cardText(taskRow.task.dueAt, taskRow.task.dueHasTime, AppController.today)
                        readonly property string result: taskRow.reviewed
                            ? I18n.t("eod.result." + taskRow.mode)
                                + (taskRow.mode === "window" && Resched.valid(taskRow.task.scheduledAt)
                                    ? " · " + I18n.fmtDateTime(taskRow.task.scheduledAt, "weekdayDay") : "")
                                + (taskRow.due ? " · " + I18n.t("eod.dueUnchanged") : "")
                            : ""
                        readonly property string detail: {
                            const status = [taskRow.task.externalKey, root._statusOf(taskRow.task)].filter(Boolean).join(" · ");
                            if (!taskRow.due) return status;
                            const dueLabel = TaskDates.daysFrom(taskRow.task.dueAt, AppController.today) < 0
                                           ? taskRow.due : I18n.t("list.due").arg(taskRow.due);
                            const detail = status ? status + " · " + dueLabel : dueLabel;
                            return taskRow.afterDue && !taskRow.reviewed ? detail + " · " + I18n.t("eod.afterDue") : detail;
                        }
                        objectName: "end-of-day-task-" + modelData.id
                        width: carryCol.width
                        readonly property int padding: taskRow.current ? Theme.spLg : Theme.spMd
                        implicitHeight: rowBody.implicitHeight + 2 * padding
                        color: taskRow.current ? Theme.workFill
                            : selectArea.hovered ? Theme.panel2 : "transparent"
                        border.width: taskRow.current ? 1 : 0
                        border.color: Theme.workEdge
                        radius: Theme.radiusLg

                        ColumnLayout {
                            id: rowBody
                            x: Theme.spLg
                            y: taskRow.padding
                            width: taskRow.width - 2 * Theme.spLg
                            spacing: Theme.spMd
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Theme.spSm
                                Item {
                                    Layout.fillWidth: true
                                    implicitHeight: taskLabel.implicitHeight
                                    RowLayout {
                                        id: taskLabel
                                        width: parent.width
                                        spacing: Theme.spMd
                                        StatusRing {
                                            visible: !taskRow.reviewed
                                            category: AppController.statusCategory(taskRow.task.status || "")
                                        }
                                        Icon {
                                            visible: taskRow.reviewed
                                            name: "check"
                                            color: Theme.success
                                        }
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: Theme.spXs
                                            Text {
                                                Layout.fillWidth: true
                                                text: taskRow.task.title || taskRow.modelData.title
                                                textFormat: Text.PlainText
                                                color: Theme.text
                                                font.family: Theme.fontUi
                                                font.pixelSize: taskRow.current ? Theme.fsLg : Theme.fsMd
                                                font.weight: taskRow.current ? Theme.fwHeading : Theme.fwBody
                                                wrapMode: Text.Wrap
                                                maximumLineCount: taskRow.current ? 3 : 2
                                                elide: Text.ElideRight
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                text: taskRow.detail
                                                textFormat: Text.PlainText
                                                color: Theme.textMuted
                                                font.family: Theme.fontUi
                                                font.pixelSize: Theme.fsSm
                                                wrapMode: Text.Wrap
                                            }
                                            Text {
                                                objectName: "end-of-day-status-" + taskRow.modelData.id
                                                visible: taskRow.reviewed
                                                Layout.fillWidth: true
                                                text: taskRow.result + (taskRow.afterDue ? " · " + I18n.t("eod.afterDue") : "")
                                                textFormat: Text.PlainText
                                                color: taskRow.afterDue ? Theme.warning : Theme.checkDoneText
                                                font.family: Theme.fontUi
                                                font.pixelSize: Theme.fsSm
                                                wrapMode: Text.Wrap
                                            }
                                        }
                                    }
                                    ClickArea {
                                        id: selectArea
                                        objectName: "end-of-day-select-" + taskRow.modelData.id
                                        label: taskRow.modelData.title + " · " + taskRow.detail
                                             + (taskRow.reviewed ? " · " + taskRow.result : "")
                                        showTip: false
                                        checkable: !taskRow.reviewed
                                        checked: taskRow.current
                                        onActivated: {
                                            if (taskRow.reviewed) root.openTask(taskRow.modelData.id);
                                            else root.selectRow(taskRow.index);
                                        }
                                        onActiveFocusChanged: if (activeFocus) root.reveal(taskRow)
                                    }
                                }
                                PillButton {
                                    visible: taskRow.reviewed && !!root._serials[taskRow.modelData.id]
                                    objectName: "end-of-day-undo-" + taskRow.modelData.id
                                    small: true
                                    text: I18n.t("undo.action")
                                    Accessible.name: text + " · " + taskRow.modelData.title
                                    onClicked: root.undoCarry(taskRow.modelData.id)
                                    onActiveFocusChanged: if (activeFocus) root.reveal(taskRow)
                                }
                                Item {
                                    visible: !taskRow.reviewed
                                    implicitWidth: Theme.chipH
                                    implicitHeight: Theme.chipH
                                    Icon {
                                        anchors.centerIn: parent
                                        name: "chevron-right"
                                        color: openArea.hovered ? Theme.text : Theme.textMuted
                                    }
                                    ClickArea {
                                        id: openArea
                                        objectName: "end-of-day-task-area-" + taskRow.modelData.id
                                        label: I18n.t("taskmenu.open") + " · " + taskRow.modelData.title
                                        onActivated: root.openTask(taskRow.modelData.id)
                                        onActiveFocusChanged: if (activeFocus) root.reveal(taskRow)
                                    }
                                }
                            }
                            Flow {
                                objectName: "end-of-day-carry-" + taskRow.modelData.id
                                visible: taskRow.current
                                Layout.fillWidth: true
                                spacing: Theme.spSm
                                Repeater {
                                    model: taskRow.current ? ["tomorrow", "window", "someday", "clear"] : []
                                    delegate: PillButton {
                                        required property string modelData
                                        required property int index
                                        objectName: "end-of-day-carry-" + modelData
                                        small: true
                                        primary: modelData === "tomorrow"
                                        text: I18n.t(({ tomorrow: "eod.tomorrow", window: "eod.window",
                                                        someday: "editor.someday", clear: "eod.clear" })[modelData])
                                        keyHint: ["T", "W", "S", "C"][index]
                                        onClicked: root.carry(taskRow.modelData.id, modelData)
                                        onActiveFocusChanged: if (activeFocus) root.reveal(this)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        Text {
            objectName: "end-of-day-keys"
            visible: root.remaining > 0
            Layout.topMargin: Theme.spMd
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("eod.navigate")
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            wrapMode: Text.WordWrap
        }

        // A running timer, as a question with its answer one click away.
        ListView {
            id: timers
            objectName: "end-of-day-timers"
            visible: count > 0
            Layout.topMargin: Theme.spMd
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(count, 2) * Theme.px(36)
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ThinScrollBar {}
            model: root.timerRows
            delegate: RowLayout {
                id: timerLine
                required property int index
                required property var modelData
                objectName: "end-of-day-timer-" + modelData.id
                width: timers.width - Theme.spMd
                height: Theme.px(36)
                spacing: Theme.spSm
                Text {
                    id: timerFact
                    Layout.fillWidth: true
                    text: [timerLine.modelData.profile, timerLine.modelData.title,
                        I18n.t("eod.since").arg(I18n.fmtTime(timerLine.modelData.since))].filter(Boolean).join(" · ")
                    textFormat: Text.PlainText
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    elide: Text.ElideRight
                }
                PillButton {
                    objectName: "end-of-day-stop-" + timerLine.modelData.id
                    small: true
                    text: I18n.t("eod.stopTimer")
                    Accessible.name: text + " · " + timerFact.text
                    actionHint: timerFact.text
                    onActiveFocusChanged: if (activeFocus) timers.positionViewAtIndex(timerLine.index, ListView.Contain)
                    onClicked: root.stopTimer(timerLine.modelData)
                }
            }
        }
        RowLayout {
            Layout.margins: Theme.inset
            Layout.fillWidth: true
            spacing: Theme.spMd
            Text {
                Layout.fillWidth: true
                text: root.notice || (root.carryRows.length > 0 ? I18n.t("eod.planOnly") : "")
                textFormat: Text.PlainText
                color: root.notice ? Theme.warning : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.WordWrap
            }
            PillButton {
                objectName: "end-of-day-close"
                text: I18n.t("common.close")
                onClicked: root.close()
            }
        }
    }
}
