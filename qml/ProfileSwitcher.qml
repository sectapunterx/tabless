pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import QtQuick.Controls as QQC
import TodoCpp

// The active profile at the top of the sidebar (APP-258): a dot and the
// name; the dot is the profile's colour, and turns the live colour while a
// sync has been out long enough to notice (APP-186) — a click on it then
// shows how the integrations are doing. The name opens the switcher of
// X-Menus-Other (DG-151): "Найти профиль", the profiles (the active one with
// its last sync), then Новый профиль, Переименовать текущий, Удалить
// профиль. Actions for the current profile are grouped under its name.
Item {
    id: root

    // Only the dot when the sidebar is folded to its icons.
    property bool compact: false
    // The first run draws the name alone (H2-First, R4-006).
    property bool hideProfileDot: false

    property var profileRoute: null
    signal syncStatusRequested()
    signal newProfileRequested()
    signal renameProfileRequested()
    signal duplicateProfileRequested()
    signal exportJsonRequested()
    signal importJsonRequested()
    signal exportIcsRequested()
    signal importIcsRequested()
    signal exportVaultRequested()
    signal importVaultRequested()
    // The example profile (APP-271) goes from here: the sheets have no
    // banner for it (DG-001), only its name in the sidebar.
    signal removeExampleRequested()

    implicitHeight: Theme.chipH
    implicitWidth: row.implicitWidth

    readonly property var active: {
        const list = AppController.profiles;
        const id = AppController.activeProfileId;
        for (let i = 0; i < list.length; i++) if (list[i].id === id) return list[i];
        return ({ name: I18n.t("topbar.profile.fallback"), color: Theme.accent });
    }

    // ── Sync in flight (APP-186) ──
    // Bound to the controller; a test can set it by hand.
    property bool syncing: AppController.syncing || root.calendars.some(c => c.busy)
    // How long a sync runs before the dot says so.
    readonly property int syncDotDelay: 400
    property real _syncSince: 0
    property bool syncDotShown: false
    function syncDotDue(running, since, now) {
        return running && since > 0 && now - since >= root.syncDotDelay;
    }
    onSyncingChanged: {
        root._syncSince = root.syncing ? Date.now() : 0;
        root.syncDotShown = false;
        syncDotTimer.interval = root.syncDotDelay;
        if (root.syncing) syncDotTimer.restart();
        else syncDotTimer.stop();
    }
    Timer {
        id: syncDotTimer
        onTriggered: {
            const now = Date.now();
            if (root.syncDotDue(root.syncing, root._syncSince, now)) {
                root.syncDotShown = true;
            } else if (root.syncing) {
                // A coarse timer may wake a little early.
                syncDotTimer.interval = Math.max(1, root._syncSince + root.syncDotDelay - now);
                syncDotTimer.restart();
            }
        }
    }

    property var _picker: null
    function openMenu() {
        // The global command also works with a hidden sidebar.
        const anchor = root.visible ? root : QQC.Overlay.overlay;
        if (!anchor) return;
        if (!root._picker) root._picker = pickerFactory.createObject(root);
        if (root._picker) root._picker.openAt(anchor);
    }
    // The active profile's last good sync, as the health line words it.
    function _syncNote() {
        const local = root.localSources;
        if (local.length === 1 && !root.calendars.length && local[0].lastOk)
            return I18n.t("sidebar.profile.synced").arg(String(local[0].lastOk));
        return "";
    }

    // ── The sync indicator (X/N-Ntf-Toasts, R2-048) ──
    // In words where something is off: a dot when synced (the tip says when),
    // "◔ синк…" while a pull runs, "○ 1 ошибка", "◌ офлайн". Bold colours the
    // marks; quiet says it with the form. No tracker connected: the profile's
    // own dot as before (bold only, DG-006). A click lists every source.
    property var sources: AppController.syncSources
    property var calendars: IntegrationActivity.calendarSources
    readonly property var localSources: (root.sources || []).filter(s => IntegrationActivity.inWorkspace(s))
    readonly property int _errors: {
        let n = root.calendars.filter(c => !c.busy && !!c.error).length;
        for (const s of root.localSources) if (s.failing && s.kind !== "network" && !s.offline) n++;
        return n;
    }
    readonly property bool _offline: root.localSources.some(s => s.offline || s.kind === "network")
    readonly property string syncState: !(root.sources || []).length && !root.calendars.length ? (root.syncDotShown ? "syncing" : "none")
        : root.syncDotShown ? "syncing"
        : root._offline ? "offline"
        : root._errors > 0 ? "error"
        : root.localSources.some(s => s.lastOk) || root.calendars.some(c => c.lastSync) ? "synced" : "waiting"
    readonly property string syncWord: root.syncState === "syncing" ? I18n.t("sync.ind.syncing")
        : root.syncState === "offline" ? I18n.t("sync.ind.offline")
        : root.syncState === "error" ? I18n.count(root._errors, "sync.ind.errors")
        : ""
    function _syncTip() {
        const note = root._syncNote();
        return note.length > 0 ? note : I18n.t("sync.ind.open");
    }

    Row {
        id: row
        anchors.verticalCenter: parent.verticalCenter
        anchors.right: parent.right
        spacing: Theme.spXs
        // The dot before the name, the whole pair at the right (H2-Today:
        // "• Example").
        layoutDirection: Qt.LeftToRight

        Item {
            id: syncDot
            objectName: "sidebar-sync-dot"
            readonly property bool profileDot: root.syncState === "none"
            readonly property bool filledMark: profileDot || root.syncState === "synced"
                || (Style.urgency && (root.syncState === "syncing" || root.syncState === "error"))
            // Quiet has no profile dot (DG-006); the sync state still shows.
            visible: profileDot ? ((Style.fills && !root.hideProfileDot) || root.compact) : true
            width: stateRow.implicitWidth
            height: root.height
            Row {
                id: stateRow
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.spXs
                Item {
                    width: Theme.spLg
                    height: Theme.spLg
                    anchors.verticalCenter: parent.verticalCenter
                    Rectangle {
                        objectName: "sidebar-sync-mark-dot"
                        // Bold: a coloured dot for synced / running / an
                        // error; quiet: a dot only when synced, shapes else.
                        visible: syncDot.filledMark
                        anchors.centerIn: parent
                        width: Theme.spSm
                        height: Theme.spSm
                        radius: height / 2
                        color: syncDot.profileDot ? Theme.profileInk(root.active.color)
                             : !Style.urgency ? Theme.textMuted
                             : root.syncState === "syncing" ? Theme.warning
                             : root.syncState === "error" ? Theme.danger : Theme.success
                    }
                    Icon {
                        id: syncIcon
                        objectName: "sidebar-sync-mark-icon"
                        visible: !syncDot.filledMark
                        anchors.centerIn: parent
                        size: Theme.px(10)
                        name: root.syncState === "syncing" ? "progress" : root.syncState === "offline" ? "pending" : "ring"
                        color: !Style.urgency ? Theme.textMuted
                             : root.syncState === "syncing" ? Theme.warning
                             : root.syncState === "error" ? Theme.danger
                             : Theme.warning
                        RotationAnimator on rotation {
                            running: root.syncState === "syncing" && syncIcon.visible && AppController.appActive && !Theme.reducedMotion
                            from: 0; to: 360; duration: Theme.durSpin
                            loops: Animation.Infinite
                        }
                    }
                }
                Text {
                    objectName: "sidebar-sync-word"
                    visible: !root.compact && root.syncWord.length > 0
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: root.syncWord
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                }
            }
            ClickArea {
                id: syncDotMA
                objectName: "sidebar-sync-dot-area"
                enabled: !syncDot.profileDot
                label: [I18n.t("sync.ind.open"), root.syncWord].filter(Boolean).join(" · ")
                tip: root.syncState === "synced" ? root._syncTip() : label
                onActivated: root.syncStatusRequested()
            }
        }
        Text {
            id: nameT
            objectName: "sidebar-profile-name"
            visible: !root.compact
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, Math.max(0, root.width - syncDot.width - row.spacing))
            textFormat: Text.PlainText
            text: root.active.name || I18n.t("topbar.profile.fallback")
            elide: Text.ElideRight
            color: nameMA.hovered ? Theme.text : Theme.textMuted
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.weight: Theme.fwBody
        }
    }
    ClickArea {
        id: nameMA
        objectName: "sidebar-profile"
        // The full name for the pointer and the screen reader, the dot's
        // own area keeps the sync status.
        anchors.fill: undefined
        x: row.x + (root.compact ? 0 : nameT.x)
        width: root.compact ? syncDot.width : nameT.width
        height: root.height
        role: Accessible.ButtonMenu
        label: I18n.t("topbar.profile") + ": " + (root.active.name || I18n.t("topbar.profile.fallback"))
        tip: root.active.name || ""
        showTip: root.compact || nameT.truncated
        onActivated: root.openMenu()
    }

    // "Удалить профиль…" asks first (DG-151).
    // Deleting a profile can also switch profiles. Resolve the outgoing
    // editors before counting the records the user is about to remove.
    function requestDeletion(id) {
        if (id === "tabless-example") {
            root.removeExampleRequested();
            return;
        }
        const owner = AppController.activeProfileId;
        const target = AppController.profiles.find((p) => p.id === id);
        if (!target || AppController.profiles.length < 2) return;
        const originalName = target.name;
        const originalCreated = target.createdAt;
        const show = function () {
            const now = AppController.profiles.find((p) => p.id === id);
            if (owner !== AppController.activeProfileId || !now || now.name !== originalName
                    || now.createdAt !== originalCreated || AppController.profiles.length < 2) {
                AppController.showToast(I18n.t("profile.err.changed"));
                return;
            }
            if (!root._deleteDialog) root._deleteDialog = deleteFactory.createObject(root) as ProfileDeleteDialog;
            if (root._deleteDialog) root._deleteDialog.openFor(id);
        };
        const route = root.profileRoute;
        if (typeof route === "function") route(owner, show);
        else show();
    }

    property ProfileDeleteDialog _deleteDialog: null
    Component {
        id: deleteFactory
        ProfileDeleteDialog {
            id: confirmation
            readonly property Connections profileWatch: Connections {
                target: AppController
                function onActiveProfileChanged() {
                    if (confirmation.visible && confirmation.ownerId !== AppController.activeProfileId)
                        confirmation.close();
                }
            }
        }
    }

    // The switcher: a search field over the list, the actions under it.
    Component {
        id: pickerFactory
        QQC.Popup {
            PopupArrival { popup: picker; dialog: false }
            id: picker
            objectName: "sidebar-profile-picker"
            padding: Theme.spXs
            margins: Theme.spSm
            width: Theme.popupWidth(Theme.px(316), QQC.Overlay.overlay)
            height: Math.min(Theme.px(480), pickCol.implicitHeight + 2 * Theme.spXs,
                             QQC.Overlay.overlay ? Math.max(0, QQC.Overlay.overlay.height - 2 * margins) : Theme.px(480))
            focus: true
            property string syncNote: ""
            property string ownerId: ""
            background: PopupSurface {}
            property string filter: ""
            readonly property var matches: {
                const q = picker.filter.trim().toLowerCase();
                const all = AppController.profiles;
                return q.length === 0 ? all : all.filter(p => String(p.name).toLowerCase().indexOf(q) >= 0);
            }
            function openAt(anchor) {
                picker.parent = anchor;
                picker.x = anchor === root ? 0 : Theme.spSm;
                picker.y = anchor === root ? anchor.height + Theme.spXs : Theme.spSm;
                picker.filter = "";
                search.text = "";
                picker.syncNote = root._syncNote();
                picker.ownerId = AppController.activeProfileId;
                pickList.currentIndex = Math.max(0, picker.matches.findIndex(p => p.id === AppController.activeProfileId));
                picker.open();
                search.forceActiveFocus();
            }
            Connections {
                target: AppController
                function onActiveProfileChanged() {
                    if (picker.visible && picker.ownerId !== AppController.activeProfileId) picker.close();
                }
            }
            function choose(i) {
                if (!picker.visible || picker.ownerId !== AppController.activeProfileId) return;
                const p = picker.matches[i];
                if (!p) return;
                picker.close();
                if (p.id === AppController.activeProfileId) return;
                const route = root.profileRoute;
                if (typeof route === "function") route(p.id, null);
                else AppController.activeProfileId = p.id;
            }
            ColumnLayout {
                id: pickCol
                anchors.fill: parent
                spacing: Theme.spXs
                DesktopField {
                    id: search
                    objectName: "sidebar-profile-search"
                    Layout.fillWidth: true
                    placeholderText: I18n.t("sidebar.profile.find")
                    Accessible.name: placeholderText
                    color: Theme.text
                    placeholderTextColor: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    leftPadding: Theme.spMd
                    implicitHeight: Theme.chipH + Theme.spSm
                    background: FieldFrame { color: "transparent" }
                    onTextChanged: { picker.filter = text; pickList.currentIndex = picker.matches.length ? 0 : -1; }
                    Keys.onDownPressed: (e) => {
                        if (search.inputMethodComposing) { e.accepted = false; return; }
                        pickList.currentIndex = Math.min(pickList.count - 1, pickList.currentIndex + 1);
                    }
                    Keys.onUpPressed: (e) => {
                        if (search.inputMethodComposing) { e.accepted = false; return; }
                        pickList.currentIndex = Math.max(0, pickList.currentIndex - 1);
                    }
                    Keys.onReturnPressed: (e) => {
                        if (search.inputMethodComposing) { e.accepted = false; return; }
                        if (!e.isAutoRepeat) picker.choose(pickList.currentIndex);
                    }
                    Keys.onEnterPressed: (e) => {
                        if (search.inputMethodComposing) { e.accepted = false; return; }
                        if (!e.isAutoRepeat) picker.choose(pickList.currentIndex);
                    }
                    Keys.onEscapePressed: (e) => {
                        if (search.inputMethodComposing) { e.accepted = false; return; }
                        picker.close();
                    }
                    // Shift+Del on the highlighted profile: "Delete profile…",
                    // which asks first (the field keeps Del for its text).
                    Keys.onPressed: (e) => {
                        if (!search.inputMethodComposing && e.modifiers === Qt.NoModifier
                                && (e.key === Qt.Key_PageUp || e.key === Qt.Key_PageDown
                                    || (!search.text && (e.key === Qt.Key_Home || e.key === Qt.Key_End)))) {
                            e.accepted = true;
                            pickList.currentIndex = pickList.destination(e.key);
                            return;
                        }
                        if (e.key !== Qt.Key_Delete || (e.modifiers & ~Qt.KeypadModifier) !== Qt.ShiftModifier) return;
                        if (search.inputMethodComposing || search.selectedText.length) { e.accepted = false; return; }
                        e.accepted = true;
                        const p = picker.matches[pickList.currentIndex];
                        if (!p || e.isAutoRepeat) return;
                        picker.close();
                        root.requestDeletion(p.id);
                    }
                }
                ChoiceList {
                    id: pickList
                    objectName: "sidebar-profile-list"
                    activeFocusOnTab: false
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredHeight: contentHeight
                    model: picker.matches
                    delegate: AppMenuItem {
                        id: pickRow
                        required property var modelData
                        required property int index
                        activeFocusOnTab: false
                        width: pickList.width
                        readonly property bool active: pickRow.modelData.id === AppController.activeProfileId
                        text: pickRow.modelData.name
                        labelElide: Text.ElideMiddle
                        marked: pickRow.active
                        labelWeight: pickRow.active ? Theme.fwHeading : Theme.fwBody
                        note: pickRow.active ? picker.syncNote : ""
                        // Ctrl ] goes to the next profile: its key on that row.
                        shortcutId: pickRow.index === (picker.matches.findIndex(p => p.id === AppController.activeProfileId) + 1) % Math.max(1, picker.matches.length)
                                    && !pickRow.active && picker.filter.length === 0 ? "profile.next" : ""
                        highlighted: pickRow.index === pickList.currentIndex
                        Accessible.selected: highlighted
                        FocusRing {
                            anchors.margins: 1
                            haloInside: true
                            visible: pickRow.highlighted && search.activeFocus && AppController.keyboardNavigation
                        }
                        onTriggered: picker.choose(pickRow.index)
                    }
                }
                Text {
                    visible: picker.matches.length === 0
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    Layout.leftMargin: Theme.spMd
                    textFormat: Text.PlainText
                    text: I18n.t("sidebar.profile.none")
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                Rectangle { Layout.fillWidth: true; Layout.topMargin: Theme.spXs; Layout.bottomMargin: Theme.spXs; implicitHeight: 1; color: Theme.border }
                AppMenuItem {
                    objectName: "sidebar-profile-new"
                    Layout.fillWidth: true
                    text: I18n.t("sidebar.profile.new")
                    shortcutId: "profile.new"
                    onTriggered: { picker.close(); root.newProfileRequested(); }
                }
                AppMenuHeader {
                    objectName: "sidebar-profile-active"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: I18n.t("sidebar.profile.active").arg(root.active.name || "")
                }
                AppMenuItem {
                    objectName: "sidebar-profile-rename"
                    Layout.fillWidth: true
                    text: I18n.t("sidebar.profile.renameCurrent")
                    onTriggered: { picker.close(); root.renameProfileRequested(); }
                }
                AppMenuItem {
                    objectName: "sidebar-profile-duplicate"
                    Layout.fillWidth: true
                    visible: AppController.activeProfileId !== "tabless-example"
                    text: I18n.t("sidebar.profile.copy")
                    onTriggered: { picker.close(); root.duplicateProfileRequested(); }
                }
                AppMenuItem {
                    objectName: "sidebar-profile-remove-example"
                    Layout.fillWidth: true
                    visible: AppController.activeProfileId === "tabless-example"
                    text: I18n.t("example.remove")
                    danger: true
                    onTriggered: { picker.close(); root.removeExampleRequested(); }
                }
                AppMenuItem {
                    objectName: "sidebar-profile-delete"
                    Layout.fillWidth: true
                    visible: AppController.activeProfileId !== "tabless-example"
                    text: I18n.t("sidebar.profile.delete")
                    danger: true
                    enabled: AppController.profiles.length > 1
                    onTriggered: { picker.close(); root.requestDeletion(AppController.activeProfileId); }
                }
            }
        }
    }
}
