pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp

// At launch the data file did not parse (X/N-Err-Storage, R2-037). Tabless
// already set the damaged file aside and opened what it could — the newest
// backup, or an empty profile — and never deletes anything. This card says
// so and offers every usable snapshot. Keeping the current data is the
// safe default, and replacing all profiles always requires confirmation.
SmallDialog {
    id: root
    objectName: "damaged-file"
    parent: Overlay.overlay
    preferredWidth: Theme.px(556)
    closePolicy: confirmRestore.visible || root.restoreTicket ? Popup.NoAutoClose : Popup.CloseOnEscape
    factColor: Theme.textMuted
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
            root.snapshots = rows.filter(s => root.usable(s));
            // Return during startup must not overwrite the data just opened.
            root.picked = 0;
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
            if (s[key] > 0) counts.push(I18n.count(s[key], "profileImport." + key));
        return counts.join(" · ");
    }
    // Only format dates and pluralised counts for visible rows.
    function optionAt(index) {
        if (index === 0)
            return root.recovered
                ? { name: "", label: I18n.t("storage.damaged.keepBackup").arg(root.args[0] || ""),
                    note: I18n.t("storage.damaged.keepBackupNote") }
                : { name: "", label: I18n.t("storage.damaged.empty"),
                    note: I18n.t("storage.damaged.emptyNote") };
        const s = root.snapshots[index - 1];
        if (!s) return { name: "", label: "", note: "" };
        return { name: s.name, at: s.at,
                 label: I18n.t(index === 1 ? "storage.damaged.latest" : "storage.damaged.snapshot").arg(root.when(s.at) || s.name),
                 note: root.summary(s) };
    }
    function restore() {
        if (!root.opened || root.listTicket || root.restoreTicket || confirmRestore.visible) return;
        if (root.picked === 0) { root.close(); return; }
        const item = root.optionAt(root.picked);
        if (!item.name) return;
        confirmRestore.item = item;
        confirmRestore.open();
    }
    function cancelRestore() {
        const ticket = root.restoreTicket;
        if (!ticket) return;
        root.restoreTicket = 0;
        AppController.cancelSnapshotRestore(ticket);
        choices.forceActiveFocus(Qt.TabFocusReason);
    }
    function folderUrl(folder) {
        const path = String(folder).replace(/\\/g, "/");
        const prefix = path.startsWith("//") ? "file:" : path.startsWith("/") ? "file://" : "file:///";
        return prefix + encodeURI(path).replace(/#/g, "%23").replace(/\?/g, "%3F");
    }
    onAboutToHide: {
        confirmRestore.close();
        root.listTicket = 0;
        const ticket = root.restoreTicket;
        root.restoreTicket = 0;
        if (ticket) AppController.cancelSnapshotRestore(ticket);
    }
    onClosed: if (AppController.storageState === "damaged" || AppController.storageState === "recovered")
                  AppController.dismissStorageNotice()
    onOpened: choices.forceActiveFocus(Qt.TabFocusReason)
    onPickedChanged: root.failed = false

    Shortcut {
        sequence: "Escape"
        enabled: root.opened && !!root.restoreTicket
        onActivated: root.cancelRestore()
    }
    SmallDialog {
        id: confirmRestore
        objectName: "damaged-file-confirm"
        parent: Overlay.overlay
        preferredWidth: Theme.px(488)
        property var item: ({})
        title: I18n.t("storage.damaged.replace")
        fact: [item.label, item.note, "", I18n.t("storage.damaged.scope")].join("\n")
        factColor: Theme.textMuted
        onOpened: keepCurrent.forceActiveFocus(Qt.TabFocusReason)
        onClosed: {
            item = ({});
            if (root.opened && !root.restoreTicket) choices.forceActiveFocus(Qt.TabFocusReason);
        }
        buttons: [
            PillButton {
                id: keepCurrent
                objectName: "damaged-file-cancel"
                text: I18n.t("common.cancel")
                onClicked: confirmRestore.close()
            },
            PillButton {
                text: I18n.t("storage.damaged.restore")
                danger: true
                onClicked: {
                    if (!confirmRestore.opened || !root.opened || root.restoreTicket) return;
                    const entry = confirmRestore.item;
                    const current = root.optionAt(root.picked);
                    confirmRestore.close();
                    if (!entry.name || current.name !== entry.name || current.at !== entry.at) return;
                    root.restoreTicket = AppController.requestSnapshotRestore(entry.name, 0);
                    root.failed = !root.restoreTicket;
                }
            }
        ]
    }
    ColumnLayout {
        id: choices
        objectName: "damaged-file-choices"
        enabled: !root.listTicket && !root.restoreTicket
        Layout.fillWidth: true
        spacing: Theme.spXs
        activeFocusOnTab: true
        Keys.onUpPressed: root.picked = Math.max(0, root.picked - 1)
        Keys.onDownPressed: root.picked = Math.min(root.snapshots.length, root.picked + 1)
        Keys.onPressed: event => {
            if (![Qt.Key_Home, Qt.Key_End, Qt.Key_PageUp, Qt.Key_PageDown].includes(event.key)) return;
            root.picked = Math.max(0, optionsList.destination(event.key));
            event.accepted = true;
        }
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
        ChoiceList {
            id: optionsList
            objectName: "damaged-file-options"
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(Theme.px(296), Math.max(Theme.px(72), contentHeight),
                                            (root.parent ? root.parent.height : Theme.px(740)) * 0.4)
            visible: !root.listTicket
            keyNavigationEnabled: false
            activeFocusOnTab: false
            currentIndex: root.picked
            spacing: Theme.spXs
            model: root.listTicket ? 0 : 1 + root.snapshots.length
            delegate: Rectangle {
                id: opt
                readonly property var option: root.optionAt(opt.index)
                required property int index
                objectName: "damaged-file-option-" + opt.index
                readonly property bool on: root.picked === opt.index
                width: Math.max(0, optionsList.width - Theme.spMd)
                implicitHeight: optionBody.implicitHeight + 2 * Theme.spMd
                radius: Theme.radiusMd
                color: opt.on ? Theme.workFill : (action.hovered ? Theme.rowHighlight : "transparent")
                readonly property bool focusedByKey: opt.on && choices.activeFocus && AppController.keyboardNavigation
                border.color: focusedByKey ? Theme.focusRing : opt.on ? Theme.workEdge : "transparent"
                border.width: focusedByKey ? 2 : 1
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
                            text: opt.option.label
                            textFormat: Text.PlainText
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            font.weight: opt.on ? Theme.fwTitle : Theme.fwBody
                            wrapMode: Text.Wrap
                        }
                        Text {
                            Layout.fillWidth: true
                            color: Theme.textMuted
                            text: opt.option.note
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
                    label: opt.option.label + " · " + opt.option.note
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
                if (root.restoreTicket) root.cancelRestore();
                else Qt.openUrlExternally(root.folderUrl(AppController.dataDir));
            }
        },
        PillButton {
            objectName: "damaged-file-restore"
            enabled: !root.listTicket && !root.restoreTicket
            small: root.width < Theme.px(420)
            text: I18n.t(root.picked > 0 ? "storage.damaged.choose"
                       : root.recovered ? "storage.damaged.useBackup" : "storage.damaged.empty")
            primary: true
            solid: Style.fills
            onClicked: root.restore()
        }
    ]
}
