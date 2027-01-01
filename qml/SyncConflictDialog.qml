pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "PlainText.js" as MdPlain

// A field changed both here and in the tracker since the last sync (APP-163),
// drawn as X/N-Dlg-Conflict (R2-032): one table, a row per field, "Yours" and
// "In <tracker>" side by side, the picked version outlined. Tabless never picks
// a side on its own: every row starts on the local value, and nothing happens
// until "Apply choice". Batch buttons change only the picks. "Later" leaves
// the card flagged. Keeping my status sends it only where writes are on
// (Settings → Trackers); taking the tracker's title or description keeps
// mine in the task's notes. One undo step.
//
//   SyncConflictDialog { id: conflictDlg }
//   conflictDlg.showFor(task)   // task: the card's task map, with `ticket`
Popup {
    PopupArrival { popup: root }
    id: root
    objectName: "sync-conflict"
    modal: true
    focus: true
    padding: 0
    anchors.centerIn: Overlay.overlay
    parent: Overlay.overlay
    width: Theme.popupWidth(Theme.px(hasText ? 996 : 786), Overlay.overlay)
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    readonly property bool compact: width < Theme.px(730) || (parent && parent.height < Theme.px(620))
    readonly property bool narrow: width < Theme.px(560)
    readonly property int inset: compact ? Theme.spLg : Theme.inset
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    Overlay.modal: ModalScrim {}
    background: ModalSurface {}

    property var task: ({})
    readonly property var _ticket: (root.task && root.task.ticket) ? root.task.ticket : ({})
    readonly property string _tracker: {
        const b = AppController.providerBadges[root._ticket.provider || ""] || ({});
        return b.name || root._ticket.provider || "";
    }
    // field → "mine" | "theirs"; every row starts on the local value.
    property var picks: ({})
    property string owner: ""
    property string address: ""
    property bool writable: false
    property bool expanded: false
    readonly property bool hasText: rows.some(r => r.field === "body" || r.field === "title")
    readonly property bool keepsStatus: writable && IntegrationActivity.canPublishStatus(_ticket)
                                         && rows.some(r => r.field === "status") && pickOf("status") === "mine"
    readonly property bool sendsStatus: keepsStatus && !IntegrationActivity.columnLock(_ticket)
    readonly property string destination: [_tracker, _ticket.project, _ticket.key].filter(Boolean).join(" · ")
    readonly property bool savesText: rows.some(r => root.pickOf(r.field) === "theirs" && (
         (r.field === "title" && !!root._ticket.remoteTitle && root.task.title !== root._ticket.remoteTitle)
         || (r.field === "body" && !!String(root.task.desc || "").trim() && root.task.desc !== (root._ticket.remoteBody || ""))))

    function copyValue(row, side) {
        if (!row || root.owner !== AppController.activeProfileId || !root.visible) return;
        const raw = side === "theirs" ? (row.remoteStatus || row.rawTheirs) : row.rawMine;
        const value = raw === undefined ? row[side] : raw;
        if (!value) {
            AppController.showToast(I18n.t("conflict.emptyValue"));
            return;
        }
        AppController.copyToClipboard(String(value));
        AppController.showToast(I18n.t("conflict.copied").arg(row.label));
    }
    function mappedStatus(ticket) {
        const name = root.statusName(ticket.remoteColumn);
        const remote = String(ticket.remoteStatus || "").trim();
        if (!remote) return name;
        if (name.toLowerCase() === remote.toLowerCase()) return remote;
        return ticket.remoteColumn ? remote + " → " + name : remote;
    }

    function showFor(t) {
        root.owner = AppController.activeProfileId;
        root.task = t || ({});
        root.address = AppController.trackerStatusKey(root.task.id || "");
        root.writable = AppController.trackerWriteEnabled(root._ticket.provider || "");
        root.picks = ({});
        root.expanded = false;
        root.open();
    }
    function pickOf(field) { return root.picks[field] === "theirs" ? "theirs" : "mine"; }
    function setPick(field, side) {
        const p = Object.assign({}, root.picks);
        p[field] = side;
        root.picks = p;
    }
    function pickAll(side) {
        const p = {};
        for (const r of root.rows) p[r.field] = side;
        root.picks = p;
    }
    // Keep source, local values and remote values from one comparison. A
    // background refresh or a profile switch must not retarget that choice.
    function comparison(t) {
        const k = t.ticket || {};
        return JSON.stringify([t.id, t.status, t.title, t.desc, t.priority, k.provider,
            k.key, k.project, k.issueType, k.url, k.conflicts, k.remoteStatus,
            k.remoteColumn, k.remoteTitle, k.remoteBody, k.remotePriority, k.gone, k.outOfScope, k.review]);
    }

    function statusName(id) {
        const list = AppController.statuses;
        for (let i = 0; i < list.length; i++) if (list[i].id === id) return list[i].name;
        return id || "—";
    }
    // "today 14:58", "yesterday 18:40", or a date with the time.
    function when(d) {
        if (!d || !d.getTime || isNaN(d.getTime())) return "";
        const today = AppController.today;
        const day = new Date(d.getFullYear(), d.getMonth(), d.getDate());
        const ref = new Date(today.getFullYear(), today.getMonth(), today.getDate());
        const diff = Math.round((ref - day) / 86400000);
        const time = I18n.fmtTime(d);
        if (diff === 0) return I18n.t("conflict.today").arg(time);
        if (diff === 1) return I18n.t("conflict.yesterday").arg(time);
        return I18n.fmtDateTime(d, "dayMonth");
    }
    readonly property string subtitle: {
        if (!root.opened && !root.visible) return "";
        const theirs = root.when(root._ticket.updatedAt);
        const iso = root.task && root.task.id ? AppController.lastLocalEditAt(root.task.id) : "";
        const mine = iso.length > 0 ? root.when(new Date(iso)) : "";
        if (mine.length > 0 && theirs.length > 0)
            return I18n.t("conflict.when").arg(mine).arg(root._tracker).arg(theirs);
        if (theirs.length > 0) return I18n.t("conflict.whenTheirs").arg(root._tracker).arg(theirs);
        return I18n.t("conflict.pick");
    }
    // A selected remote title or description archives the replaced text in this card's personal notes.
    readonly property string unchanged: {
        const t = root.task || ({});
        const parts = root.savesText ? [] : [I18n.t("conflict.unchanged.notes")];
        const due = t.dueAt;
        if (due && due.getTime && !isNaN(due.getTime()))
            parts.push(I18n.t("conflict.unchanged.due").arg(I18n.fmtDate(due, "weekdayDay")));
        const labels = (t.labels || []).map(l => l.id || l.name || String(l)).filter(s => s.length > 0);
        if (labels.length > 0) parts.push(I18n.t("conflict.unchanged.labels").arg(labels.join(", ")));
        parts.push(I18n.t("conflict.unchanged.links"));
        return (root.savesText ? I18n.t("conflict.keptInNotes") + "\n" : "")
            + I18n.t("conflict.unchanged").arg(parts.join(", "));
    }

    // One row per conflicting field: what Tabless has, what the tracker has.
    readonly property var rows: {
        const t = root.task || ({});
        const k = root._ticket;
        const fields = k.conflicts || [];
        const out = [];
        for (let i = 0; i < fields.length; ++i) {
            const f = fields[i];
            if (f === "title")
                out.push({ field: f, label: I18n.t("ticket.conflict.title"),
                           mine: String(t.title || ""), theirs: String(k.remoteTitle || "") });
            else if (f === "body")
                // A description is markdown: the cell reads it as prose,
                // not "`SyncTest…` падает" with its backticks (b-22).
                out.push({ field: f, label: I18n.t("ticket.conflict.body"),
                           rawMine: String(t.desc || ""), rawTheirs: String(k.remoteBody || ""),
                           mine: MdPlain.plain(t.desc, 160) || "—", theirs: MdPlain.plain(k.remoteBody, 160) || "—" });
            else if (f === "priority")
                out.push({ field: f, label: I18n.t("ticket.conflict.priority"),
                           mine: String(t.priority || "") || "—", theirs: String(k.remotePriority || "") || "—" });
            else if (f === "status")
                out.push({ field: f, label: I18n.t("ticket.conflict.status"),
                           mine: root.statusName(t.status), theirs: root.statusName(k.remoteColumn),
                           displayTheirs: root.mappedStatus(k), remoteStatus: String(k.remoteStatus || ""),
                           mineCat: AppController.statusCategory(t.status || ""),
                           theirsCat: AppController.statusCategory(k.remoteColumn || "") });
        }
        return out;
    }
    // Resolved everything: nothing left to show.
    onRowsChanged: if (root.opened && root.rows.length === 0) root.close()

    function apply() {
        if (!root.opened || !root.task || !root.task.id || !root.rows.length) return;
        const id = root.task.id;
        const fresh = AppController.taskById(id);
        if (root.owner !== AppController.activeProfileId || !fresh || !fresh.id
                || root.address !== AppController.trackerStatusKey(id)
                || root.writable !== AppController.trackerWriteEnabled(root._ticket.provider || "")
                || root.comparison(fresh) !== root.comparison(root.task)) {
            root.close();
            AppController.showToast(I18n.t("conflict.changed"));
            return;
        }
        const mine = [], theirs = [];
        for (const r of root.rows) {
            const side = root.pickOf(r.field);
            (side === "theirs" ? theirs : mine).push(r.field);
        }
        AppController.resolveTrackerConflictChoices(id, mine, theirs);
        root.close();
    }

    // The task map is a snapshot; the dialog follows the live row.
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            if (root.visible && root.owner !== AppController.activeProfileId) root.close();
        }
        function onTrackerConflictResolved(taskId) {
            if (!root.opened || !root.task || taskId !== root.task.id) return;
            root.close();
        }
    }

    property int _row: 0
    onOpened: {
        root._row = 0;
        compareBody.contentY = 0;
        compareBody.forceActiveFocus(Qt.TabFocusReason);
    }

    contentItem: ColumnLayout {
        spacing: 0
        Keys.onEscapePressed: event => {
            if (root.expanded) {
                root.expanded = false;
                compareBody.forceActiveFocus(Qt.TabFocusReason);
                Qt.callLater(compareBody.reveal);
            } else event.accepted = false;
        }
        Text {
            objectName: "sync-conflict-title"
            Layout.fillWidth: true
            Layout.topMargin: root.inset
            Layout.leftMargin: root.inset
            Layout.rightMargin: root.inset
            text: I18n.t("conflict.title").arg(root._ticket.displayKey || root._ticket.key || root.task.id || "").arg(root._tracker)
            textFormat: Text.PlainText
            color: Theme.text
            font.family: Theme.fontDisplay
            font.pixelSize: root.compact ? Theme.fsLg : Theme.typeStep(2)
            font.weight: Theme.fwHeading
            wrapMode: Text.Wrap
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: Theme.spXs
            Layout.leftMargin: root.inset
            Layout.rightMargin: root.inset
            spacing: Theme.spSm
            Text {
                objectName: "sync-conflict-sub"
                Layout.fillWidth: true
                text: root.subtitle
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }
            PillButton {
                objectName: "sync-conflict-details"
                visible: root.hasText
                small: true
                selected: root.expanded
                text: I18n.t(root.expanded ? "conflict.collapse" : "conflict.expand")
                onClicked: {
                    root.expanded = !root.expanded;
                    if (root.expanded) root._row = Math.max(0, root.rows.findIndex(r => r.field === "body"));
                    compareBody.forceActiveFocus(Qt.TabFocusReason);
                    Qt.callLater(compareBody.reveal);
                }
            }
        }

        // Headings stay above the two versions while the descriptions scroll.
        Row {
            id: grid
            Layout.fillWidth: true
            Layout.leftMargin: root.inset
            Layout.rightMargin: root.inset + Theme.spMd
            Layout.topMargin: Theme.spLg
            Layout.bottomMargin: Theme.spXs
            readonly property int labelW: root.narrow ? 0 : Math.round(width * (root.compact ? .20 : .16))
            readonly property int cellW: Math.floor((width - labelW) / 2)
            Item { width: grid.labelW; height: 1 }
            Repeater {
                model: ["mine", "theirs"]
                delegate: Item {
                    id: side
                    required property string modelData
                    readonly property bool mine: modelData === "mine"
                    width: grid.cellW
                    height: Math.max(heading.implicitHeight, pickAll.visible ? pickAll.implicitHeight : 0)
                    Text {
                        id: heading
                        visible: !pickAll.visible || !root.compact
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(0, parent.width - (pickAll.visible ? pickAll.width + Theme.spSm : 0))
                        leftPadding: Theme.spMd
                        textFormat: Text.PlainText
                        text: side.mine ? I18n.t("conflict.mine") : I18n.t("conflict.theirs").arg(root._tracker)
                        color: Theme.text
                        font.weight: Theme.fwHeading
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        wrapMode: Text.Wrap
                    }
                    PillButton {
                        id: pickAll
                        objectName: "sync-conflict-all-" + side.modelData
                        visible: root.rows.length > 1
                        anchors.right: root.compact ? undefined : parent.right
                        anchors.rightMargin: Theme.spSm
                        width: Math.min(implicitWidth, parent.width)
                        small: true
                        text: !root.compact ? I18n.t("conflict.selectColumn")
                              : side.mine ? I18n.t("conflict.allMine") : I18n.t("conflict.allTheirs").arg(root._tracker)
                        actionHint: side.mine ? I18n.t("conflict.allMine") : I18n.t("conflict.allTheirs").arg(root._tracker)
                        onClicked: root.pickAll(side.modelData)
                    }
                }
            }
        }
        Flickable {
            id: compareBody
            objectName: "sync-conflict-table"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: rowsCol.implicitHeight
            Layout.leftMargin: root.inset
            Layout.rightMargin: root.inset
            clip: true
            contentWidth: width
            contentHeight: rowsCol.implicitHeight
            onContentHeightChanged: if (root.opened) Qt.callLater(compareBody.reveal)
            boundsBehavior: Flickable.StopAtBounds
            activeFocusOnTab: true
            ScrollBar.vertical: ThinScrollBar { cue: true }
            function reveal() {
                const row = fields.itemAt(root._row);
                if (!row || !root.opened || height <= 0) return;
                const end = row.y + row.height;
                if (row.y < contentY || end > contentY + height)
                    contentY = Math.max(0, Math.min(contentHeight - height, row.y, end - height));
            }
            function choose(index, side) {
                if (!root.rows[index]) return;
                root._row = index;
                root.setPick(root.rows[index].field, side);
                compareBody.forceActiveFocus(Qt.OtherFocusReason);
            }
            function submit(event) {
                if (event.isAutoRepeat) return;
                // Sending is a separate, named action even when Return was
                // pressed before the user looked at the proposed choices.
                if (root.sendsStatus) applyButton.forceActiveFocus(Qt.TabFocusReason);
                else root.apply();
            }
            Keys.onUpPressed: { root._row = Math.max(0, root._row - 1); reveal(); }
            Keys.onDownPressed: { root._row = Math.min(root.rows.length - 1, root._row + 1); reveal(); }
            Keys.onLeftPressed: choose(root._row, "mine")
            Keys.onRightPressed: choose(root._row, "theirs")
            Keys.onShortcutOverride: event => {
                if (event.matches(StandardKey.Copy)) event.accepted = true;
            }
            Keys.onPressed: event => {
                if (event.matches(StandardKey.Copy)) {
                    event.accepted = true;
                    const entry = root.rows[root._row];
                    if (entry && !event.isAutoRepeat) root.copyValue(entry, root.pickOf(entry.field));
                    return;
                }
                if (event.modifiers !== Qt.NoModifier
                        || ![Qt.Key_PageDown, Qt.Key_PageUp, Qt.Key_Home, Qt.Key_End].includes(event.key)) return;
                const end = Math.max(0, contentHeight - height);
                const down = event.key === Qt.Key_PageDown || event.key === Qt.Key_End;
                contentY = event.key === Qt.Key_Home ? 0 : event.key === Qt.Key_End ? end
                         : Math.max(0, Math.min(end, contentY + (down ? .9 : -.9) * height));
                for (let i = down ? fields.count - 1 : 0; i >= 0 && i < fields.count; i += down ? -1 : 1) {
                    const row = fields.itemAt(i);
                    if (row && row.y < contentY + height && row.y + row.height > contentY) {
                        root._row = i;
                        break;
                    }
                }
                event.accepted = true;
            }
            Keys.onReturnPressed: event => submit(event)
            Keys.onEnterPressed: event => submit(event)
            Keys.onSpacePressed: if (root.hasText) { root.expanded = !root.expanded; Qt.callLater(compareBody.reveal); }

            Column {
                id: rowsCol
                width: grid.width
                spacing: Theme.sp2xs
                Repeater {
                    id: fields
                    model: root.rows
                    delegate: Item {
                        id: row
                        required property var modelData
                        required property int index
                        objectName: "sync-conflict-row-" + row.modelData.field
                        width: grid.width
                        readonly property int labelHeight: root.narrow ? fieldName.implicitHeight + 2 * Theme.spXs : 0
                        height: labelHeight + Math.max(mineCell.implicitHeight, theirsCell.implicitHeight,
                                                       root.narrow ? 0 : fieldName.implicitHeight + 2 * Theme.spSm)
                        readonly property string pick: root.pickOf(row.modelData.field)
                        readonly property bool cursor: compareBody.activeFocus && AppController.keyboardNavigation && root._row === index
                        Rectangle { width: parent.width; height: 1; color: Theme.border }
                        Text {
                            id: fieldName
                            width: root.narrow ? row.width : grid.labelW
                            rightPadding: Theme.spSm
                            y: root.narrow ? Theme.spXs : Math.round((row.height - height) / 2)
                            text: row.modelData.label
                            textFormat: Text.PlainText
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: root.narrow ? Theme.fsSm : Theme.fsMd
                            wrapMode: Text.Wrap
                        }
                        ConflictCell {
                            id: mineCell
                            objectName: "sync-conflict-mine-" + row.modelData.field
                            x: grid.labelW
                            y: row.labelHeight
                            width: grid.cellW
                            height: row.height - row.labelHeight
                            field: row.modelData.label
                            entry: row.modelData
                            source: "mine"
                            side: I18n.t("conflict.mine")
                            text: root.expanded && row.modelData.rawMine !== undefined ? row.modelData.rawMine || "—" : row.modelData.mine
                            category: row.modelData.mineCat || ""
                            picked: row.pick === "mine"
                            cursor: row.cursor && picked
                            onChosen: compareBody.choose(row.index, "mine")
                        }
                        ConflictCell {
                            id: theirsCell
                            objectName: "sync-conflict-theirs-" + row.modelData.field
                            x: grid.labelW + grid.cellW
                            y: row.labelHeight
                            width: grid.cellW
                            height: row.height - row.labelHeight
                            field: row.modelData.label
                            entry: row.modelData
                            source: "theirs"
                            side: I18n.t("conflict.theirs").arg(root._tracker)
                            text: root.expanded && row.modelData.rawTheirs !== undefined
                                  ? row.modelData.rawTheirs || "—"
                                  : row.modelData.displayTheirs || row.modelData.theirs
                            category: row.modelData.theirsCat || ""
                            picked: row.pick === "theirs"
                            cursor: row.cursor && picked
                            onChosen: compareBody.choose(row.index, "theirs")
                        }
                    }
                }
                Text {
                    objectName: "sync-conflict-unchanged"
                    width: parent.width
                    topPadding: Theme.spMd
                    text: root.unchanged
                    textFormat: Text.PlainText
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    wrapMode: Text.Wrap
                }
            }
        }
        Text {
            objectName: "sync-conflict-status-action"
            Layout.fillWidth: true
            Layout.topMargin: Theme.spMd
            Layout.leftMargin: root.inset
            Layout.rightMargin: root.inset
            visible: root.keepsStatus
            text: root.sendsStatus ? I18n.t("conflict.sendStatus").arg(root.statusName(root.task.status)).arg(root.destination)
                                   : I18n.t("conflict.heldStatus").arg(root._tracker) + " " + IntegrationActivity.columnLock(root._ticket)
            textFormat: Text.PlainText
            font.pixelSize: Theme.fsSm
            color: Theme.text
            wrapMode: Text.Wrap
        }
        DialogFooter {
            Layout.fillWidth: true
            topGap: root.narrow ? Theme.spSm : Theme.spLg
            PillButton {
                objectName: "sync-conflict-later"
                small: root.narrow
                text: I18n.t("conflict.later")
                onClicked: root.close()
            }
            PillButton {
                id: applyButton
                objectName: "sync-conflict-apply"
                small: root.narrow
                text: I18n.t(root.sendsStatus ? "conflict.applyAndSend" : "conflict.apply")
                primary: true
                solid: Style.fills
                keyHint: root.narrow || !Style.keyHints || (root.sendsStatus && !activeFocus) ? "" : "↵"
                onClicked: root.apply()
            }
        }
    }

    component ConflictCell: Item {
        id: cell
        required property string field
        required property string side
        required property string source
        required property var entry
        property string text: ""
        property string category: ""
        property bool picked: false
        property bool cursor: false
        signal chosen()
        readonly property int inset: root.narrow ? Theme.spSm : Theme.spMd
        implicitHeight: Math.max(Theme.chipH + Theme.spMd, cellText.implicitHeight + 2 * cell.inset)
        Rectangle {
            anchors.fill: parent
            anchors.topMargin: 1
            radius: Theme.radiusMd
            color: cell.picked ? Theme.workFill : (action.hovered ? Theme.rowHighlight : "transparent")
            border.width: cell.cursor ? 2 : cell.picked ? 1 : 0
            border.color: cell.cursor ? Theme.focusRing : Theme.workEdge
        }
        RowLayout {
            anchors.top: parent.top
            anchors.topMargin: cell.inset
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: cell.inset
            anchors.rightMargin: cell.inset
            spacing: Theme.spSm
            StatusRing {
                visible: cell.category.length > 0
                category: cell.category
                Layout.alignment: Qt.AlignTop
            }
            Text {
                id: cellText
                Layout.fillWidth: true
                text: cell.text
                textFormat: Text.PlainText
                color: cell.picked ? Theme.text : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: root.narrow ? Theme.fsSm : Theme.fsMd
                wrapMode: Text.Wrap
                maximumLineCount: root.expanded || !root.hasText ? 2147483647 : root.compact ? 2 : 5
                elide: root.expanded ? Text.ElideNone : Text.ElideRight
            }
            Icon {
                name: "check"
                color: Theme.text
                opacity: cell.picked ? 1 : 0
                Layout.alignment: Qt.AlignTop
            }
        }
        ClickArea {
            id: action
            activeFocusOnTab: false
            role: Accessible.RadioButton
            checkable: true
            checked: cell.picked
            label: [cell.field, cell.side, cell.text].join(" · ")
            showTip: false
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onContextRequested: (x, y) => copyMenu.popup(action, x, y)
            onActivated: cell.chosen()
        }
        AppMenu {
            id: copyMenu
            AppMenuItem {
                text: I18n.t("conflict.copyValue").arg(cell.field)
                onTriggered: root.copyValue(cell.entry, cell.source)
            }
        }
    }
}
