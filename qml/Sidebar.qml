pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import QtQuick.Controls.impl
import TodoCpp
import "SidebarWidth.js" as SidebarWidth

// The sidebar keeps destinations and counts visible. Saved views expand in
// place, while activity and secondary commands open alongside the window.
// Exactly one row is active. Folded (Ctrl+Shift+B, or on its own below
// ~1100px) it keeps an icon per row and moves the names to tooltips.
// Main owns the expanded state and persists it — this only draws it.
Rectangle {
    id: root
    objectName: "sidebar"
    color: Workspace.hasBackground ? Theme.withAlpha(Theme.surfaceNav, 0.86) : Theme.surfaceNav
    Behavior on color { ColorAnimation { duration: Theme.durPop; easing.type: Theme.easeEnter } }

    property bool expanded: true
    property bool firstRun: false
    readonly property bool _hints: Style.keyHints && !root.firstRun
    readonly property int rowH: root.wide ? Theme.px(Theme.dens(32, root.shortFrame ? 36 : 40, 44)) : Theme.chipH + Theme.sp2xs
    readonly property var shellWindow: root.Window.window
    // The width set by hand (unscaled, SidebarWidth sheet); 0 = the default.
    property int widthSetting: 0
    readonly property int expandedWidth: Theme.px(root.widthSetting > 0 ? root.widthSetting : SidebarWidth.DEFAULT)
    // The 36px icon cell plus the margins.
    readonly property int collapsedWidth: 36 + 2 * Theme.spLg
    // While the edge is held: the width it shows (scaled), -1 otherwise.
    property int _dragPreview: -1
    readonly property bool dragging: root._dragPreview >= 0
    // Labelled or the rail, as drawn now: a drag shows where it will land.
    readonly property bool wide: root.dragging ? root._dragPreview > root.collapsedWidth : root.expanded
    // A narrow sidebar (SidebarWidth sheet, 160 px): no key hints on the
    // rows, "Написать" for "Кому написать". Flyouts keep their full width.
    readonly property bool narrow: root.wide && root.width < Theme.px(SidebarWidth.NARROW)
    readonly property bool shortFrame: root.height < Theme.px(735)
    // implicitWidth, not width: a Layout writes width itself.
    implicitWidth: root.dragging ? root._dragPreview : expanded ? expandedWidth : collapsedWidth
    // On laptops a document automatically folds the rail. Moving the
    // layout on every frame rewraps the editor and every visible card.
    property bool animateWidth: true
    Behavior on implicitWidth {
        enabled: root.animateWidth && !root.dragging
        NumberAnimation { duration: Theme.durPop; easing.type: Theme.easeEnter }
    }
    clip: true

    // The edge (SidebarWidth sheet): let go at `width` px (unscaled), folded
    // into the rail, or back to the default by a double click. Main keeps it.
    // Where the edge's grip lives (edgeGrip): an item above whatever lies
    // right of the sidebar; null = inside the sidebar (clipped there).
    property Item gripHost: null
    signal widthChosen(int width)
    signal railChosen()
    signal widthReset()

    signal toggleRequested()
    signal newTaskRequested()
    signal paletteRequested(bool commands)
    signal quickNoteRequested()
    signal stopDiagnosticsRequested()

    // ── Profile (forwarded from the switcher) ──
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
    signal removeExampleRequested()
    // The running timer's line (R2-052) opens its task.
    signal timerTaskRequested(string taskId)
    // "Кому написать" (APP-321): a person opened, edited or added from the
    // sidebar's block.
    signal personRequested(string id)
    signal personEditRequested(string id)
    signal personAddRequested()
    signal inboxRequested()
    // The update line (R2-053): what's new in the release on offer.
    signal updateNotesRequested()
    property string updateVersion: AppController.availableUpdateVersion.replace(/^v/, "")
    property alias profileSwitcher: profile
    property alias profileRoute: profile.profileRoute

    // ── Workspace Studio ──
    property string activeCustomPageId: ""
    signal customPageRequested(string pageId)
    signal sectionActivated()
    signal customizeRequested()
    signal toolCommandRequested(string commandId)

    // ── My views ──
    // The list is AppController.savedViews; which one is active and whether
    // the filters have moved off it is Main's (SavedViewsHost), handed in.
    property string activeSavedViewId: ""
    property bool savedViewModified: false
    signal savedViewActivated(string id)
    signal savedViewRenameRequested(string id)
    signal savedViewUpdateRequested(string id)
    signal savedViewEditRequested(string id)
    signal saveViewRequested()
    readonly property var _savedViews: AppController.savedViews
    readonly property var _savedCounts: AppController.savedViewCounts
    readonly property bool viewsOpen: AppController.appSettings.sidebarViewsOpen === true
    readonly property bool _showViews: Workspace.sidebarBlock("views") && root._savedViews.length > 0
    readonly property bool _showWaits: Workspace.sidebarBlock("waits") && (!root.firstRun || sidebarWaits.hasAny)
    readonly property bool _showPings: Workspace.sidebarBlock("pings") && (!root.firstRun || sidebarPings.hasAny)
    readonly property int _pingCount: sidebarPings.todoCount + sidebarPings.owners.length
    readonly property var _activeView: !root.activeCustomPageId && root.activeSavedViewId
        && (AppController.currentSection === "tasks" || AppController.currentSection === "calendar")
        ? root._savedViews.find(v => v.id === root.activeSavedViewId) || null : null
    function toggleViews() {
        const settings = JSON.parse(AppController.appSettingsJson || "{}");
        settings.sidebarViewsOpen = !root.viewsOpen;
        AppController.appSettingsJson = JSON.stringify(settings);
    }
    onWideChanged: if (activity && activity.visible) activity.close()
    Connections {
        target: AppController
        function onActiveProfileChanged() { activity.close(); }
    }

    // Transient arrival/origin beacon used when navigation jumps here or a
    // secondary tool is opened via keyboard/palette.
    property string _beaconKey: ""
    property int _beaconSeq: 0
    function pulseDestination(key) {
        root._beaconKey = key;
        root._beaconSeq++;
    }
    readonly property Item moreAnchor: moreRow
    function showActivity(kind) {
        const row = kind === "waits" ? waitsButton : pingsButton;
        activity.toggle(row.visible ? row : waitsRail.visible ? waitsRail : moreRow, kind, true);
    }

    // A section is active only while no saved view or custom page is: one row lit at a time.
    readonly property string _section: root.activeCustomPageId.length > 0 ? ""
                                       : activeSavedViewId.length > 0
                                         && (AppController.currentSection === "tasks" || AppController.currentSection === "calendar")
                                         ? "" : AppController.currentSection

    // "Ctrl+N" as keymap.md writes it: "Ctrl N".
    function prettyKeys(seq) {
        if (!seq) return "";
        // Written as every key is (keymap.md): "Ctrl 1", "g b".
        return AppController.keyText(String(seq));
    }
    // A count as the list shows it: nothing for 0, "999+" past that.
    // "1 task", "3 tasks" — with the plural; "999+" stays a figure (SHELL-2).
    function savedCountText(c) {
        const n = Number(c);
        return isFinite(n) && String(n) === String(c) ? I18n.tasks(n) : I18n.t("siderail.saved.count").arg(c);
    }
    function countText(n) {
        if (n === undefined || n === null || n <= 0) return "";
        return n > 999 ? "999+" : String(n);
    }

    // F6 into the sidebar (APP-277): onto the section that is open, and ↑ / ↓
    // from there walk its rows instead of a Tab per row.
    function _stopIn(it) {
        if (!it || !it.visible) return null;
        if (it.activeFocusOnTab === true) return it;
        const kids = it.children || [];
        for (let i = 0; i < kids.length; i++) {
            const r = root._stopIn(kids[i]);
            if (r) return r;
        }
        return null;
    }
    function _find(it, name) {
        if (!it) return null;
        if (it.objectName === name) return it;
        const kids = it.children || [];
        for (let i = 0; i < kids.length; i++) {
            const r = root._find(kids[i], name);
            if (r) return r;
        }
        return null;
    }
    // A keyboard shortcut can change screens while focus stays on the page.
    // F6 and scrolling should both follow that destination, including custom pages.
    readonly property string placeName: root.activeCustomPageId ? "sidebar-custom-page-" + root.activeCustomPageId
        : root._activeView && viewsHead.visible ? "sidebar-views-head"
        : "sidebar-section-" + (AppController.currentView === "docs" ? "docs" : AppController.currentSection)
    function activeRow() {
        if (root._activeView && viewsList.visible) {
            const index = root._savedViews.findIndex(v => v.id === root.activeSavedViewId);
            if (index >= 0 && index < viewsList.count) {
                viewsList.forceLayout();
                viewsList.positionViewAtIndex(index, ListView.Contain);
                return viewsList.itemAtIndex(index) || viewsHead;
            }
        }
        return root._find(root, root.placeName);
    }
    function showCurrent() {
        if (!navigation.visible || navigation.moving || viewsList.moving) return;
        if (!navigation.interactive && !viewsList.interactive) return;
        const row = root.activeRow();
        if (row && row.visible) root.reveal(navigation, row);
    }
    onPlaceNameChanged: Qt.callLater(root.showCurrent)
    onActiveSavedViewIdChanged: Qt.callLater(root.showCurrent)
    function takeFocus() {
        const stop = root._stopIn(root.activeRow()) || root._stopIn(root);
        if (stop) stop.forceActiveFocus(Qt.TabFocusReason);
    }
    function _rove(forward) {
        const f = root.Window.activeFocusItem;
        if (!f) return;
        let n = f;
        for (let guard = 0; guard < 200; guard++) {
            n = n.nextItemInFocusChain(forward);
            if (!n || n === f) return;
            let inside = false;
            for (let p = n; p; p = p.parent) if (p === root) { inside = true; break; }
            if (inside) { n.forceActiveFocus(Qt.TabFocusReason); return; }
        }
    }
    Keys.onUpPressed: root._rove(false)
    Keys.onDownPressed: root._rove(true)
    // The keymap's own down / up walk the rows too (j / k in Vim).
    Keys.onPressed: (e) => {
        if (AppController.keyMatches("board.cursorDown", e.key, e.modifiers, e.text, e.nativeScanCode)) { root._rove(true); e.accepted = true; }
        else if (AppController.keyMatches("board.cursorUp", e.key, e.modifiers, e.text, e.nativeScanCode)) { root._rove(false); e.accepted = true; }
    }

    function focusSavedView(index) {
        const list = root.wide ? viewsList : railViews;
        if (index < 0 || index >= list.count) return;
        list.positionViewAtIndex(index, ListView.Contain);
        const it = list.itemAtIndex(index);
        if (it) it.forceActiveFocus(Qt.TabFocusReason);
    }
    function _moveSavedView(id, index, delta) {
        if (AppController.moveSavedView(id, delta))
            Qt.callLater(root.focusSavedView, index + delta);
    }
    function _deleteSavedView(id, index) {
        if (!AppController.deleteSavedView(id)) return;
        Qt.callLater(function () {
            if (root._savedViews.length > 0) root.focusSavedView(Math.min(index, root._savedViews.length - 1));
            else if (activity.mode === "views") activity.close();
        });
    }
    function _openSavedMenu(item, id, index) {
        const savedMenu = savedOptions.obtain();
        if (!savedMenu) return;
        savedMenu.targetId = id;
        savedMenu.targetIndex = index;
        savedMenu.popup(item, item.width - Theme.spMd, item.height / 2);
    }

    Rectangle {
        anchors.right: parent.right; anchors.top: parent.top; anchors.bottom: parent.bottom
        width: 1; color: Theme.border
    }
    component CreateAction: Rectangle {
        id: action
        required property string caption
        required property string accessible
        required property string triggerName
        required property string glyph
        required property string keyAction
        signal triggered()
        Layout.fillWidth: true
        Layout.preferredHeight: root.rowH
        Layout.preferredWidth: 1
        radius: Theme.radiusMd
        readonly property bool lead: action.keyAction === "task.new" && Style.fills
        color: createCA.hovered || createCA.keyboardFocused ? Theme.surfaceCardHover
             : lead ? Theme.navSelection : "transparent"
        border.width: root.wide && (!lead || Theme.highContrast) ? 1 : 0
        border.color: createCA.hovered ? Theme.borderStrong : Theme.border
        Icon {
            id: createMark
            name: action.glyph
            size: Theme.px(16)
            color: root.wide || createCA.hovered ? Theme.accentStrong : Theme.textMuted
            visible: !root.wide || createLabel.implicitWidth + size + Theme.spLg + Theme.spSm < action.width
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: root.wide ? parent.left : undefined
            anchors.leftMargin: Theme.spMd
            anchors.horizontalCenter: root.wide ? undefined : parent.horizontalCenter
        }
        Text {
            id: createLabel
            visible: root.wide
            anchors.left: createMark.visible ? createMark.right : parent.left
            anchors.leftMargin: createMark.visible ? Theme.spSm : Theme.sp2xs
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            horizontalAlignment: createMark.visible ? Text.AlignLeft : Text.AlignHCenter
            textFormat: Text.PlainText
            text: action.caption
            elide: Text.ElideRight
            color: createCA.hovered || action.lead ? Theme.text : Theme.textMuted
            font.weight: action.lead ? Theme.fwTitle : Theme.fwBody
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        ClickArea {
            id: createCA
            objectName: action.triggerName
            label: action.accessible
            shortcutId: action.keyAction
            onActivated: action.triggered()
        }
    }

    HoverHandler { id: sidebarHover }

    // The footer stays put at high UI scales and with many custom screens.
    Flickable {
        id: navigation
        objectName: "sidebar-navigation"
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: sidebarFooter.top
        anchors.topMargin: (root.shortFrame ? Theme.spLg : Theme.sp2xl) + (Qt.platform.os === "osx" ? Theme.spXl : 0)
        anchors.bottomMargin: Theme.spSm
        anchors.leftMargin: Theme.spLg
        anchors.rightMargin: Theme.spLg
        clip: true
        contentWidth: width
        contentHeight: rows.implicitHeight
        onHeightChanged: Qt.callLater(root.showCurrent)
        onInteractiveChanged: Qt.callLater(root.showCurrent)
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        ScrollBar.vertical: ThinScrollBar {}
    }

    ColumnLayout {
        id: rows
        parent: navigation.contentItem
        width: navigation.width
        spacing: Theme.sp2xs

        // Wordmark (the mark when folded) and the profile.
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: Theme.chipH
            Layout.bottomMargin: Theme.spMd
            spacing: Theme.spSm
            Item {
                Layout.preferredWidth: logo.implicitWidth
                Layout.preferredHeight: Theme.chipH
                visible: root.wide
                BrandLogo {
                    id: logo
                    anchors.verticalCenter: parent.verticalCenter
                    height: 18
                    variant: "wordmark"
                    theme: Theme.dark ? "dark" : "light"
                }
                ClickArea {
                    objectName: "sidebar-collapse"
                    label: I18n.t("sidebar.collapse")
                    shortcutId: "rail.toggle"
                    onActivated: root.toggleRequested()
                }
            }
            // Folded, the mark sits on top (X-Oth-Small) and opens the
            // sidebar again: folding by the wordmark had no way back but a key.
            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: Theme.chipH
                visible: !root.wide
                BrandLogo {
                    anchors.centerIn: parent
                    height: 18
                    variant: "mark"
                    theme: Theme.dark ? "dark" : "light"
                }
                ClickArea {
                    objectName: "sidebar-expand"
                    label: I18n.t("sidebar.expand")
                    shortcutId: "rail.toggle"
                    showTip: true
                    onActivated: root.toggleRequested()
                }
            }
            ProfileSwitcher {
                id: profile
                // Folded, the rail has the mark on top and no profile (X-Oth-Small).
                visible: root.wide
                Layout.fillWidth: true
                // What is left beside the wordmark, not the name's own width:
                // a long name elides instead of running off the sidebar.
                Layout.preferredWidth: 0
                Layout.minimumWidth: Theme.spLg
                Layout.preferredHeight: Theme.chipH
                compact: !root.wide
                hideProfileDot: root.firstRun
                onSyncStatusRequested: root.syncStatusRequested()
                onNewProfileRequested: root.newProfileRequested()
                onRenameProfileRequested: root.renameProfileRequested()
                onDuplicateProfileRequested: root.duplicateProfileRequested()
                onExportJsonRequested: root.exportJsonRequested()
                onImportJsonRequested: root.importJsonRequested()
                onExportIcsRequested: root.exportIcsRequested()
                onImportIcsRequested: root.importIcsRequested()
                onExportVaultRequested: root.exportVaultRequested()
                onImportVaultRequested: root.importVaultRequested()
                onRemoveExampleRequested: root.removeExampleRequested()
            }
        }

        GridLayout {
            columns: root.wide && navigation.width >= Theme.px(154) ? 2 : 1
            columnSpacing: Theme.spSm
            rowSpacing: Theme.spXs
            Layout.fillWidth: true
            Layout.topMargin: root.wide && !root.shortFrame ? Theme.spSm : 0
            Layout.bottomMargin: root.wide ? (root.shortFrame ? Theme.spMd : Theme.sp2xl) : Theme.spXs
            visible: Workspace.sidebarBlock("newTask")
            CreateAction {
                caption: I18n.t("sidebar.addTask")
                accessible: I18n.t("sidebar.newTask")
                triggerName: "sidebar-new-task"
                glyph: "plus"
                keyAction: "task.new"
                onTriggered: root.newTaskRequested()
            }
            CreateAction {
                caption: I18n.t("quickNote.open")
                accessible: I18n.t("sidebar.writeNote")
                triggerName: "sidebar-quick-note"
                glyph: "compose"
                keyAction: "quick-capture-notes"
                onTriggered: root.quickNoteRequested()
            }
        }

        // The running timer (X/N-Ntf-OS, R2-052): under "New task…", while a
        // timer runs — the task, the time, pause. Click opens the task.
        Item {
            id: timerLine
            objectName: "sidebar-timer"
            property var timer: ({})
            property double nowMs: Date.now()
            function refresh() { timerLine.nowMs = Date.now(); timerLine.timer = AppController.runningTimer(); }
            Component.onCompleted: timerLine.refresh()
            Timer {
                interval: 1000
                repeat: true
                running: timerLine.visible && root.wide && AppController.appActive
                         && (!root.Window.window || (root.Window.window.visible && root.Window.window.visibility !== Window.Minimized))
                onRunningChanged: if (running) timerLine.nowMs = Date.now()
                onTriggered: timerLine.nowMs = Date.now()
            }
            Connections {
                target: AppController
                function onTimerStateChanged() { timerLine.refresh(); }
                function onActiveProfileChanged() { timerLine.refresh(); }
                function onAppActiveChanged() {
                    if (AppController.appActive) timerLine.refresh();
                }
            }
            Connections {
                target: AppController.tasks
                function onDataChanged() { Qt.callLater(timerLine.refresh); }
                function onModelReset() { Qt.callLater(timerLine.refresh); }
                function onRowsRemoved() { Qt.callLater(timerLine.refresh); }
                function onRowsInserted() { Qt.callLater(timerLine.refresh); }
            }
            readonly property bool on: !!timerLine.timer.id
            visible: on && Workspace.sidebarBlock("timer")
            Layout.fillWidth: true
            Layout.preferredHeight: visible ? Theme.chipH + Theme.spXs : 0
            Layout.bottomMargin: visible ? Theme.spLg : 0
            readonly property string clock: I18n.fmtElapsed(I18n.elapsedAt(timerLine.timer, timerLine.nowMs))
            Rectangle {
                anchors.fill: parent
                radius: Theme.radiusMd
                color: timerCA.hovered ? Theme.panel2 : "transparent"
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                border.width: 1
                border.color: Theme.border
            }
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.spMd
                anchors.rightMargin: Theme.spMd
                spacing: Theme.spSm
                visible: root.wide
                StatusRing {
                    category: "prog"
                    Layout.alignment: Qt.AlignVCenter
                }
                Text {
                    objectName: "sidebar-timer-title"
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    // A timer running in another profile names it (IDIOT-CAL-6).
                    text: (timerLine.timer.title || "") + (timerLine.timer.profile ? " · " + timerLine.timer.profile : "")
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                Rectangle {
                    visible: Style.urgency
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: Theme.spXs; implicitHeight: Theme.spXs; radius: width / 2
                    color: Theme.signalNow
                }
                Text {
                    objectName: "sidebar-timer-clock"
                    Layout.alignment: Qt.AlignVCenter
                    textFormat: Text.PlainText
                    text: timerLine.clock
                    color: Theme.signalNow
                    font.family: Theme.fontMono
                    font.features: Theme.tabularNums
                    font.pixelSize: Theme.fsXs
                }
                Item {
                    implicitWidth: Theme.spLg
                    implicitHeight: Theme.spLg
                    Layout.alignment: Qt.AlignVCenter
                    Icon {
                        anchors.centerIn: parent
                        name: "pause"
                        size: Theme.px(10)
                        color: pauseCA.hovered ? Theme.text : Theme.textMuted
                        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    }
                    ClickArea {
                        id: pauseCA
                        objectName: "sidebar-timer-pause"
                        anchors.margins: -Theme.spXs
                        z: 2
                        label: I18n.t("sidebar.timer.pause")
                        shortcutId: "task.timer"
                        onActivated: AppController.stopTaskTimer(timerLine.timer.id, timerLine.timer.profileId)
                    }
                }
                KeyHint {
                    visible: Style.keyHints && keys.length > 0
                    Layout.alignment: Qt.AlignVCenter
                    // "⏸ T" as the sheet and focus mode write it (R4-016).
                    keys: {
                        const k = AppController.shortcuts.length >= 0 ? root.prettyKeys(AppController.shortcutFor("task.timer")) : "";
                        return k.length === 1 ? k.toUpperCase() : k;
                    }
                }
            }
            Icon {
                visible: !root.wide
                anchors.centerIn: parent
                name: "timer"
                color: Theme.signalNow
            }
            ClickArea {
                id: timerCA
                objectName: "sidebar-timer-open"
                label: I18n.t("sidebar.timer.open")
                tip: (timerLine.timer.title || "") + " · " + timerLine.clock
                showTip: !root.wide
                onActivated: {
                    if (timerLine.timer.profileId === AppController.activeProfileId) root.timerTaskRequested(timerLine.timer.id);
                    else AppController.focusTaskAction("open", timerLine.timer.id, timerLine.timer.profileId);
                }
            }
        }

        Repeater {
            model: Workspace.sidebarSections
            delegate: NavRow {
                id: stdNav
                required property var modelData
                required property int index
                readonly property string sid: String(stdNav.modelData.id)
                readonly property bool secVisible: !!stdNav.modelData.visible
                readonly property var _meta: ({
                    "today":    { obj: "sidebar-section-today",     sec: "today",     vw: "",      defLabel: I18n.t("sidebar.today"),    defIcon: "today",    key: "section.today" },
                    "tasks":    { obj: "sidebar-section-tasks",     sec: "tasks",     vw: "",      defLabel: I18n.t("sidebar.tasks"),    defIcon: "list",     key: "section.tasks" },
                    "notes":    { obj: "sidebar-section-knowledge", sec: "knowledge", vw: "notes", defLabel: I18n.t("siderail.notes"),    defIcon: "notebook", key: "section.knowledge" },
                    "calendar": { obj: "sidebar-section-calendar",  sec: "calendar",  vw: "",      defLabel: I18n.t("sidebar.calendar"), defIcon: "calendar", key: "section.calendar" },
                    "docs":     { obj: "sidebar-section-docs",      sec: "knowledge", vw: "docs",  defLabel: I18n.t("siderail.docs"),     defIcon: "doc",      key: "view.docs" }
                })[stdNav.sid] || ({ obj: "", sec: stdNav.sid, vw: "", defLabel: stdNav.sid, defIcon: "today", key: "" })
                objectName: stdNav._meta.obj
                visible: Workspace.editMode || stdNav.secVisible
                opacity: stdNav.secVisible ? 1.0 : 0.45
                section: stdNav._meta.sec
                view: stdNav._meta.vw
                strikeOut: Workspace.editMode && !stdNav.secVisible
                editTargetId: "sidebar:sec:" + stdNav.sid
                editSelected: Workspace.editMode && Workspace.selectedTarget === ("sidebar:sec:" + stdNav.sid)
                label: (stdNav.modelData.label && String(stdNav.modelData.label).length > 0)
                    ? String(stdNav.modelData.label) : stdNav._meta.defLabel
                iconName: (stdNav.modelData.icon && String(stdNav.modelData.icon).length > 0)
                    ? String(stdNav.modelData.icon) : stdNav._meta.defIcon
                shortcutId: stdNav._meta.key

                TapHandler {
                    acceptedButtons: Qt.RightButton
                    onTapped: (ev) => {
                        if (!Workspace.editMode) Workspace.enterEdit();
                        Workspace.selectTarget("sidebar:sec:" + stdNav.sid);
                        const secCtxMenu = sectionOptions.obtain();
                        if (!secCtxMenu) return;
                        secCtxMenu.targetId = stdNav.sid;
                        secCtxMenu.targetVisible = stdNav.secVisible;
                        secCtxMenu.popup(stdNav, ev.position.x, ev.position.y);
                    }
                }

                // Inline drag grip + hide/show button shown ONLY in Edit Mode
                RowLayout {
                    visible: Workspace.editMode && root.wide
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.sp2xs
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.sp2xs
                    z: 20

                    Rectangle {
                        objectName: "sidebar-drag-sec-" + stdNav.sid
                        Layout.preferredWidth: Theme.px(18); Layout.preferredHeight: Theme.px(20); radius: Theme.radiusXs
                        color: secDragMA.pressed || secDragMA.containsMouse ? Theme.panel2 : "transparent"
                        Text { anchors.centerIn: parent; text: "⋮⋮"; color: Theme.textDim; font.pixelSize: Theme.fsXs }
                        MouseArea {
                            id: secDragMA
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.SizeVerCursor
                            property real lastY: 0
                            onPressed: (m) => {
                                Workspace.selectTarget("sidebar:sec:" + stdNav.sid);
                                lastY = secDragMA.mapToItem(root, 0, m.y).y;
                            }
                            onPositionChanged: (m) => {
                                if (!pressed) return;
                                const cy = secDragMA.mapToItem(root, 0, m.y).y;
                                const pitch = root.rowH + Theme.sp2xs;
                                const diff = cy - lastY;
                                if (diff >= pitch * 0.65) {
                                    lastY += pitch;
                                    Workspace.moveSection(stdNav.sid, 1);
                                } else if (diff <= -pitch * 0.65) {
                                    lastY -= pitch;
                                    Workspace.moveSection(stdNav.sid, -1);
                                }
                            }
                        }
                    }

                    Rectangle {
                        objectName: "sidebar-toggle-sec-" + stdNav.sid
                        Layout.preferredWidth: Theme.px(20); Layout.preferredHeight: Theme.px(20); radius: Theme.radiusXs
                        color: secTogCA.hovered ? Theme.panel2 : "transparent"
                        border.width: 1; border.color: secTogCA.hovered ? Theme.borderStrong : "transparent"
                        Text {
                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: stdNav.secVisible ? "×" : "+"
                            color: stdNav.secVisible ? Theme.textMuted : Theme.accentStrong
                            font.pixelSize: Theme.fsSm
                            font.weight: Theme.fwHeading
                        }
                        ClickArea {
                            id: secTogCA
                            label: stdNav.secVisible ? I18n.t("ws.menu.hideTab") : I18n.t("ws.menu.showTab")
                            onActivated: Workspace.toggleSection(stdNav.sid)
                        }
                    }
                }
            }
        }
        Repeater {
            model: Workspace.customPages
            delegate: Item {
                id: cpNav
                required property var modelData
                required property int index
                readonly property string pageId: String(cpNav.modelData.id || "")
                readonly property bool active: root.activeCustomPageId === cpNav.pageId
                readonly property bool editSelected: Workspace.editMode && Workspace.selectedTarget === ("sidebar:page:" + cpNav.pageId)
                objectName: "sidebar-custom-page-" + cpNav.pageId
                Layout.fillWidth: true
                Layout.preferredHeight: root.rowH
                Rectangle {
                    anchors.fill: parent
                    radius: Theme.radiusMd
                    color: cpNav.active ? Theme.accentSoft : (cpCA.hovered ? Theme.panel2 : "transparent")
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    border.width: cpNav.editSelected ? 1 : 0
                    border.color: Theme.accent
                }
                Rectangle {
                    visible: cpNav.active && root.wide
                    anchors.left: parent.left; anchors.leftMargin: Theme.sp2xs
                    anchors.verticalCenter: parent.verticalCenter
                    width: 3; height: Math.round(parent.height * 0.52); radius: 2
                    color: Theme.accent
                }
                Rectangle {
                    visible: !root.wide && cpNav.active
                    anchors.centerIn: parent
                    width: Math.min(parent.width, Theme.px(34))
                    height: width
                    radius: Theme.radiusMd
                    color: Theme.panel2
                }
                Icon {
                    id: cpIcon
                    anchors.left: root.wide ? parent.left : undefined
                    anchors.leftMargin: root.wide ? Theme.spMd : 0
                    anchors.centerIn: root.wide ? undefined : parent
                    anchors.verticalCenter: root.wide ? parent.verticalCenter : undefined
                    name: String(cpNav.modelData.icon || "columns")
                    size: root.wide ? Theme.px(15) : Theme.px(16)
                    color: cpNav.active ? Theme.accentStrong : (cpCA.hovered ? Theme.text : Theme.textMuted)
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                }
                Text {
                    id: cpLabel
                    visible: root.wide
                    anchors.left: cpIcon.right; anchors.leftMargin: Theme.spSm
                    anchors.right: parent.right; anchors.rightMargin: Workspace.editMode ? Theme.px(66) : Theme.spSm
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: String(cpNav.modelData.title || "")
                    elide: Text.ElideRight
                    color: cpNav.active || cpCA.hovered ? Theme.text : Theme.textMuted
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    font.weight: cpNav.active && Style.fills ? Theme.fwHeading : Theme.fwBody
                }
                CursorBar {
                    shown: false
                    anchors.left: cpLabel.left
                    anchors.top: cpLabel.bottom
                    anchors.topMargin: 1
                }
                ClickArea {
                    id: cpCA
                    label: String(cpNav.modelData.title || "")
                    role: Accessible.PageTab
                    checkable: true
                    checked: cpNav.active
                    showTip: !root.wide
                    onActivated: {
                        root.customPageRequested(cpNav.pageId);
                        if (Workspace.editMode) Workspace.selectTarget("sidebar:page:" + cpNav.pageId);
                    }
                }
                TapHandler {
                    acceptedButtons: Qt.RightButton
                    onTapped: (ev) => {
                        if (!Workspace.editMode) Workspace.enterEdit();
                        Workspace.selectTarget("sidebar:page:" + cpNav.pageId);
                        const customPageCtxMenu = pageOptions.obtain();
                        if (!customPageCtxMenu) return;
                        customPageCtxMenu.targetId = cpNav.pageId;
                        customPageCtxMenu.popup(cpNav, ev.position.x, ev.position.y);
                    }
                }

                // Inline drag-to-reorder + duplicate + delete buttons in Edit Mode
                RowLayout {
                    visible: Workspace.editMode && root.wide
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.sp2xs
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.sp2xs
                    z: 20

                    Rectangle {
                        objectName: "sidebar-drag-page-" + cpNav.pageId
                        Layout.preferredWidth: Theme.px(18); Layout.preferredHeight: Theme.px(20); radius: Theme.radiusXs
                        color: cpDragMA.pressed || cpDragMA.containsMouse ? Theme.panel2 : "transparent"
                        Text { anchors.centerIn: parent; text: "⋮⋮"; color: Theme.textDim; font.pixelSize: Theme.fsXs }
                        MouseArea {
                            id: cpDragMA
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.SizeVerCursor
                            property real lastY: 0
                            onPressed: (m) => {
                                Workspace.selectTarget("sidebar:page:" + cpNav.pageId);
                                lastY = cpDragMA.mapToItem(root, 0, m.y).y;
                            }
                            onPositionChanged: (m) => {
                                if (!pressed) return;
                                const cy = cpDragMA.mapToItem(root, 0, m.y).y;
                                const pitch = root.rowH + Theme.sp2xs;
                                const diff = cy - lastY;
                                if (diff >= pitch * 0.65) {
                                    lastY += pitch;
                                    Workspace.moveCustomPage(cpNav.pageId, 1);
                                } else if (diff <= -pitch * 0.65) {
                                    lastY -= pitch;
                                    Workspace.moveCustomPage(cpNav.pageId, -1);
                                }
                            }
                        }
                    }

                    Rectangle {
                        objectName: "sidebar-dup-page-" + cpNav.pageId
                        Layout.preferredWidth: Theme.px(18); Layout.preferredHeight: Theme.px(20); radius: Theme.radiusXs
                        color: cpDupCA.hovered ? Theme.panel2 : "transparent"
                        Text { anchors.centerIn: parent; text: "+"; color: Theme.textMuted; font.pixelSize: Theme.fsSm }
                        ClickArea {
                            id: cpDupCA
                            label: I18n.t("ws.menu.duplicate")
                            onActivated: {
                                const dup = Workspace.duplicateCustomPage(cpNav.pageId);
                                if (dup.length) root.customPageRequested(dup);
                            }
                        }
                    }

                    Rectangle {
                        objectName: "sidebar-del-page-" + cpNav.pageId
                        Layout.preferredWidth: Theme.px(18); Layout.preferredHeight: Theme.px(20); radius: Theme.radiusXs
                        color: cpDelCA.hovered ? Theme.panel2 : "transparent"
                        Text { anchors.centerIn: parent; text: "×"; color: Theme.danger; font.pixelSize: Theme.fsSm }
                        ClickArea {
                            id: cpDelCA
                            label: I18n.t("common.delete")
                            onActivated: Workspace.deleteCustomPage(cpNav.pageId)
                        }
                    }
                }
            }
        }
        Rectangle {
            objectName: "sidebar-blocks-divider"
            visible: root._showViews || root._showWaits || root._showPings
            Layout.fillWidth: true
            Layout.leftMargin: Theme.spMd
            Layout.rightMargin: Theme.spMd
            Layout.topMargin: root.shortFrame ? Theme.spMd : Theme.spXl
            Layout.bottomMargin: root.shortFrame ? Theme.spMd : Theme.spXl
            implicitHeight: 1
            color: Theme.border
        }
        NavRow {
            id: viewsHead
            objectName: "sidebar-views-head"
            visible: root._showViews
            label: active ? root._activeView.name + (root.savedViewModified ? " •" : "") : I18n.t("sidebar.myViews")
            iconName: "bookmark"
            auxiliary: true
            active: root._activeView !== null && (!root.wide || !root.viewsOpen)
            expanded: root.wide ? root.viewsOpen : activity.visible && activity.mode === "views"
            suffixIcon: root.viewsOpen ? "chevron-down" : "chevron-right"
            onTriggered: {
                if (root.wide) root.toggleViews();
                else activity.toggle(viewsHead, "views");
            }
        }
        ListView {
            id: viewsList
            objectName: "sidebar-views-list"
            visible: root._showViews && root.wide && root.viewsOpen
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(contentHeight, Math.max(Theme.px(96), navigation.height - y
                - (Number(inboxButton.visible) + Number(waitsButton.visible) + Number(pingsButton.visible)) * (root.rowH + Theme.sp2xs) - Theme.spSm))
            clip: true
            spacing: Theme.sp2xs
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height
            model: visible ? root._savedViews : []
            // The actions above can wrap after the shortcut, moving this
            // viewport without resizing the outer Flickable. Follow layout
            // changes, never the user's own scrolling.
            onYChanged: if (root._activeView) Qt.callLater(root.showCurrent)
            onHeightChanged: if (root._activeView) Qt.callLater(root.showCurrent)
            onVisibleChanged: Qt.callLater(root.showCurrent)
            ScrollBar.vertical: ThinScrollBar { objectName: "sidebar-views-scrollbar" }
            delegate: ViewRow {}
        }
        NavRow {
            id: inboxButton
            objectName: "sidebar-inbox-button"
            visible: root.wide && (AppController.inboxItems.length > 0 || !!AppController.inboxError || AppController.syncSources.length > 0)
            label: I18n.t("eventLog.tab.inbox")
            iconName: "bell"
            count: AppController.inboxUnread
            auxiliary: true
            onTriggered: root.inboxRequested()
        }
        NavRow {
            id: waitsButton
            objectName: "sidebar-waits-button"
            visible: root.wide && root._showWaits
            label: I18n.t("waits.title")
            iconName: "clock"
            count: sidebarWaits.liveCount
            auxiliary: true
            expanded: activity.visible && activity.mode === "waits"
            onTriggered: activity.toggle(waitsButton, "waits")
        }
        NavRow {
            id: pingsButton
            objectName: "sidebar-pings-button"
            visible: root.wide && root._showPings
            label: root.narrow ? I18n.t("today.people.short") : I18n.t("today.people")
            iconName: "send"
            count: root._pingCount
            auxiliary: true
            expanded: activity.visible && activity.mode === "pings"
            onTriggered: activity.toggle(pingsButton, "pings")
        }
        NavRow {
            id: waitsRail
            objectName: "sidebar-waits-rail"
            visible: !root.wide && (root._showWaits || root._showPings)
            label: root._showWaits && root._showPings ? I18n.t("waits.rail")
                : root._showWaits ? I18n.t("waits.title") : I18n.t("today.people")
            iconName: "message"
            count: (root._showWaits ? sidebarWaits.liveCount : 0) + (root._showPings ? root._pingCount : 0)
            auxiliary: true
            expanded: activity.visible && activity.mode !== "views"
            onTriggered: activity.toggle(waitsRail, root._showWaits && root._showPings ? "both" : root._showWaits ? "waits" : "pings")
        }
        // The global palette is available even when a workspace hides creation.
        // On the rail keep the same order, with an icon for each destination.
        Rectangle {
            id: findEverywhere
            Layout.fillWidth: true
            Layout.preferredHeight: root.rowH
            Layout.topMargin: root.wide ? Theme.spXl : Theme.spXs
            radius: Theme.radiusMd
            // A stable one-click command on every screen. Only the local
            // search in the page header should look like a text field.
            color: findCA.hovered ? Theme.surfaceCardHover : "transparent"
            border.color: Theme.borderStrong
            border.width: Theme.highContrast && findCA.hovered ? 1 : 0
            Icon {
                id: searchMark
                name: "search"
                color: findCA.hovered ? Theme.text : Theme.textMuted
                size: Theme.px(16)
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: root.wide ? parent.left : undefined
                anchors.leftMargin: Theme.spMd
                anchors.horizontalCenter: root.wide ? undefined : parent.horizontalCenter
            }
            Text {
                id: findLabel
                visible: root.wide
                anchors.left: searchMark.right; anchors.leftMargin: Theme.spMd
                anchors.right: findKey.visible ? findKey.left : parent.right
                anchors.rightMargin: Theme.spSm
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: I18n.t(root.narrow ? "sidebar.find" : "sidebar.findEverywhere")
                elide: Text.ElideRight
                color: findCA.hovered ? Theme.text : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
            }
            // Measure the full label independently of the right anchor that the hint moves.
            TextMetrics {
                id: findMetrics
                font: findLabel.font
                text: findLabel.text
            }
            KeyHint {
                id: findKey
                visible: root.wide && !root.narrow && keys.length > 0 && root._hints
                         && searchMark.width + 3 * Theme.spMd + findMetrics.advanceWidth + Theme.spSm + implicitWidth < findEverywhere.width
                anchors.right: parent.right; anchors.rightMargin: Theme.spMd
                anchors.verticalCenter: parent.verticalCenter
                keys: AppController.shortcuts.length >= 0 ? root.prettyKeys(AppController.shortcutFor("palette.open")) : ""
            }
            ClickArea {
                id: findCA
                objectName: "sidebar-find"
                label: I18n.t("sidebar.findEverywhere")
                shortcutId: "palette.open"
                showTip: !root.wide || !findKey.visible
                onActivated: root.paletteRequested(false)
            }
        }
    }

    ColumnLayout {
        id: sidebarFooter
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Theme.spLg
        spacing: Theme.sp2xs
        // Screen tools live outside the list, even if every section is hidden.
        RowLayout {
            Layout.fillWidth: true
            Layout.bottomMargin: root.wide && !root.shortFrame ? Theme.spMd : 0
            spacing: Theme.sp2xs
            Text {
                visible: root.wide
                Layout.fillWidth: true
                Layout.leftMargin: Theme.spMd
                text: I18n.t("ws.screens")
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                font.weight: Theme.fwTitle
                elide: Text.ElideRight
            }
            ScreenButton {
                objectName: "sidebar-edit-screens"
                visible: root.wide || !Workspace.editMode
                glyph: "layout"
                label: I18n.t("ws.editScreens")
                selected: Workspace.editMode
                onClicked: {
                    Workspace.enterEdit();
                    Workspace.clearSelection();
                }
            }
            ScreenButton {
                objectName: "sidebar-add-screen"
                visible: root.wide || Workspace.editMode
                glyph: "plus"
                label: I18n.t("ws.newScreenEmpty")
                onClicked: {
                    Workspace.enterEdit();
                    root.customPageRequested(Workspace.addCustomPage("", "columns", ""));
                }
            }
        }

        // A temporary stop action stays reachable even on the collapsed rail.
        Loader {
            active: Diagnostics.recording
            visible: active
            Layout.fillWidth: true
            Layout.preferredHeight: root.rowH
            sourceComponent: Rectangle {
                radius: Theme.radiusMd
                color: stopRecording.hovered ? Theme.panel2 : "transparent"
                Rectangle {
                    id: stopMark
                    anchors.left: root.wide ? parent.left : undefined
                    anchors.leftMargin: root.wide ? Theme.spMd : 0
                    anchors.horizontalCenter: root.wide ? undefined : parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.px(12)
                    height: width
                    radius: Theme.px(2)
                    color: Theme.danger
                }
                Text {
                    visible: root.wide
                    anchors.left: stopMark.right
                    anchors.leftMargin: root.narrow ? Theme.spSm : Theme.spLg
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: stopRecording.label
                    textFormat: Text.PlainText
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    elide: Text.ElideRight
                }
                ClickArea {
                    id: stopRecording
                    objectName: "sidebar-stop-diagnostics"
                    label: I18n.t("diagnostics.stop")
                    tip: hovered || keyboardFocused
                         ? label + "\n" + I18n.t("diagnostics.remaining").arg(I18n.fmtElapsed(Diagnostics.remainingSeconds)) : ""
                    onActivated: root.stopDiagnosticsRequested()
                }
            }
        }

        // Settings and a single permanent entry to the secondary actions.
        // Neither one can be hidden in the workspace editor.
        GridLayout {
            Layout.fillWidth: true
            columns: root.wide ? 2 : 1
            columnSpacing: Theme.sp2xs
            rowSpacing: Theme.sp2xs

            NavRow {
                id: settingsRow
                objectName: "sidebar-section-settings"
                Layout.row: 0
                Layout.column: 0
                Layout.fillWidth: true
                section: "settings"
                label: I18n.t("sidebar.settings")
                iconName: "settings"
                shortcutId: "view.settings"
                statusDetail: gitSyncDot.visible ? I18n.t("settings.sync.group") + " · " + gitSyncDot.info.text : ""
                Rectangle {
                    id: gitSyncDot
                    objectName: "sidebar-git-sync-dot"
                    property int _syncRev: 0
                    Connections {
                        target: AppController
                        function onGitSyncChanged() { gitSyncDot._syncRev++; }
                    }
                    readonly property var _st: gitSyncDot._syncRev >= 0 ? AppController.gitSyncStatus() : ({})
                    readonly property var info: I18n.gitSyncInfo(gitSyncDot._st, true)
                    visible: String(gitSyncDot._st.remote || "").length > 0
                    // Keep the trailing edge free for the Settings shortcut.
                    anchors.left: parent.left
                    anchors.leftMargin: root.wide ? Theme.spMd + Theme.px(11) : Math.round(parent.width / 2) + Theme.px(4)
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.verticalCenterOffset: -Theme.px(6)
                    width: Theme.px(8); height: width; radius: width / 2
                    border.width: 1
                    border.color: Theme.surfaceNav
                    color: info.state === "busy" ? Theme.accent : info.state === "error" ? Theme.danger
                         : info.state === "warning" ? Theme.warning : info.state === "ok" ? Theme.success : Theme.textMuted
                }
            }

            Item {
                id: moreRow
                objectName: "sidebar-more"
                Layout.row: root.wide ? 0 : 1
                Layout.column: root.wide ? 1 : 0
                Layout.fillWidth: !root.wide
                Layout.preferredWidth: root.wide ? (root.narrow ? Theme.chipH : root.rowH) : -1
                Layout.preferredHeight: root.rowH
                readonly property bool active: (!!moreOptions.menu && moreOptions.menu.visible) || (!!tools && tools.visible)
                property ToolsPopover tools: null
                function obtainTools(): ToolsPopover {
                    if (!tools) tools = toolsFactory.createObject(moreRow) as ToolsPopover;
                    return tools;
                }
                function showTools(): void {
                    const popup = moreRow.obtainTools();
                    if (popup) popup.openAt(moreRow);
                }
                Rectangle {
                    anchors.fill: parent
                    radius: Theme.radiusMd
                    color: moreCA.hovered || moreRow.active ? Theme.panel2 : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                }
                SpotlightPulse {
                    objectName: "sidebar-tools-beacon"
                    radius: Theme.radiusMd
                    showBar: false
                    pulseSeq: root._beaconKey === "tools" ? root._beaconSeq : 0
                }
                Icon {
                    anchors.centerIn: parent
                    name: "more"
                    size: Theme.px(18)
                    color: moreRow.active || moreCA.hovered ? Theme.text : Theme.textDim
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                }
                ClickArea {
                    id: moreCA
                    // The tools discovery hint and beacon point here.
                    objectName: "sidebar-tools-btn"
                    label: I18n.t("sidebar.more")
                    showTip: !moreRow.active
                    onActivated: {
                        if (moreOptions.menu && moreOptions.menu.visible) { moreOptions.menu.close(); return; }
                        if (moreRow.tools && moreRow.tools.visible) { moreRow.tools.close(); return; }
                        moreCA.showMenu(moreCA.keyboardFocused ? 1 : -1);
                    }
                    function showMenu(index: int) : void {
                        const moreMenu = moreOptions.obtain();
                        if (!moreMenu) return;
                        const bottom = moreRow.mapToItem(root, 0, moreRow.height).y;
                        const x = Workspace.sidebarRight ? -moreMenu.implicitWidth - Theme.spSm : root.width + Theme.spSm;
                        moreMenu.popup(root, x, bottom - moreMenu.implicitHeight);
                        if (index >= 0) moreMenu.currentIndex = index;
                    }
                }
                Component {
                    id: toolsFactory
                    ToolsPopover {
                        id: toolsPopover
                        parent: moreRow
                        onBackRequested: {
                            // Returning from hover and from the explicit click
                            // path should land on the same row of More.
                            toolsPopover.returnToParent = true;
                            moreOptions.menu.dismissBranch();
                            toolsPopover.close();
                        }
                        property bool returnToParent: false
                        function restoreParent() : void {
                            if (!toolsPopover.returnToParent || toolsPopover.visible) return;
                            // Enter then Esc can arrive before More finishes fading out.
                            if (moreOptions.menu.visible && !moreOptions.menu.opened) return;
                            toolsPopover.returnToParent = false;
                            if (!moreOptions.menu.visible) moreCA.showMenu(2);
                            moreOptions.menu.currentIndex = 2;
                            moreOptions.menu.itemAt(2).forceActiveFocus(Qt.BacktabFocusReason);
                        }
                        onClosed: Qt.callLater(toolsPopover.restoreParent)
                        readonly property Connections parentWatch: Connections {
                            target: moreOptions.menu
                            function onClosed() { Qt.callLater(toolsPopover.restoreParent); }
                        }
                        onCommandActivated: (commandId) => root.toolCommandRequested(commandId)
                    }
                }
                MenuSlot {
                    id: moreOptions
                    factory: AppMenu {
                        id: moreMenu
                        objectName: "sidebar-more-menu"
                        margins: Theme.spMd
                        minWidth: Theme.px(268)
                        AppMenuHeader { text: I18n.t("sidebar.more") }
                        FooterAction {
                            objectName: "sidebar-palette"
                            iconName: "search"
                            text: I18n.t("cmd.group.commands")
                            shortcutId: "palette.open"
                            onTriggered: Qt.callLater(() => root.paletteRequested(true))
                        }
                        FooterAction {
                            objectName: "sidebar-tools"
                            iconName: "bolt"
                            text: I18n.t("sidebar.tools")
                            listProvider: () => moreRow.obtainTools()
                            onTriggered: {
                                moreMenu.close();
                                Qt.callLater(moreRow.showTools);
                            }
                        }
                        AppMenuSeparator {}
                        FooterAction {
                            objectName: "sidebar-customize"
                            iconName: "layout"
                            text: Workspace.editMode ? I18n.t("ws.editing") : I18n.t("ws.customizeBtn")
                            shortcutId: "workspace.customize"
                            onTriggered: Qt.callLater(() => root.customizeRequested())
                        }
                        FooterAction {
                            objectName: "sidebar-theme-toggle"
                            iconName: Theme.dark ? "sun" : "moon"
                            text: Theme.dark ? I18n.t("sidebar.themeLight") : I18n.t("sidebar.themeDark")
                            shortcutId: "theme.toggle"
                            onTriggered: AppController.theme = Theme.dark ? "light" : "dark"
                        }
                        AppMenuSeparator {}
                        FooterAction {
                            objectName: "sidebar-hotkeys"
                            iconName: "keyboard"
                            text: I18n.t("sidebar.shortcutKeys")
                            shortcutId: "hotkeys.open.alt"
                            onTriggered: Qt.callLater(() => root.toolCommandRequested("hotkeys.open"))
                        }
                    }
                }
            }
        }
        // One destination when the build can only open the release page.
        // On narrow rails the restart action wraps without obscuring the version.
        Rectangle {
            id: updateLine
            objectName: "sidebar-update"
            readonly property string phase: AppController.updatePhase
            readonly property bool can: AppController.updateCanInstall
            readonly property bool busy: phase === "checking" || phase === "downloading" || phase === "verifying"
            readonly property string released: I18n.fmtDateTime(AppController.latestPublishedAt, "dayMonth")
            readonly property string available: I18n.t("update.line.available").arg(root.updateVersion)
            visible: root.wide && root.updateVersion.length > 0 && phase !== "installing"
            Layout.fillWidth: true
            Layout.leftMargin: Theme.spXs
            Layout.rightMargin: Theme.spXs
            Layout.topMargin: Theme.spXs
            implicitHeight: updateRow.implicitHeight + 2 * Theme.spSm
            radius: Theme.radiusMd
            color: "transparent"
            border.color: Theme.border
            border.width: 1
            GridLayout {
                id: updateRow
                anchors.fill: parent
                anchors.leftMargin: Theme.spMd
                anchors.rightMargin: Theme.spMd
                readonly property bool stacked: root.narrow || updateLine.phase === "ready"
                columns: stacked ? 1 : 2
                columnSpacing: Theme.spSm
                rowSpacing: Theme.spXs
                Text {
                    id: updateText
                    objectName: "sidebar-update-text"
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text: updateLine.phase === "downloading" ? I18n.t("update.line.downloading").arg(root.updateVersion)
                                                                  .arg(Math.round(AppController.updateProgress * 100))
                        : updateLine.phase === "ready" ? I18n.t("update.line.ready").arg(root.updateVersion)
                        : updateRow.stacked || (updateRow.width >= fullLabel.advanceWidth + fullAction.advanceWidth + Theme.spSm)
                          ? updateLine.available : root.updateVersion
                    TextMetrics {
                        id: fullLabel
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                        text: updateLine.available
                    }
                    TextMetrics {
                        id: fullAction
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                        text: updateLine.busy ? "" : updateAct.text
                    }
                    color: notesCA.hovered ? Theme.textMuted : Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    ClickArea {
                        id: notesCA
                        objectName: "sidebar-update-notes"
                        anchors.margins: -Theme.sp2xs
                        enabled: updateLine.can && !updateLine.busy
                        label: I18n.t("update.line.whatsNew") + " · " + root.updateVersion
                        tip: label + (updateLine.released ? " · " + updateLine.released : "")
                        onActivated: root.updateNotesRequested()
                    }
                }
                Text {
                    id: updateAct
                    objectName: "sidebar-update-action"
                    visible: !updateLine.busy
                    textFormat: Text.PlainText
                    Layout.fillWidth: updateRow.stacked
                    Layout.maximumWidth: updateRow.width
                    wrapMode: Text.Wrap
                    text: updateLine.phase === "ready" ? I18n.t("settings.about.restartToUpdate")
                        : updateLine.can ? I18n.t("update.line.install") : I18n.t("update.line.download")
                    color: updActCA.hovered ? Theme.textMuted : Theme.text
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    font.underline: true
                    ClickArea {
                        id: updActCA
                        anchors.margins: -Theme.sp2xs
                        label: updateLine.can ? updateAct.text : I18n.t("settings.about.download")
                        showTip: !updateLine.can
                        onActivated: {
                            if (updateLine.phase === "ready") AppController.updateInstallRequested();
                            else if (updateLine.can) AppController.downloadUpdate();
                            else AppController.openLatestRelease();
                        }
                    }
                }
            }
        }
        // A channel build, always in sight (dogfood 2026-10-20 #10): a framed
        // "feature" and the commit, so it is never taken for stable. Folded,
        // the frame alone with the first letter.
        Row {
            objectName: "sidebar-channel"
            visible: Brand.channelBuild
            Layout.leftMargin: root.wide ? Theme.spMd : 0
            Layout.alignment: root.wide ? Qt.AlignLeft : Qt.AlignHCenter
            Layout.topMargin: Theme.spMd
            spacing: Theme.spXs
            Text {
                id: channelChip
                objectName: "sidebar-channel-chip"
                textFormat: Text.PlainText
                text: root.wide ? Brand.channel : Brand.channel.charAt(0)
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                font.weight: Theme.fwTitle
                leftPadding: Theme.spXs
                rightPadding: Theme.spXs
                topPadding: 1
                bottomPadding: 1
                Rectangle {
                    z: -1
                    anchors.fill: parent
                    radius: Theme.radiusSm
                    color: "transparent"
                    border.width: 1
                    border.color: Theme.borderStrong
                }
                HoverHandler { id: channelHover }
                ToolTip.visible: channelHover.hovered
                ToolTip.delay: 400
                ToolTip.text: I18n.t("build.channel.tip").arg(Brand.channel) + "\n" + Brand.buildLine()
                Accessible.role: Accessible.StaticText
                Accessible.name: Brand.buildLine()
            }
            Text {
                objectName: "sidebar-channel-sha"
                visible: root.wide && AppController.buildSha.length > 0
                anchors.verticalCenter: channelChip.verticalCenter
                textFormat: Text.PlainText
                text: AppController.buildSha
                color: Theme.textDim
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsXs
            }
        }
    }

    // Keep the standard menu's keyboard handling and shortcut text, with
    // room in front of the label for the same icons as the sidebar.
    component FooterAction: AppMenuItem {
        id: entry
        required property string iconName
        leftPadding: Theme.spLg + Theme.px(16) + Theme.spMd
        implicitHeight: Math.max(Theme.px(35), implicitContentHeight + topPadding + bottomPadding)
        font.pixelSize: Theme.fsSm
        Icon {
            anchors.left: parent.left
            anchors.leftMargin: Theme.spLg
            anchors.verticalCenter: parent.verticalCenter
            name: entry.iconName
            size: Theme.px(16)
            color: entry.highlighted ? Theme.text : Theme.textDim
        }
    }

    // One popup for the labelled rows and the rail. The indicators use these
    // same models even while closed. Only create the full rows on demand.
    Popup {
        id: activity
        objectName: "sidebar-waits-popover"
        property string mode: ""
        readonly property bool both: mode === "both"
        readonly property string title: mode === "views" ? I18n.t("sidebar.myViews")
            : mode === "waits" ? I18n.t("waits.title") : mode === "pings" ? I18n.t("today.people") : I18n.t("sidebar.activity")
        readonly property real room: Math.max(Theme.px(100), (root.shellWindow ? root.shellWindow.height : root.height) - 2 * margins)
        property bool keyboard: false
        function toggle(button, kind, byKey) {
            if (visible && mode === kind) { close(); return; }
            keyboard = byKey === true || button.keyboardFocused;
            parent = button;
            mode = kind;
            activityScroll.contentY = 0;
            open();
        }
        // The trigger's ClickArea owns keyboard focus, not its parent row.
        // Wait for the first visible Repeater delegate before transferring it.
        onOpened: if (keyboard) Qt.callLater(function () {
            if (!activity.opened) return;
            if (activity.mode === "views") root.focusSavedView(0);
            else (root._stopIn(activityLists) || closeActivity).forceActiveFocus(Qt.TabFocusReason);
        })
        focus: true
        margins: Theme.spMd
        padding: Theme.spMd
        width: Math.min(Theme.px(340), (root.shellWindow ? root.shellWindow.width : Theme.px(360)) - 2 * margins)
        height: Math.min(room, activityBody.implicitHeight + 2 * padding)
        x: Workspace.sidebarRight ? -width - Theme.spLg - Theme.spSm : (parent ? parent.width : 0) + Theme.spLg + Theme.spSm
        y: -Theme.spSm
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
        background: PopupSurface {}
        contentItem: ColumnLayout {
            id: activityBody
            spacing: Theme.spXs
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: Theme.spMd
                Text {
                    Layout.fillWidth: true
                    text: activity.title
                    textFormat: Text.PlainText
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsLg
                    font.weight: Theme.fwHeading
                    elide: Text.ElideRight
                    Accessible.role: Accessible.Heading
                }
                Rectangle {
                    Layout.preferredHeight: Theme.chipH
                    Layout.preferredWidth: Theme.chipH
                    radius: Theme.radiusMd
                    color: closeActivity.hovered ? Theme.panel2 : "transparent"
                    Icon { anchors.centerIn: parent; name: "close"; color: Theme.textDim }
                    ClickArea {
                        id: closeActivity
                        label: I18n.t("common.close")
                        onActivated: activity.close()
                    }
                }
            }
            ListView {
                id: railViews
                objectName: "sidebar-rail-views"
                visible: activity.mode === "views"
                Layout.fillWidth: true
                Layout.fillHeight: true
                implicitHeight: contentHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                spacing: Theme.sp2xs
                model: visible && activity.visible ? root._savedViews : []
                delegate: ViewRow {}
                ScrollBar.vertical: ThinScrollBar {}
            }
            Flickable {
                id: activityScroll
                objectName: "sidebar-activity-scroll"
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: activity.mode !== "views"
                implicitHeight: contentHeight
                clip: true
                contentWidth: width
                contentHeight: activityLists.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height
                ScrollBar.vertical: ThinScrollBar {}
                ColumnLayout {
                    id: activityLists
                    width: activityScroll.width
                    spacing: Theme.spXs
                    Text {
                        visible: activity.both && root._showWaits
                        Layout.leftMargin: Theme.spMd
                        color: Theme.textMuted
                        text: I18n.t("waits.title")
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        font.weight: Theme.fwHeading
                    }
                    SidebarWaits {
                        id: sidebarWaits
                        Layout.fillWidth: true
                        visible: activity.visible && (activity.mode === "waits" || (activity.both && root._showWaits))
                        inPopover: true
                        cardX: Workspace.sidebarRight ? -Theme.px(300) - Theme.sp2xl : width + Theme.sp2xl
                        onTaskRequested: (id) => { activity.close(); root.timerTaskRequested(id); }
                    }
                    Text {
                        visible: activity.both && root._showPings
                        Layout.leftMargin: Theme.spMd
                        Layout.topMargin: Theme.spLg
                        color: Theme.textMuted
                        text: I18n.t("today.people")
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        font.weight: Theme.fwHeading
                    }
                    SidebarPings {
                        id: sidebarPings
                        Layout.fillWidth: true
                        visible: activity.visible && (activity.mode === "pings" || (activity.both && root._showPings))
                        inPopover: true
                        onPersonRequested: (id) => { activity.close(); root.personRequested(id); }
                        onPersonEditRequested: (id) => { activity.close(); root.personEditRequested(id); }
                        onPersonAddRequested: { activity.close(); root.personAddRequested(); }
                        onTaskRequested: (id) => { activity.close(); root.timerTaskRequested(id); }
                    }
                }
            }
        }
    }

    // Keep keyboard focus in view even with long lists or a short window.
    function reveal(scroll: Flickable, item: Item): void {
        if (!scroll.visible || !scroll.interactive || !item) return;
        let ancestor = item.parent;
        while (ancestor && ancestor !== scroll.contentItem) ancestor = ancestor.parent;
        if (!ancestor) return;
        const top = item.mapToItem(scroll.contentItem, 0, 0).y;
        if (top < scroll.contentY) scroll.contentY = top;
        else if (top + item.height > scroll.contentY + scroll.height)
            scroll.contentY = top + item.height - scroll.height;
    }
    Connections {
        target: root.Window.window
        function onActiveFocusItemChanged() {
            const focus = root.Window.activeFocusItem;
            root.reveal(navigation, focus);
            root.reveal(activityScroll, focus);
        }
    }

    // The blocks seen for the first time with a row (coach mark
    // "waitsIntro", three steps, dogfood 2026-10-22): what waits, the states,
    // the list cleaning itself.
    readonly property bool _waitsShown: root.wide && waitsButton.visible && sidebarWaits.liveCount > 0
    function _offerWaitsIntro() {
        if (root._waitsShown && !AppController.coachMarkSeen("waitsIntro")) AppController.offerCoachMark("waitsIntro");
    }
    on_WaitsShownChanged: if (root._waitsShown) Qt.callLater(root._offerWaitsIntro)
    Component.onCompleted: Qt.callLater(root._offerWaitsIntro)
    CoachMarkHost {
        markId: "waitsIntro"
        when: root._waitsShown
        anchorItem: waitsButton
        sourceComponent: WaitsCoachmark {
            waitsAnchor: waitsButton
            pingsAnchor: pingsButton
        }
    }
    // The edge (SidebarWidth sheet): 5 px at the right for the keyboard and
    // the line (the pointer takes it by edgeGrip below), a line under the
    // pointer, dragged for the width (160–320; let go under 140 and it
    // folds into the rail, and from the rail it opens again), a double click
    // for the default. From the keyboard: ← / → by 10, Return the default.
    Item {
        id: edge
        objectName: "sidebar-edge"
        x: Workspace.sidebarRight ? 0 : (parent.width - width)
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: Theme.px(5)
        z: 20
        activeFocusOnTab: true
        Accessible.role: Accessible.Grip
        Accessible.name: I18n.t("sidebar.edge")
        Accessible.description: edge.tip
        readonly property string tip: I18n.t("sidebar.edge.tip").arg(SidebarWidth.MIN).arg(SidebarWidth.MAX)
        readonly property bool active: edgeArea.containsMouse || edgeArea.pressed || edge.activeFocus
        property real _startX: 0
        property real _startW: 0
        property bool _moved: false

        // The width under the pointer, unscaled.
        function _raw(sceneX: real): real {
            const deltaX = Workspace.sidebarRight ? (edge._startX - sceneX) : (sceneX - edge._startX);
            return (edge._startW + deltaX) / Theme.scale;
        }
        function begin(sceneX: real) {
            edge._startX = sceneX;
            edge._startW = root.width;
            edge._moved = false;
        }
        function move(sceneX: real) {
            if (!edge._moved && Math.abs(sceneX - edge._startX) < Theme.px(3)) return;
            edge._moved = true;
            const d = SidebarWidth.dropped(edge._raw(sceneX));
            root._dragPreview = d.rail ? root.collapsedWidth : Theme.px(d.width);
        }
        function finish(sceneX: real) {
            const moved = edge._moved;
            edge._moved = false;
            root._dragPreview = -1;
            if (!moved) return;
            const d = SidebarWidth.dropped(edge._raw(sceneX));
            if (d.rail) root.railChosen();
            else root.widthChosen(d.width);
        }
        function step(delta: int) {
            const cur = root.widthSetting > 0 ? root.widthSetting : SidebarWidth.DEFAULT;
            if (!root.expanded) {
                if (delta > 0) root.widthChosen(cur);
                return;
            }
            if (delta < 0 && cur <= SidebarWidth.MIN) {
                root.railChosen();
                return;
            }
            root.widthChosen(SidebarWidth.dropped(cur + delta).width);
        }
        Keys.onLeftPressed: edge.step(-SidebarWidth.STEP)
        Keys.onRightPressed: edge.step(SidebarWidth.STEP)
        Keys.onReturnPressed: root.widthReset()
        Keys.onEnterPressed: root.widthReset()

        Rectangle {
            objectName: "sidebar-edge-line"
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: Theme.px(2)
            color: edge.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : edgeArea.pressed ? Theme.accent : Theme.borderStrong
            opacity: edge.active ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        }
        ToolTip.visible: (edgeArea.containsMouse && !edgeArea.pressed) || edge.activeFocus
        ToolTip.delay: 500
        ToolTip.text: edge.tip
    }

    // Where the pointer takes the edge: 8 px straddling the border line,
    // half over what is beside the sidebar. Inside only, a press on the
    // line itself missed it (dogfood 2026-10-22): the sidebar clips its
    // children and the main column lies over anything past its right side.
    // Main hands it a host above the layout (`gripHost`) for the outer half.
    Item {
        id: edgeGrip
        objectName: "sidebar-edge-grip"
        parent: root.gripHost ?? root
        // The border's x in the grip's parent; Sidebar sits at a fixed place,
        // its width is what moves.
        readonly property point _right: {
            const w = Workspace.sidebarRight ? 0 : root.width;
            const h = root.gripHost;
            return h ? root.mapToItem(h, w, 0) : Qt.point(w, 0);
        }
        x: edgeGrip._right.x - edgeGrip.width / 2
        y: edgeGrip._right.y
        width: Theme.px(8)
        height: root.height
        z: 20
        visible: root.visible
        MouseArea {
            id: edgeArea
            objectName: "sidebar-edge-area"
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.SplitHCursor
            preventStealing: true
            onPressed: (mouse) => edge.begin(edgeArea.mapToItem(null, mouse.x, 0).x)
            onPositionChanged: (mouse) => { if (edgeArea.pressed) edge.move(edgeArea.mapToItem(null, mouse.x, 0).x); }
            onReleased: (mouse) => edge.finish(edgeArea.mapToItem(null, mouse.x, 0).x)
            onCanceled: { edge._moved = false; root._dragPreview = -1; }
            onDoubleClicked: root.widthReset()
        }
    }

    // Dragging the edge (coach mark "sidebarWidth"): the resize feature
    // offers it (AppController.offerSidebarWidthHint); it stands by the
    // sidebar.
    CoachMarkHost {
        markId: "sidebarWidth"
        when: root.visible && root.width > 0
        anchorItem: root
        sourceComponent: CoachMark {
            id: widthMark
            markId: "sidebarWidth"
            side: "right"
            spotlight: true
            title: I18n.t("coach.sidebarWidth.title")
            body: I18n.t("coach.sidebarWidth.body")
            secondaryText: I18n.t("coach.later")
            onSecondaryClicked: {
                AppController.snoozeCoachMark("sidebarWidth");
                widthMark.close();
            }
            onPrimaryClicked: widthMark.finish()
        }
    }

    // The menu owns shortcut labels, metrics and focus handlers. Create
    // them on first use and keep the same instance for subsequent visits.
    component MenuSlot: QtObject {
        required property Component factory
        property AppMenu menu: null
        function obtain(): var {
            if (!menu) menu = factory.createObject(root) as AppMenu;
            return menu;
        }
    }

    MenuSlot {
        id: savedOptions
        factory: AppMenu {
            id: savedMenu
            objectName: "sidebar-views-menu"
            property string targetId: ""
            property int targetIndex: -1
            readonly property string targetName: targetIndex >= 0 && targetIndex < root._savedViews.length
                ? String(root._savedViews[targetIndex].name || "") : ""
            // X-Menus-Other: "Вид «Заблокировано»", then Open (g N), Edit
            // query…, Rename (F2); Up / Down (Shift K / J); Delete view.
            AppMenuHeader {
                text: I18n.t("siderail.saved.header").arg(savedMenu.targetName)
            }
            AppMenuItem {
                objectName: "sidebar-view-apply"
                text: I18n.t("siderail.saved.open")
                shortcutId: savedMenu.targetIndex >= 0 && savedMenu.targetIndex < 9 ? "savedView." + (savedMenu.targetIndex + 1) + ".alt" : ""
                onTriggered: root.savedViewActivated(savedMenu.targetId)
            }
            AppMenuItem {
                objectName: "sidebar-view-edit"
                text: I18n.t("siderail.saved.editQuery")
                onTriggered: root.savedViewEditRequested(savedMenu.targetId)
            }
            AppMenuItem {
                objectName: "sidebar-view-rename"
                text: I18n.t("siderail.saved.rename")
                keyText: "F2"
                onTriggered: root.savedViewRenameRequested(savedMenu.targetId)
            }
            AppMenuSeparator {}
            AppMenuItem {
                objectName: "sidebar-view-up"
                text: I18n.t("siderail.saved.moveUp")
                keyText: AppController.keyText("Shift+K")
                enabled: savedMenu.targetIndex > 0
                onTriggered: root._moveSavedView(savedMenu.targetId, savedMenu.targetIndex, -1)
            }
            AppMenuItem {
                objectName: "sidebar-view-down"
                text: I18n.t("siderail.saved.moveDown")
                keyText: AppController.keyText("Shift+J")
                enabled: savedMenu.targetIndex >= 0 && savedMenu.targetIndex < root._savedViews.length - 1
                onTriggered: root._moveSavedView(savedMenu.targetId, savedMenu.targetIndex, 1)
            }
            AppMenuSeparator {}
            AppMenuItem {
                objectName: "sidebar-view-delete"
                text: I18n.t("siderail.saved.delete")
                danger: true
                onTriggered: root._deleteSavedView(savedMenu.targetId, savedMenu.targetIndex)
            }
        }
    }

    // ── Edit Mode ПКМ menus for Standard Sections & Custom Screens ──
    MenuSlot {
        id: sectionOptions
        factory: AppMenu {
            id: secCtxMenu
            objectName: "sidebar-section-menu"
            property string targetId: ""
            property bool targetVisible: true
            AppMenuItem {
                text: I18n.t("ws.menu.configureTab")
                onTriggered: Workspace.selectTarget("sidebar:sec:" + secCtxMenu.targetId)
            }
            AppMenuItem {
                text: secCtxMenu.targetVisible ? I18n.t("ws.menu.hideTab") : I18n.t("ws.menu.showTab")
                onTriggered: Workspace.toggleSection(secCtxMenu.targetId)
            }
            AppMenuItem {
                text: I18n.t("ws.insp.moveUp")
                onTriggered: Workspace.moveSection(secCtxMenu.targetId, -1)
            }
            AppMenuItem {
                text: I18n.t("ws.insp.moveDown")
                onTriggered: Workspace.moveSection(secCtxMenu.targetId, 1)
            }
            AppMenuSeparator {}
            AppMenuItem {
                text: "+ " + I18n.t("ws.newScreenEmpty")
                onTriggered: {
                    const pid = Workspace.addCustomPage("", "columns", "");
                    root.customPageRequested(pid);
                }
            }
            AppMenuItem {
                text: Workspace.sidebarRight ? I18n.t("ws.menu.moveSidebarLeft") : I18n.t("ws.menu.moveSidebarRight")
                onTriggered: Workspace.toggleSidebarPosition()
            }
        }
    }

    MenuSlot {
        id: pageOptions
        factory: AppMenu {
            id: customPageCtxMenu
            objectName: "sidebar-page-menu"
            property string targetId: ""
            AppMenuItem {
                text: I18n.t("ws.insp.openScreen")
                onTriggered: root.customPageRequested(customPageCtxMenu.targetId)
            }
            AppMenuItem {
                text: I18n.t("ws.menu.configureTab")
                onTriggered: Workspace.selectTarget("sidebar:page:" + customPageCtxMenu.targetId)
            }
            AppMenuItem {
                text: I18n.t("ws.menu.duplicate")
                onTriggered: {
                    const dup = Workspace.duplicateCustomPage(customPageCtxMenu.targetId);
                    if (dup.length) root.customPageRequested(dup);
                }
            }
            AppMenuItem {
                text: I18n.t("ws.insp.moveUp")
                onTriggered: Workspace.moveCustomPage(customPageCtxMenu.targetId, -1)
            }
            AppMenuItem {
                text: I18n.t("ws.insp.moveDown")
                onTriggered: Workspace.moveCustomPage(customPageCtxMenu.targetId, 1)
            }
            AppMenuSeparator {}
            AppMenuItem {
                text: I18n.t("common.delete")
                danger: true
                onTriggered: Workspace.deleteCustomPage(customPageCtxMenu.targetId)
            }
        }
    }

    // A place: Today, Tasks, Knowledge, Settings.
    component ScreenButton: Rectangle {
        id: action
        required property string glyph
        required property string label
        property bool selected: false
        signal clicked()
        implicitHeight: Theme.chipH
        implicitWidth: Theme.chipH
        Layout.fillWidth: !root.wide
        radius: Theme.radiusMd
        color: action.selected || hit.hovered ? Theme.accentSoft : "transparent"
        Icon {
            anchors.centerIn: parent
            name: action.glyph
            size: Theme.iconSize
            color: action.selected || hit.hovered ? Theme.accentStrong : Theme.textMuted
        }
        ClickArea {
            id: hit
            label: action.label
            tip: action.label
            showTip: true
            onActivated: action.clicked()
        }
    }

    component NavRow: Item {
        id: nav
        property string section: ""
        // A row for one view of its section (Notes, Docs); "" opens the
        // section where it was left.
        property string view: ""
        property string label: ""
        // The sheets' line icon (Icon.qml, DG-003).
        property string iconName: ""
        property string shortcutId: ""
        property string statusDetail: ""
        property bool strikeOut: false
        property bool editSelected: false
        property string editTargetId: ""
        property bool auxiliary: false
        readonly property bool keyboardFocused: navCA.keyboardFocused
        property bool expanded: false
        property string suffixIcon: ""
        property int count: 0
        signal triggered()
        property bool active: !nav.auxiliary && root._section === nav.section
                                       && (nav.view.length === 0 || AppController.currentView === nav.view)
        readonly property string _keys: nav.shortcutId.length && AppController.shortcuts.length >= 0
            ? root.prettyKeys(AppController.shortcutFor(nav.shortcutId)) : ""
        Layout.fillWidth: true
        Layout.preferredHeight: root.rowH
        activeFocusOnTab: false

        Rectangle {
            anchors.fill: parent
            radius: Theme.radiusMd
            color: nav.active ? Theme.navSelection : (navCA.hovered || (nav.expanded && !nav.suffixIcon) ? Theme.panel2 : "transparent")
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            border.width: nav.editSelected ? 1 : 0
            border.color: Theme.accent
        }
        SpotlightPulse {
            radius: Theme.radiusMd
            showBar: false
            pulseSeq: (root._beaconKey === nav.section
                       || (nav.view.length > 0 && root._beaconKey === nav.view)) ? root._beaconSeq : 0
        }
        Rectangle {
            visible: nav.active && root.wide && (!Style.fills || Theme.highContrast)
            anchors.left: parent.left; anchors.leftMargin: Theme.sp2xs
            anchors.verticalCenter: parent.verticalCenter
            width: 3; height: Math.round(parent.height * 0.52); radius: 2
            color: Theme.accent
        }
        // Folded: the open section is a rounded tile behind its icon
        // (N/X-Oth-Small, R4-011), not the underline of the full sidebar.
        Rectangle {
            objectName: "sidebar-folded-tile"
            visible: !root.wide && nav.active
            anchors.centerIn: parent
            width: Math.min(parent.width, Theme.px(34))
            height: width
            radius: Theme.radiusMd
            color: Theme.panel2
        }
        Icon {
            id: navIcon
            visible: nav.iconName.length > 0
            anchors.left: root.wide ? parent.left : undefined
            anchors.leftMargin: root.wide ? Theme.spMd : 0
            anchors.centerIn: root.wide ? undefined : parent
            anchors.verticalCenter: root.wide ? parent.verticalCenter : undefined
            name: nav.iconName
            size: Theme.px(root.wide && !root.narrow ? 18 : 16)
            color: nav.active ? Theme.accentStrong : (navCA.hovered ? Theme.text : Theme.textDim)
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        }
        Text {
            id: navLabel
            objectName: "sidebar-label"
            visible: root.wide
            anchors.left: navIcon.visible ? navIcon.right : parent.left
            anchors.leftMargin: root.narrow ? Theme.spSm : Theme.spLg
            anchors.right: navKey.visible ? navKey.left : suffix.visible ? suffix.left
                           : badge.visible ? badge.left : parent.right
            anchors.rightMargin: (Workspace.editMode && root.wide && nav.editTargetId.length > 0) ? Theme.px(46) : Theme.spSm
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: nav.label
            elide: Text.ElideRight
            color: nav.active || navCA.hovered ? Theme.text : Theme.textMuted
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            font.family: Theme.fontUi
            font.pixelSize: root.narrow ? Theme.fsSm : Theme.fsMd
            font.strikeout: nav.strikeOut
            font.weight: nav.active && Style.fills ? Theme.fwHeading : Theme.fwBody
        }
        CursorBar {
            objectName: "sidebar-cursor"
            shown: false
            anchors.left: navLabel.left
            anchors.top: navLabel.bottom
            anchors.topMargin: 1
        }
        Icon {
            id: suffix
            visible: root.wide && nav.suffixIcon.length > 0
            anchors.right: parent.right; anchors.rightMargin: Theme.spMd
            anchors.verticalCenter: parent.verticalCenter
            name: nav.suffixIcon
            color: Theme.textDim
            size: Theme.px(14)
        }
        Rectangle {
            id: badge
            visible: nav.count > 0 && Style.counters
            anchors.right: parent.right; anchors.rightMargin: root.wide ? Theme.spMd : 0
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: root.wide ? 0 : -Theme.spMd
            height: countLabel.implicitHeight
            width: Math.max(height, countLabel.implicitWidth + Theme.spXs)
            radius: height / 2
            color: root.wide ? "transparent" : Theme.panel3
            Text {
                id: countLabel
                objectName: "sidebar-activity-count"
                anchors.centerIn: parent
                text: root.countText(nav.count)
                color: root.wide ? Theme.textDim : Theme.text
                font.family: Theme.fontUi
                font.features: Theme.tabularNums
                font.pixelSize: Theme.fsXs
            }
        }
        KeyHint {
            id: navKey
            objectName: "sidebar-key"
            visible: root.wide && !root.narrow && keys.length > 0 && root._hints && !(Workspace.editMode && nav.editTargetId.length > 0)
                     && (navCA.hovered || navCA.keyboardFocused)
                     && navLabel.x + navLabel.implicitWidth + Theme.spSm < x
            anchors.right: parent.right; anchors.rightMargin: Theme.spMd
            anchors.verticalCenter: parent.verticalCenter
            keys: nav._keys
            color: nav.active ? Theme.text : Theme.textDim
            font.weight: nav.active ? Theme.fwTitle : Theme.fwBody
        }
        ClickArea {
            id: navCA
            label: nav.label + (nav.count > 0 ? " · " + nav.count : "")
            role: nav.auxiliary ? Accessible.Button : Accessible.PageTab
            checkable: true
            checked: nav.auxiliary ? nav.expanded : nav.active
            shortcutId: nav.shortcutId
            Accessible.description: nav.statusDetail
            tip: nav.statusDetail ? nav.label + "\n" + nav.statusDetail : ""
            showTip: !!nav.statusDetail || !root.wide || navLabel.truncated || (root._hints && nav._keys.length > 0 && !navKey.visible)
            onActivated: {
                if (nav.auxiliary) { nav.triggered(); return; }
                root.sectionActivated();
                if (nav.shortcutId.length > 0) AppController.noteMouseAction(nav.shortcutId);
                if (nav.view.length > 0) AppController.currentView = nav.view;
                else AppController.openSection(nav.section);
                if (Workspace.editMode && nav.editTargetId.length > 0) Workspace.selectTarget(nav.editTargetId);
            }
        }
    }

    // One of My views.
    component ViewRow: Item {
        id: vr
        required property var modelData
        required property int index
        readonly property ListView list: ListView.view
        width: list ? list.width : 0
        height: Theme.chipH + Theme.sp2xs
        objectName: "sidebar-view-" + vr.index
        activeFocusOnTab: true

        readonly property bool active: root._activeView !== null && vr.modelData.id === root.activeSavedViewId
        readonly property bool modified: vr.active && root.savedViewModified
        readonly property var _problems: vr.modelData.problems || []
        readonly property string _count: root.countText(root._savedCounts[vr.modelData.id])
        readonly property string _fullName: vr.modelData.name
            + (vr._problems.length > 0 ? " — " + I18n.t("topbar.searchUnknown").arg(vr._problems.join("  ")) : "")
        // What the row shows at its right edge, and what its tooltip says.
        readonly property string countText: vrCount.visible ? vrCount.text : ""
        readonly property string tooltipText: vrMA.ToolTip.text

        Accessible.role: Accessible.Button
        Accessible.name: vr.modelData.name
            + (vr._problems.length > 0 ? ", " + I18n.t("topbar.searchUnknown").arg(vr._problems.join("  "))
               : vr._count.length > 0 ? ", " + root.savedCountText(vr._count) : "")
        function activate() {
            if (!root.wide) activity.close();
            root.savedViewActivated(vr.modelData.id);
        }
        Accessible.onPressAction: vr.activate()
        Keys.onReturnPressed: vr.activate()
        Keys.onEnterPressed: vr.activate()
        Keys.onSpacePressed: vr.activate()
        Keys.onUpPressed: (e) => {
            if (e.modifiers & Qt.ControlModifier) root._moveSavedView(vr.modelData.id, vr.index, -1);
            else if (vr.index > 0) root.focusSavedView(vr.index - 1);
            else e.accepted = false;
        }
        Keys.onDownPressed: (e) => {
            if (e.modifiers & Qt.ControlModifier) root._moveSavedView(vr.modelData.id, vr.index, 1);
            else if (vr.index + 1 < root._savedViews.length) root.focusSavedView(vr.index + 1);
            else e.accepted = false;
        }
        // Once per press: focus steps to the next row, and a held Del took
        // every view with it (IDIOT-TASKS-3).
        Keys.onDeletePressed: (e) => {
            e.accepted = true;
            if (!e.isAutoRepeat) root._deleteSavedView(vr.modelData.id, vr.index);
        }
        Keys.onPressed: (e) => {
            if (e.key === Qt.Key_F2) {
                root.savedViewRenameRequested(vr.modelData.id);
                e.accepted = true;
            } else if (AppController.keyMatches("board.moveUp", e.key, e.modifiers, e.text, e.nativeScanCode) || AppController.keyMatches("board.moveDown", e.key, e.modifiers, e.text, e.nativeScanCode)) {
                // The keymap's card move (Shift K / J in Vim; Ctrl ↑ ↓ above).
                root._moveSavedView(vr.modelData.id, vr.index, AppController.keyMatches("board.moveUp", e.key, e.modifiers, e.text, e.nativeScanCode) ? -1 : 1);
                e.accepted = true;
            } else if (e.key === Qt.Key_Menu || (e.key === Qt.Key_F10 && (e.modifiers & Qt.ShiftModifier))) {
                root._openSavedMenu(vr, vr.modelData.id, vr.index);
                e.accepted = true;
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: Theme.radiusMd
            color: vrMA.dragging ? Theme.panel3 : vr.active ? Theme.accentSoft : vrMA.containsMouse ? Theme.panel2 : "transparent"
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            border.color: Theme.focusRing
            border.width: vr.activeFocus ? 2 : 0
        }
        // The rail's popup shows a numbered bookmark before the full name.
        Item {
            visible: !root.wide
            anchors.left: parent.left
            anchors.leftMargin: Theme.spMd
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.px(18); height: width
            IconImage {
                anchors.centerIn: parent
                source: "qrc:/brand/icons/heap-36-saved-view.svg"
                width: 18; height: 18
                sourceSize.width: 18; sourceSize.height: 18
                color: vr.active ? Theme.text : Theme.textMuted
            }
            Text {
                objectName: "sidebar-view-digit"
                visible: vr.index < 9
                anchors.centerIn: parent
                anchors.verticalCenterOffset: -1
                textFormat: Text.PlainText
                text: String(vr.index + 1)
                color: vr.active ? Theme.text : Theme.textMuted
                font.family: Theme.fontUi
                font.features: Theme.tabularNums
                font.pixelSize: Theme.fsXs
                font.weight: Theme.fwTitle
            }
        }
        Text {
            id: vrName
            objectName: "sidebar-view-name"
            anchors.left: parent.left; anchors.leftMargin: root.narrow ? Theme.spLg : 2 * Theme.spMd + Theme.px(16)
            anchors.right: viewKey.visible ? viewKey.left : vrCount.visible ? vrCount.left : parent.right
            anchors.rightMargin: Theme.spSm
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: vr.modified ? vr.modelData.name + " •" : vr.modelData.name
            elide: Text.ElideRight
            font.italic: vr.modified
            color: vr.active || vrMA.containsMouse ? Theme.text : Theme.textMuted
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.weight: vr.active && Style.fills ? Theme.fwHeading : Theme.fwBody
        }
        KeyHint {
            id: viewKey
            anchors.right: parent.right; anchors.rightMargin: Theme.spMd
            anchors.verticalCenter: parent.verticalCenter
            keys: vr.index < 9 && AppController.shortcuts.length >= 0
                ? root.prettyKeys(AppController.shortcutFor("savedView." + (vr.index + 1))) : ""
            visible: root._hints && !root.narrow && keys.length > 0 && vr._problems.length === 0
                     && (vrMA.containsMouse || vr.activeFocus) && vrName.x + vrName.implicitWidth + Theme.spSm < x
        }
        Text {
            id: vrCount
            objectName: "sidebar-view-count"
            visible: !viewKey.visible && (vr._problems.length > 0 || (Style.counters && vr._count.length > 0))
            anchors.right: parent.right; anchors.rightMargin: Theme.spMd
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: vr._problems.length > 0 ? "?" : vr._count
            color: vr._problems.length > 0 ? Theme.warning : Theme.textDim
            font.family: Theme.fontUi
            font.features: Theme.tabularNums
            font.pixelSize: Theme.fsXs
        }
        MouseArea {
            id: vrMA
            anchors.fill: parent
            // A saved view can be reordered even when the sidebar or the
            // views list has its own vertical scroll range.
            preventStealing: true
            hoverEnabled: true
            cursorShape: dragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            // Drag to reorder: past a few pixels the row follows the
            // pointer's slot, and lands there on release.
            property real _pressY: 0
            property bool dragging: false
            property int _target: -1
            onPressed: (m) => { _pressY = m.y; dragging = false; _target = -1; }
            onPositionChanged: (m) => {
                if (!pressed || !(m.buttons & Qt.LeftButton)) return;
                if (!dragging && Math.abs(m.y - _pressY) < Theme.spMd) return;
                dragging = true;
                const p = vrMA.mapToItem(vr.list.contentItem, m.x, m.y);
                const i = vr.list.indexAt(vr.list.width / 2, p.y);
                _target = i >= 0 ? i : (p.y < 0 ? 0 : vr.list.count - 1);
            }
            onReleased: {
                if (!dragging) return;
                dragging = false;
                if (_target >= 0 && _target !== vr.index)
                    root._moveSavedView(vr.modelData.id, vr.index, _target - vr.index);
            }
            onCanceled: dragging = false
            onClicked: (m) => {
                if (m.button === Qt.RightButton) {
                    root._openSavedMenu(vr, vr.modelData.id, vr.index);
                    return;
                }
                vr.activate();
            }
            ToolTip.visible: (containsMouse || vr.activeFocus) && !dragging
                             && (!root.wide || vrName.truncated || vr._problems.length > 0)
            ToolTip.delay: 400
            ToolTip.text: vr._fullName
                + (!root.wide && vr._count.length > 0 ? "  ·  " + root.savedCountText(vr._count) : "")
        }
    }
}
