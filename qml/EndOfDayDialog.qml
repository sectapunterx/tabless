pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "KeyRules.js" as KeyRules
import "TaskDates.js" as TaskDates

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
    width: Math.min(Theme.px(610), (parent ? parent.width : Theme.px(610)) - 2 * Theme.spLg)
    // Never taller than the window (A1-10, A2-30, A3-4): the leftovers
    // scroll between the facts and the timer line.
    height: Math.min(implicitHeight, (parent ? parent.height : implicitHeight) - 2 * Theme.sp3xl)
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

    // The leftover under the keyboard (A2-31): j / k walk them, t / w / s / c
    // carry it, Enter opens it.
    property int cursor: 0
    // Keep a separate serial per action. Passing zero to undoEntry would
    // reverse whatever happened last, even if it belongs to a different task.
    property var carried: ({})
    property var _serials: ({})

    function _read() {
        root.summary = AppController.endOfDaySummary();
        root.trackedSeconds = AppController.trackedSecondsOn(root.summary.date || new Date());
    }
    function carry(id, mode) {
        if (root.carried[id]) return;
        const before = AppController.undoSerialForToast();
        if (AppController.carryTasks([id], mode) <= 0) return;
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
        const serial = root._serials[id];
        if (!serial || !AppController.undoEntry(serial)) return;
        const c = Object.assign({}, root.carried);
        delete c[id];
        root.carried = c;
        root._read();
        root.selectRow(root.carryRows.findIndex(r => r.id === id));
    }
    function showNow() {
        root.carried = {};
        root._serials = {};
        root.cursor = 0;
        root._read();
        AppController.refreshEndOfDayFindings();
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
    readonly property var _keyModes: ({ "t": "tomorrow", "w": "window", "s": "someday", "c": "clear", "d": "done" })
    function markDone(id) {
        if (root.carried[id]) return;
        const before = AppController.undoSerialForToast();
        AppController.toggleDone([id]);
        const serial = AppController.undoSerialForToast();
        const c = Object.assign({}, root.carried);
        c[id] = "done";
        root.carried = c;
        const serials = Object.assign({}, root._serials);
        serials[id] = serial !== before ? serial : 0;
        root._serials = serials;
        root._read();
        const next = root.carryRows.findIndex((r, i) => i > root.cursor && !root.carried[r.id]);
        root.selectRow(next >= 0 ? next : root.carryRows.findIndex(r => !root.carried[r.id]));
    }
    function _keyOf(e) {
        if (e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return "";
        return KeyRules.latinOf(e.text);
    }
    function _ours(e) {
        const k = root._keyOf(e);
        return k.length === 1 && (root._keyModes[k] !== undefined || k === "j" || k === "k");
    }

    function factsLine() {
        const parts = [I18n.t("eod.fact.closed").arg(root.closedCount)];
        if (root.trackedSeconds >= 60)
            parts.push(I18n.t("eod.fact.timer").arg(I18n.fmtMinutes(Math.round(root.trackedSeconds / 60))));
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
                if (k === "d") root.markDone(row.id);
                else root.carry(row.id, root._keyModes[k]);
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
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsLg
            font.weight: Theme.fwHeading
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

        Flickable {
            id: carryFlick
            objectName: "end-of-day-scroll"
            visible: root.carryRows.length > 0
            Layout.topMargin: Theme.spLg
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: carryCol.implicitHeight
            Layout.minimumHeight: Math.min(carryCol.implicitHeight, Theme.px(120))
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
                    delegate: Rectangle {
                        id: taskRow
                        required property var modelData
                        required property int index
                        readonly property var task: AppController.taskById(taskRow.modelData.id)
                        readonly property string mode: root.carried[taskRow.modelData.id] || ""
                        readonly property bool reviewed: taskRow.mode.length > 0
                        readonly property bool current: !taskRow.reviewed && root.cursor === taskRow.index
                        readonly property string due: TaskDates.cardText(taskRow.task.dueAt, taskRow.task.dueHasTime, AppController.today)
                        readonly property string result: taskRow.reviewed
                            ? I18n.t("eod.result." + taskRow.mode) + (taskRow.due ? " · " + I18n.t("eod.dueUnchanged") : "")
                            : ""
                        readonly property string detail: {
                            const status = root._statusOf(taskRow.task);
                            if (!taskRow.due) return status;
                            const dueLabel = TaskDates.daysFrom(taskRow.task.dueAt, AppController.today) < 0
                                           ? taskRow.due : I18n.t("list.due").arg(taskRow.due);
                            return status ? status + " · " + dueLabel : dueLabel;
                        }
                        objectName: "end-of-day-task-" + modelData.id
                        width: carryCol.width
                        implicitHeight: rowBody.implicitHeight + 2 * Theme.spMd
                        color: taskRow.current ? Theme.accentSoft : selectArea.hovered ? Theme.panel2 : "transparent"
                        radius: Theme.radiusMd

                        ColumnLayout {
                            id: rowBody
                            x: Theme.spLg
                            y: Theme.spMd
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
                                                text: taskRow.modelData.title
                                                textFormat: Text.PlainText
                                                color: Theme.text
                                                font.family: Theme.fontUi
                                                font.pixelSize: Theme.fsMd
                                                font.weight: taskRow.current ? Theme.fwHeading : Theme.fwBody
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
                                                text: taskRow.result
                                                textFormat: Text.PlainText
                                                color: Theme.checkDoneText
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
                                    model: taskRow.current ? ["tomorrow", "window", "someday", "clear", "done"] : []
                                    delegate: PillButton {
                                        required property string modelData
                                        required property int index
                                        objectName: "end-of-day-carry-" + modelData
                                        small: true
                                        solid: modelData === "tomorrow"
                                        text: I18n.t(({ tomorrow: "common.tomorrow", window: "eod.window",
                                                        someday: "editor.someday", clear: "eod.clear", done: "taskmenu.done" })[modelData])
                                        ToolTip.visible: hovered
                                        ToolTip.delay: 500
                                        ToolTip.text: text + "  " + ["T", "W", "S", "C", "D"][index]
                                        onClicked: modelData === "done" ? root.markDone(taskRow.modelData.id) : root.carry(taskRow.modelData.id, modelData)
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
            Layout.topMargin: Theme.spSm
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t(AppController.keymapScheme === "vim" ? "eod.keysHint" : "eod.keysHint.classic") + " · " + I18n.t("eod.keysHint.done")
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            wrapMode: Text.WordWrap
        }

        // Embedded EndOfDayFindings (git dirt, stashes, stale WIP tasks)
        ColumnLayout {
            id: eodFindingsBox
            objectName: "end-of-day-findings"
            readonly property var findings: root.summary.findings || ({})
            readonly property bool hasGit: (Number(findings.changedFiles || 0) > 0) || (Number(findings.stashes || 0) > 0)
            readonly property var stale: findings.staleTasks || []
            visible: hasGit || stale.length > 0
            Layout.topMargin: Theme.spMd
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            spacing: Theme.spXs
            Text {
                textFormat: Text.PlainText
                text: I18n.t("eod.findings.title")
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                font.weight: Theme.fwTitle
            }
            Text {
                objectName: "end-of-day-findings-git"
                visible: parent.hasGit
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t("eod.findings.git")
                          .arg(parent.findings.repo || "git")
                          .arg(Number(parent.findings.changedFiles || 0))
                          .arg(Number(parent.findings.stashes || 0))
                color: Theme.warning
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }
            Text {
                objectName: "end-of-day-findings-stale"
                visible: parent.stale.length > 0
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t("eod.findings.stale")
                          .arg(Number(parent.findings.staleDays || 3))
                          .arg(parent.stale.map(s => s.title || s.id).join(", "))
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
                ClickArea {
                    label: I18n.t("taskmenu.open")
                    onActivated: {
                        const first = eodFindingsBox.stale[0];
                        if (first && first.id) root.openTask(first.id);
                    }
                }
            }
        }

        // Tomorrow capacity preview
        Text {
            objectName: "end-of-day-tomorrow-cap"
            readonly property var cap: root.summary.tomorrowCapacity || ({})
            visible: !!root.summary.tomorrowCapacity
            Layout.topMargin: Theme.spSm
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("eod.tomorrow.title")
                      .arg(Number(cap.taskCount || 0))
                      .arg(I18n.fmtMinutes(Number(cap.estimateMinutes || 0)))
                      .arg(I18n.fmtMinutes(Number(cap.meetingMinutes || 0)))
                      .arg(I18n.fmtMinutes(Number(cap.freeMinutes || 0)))
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            wrapMode: Text.Wrap
        }

        Connections {
            target: AppController
            function onEndOfDayFindingsUpdated() {
                if (root.opened) root._read();
            }
        }

        // A running timer, as a question with its answer one click away.
        ColumnLayout {
            objectName: "end-of-day-timers"
            visible: root.timerRows.length > 0
            Layout.topMargin: Theme.spMd
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            spacing: Theme.spXs
            Repeater {
                model: root.timerRows
                delegate: Text {
                    id: timerLine
                    required property var modelData
                    objectName: "end-of-day-timer-" + modelData.id
                    Layout.fillWidth: true
                    text: I18n.t("eod.timerRunning").arg(timerLine.modelData.title)
                    textFormat: Text.PlainText
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    wrapMode: Text.Wrap
                    ClickArea {
                        objectName: "end-of-day-stop-" + timerLine.modelData.id
                        label: I18n.t("eod.stopTimer")
                        onActivated: {
                            AppController.stopTaskTimer(timerLine.modelData.id);
                            root._read();
                        }
                    }
                }
            }
        }
        RowLayout {
            Layout.margins: Theme.inset
            Layout.fillWidth: true
            spacing: Theme.spMd
            Text {
                Layout.fillWidth: true
                text: root.carryRows.length > 0 ? I18n.t("eod.planOnly") : ""
                textFormat: Text.PlainText
                color: Theme.textMuted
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
