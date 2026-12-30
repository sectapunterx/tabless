pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp

// At launch the data file did not parse (X/N-Err-Storage, R2-037). Tabless
// already set the damaged file aside and opened what it could — the newest
// backup, or an empty profile — and never deletes anything. This card says
// so and offers the time machine's newest snapshots: pick one and Restore
// (the state it replaces is snapshotted first, so a restore is undoable),
// or keep what is open now. Closing the card keeps what is open; every
// snapshot stays in the time machine (Ctrl K).
SmallDialog {
    id: root
    objectName: "damaged-file"
    parent: Overlay.overlay
    width: Theme.popupWidth(Theme.px(500), Overlay.overlay)
    closePolicy: Popup.CloseOnEscape
    title: I18n.t("storage.damaged.title")
    fact: (AppController.storageDamagedAt >= 0
           ? I18n.t("storage.damaged.at").arg(root.groupDigits(AppController.storageDamagedAt)) + " "
           : "")
          + (root.recovered ? I18n.t("storage.damaged.factBackup").arg(root.args[0] || "").arg(root.args[1] || "")
                            : I18n.t("storage.damaged.fact").arg(root.args[0] || ""))

    readonly property string state_: AppController.storageState
    readonly property bool recovered: state_ === "recovered"
    property var args: AppController.storageArgs
    property var snapshots: []
    property int listTicket: 0
    property int restoreTicket: 0
    property int picked: 0
    property bool failed: false
    readonly property double _startedAt: Date.now()

    function usable(s) {
        // Exclude anything saved after starting up with the damaged state.
        // Old snapshots may have -1 for fields they didn't count.
        const time = new Date(s.at).getTime();
        return !!s.name && (isNaN(time) || time < root._startedAt - 60000)
            && ["tasks", "notes", "docs", "people", "events"].some(key => Number(s[key]) > 0);
    }
    function showIfNeeded() {
        if (root.state_ !== "damaged" && root.state_ !== "recovered") return;
        if (root.visible) return;
        root.snapshots = [];
        root.picked = 0;
        root.listTicket = AppController.requestSnapshotList();
        root.failed = false;
        root.open();
    }
    Connections {
        target: AppController
        function onSnapshotListReady(ticket, rows) {
            if (ticket !== root.listTicket) return;
            root.snapshots = rows.filter(s => root.usable(s)).slice(0, 2);
            // Return during startup must not overwrite the data just opened.
            root.picked = root.options.length - 1;
            root.listTicket = 0;
            if (root.opened) choices.forceActiveFocus(Qt.TabFocusReason);
        }
        function onSnapshotRestoreFinished(ticket, ok) {
            if (ticket !== root.restoreTicket) return;
            root.restoreTicket = 0;
            if (ok) root.close();
            else {
                root.failed = true;
                choices.forceActiveFocus(Qt.TabFocusReason);
            }
        }
    }
    function when(iso) {
        const d = new Date(iso);
        if (isNaN(d.getTime())) return "";
        const t = AppController.today;
        const diff = Math.round((new Date(t.getFullYear(), t.getMonth(), t.getDate())
                                 - new Date(d.getFullYear(), d.getMonth(), d.getDate())) / 86400000);
        const time = I18n.fmtTime(d);
        if (diff === 0) return I18n.t("storage.when.today").arg(time);
        if (diff === 1) return I18n.t("storage.when.yesterday").arg(time);
        return I18n.fmtDateTime(d, "dayMonthYear");
    }
    function groupDigits(n) {
        return String(n).replace(/\B(?=(\d{3})+(?!\d))/g, I18n.lang === "ru" ? String.fromCharCode(160) : ",");
    }
    function summary(s) {
        const counts = [];
        if (s.tasks > 0) counts.push(I18n.count(s.tasks, "storage.damaged.tasks"));
        if (s.notes > 0) counts.push(I18n.count(s.notes, "profileImport.notesN"));
        for (const key of ["docs", "people", "events"])
            if (s[key] > 0) counts.push(I18n.t("profileImport." + key).arg(s[key]));
        return counts.join(" · ");
    }
    readonly property var options: {
        const out = [];
        for (let i = 0; i < root.snapshots.length; i++) {
            const s = root.snapshots[i];
            out.push({ kind: "snapshot", name: s.name,
                       label: I18n.t(i === 0 ? "storage.damaged.latest" : "storage.damaged.snapshot").arg(root.when(s.at) || s.name),
                       note: root.summary(s) });
        }
        out.push(root.recovered
                 ? { kind: "keep", name: "", label: I18n.t("storage.damaged.keepBackup").arg(root.args[0] || ""),
                     note: I18n.t("storage.damaged.keepBackupNote") }
                 : { kind: "keep", name: "", label: I18n.t("storage.damaged.empty"),
                     note: I18n.t("storage.damaged.emptyNote") });
        return out;
    }
    function restore() {
        if (!root.opened || root.listTicket || root.restoreTicket) return;
        const o = root.options[root.picked];
        if (!o) return;
        if (o.kind === "snapshot") {
            root.restoreTicket = AppController.requestSnapshotRestore(o.name, 0);
            root.failed = !root.restoreTicket;
            return;
        }
        root.close();
    }
    function folderUrl(folder) {
        const path = String(folder).replace(/\\/g, "/");
        const prefix = path.startsWith("//") ? "file:" : path.startsWith("/") ? "file://" : "file:///";
        return prefix + encodeURI(path).replace(/#/g, "%23").replace(/\?/g, "%3F");
    }
    onAboutToHide: {
        root.listTicket = 0;
        const ticket = root.restoreTicket;
        root.restoreTicket = 0;
        if (ticket) AppController.cancelSnapshotRestore(ticket);
    }
    onClosed: if (AppController.storageState === "damaged" || AppController.storageState === "recovered")
                  AppController.dismissStorageNotice()
    onOpened: choices.forceActiveFocus(Qt.TabFocusReason)
    onPickedChanged: root.failed = false

    ColumnLayout {
        id: choices
        enabled: !root.listTicket && !root.restoreTicket
        Layout.fillWidth: true
        spacing: Theme.spXs
        activeFocusOnTab: true
        Keys.onUpPressed: root.picked = Math.max(0, root.picked - 1)
        Keys.onDownPressed: root.picked = Math.min(root.options.length - 1, root.picked + 1)
        Keys.onReturnPressed: event => { if (!event.isAutoRepeat) root.restore(); }
        Keys.onEnterPressed: event => { if (!event.isAutoRepeat) root.restore(); }
        Text {
            visible: root.listTicket > 0 || root.restoreTicket > 0
            Layout.fillWidth: true
            text: I18n.t(root.restoreTicket ? "tm.restoring" : "tm.readingList")
            color: Theme.text
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
        }
        Repeater {
            model: root.listTicket ? [] : root.options
            delegate: Rectangle {
                id: opt
                required property var modelData
                required property int index
                objectName: "damaged-file-option-" + opt.index
                readonly property bool on: root.picked === opt.index
                Layout.fillWidth: true
                implicitHeight: optionBody.implicitHeight + 2 * Theme.spSm
                radius: Theme.radiusMd
                color: opt.on ? Theme.panel3 : (action.hovered ? Theme.panel2 : "transparent")
                FocusRing { visible: opt.on && choices.activeFocus && AppController.keyboardNavigation }
                RowLayout {
                    id: optionBody
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: Theme.spMd
                    anchors.rightMargin: Theme.spMd
                    spacing: Theme.spMd
                    Icon { name: "check"; opacity: opt.on ? 1 : 0; color: Theme.text }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        Text {
                            Layout.fillWidth: true
                            color: Theme.text
                            text: opt.modelData.label
                            textFormat: Text.PlainText
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            font.weight: opt.on ? Theme.fwTitle : Theme.fwBody
                            wrapMode: Text.Wrap
                        }
                        Text {
                            Layout.fillWidth: true
                            color: Theme.textMuted
                            text: opt.modelData.note
                            textFormat: Text.PlainText
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            wrapMode: Text.Wrap
                        }
                    }
                }
                ClickArea {
                    id: action
                    role: Accessible.RadioButton
                    checkable: true
                    checked: opt.on
                    activeFocusOnTab: false
                    label: opt.modelData.label + " · " + opt.modelData.note
                    showTip: false
                    onActivated: { root.picked = opt.index; choices.forceActiveFocus(Qt.OtherFocusReason); }
                }
            }
        }
        Text {
            objectName: "damaged-file-error"
            Layout.fillWidth: true
            visible: root.failed
            textFormat: Text.PlainText
            text: I18n.t("storage.damaged.failed")
            color: Theme.danger
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
        }
    }
    buttons: [
        PillButton {
            objectName: "damaged-file-show"
            small: root.width < Theme.px(420)
            text: I18n.t(root.restoreTicket ? "common.cancel" : "storage.damaged.show")
            onClicked: {
                if (root.restoreTicket) {
                    const ticket = root.restoreTicket;
                    root.restoreTicket = 0;
                    AppController.cancelSnapshotRestore(ticket);
                    choices.forceActiveFocus(Qt.TabFocusReason);
                } else Qt.openUrlExternally(root.folderUrl(AppController.dataDir));
            }
        },
        PillButton {
            objectName: "damaged-file-restore"
            enabled: !root.listTicket && !root.restoreTicket
            small: root.width < Theme.px(420)
            text: (root.options[root.picked] || {}).kind === "snapshot"
                  ? I18n.t("storage.damaged.restore") : I18n.t("storage.damaged.continue")
            primary: true
            solid: Style.fills
            onClicked: root.restore()
        }
    ]
}
