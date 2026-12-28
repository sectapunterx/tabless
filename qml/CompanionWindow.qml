pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Window
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// Companion mini-panel (PLAN 5a + 5b): a compact surface summoned over any app
// by global hotkey (Ctrl+Alt+Space) or a click on the tray icon. Never raises
// the main window unless the user asks for something that needs it.
Window {
    id: root
    objectName: "companion-window"
    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
    transientParent: null
    color: "transparent"
    width: root.isPill
           ? Math.max(Theme.px(360), Math.min(Theme.px(680), pillRow.implicitWidth + 2 * Theme.spLg))
           : Theme.px(440)
    height: root.isPill
            ? (root.pillChecklistOpen && root.checklist.length > 0
               ? Theme.px(44) + pillCkCol.implicitHeight + Theme.spMd
               : Theme.px(44))
            : Math.min(Theme.px(560), Math.max(Theme.px(320), cardCol.implicitHeight + Theme.sp2xl))
    visible: false
    title: Brand.name

    property var hostScreen: null
    property string mode: "panel" // "panel" | "pill"
    readonly property bool isPill: root.mode === "pill"
    property string activeTab: "now" // "now" | "scratchpad"
    property bool pillChecklistOpen: false
    property bool _wasActive: false

    // Reactive snapshot (refreshed on model signals, actions, and 60s timer — NEVER 1Hz!).
    property var stateData: ({})
    property int _baseElapsedSec: 0
    property double _lastRefreshMs: 0
    property int _clockTick: 0

    // Timebox / Pomodoro settings (persisted under appSettings.focus).
    property int timeboxMinutes: 0
    property int breakMinutes: 5
    property double timeboxStartedMs: 0
    property bool timeboxAlerted: false

    signal openMainRequested()
    signal openTaskRequested(string taskId)
    signal openCommandLineRequested()
    signal openMeetingNoteRequested(string eventId, var date)
    signal openNotesRequested()
    signal captured(string title, string body, string taskId)
    signal expandRequested()
    signal exitRequested()

    function _loadFocusSettings() {
        const s = AppController.appSettings || ({});
        const f = s.focus || ({});
        if (root.timeboxMinutes === 0 && Number(f.timeboxMinutes || 0) > 0)
            root.timeboxMinutes = Number(f.timeboxMinutes);
        if (Number(f.breakMinutes || 0) > 0)
            root.breakMinutes = Number(f.breakMinutes);
    }
    function _saveFocusSettings() {
        let s = {};
        try { s = JSON.parse(AppController.appSettingsJson || "{}") || {}; } catch (e) { s = {}; }
        const f = Object.assign({}, s.focus || {});
        f.timeboxMinutes = root.timeboxMinutes;
        f.breakMinutes = root.breakMinutes;
        s.focus = f;
        AppController.appSettingsJson = JSON.stringify(s);
    }
    function startTimebox(mins) {
        root.timeboxMinutes = Math.max(0, Number(mins) || 0);
        root.timeboxStartedMs = root.timeboxMinutes > 0 ? Date.now() : 0;
        root.timeboxAlerted = false;
        root._saveFocusSettings();
    }
    function extendTimebox(extraMins) {
        if (root.timeboxMinutes <= 0) {
            root.startTimebox(extraMins);
            return;
        }
        root.timeboxMinutes += extraMins;
        root.timeboxAlerted = false;
        root._saveFocusSettings();
    }

    function _refreshData() {
        if (!root.visible) return;
        const d = AppController.companionData();
        root.stateData = d || ({});
        const at = root.stateData.activeTask || null;
        root._baseElapsedSec = at ? (Number(at.elapsed) || 0) : 0;
        root._lastRefreshMs = Date.now();
        root._clockTick++;
    }

    function _switchCandidates() {
        const out = [];
        const m = AppController.tasks;
        const rId = m.roleOf("id"), rTitle = m.roleOf("title"),
              rCat = m.roleOf("category"), rArch = m.roleOf("archived"),
              rKey = m.roleOf("externalId");
        const curId = root.activeTask ? String(root.activeTask.id || "") : "";
        for (let i = 0; i < m.rowCount(); i++) {
            const idx = m.index(i, 0);
            if (m.data(idx, rArch)) continue;
            if (String(m.data(idx, rCat)) === "done") continue;
            const id = String(m.data(idx, rId));
            if (id === curId) continue;
            const key = String(m.data(idx, rKey) || "");
            out.push({ id: id, key: key || id, title: String(m.data(idx, rTitle) || id) });
            if (out.length >= 8) break;
        }
        return out;
    }

    readonly property var activeTask: root.stateData.activeTask || null
    readonly property var checklist: root.activeTask && root.activeTask.checklist ? root.activeTask.checklist : []
    readonly property int ckDone: root.checklist.filter(x => !!x.done).length
    readonly property var nextMeeting: root.stateData.nextMeeting || null
    readonly property bool nextSoon: !!root.nextMeeting && (!!root.nextMeeting.ongoing || Number(root.nextMeeting.inMinutes || 999) <= 15)
    readonly property var waits: root.stateData.waits || []
    readonly property bool _timerRunning: !!(root.activeTask && root.activeTask.isTiming)
    readonly property int liveElapsedSec: {
        void(root._clockTick);
        if (!root._timerRunning || root._lastRefreshMs <= 0) return root._baseElapsedSec;
        return root._baseElapsedSec + Math.max(0, Math.floor((Date.now() - root._lastRefreshMs) / 1000));
    }
    readonly property int timeboxElapsedSec: {
        void(root._clockTick);
        if (root.timeboxMinutes <= 0 || root.timeboxStartedMs <= 0) return 0;
        return Math.max(0, Math.round((Date.now() - root.timeboxStartedMs) / 1000));
    }
    readonly property bool timeboxFinished: root.timeboxMinutes > 0 && root.timeboxElapsedSec >= root.timeboxMinutes * 60

    // Lightweight 1Hz local clock tick (NO companionData() call!).
    Timer {
        interval: 1000
        repeat: true
        running: root.visible && (root._timerRunning || root.timeboxMinutes > 0)
        onTriggered: {
            root._clockTick++;
            if (root.timeboxFinished && !root.timeboxAlerted) {
                root.timeboxAlerted = true;
                const title = root.activeTask ? (root.activeTask.title || root.activeTask.id) : Brand.name;
                AppController.notify(I18n.t("focus.timebox.done"), title, "timebox");
                AppController.playNotificationSound("chime");
            }
        }
    }
    // Periodic meeting / waits refresh every 60s (instead of 1Hz!).
    Timer {
        interval: 60000
        repeat: true
        running: root.visible && root.visibility !== Window.Minimized
        onTriggered: root._refreshData()
    }
    Connections {
        target: AppController.tasks
        function onDataChanged() { root._refreshData(); }
        function onModelReset() { root._refreshData(); }
    }
    Connections {
        target: AppController.events
        function onDataChanged() { root._refreshData(); }
        function onModelReset() { root._refreshData(); }
    }
    Connections {
        target: AppController
        function onMrThreadsChanged() { root._refreshData(); }
        function onFocusedGitChanged() { root._refreshData(); }
    }

    function _syncScratch() {
        const txt = AppController.scratchpadText();
        if (scratchField.text !== txt) scratchField.text = txt;
    }

    function _fmtClock(sec) {
        const s = Math.max(0, Number(sec) || 0);
        const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), r = s % 60;
        const p2 = (n) => (n < 10 ? "0" : "") + n;
        return h > 0 ? h + ":" + p2(m) + ":" + p2(r) : m + ":" + p2(r);
    }

    function _positionOnScreen(nearTop) {
        let g = Qt.rect(Screen.virtualX, Screen.virtualY, Screen.width, Screen.height);
        if (root.hostScreen && root.hostScreen.availableGeometry) {
            root.screen = root.hostScreen;
            g = root.hostScreen.availableGeometry;
        }
        root.x = g.x + Math.round((g.width - root.width) / 2);
        root.y = nearTop ? (g.y + Theme.spXl) : (g.y + Math.round(g.height * 0.14));
    }
    function summon() {
        root._loadFocusSettings();
        if (root.visible && !root.isPill && root.active) {
            root.hide();
            return;
        }
        root.mode = "panel";
        root._positionOnScreen(false);
        root._wasActive = false;
        root.show();
        root.raise();
        root.requestActivate();
        root._refreshData();
        if (root.activeTab === "scratchpad") {
            root._syncScratch();
            scratchField.forceActiveFocus();
        } else {
            quickField.forceActiveFocus();
        }
    }
    function showNearTop() {
        root._loadFocusSettings();
        root.mode = "pill";
        root._positionOnScreen(true);
        root._wasActive = false;
        root.show();
        root.raise();
        root._refreshData();
    }
    function togglePillMode() {
        if (root.isPill) {
            root.mode = "panel";
            root._positionOnScreen(false);
            root.requestActivate();
        } else {
            root.mode = "pill";
            root._positionOnScreen(true);
        }
    }

    function _submitQuick() {
        const raw = quickField.text.trim();
        if (raw.length === 0) return;
        const draft = AppController.quickTaskDraft(raw, new Date());
        if (String(draft.title || "").trim().length === 0) return;
        if (AppController.saveTask(draft)) {
            quickField.text = "";
            root._refreshData();
            root.captured(I18n.t("capture.done").arg(draft.id), draft.title, draft.id);
        }
    }

    onActiveChanged: {
        if (root.isPill) return; // Pinned pill stays visible over IDE!
        if (root.active) { root._wasActive = true; return; }
        if (root._wasActive && root.visible) {
            if (root.activeTab === "scratchpad") AppController.setScratchpadText(scratchField.text);
            root.hide();
        }
    }

    // ── Pinned Pill Mode (merged from FocusPillWindow) ──
    Rectangle {
        visible: root.isPill
        objectName: "focus-pill-surface"
        anchors.fill: parent
        radius: root.pillChecklistOpen && root.checklist.length > 0 ? Theme.radiusLg : height / 2
        color: Theme.bg
        border.width: 1
        border.color: root.timeboxFinished ? Theme.signalNow : Theme.borderStrong

        DragHandler {
            target: null
            onActiveChanged: if (active) root.startSystemMove()
        }

        ColumnLayout {
            anchors.fill: parent
            spacing: 0

            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: Theme.px(42)
                RowLayout {
                    id: pillRow
                    anchors.fill: parent
                    anchors.leftMargin: Theme.spLg
                    anchors.rightMargin: Theme.spMd
                    spacing: Theme.spMd

                    StatusRing { category: "prog" }

                    Text {
                        Layout.maximumWidth: Theme.px(200)
                        textFormat: Text.PlainText
                        text: {
                            if (root.activeTask) return root.activeTask.title || root.activeTask.id;
                            const h = I18n.t("immersion.head");
                            return h.length > 0 ? h.charAt(0).toUpperCase() + h.slice(1) : h;
                        }
                        elide: Text.ElideRight
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        font.weight: Theme.fwTitle
                    }

                    Text {
                        visible: root.checklist.length > 0
                        textFormat: Text.PlainText
                        text: root.ckDone + "/" + root.checklist.length
                        color: pillCkCA.hovered ? Theme.text : Theme.textDim
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.fsXs
                        ClickArea {
                            id: pillCkCA
                            label: I18n.t("focus.pill.checklist")
                            onActivated: root.pillChecklistOpen = !root.pillChecklistOpen
                        }
                    }

                    Text {
                        visible: !!root.nextMeeting && !root.nextSoon
                        textFormat: Text.PlainText
                        text: root.nextMeeting ? I18n.t("focus.pill.nextIn").arg(I18n.fmtMinutes(Number(root.nextMeeting.inMinutes || 0))) : ""
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }

                    PillButton {
                        visible: root.nextSoon && !!root.nextMeeting && String(root.nextMeeting.url || "").length > 0
                        small: true
                        primary: true
                        solid: Style.fills
                        text: I18n.t("today.join")
                        onClicked: if (root.nextMeeting && root.nextMeeting.url) AppController.openExternalLink(root.nextMeeting.url)
                    }

                    Text {
                        objectName: "focus-pill-clock"
                        textFormat: Text.PlainText
                        text: root._fmtClock(root.liveElapsedSec)
                        color: Theme.signalNow
                        font.family: Theme.fontMono
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsSm
                    }

                    PillButton {
                        objectName: "focus-pill-extend"
                        visible: root.timeboxMinutes > 0
                        small: true
                        text: I18n.t("companion.timebox.extend")
                        onClicked: root.extendTimebox(10)
                    }

                    PillButton {
                        objectName: "focus-pill-timer"
                        visible: !!root.activeTask
                        text: root.activeTask && root.activeTask.isTiming ? "⏸" : "▶"
                        onClicked: {
                            if (!root.activeTask) return;
                            if (root.activeTask.isTiming) AppController.stopTaskTimer(root.activeTask.id);
                            else AppController.startTaskTimer(root.activeTask.id);
                            root._refreshData();
                        }
                    }

                    PillButton {
                        objectName: "focus-pill-expand"
                        text: "⤢"
                        QQC.ToolTip.visible: hovered
                        QQC.ToolTip.text: I18n.t("companion.expandPanel")
                        onClicked: {
                            if (AppController.immersion) root.expandRequested();
                            else root.togglePillMode();
                        }
                    }

                    PillButton {
                        objectName: "focus-pill-exit"
                        text: "×"
                        onClicked: {
                            if (AppController.immersion) root.exitRequested();
                            else root.hide();
                        }
                    }
                }
            }

            ColumnLayout {
                id: pillCkCol
                visible: root.pillChecklistOpen && root.checklist.length > 0
                Layout.fillWidth: true
                Layout.leftMargin: Theme.spLg; Layout.rightMargin: Theme.spLg
                Layout.bottomMargin: Theme.spSm
                spacing: Theme.sp2xs
                Repeater {
                    model: root.checklist.slice(0, 5)
                    delegate: Item {
                        id: pCk
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: Theme.px(22)
                        RowLayout {
                            anchors.fill: parent
                            spacing: Theme.spSm
                            Text {
                                textFormat: Text.PlainText
                                text: pCk.modelData.done ? "☑" : "☐"
                                color: pCk.modelData.done ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: pCk.modelData.text || pCk.modelData.title || ""
                                elide: Text.ElideRight
                                color: pCk.modelData.done ? Theme.textDim : Theme.text
                                font.strikeout: !!pCk.modelData.done
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                        }
                        ClickArea {
                            label: pCk.modelData.text || ""
                            onActivated: {
                                if (!root.activeTask) return;
                                AppController.toggleChecklistItem(root.activeTask.id, pCk.modelData.id);
                                root._refreshData();
                            }
                        }
                    }
                }
            }
        }
    }

    // ── Expanded Panel Mode ──
    Rectangle {
        visible: !root.isPill
        anchors.fill: parent
        radius: Theme.radiusXl
        color: Theme.bg
        border.width: 1
        border.color: Theme.borderStrong

        Keys.onPressed: (e) => {
            if (e.key === Qt.Key_Escape) {
                if (root.activeTab === "scratchpad") AppController.setScratchpadText(scratchField.text);
                root.hide();
                e.accepted = true;
            } else if ((e.modifiers & Qt.ControlModifier) && e.key === Qt.Key_K) {
                root.hide();
                root.openCommandLineRequested();
                e.accepted = true;
            }
        }

        ColumnLayout {
            id: cardCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Theme.spXl
            spacing: Theme.spLg

            // ── Header: brand, tabs (Right now / Scratchpad), Command line, Open window ──
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spSm
                Item {
                    Layout.preferredWidth: cwLogo.implicitWidth
                    Layout.preferredHeight: cwLogo.height
                    BrandLogo {
                        id: cwLogo
                        anchors.verticalCenter: parent.verticalCenter
                        height: Theme.fsSm
                        variant: "mark"
                        theme: Theme.dark ? "dark" : "light"
                    }
                }
                // Clear segmented tab switch (Now | Scratchpad)
                Rectangle {
                    implicitWidth: cwTabsRow.implicitWidth + 2 * Theme.sp2xs
                    implicitHeight: Theme.px(28)
                    radius: Theme.radiusMd
                    color: Style.fills ? Theme.panel : "transparent"
                    border.width: 1
                    border.color: Theme.border
                    Row {
                        id: cwTabsRow
                        anchors.centerIn: parent
                        spacing: Theme.sp2xs
                        Item {
                            objectName: "companion-tab-now"
                            implicitWidth: cwNowLabel.implicitWidth + 2 * Theme.spMd
                            implicitHeight: Theme.px(22)
                            Rectangle {
                                anchors.fill: parent
                                visible: root.activeTab === "now"
                                radius: Theme.radiusSm
                                color: Style.fills ? Theme.accentSoft : Theme.panel2
                                border.width: 1
                                border.color: Theme.withAlpha(Theme.accent, 0.5)
                            }
                            Text {
                                id: cwNowLabel
                                anchors.centerIn: parent
                                textFormat: Text.PlainText
                                text: I18n.t("companion.title")
                                color: root.activeTab === "now" ? Theme.text : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                                font.weight: root.activeTab === "now" ? Theme.fwTitle : Theme.fwBody
                            }
                            ClickArea {
                                label: I18n.t("companion.title")
                                onActivated: {
                                    if (root.activeTab === "scratchpad") AppController.setScratchpadText(scratchField.text);
                                    root.activeTab = "now";
                                    quickField.forceActiveFocus();
                                }
                            }
                        }
                        Item {
                            objectName: "companion-tab-scratch"
                            implicitWidth: cwScratchLabel.implicitWidth + 2 * Theme.spMd
                            implicitHeight: Theme.px(22)
                            Rectangle {
                                anchors.fill: parent
                                visible: root.activeTab === "scratchpad"
                                radius: Theme.radiusSm
                                color: Style.fills ? Theme.accentSoft : Theme.panel2
                                border.width: 1
                                border.color: Theme.withAlpha(Theme.accent, 0.5)
                            }
                            Text {
                                id: cwScratchLabel
                                anchors.centerIn: parent
                                textFormat: Text.PlainText
                                text: I18n.t("companion.scratchpad")
                                color: root.activeTab === "scratchpad" ? Theme.text : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                                font.weight: root.activeTab === "scratchpad" ? Theme.fwTitle : Theme.fwBody
                            }
                            ClickArea {
                                label: I18n.t("companion.scratchpad")
                                onActivated: {
                                    root.activeTab = "scratchpad";
                                    root._syncScratch();
                                    scratchField.forceActiveFocus();
                                }
                            }
                        }
                    }
                }
                Item { Layout.fillWidth: true }
                PillButton {
                    objectName: "companion-pin-pill"
                    text: "▁"
                    QQC.ToolTip.visible: hovered
                    QQC.ToolTip.text: I18n.t("companion.pinPill")
                    onClicked: root.togglePillMode()
                }
                PillButton {
                    objectName: "companion-cmd"
                    text: "Ctrl K"
                    onClicked: { root.hide(); root.openCommandLineRequested(); }
                }
                PillButton {
                    objectName: "companion-open-main"
                    text: I18n.t("companion.openMain")
                    onClicked: { root.hide(); root.openMainRequested(); }
                }
            }

            // ── Tab 1: Right now ──
            ColumnLayout {
                visible: root.activeTab === "now"
                Layout.fillWidth: true
                spacing: Theme.spLg

                // Active task + inline clickable checklist + timer
                Rectangle {
                    objectName: "companion-active-card"
                    Layout.fillWidth: true
                    implicitHeight: activeCol.implicitHeight + 2 * Theme.spLg
                    radius: Theme.radiusLg
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.border
                    ColumnLayout {
                        id: activeCol
                        anchors.left: parent.left; anchors.right: parent.right
                        anchors.top: parent.top; anchors.margins: Theme.spLg
                        spacing: Theme.spSm
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spSm
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("companion.now")
                                color: Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                visible: !!root.activeTask && (root.liveElapsedSec > 0 || root.activeTask.isTiming)
                                textFormat: Text.PlainText
                                text: root.activeTask ? root._fmtClock(root.liveElapsedSec) : ""
                                color: root.activeTask && root.activeTask.isTiming ? Theme.signalNow : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: Theme.fsXs
                            }
                            PillButton {
                                visible: !!root.activeTask
                                objectName: "companion-done-btn"
                                text: I18n.t("taskmenu.done")
                                onClicked: {
                                    if (!root.activeTask) return;
                                    AppController.toggleDone([root.activeTask.id]);
                                    root._refreshData();
                                }
                            }
                            PillButton {
                                objectName: "companion-switch-btn"
                                text: I18n.t("companion.switch")
                                onClicked: {
                                    switchTaskPopup.candidates = root._switchCandidates();
                                    switchTaskPopup.open();
                                }
                            }
                            PillButton {
                                visible: !!root.activeTask
                                objectName: "companion-timer-btn"
                                text: root.activeTask && root.activeTask.isTiming ? I18n.t("today.stopTimer") : I18n.t("today.startTimer")
                                onClicked: {
                                    if (!root.activeTask) return;
                                    if (root.activeTask.isTiming) AppController.stopTaskTimer(root.activeTask.id);
                                    else AppController.startTaskTimer(root.activeTask.id);
                                    root._refreshData();
                                }
                            }
                        }
                        Text {
                            visible: !root.activeTask
                            textFormat: Text.PlainText
                            text: I18n.t("companion.noActive")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                        }
                        RowLayout {
                            visible: !!root.activeTask
                            Layout.fillWidth: true
                            spacing: Theme.spSm
                            StatusRing { category: "prog" }
                            Text {
                                id: activeTaskTitle
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: root.activeTask ? (root.activeTask.title || "") : ""
                                elide: Text.ElideRight
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsMd
                                font.weight: Theme.fwTitle
                                ClickArea {
                                    label: activeTaskTitle.text
                                    onActivated: {
                                        if (!root.activeTask) return;
                                        const id = root.activeTask.id;
                                        root.hide();
                                        root.openTaskRequested(id);
                                    }
                                }
                            }
                            Text {
                                textFormat: Text.PlainText
                                text: root.activeTask
                                      ? (String(root.activeTask.key || root.activeTask.id || "")
                                         + (String(root.activeTask.branch || "").length > 0 ? " · " + String(root.activeTask.branch) : ""))
                                      : ""
                                color: Theme.textDim
                                font.family: Theme.fontMono
                                font.pixelSize: Theme.fsXs
                            }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("companion.timebox")
                                color: Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                            Repeater {
                                model: [0, 25, 45, 60]
                                delegate: PillButton {
                                    required property int modelData
                                    small: true
                                    selected: root.timeboxMinutes === modelData
                                    text: modelData === 0 ? I18n.t("companion.timebox.off") : (modelData + "m")
                                    onClicked: root.startTimebox(modelData)
                                }
                            }
                            PillButton {
                                visible: root.timeboxMinutes > 0
                                small: true
                                text: I18n.t("companion.timebox.extend")
                                onClicked: root.extendTimebox(10)
                            }
                            Item { Layout.fillWidth: true }
                        }
                        // Inline clickable checklist (up to 4 open/recent items)
                        Repeater {
                            model: root.checklist.slice(0, 4)
                            delegate: Item {
                                id: ckItem
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: ckRow.implicitHeight + Theme.sp2xs
                                RowLayout {
                                    id: ckRow
                                    anchors.left: parent.left; anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: Theme.spSm
                                    Text {
                                        textFormat: Text.PlainText
                                        text: ckItem.modelData.done ? "☑" : "☐"
                                        color: ckItem.modelData.done ? Theme.accent : Theme.textMuted
                                        font.pixelSize: Theme.fsSm
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        textFormat: Text.PlainText
                                        text: String(ckItem.modelData.text || "")
                                        elide: Text.ElideRight
                                        color: ckItem.modelData.done ? Theme.textDim : Theme.textMuted
                                        font.strikeout: !!ckItem.modelData.done
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsSm
                                    }
                                }
                                ClickArea {
                                    label: String(ckItem.modelData.text || "")
                                    onActivated: {
                                        if (!root.activeTask) return;
                                        AppController.toggleChecklistItem(root.activeTask.id, ckItem.modelData.id);
                                        root._refreshData();
                                    }
                                }
                            }
                        }
                    }
                }

                // Next / ongoing meeting with 1-click Join and Note
                Rectangle {
                    objectName: "companion-meeting-card"
                    Layout.fillWidth: true
                    implicitHeight: meetCol.implicitHeight + 2 * Theme.spMd
                    radius: Theme.radiusLg
                    color: Theme.panel
                    border.width: 1
                    border.color: root.nextMeeting && root.nextMeeting.ongoing ? Theme.signalNow : Theme.border
                    ColumnLayout {
                        id: meetCol
                        anchors.left: parent.left; anchors.right: parent.right
                        anchors.top: parent.top; anchors.margins: Theme.spMd
                        spacing: Theme.spXs
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spSm
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("companion.nextMeeting")
                                color: Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                visible: !!root.nextMeeting
                                textFormat: Text.PlainText
                                text: !root.nextMeeting ? "" : root.nextMeeting.ongoing
                                      ? I18n.t("companion.ongoing")
                                      : I18n.t("companion.inMin").arg(I18n.fmtMinutes(Math.max(1, Number(root.nextMeeting.inMinutes) || 1)))
                                color: root.nextMeeting && (root.nextMeeting.ongoing || root.nextMeeting.inMinutes <= 15)
                                       ? Theme.signalNowText : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                        }
                        Text {
                            visible: !root.nextMeeting
                            textFormat: Text.PlainText
                            text: I18n.t("companion.noMeetings")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                        }
                        RowLayout {
                            visible: !!root.nextMeeting
                            Layout.fillWidth: true
                            spacing: Theme.spSm
                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: root.nextMeeting ? (root.nextMeeting.time + " · " + root.nextMeeting.title) : ""
                                elide: Text.ElideRight
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsMd
                            }
                            PillButton {
                                objectName: "companion-meeting-note"
                                visible: !!root.nextMeeting
                                text: I18n.t("today.note")
                                onClicked: {
                                    if (!root.nextMeeting) return;
                                    const eid = String(root.nextMeeting.id || "");
                                    const dt = root.nextMeeting.date || AppController.today;
                                    root.hide();
                                    root.openMeetingNoteRequested(eid, dt);
                                }
                            }
                            PillButton {
                                objectName: "companion-meeting-join"
                                visible: !!root.nextMeeting && String(root.nextMeeting.url || "").length > 0
                                primary: true
                                solid: Style.fills
                                text: I18n.t("today.join")
                                onClicked: {
                                    if (!root.nextMeeting) return;
                                    AppController.openExternalLink(String(root.nextMeeting.url));
                                    root.hide();
                                }
                            }
                        }
                    }
                }

                // Waiting on me (top 3)
                ColumnLayout {
                    visible: root.waits.length > 0
                    Layout.fillWidth: true
                    spacing: Theme.spXs
                    Text {
                        textFormat: Text.PlainText
                        text: I18n.t("companion.waits") + " · " + root.waits.length
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    Repeater {
                        model: root.waits.slice(0, 3)
                        delegate: Rectangle {
                            id: wRow
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(32)
                            radius: Theme.radiusMd
                            color: wCA.hovered ? Theme.panel2 : "transparent"
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: Theme.spSm; anchors.rightMargin: Theme.spSm
                                spacing: Theme.spSm
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: String(wRow.modelData.title || "")
                                    elide: Text.ElideRight
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                }
                                Text {
                                    textFormat: Text.PlainText
                                    text: String(wRow.modelData.age || "")
                                    color: Theme.textDim
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                }
                            }
                            ClickArea {
                                id: wCA
                                label: String(wRow.modelData.title || "")
                                onActivated: {
                                    const tid = String(wRow.modelData.taskId || "");
                                    const url = String(wRow.modelData.url || "");
                                    root.hide();
                                    if (tid.length > 0) root.openTaskRequested(tid);
                                    else if (url.length > 0) AppController.openExternalLink(url);
                                }
                            }
                        }
                    }
                }

                // 1-line Quick Capture right inside Companion
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: Theme.px(38)
                    radius: Theme.radiusMd
                    color: Theme.bg2
                    border.width: 1
                    border.color: quickField.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.borderStrong
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.spMd; anchors.rightMargin: Theme.spMd
                        spacing: Theme.spSm
                        DesktopField {
                            id: quickField
                            objectName: "companion-quick-input"
                            Layout.fillWidth: true
                            background: Item {}
                            color: Theme.text
                            placeholderText: I18n.t("companion.quickInput")
                            placeholderTextColor: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            selectByMouse: true
                            onAccepted: root._submitQuick()
                        }
                        Text {
                            textFormat: Text.PlainText
                            text: "↵"
                            color: Theme.textDim
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsXs
                        }
                    }
                }
            }

            // ── Tab 2: Scratchpad ──
            ColumnLayout {
                visible: root.activeTab === "scratchpad"
                Layout.fillWidth: true
                spacing: Theme.spSm
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Theme.px(260)
                    radius: Theme.radiusMd
                    color: Theme.bg2
                    border.width: 1
                    border.color: scratchField.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.border
                    QQC.ScrollView {
                        anchors.fill: parent
                        anchors.margins: Theme.spSm
                        clip: true
                        QQC.TextArea {
                            id: scratchField
                            Keys.onPressed: (event) => { DesktopKeys.atEdge(scratchField, event); }
                            QQC.ContextMenu.menu: TextEditMenu { editor: scratchField }
                            objectName: "companion-scratchpad-input"
                            background: Item {}
                            color: Theme.text
                            placeholderText: I18n.t("companion.scratchpad.hint")
                            placeholderTextColor: Theme.textDim
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsSm
                            wrapMode: TextEdit.Wrap
                            selectByMouse: true
                            onTextChanged: scratchSaveTimer.restart()
                        }
                    }
                }
                Timer {
                    id: scratchSaveTimer
                    interval: 400
                    onTriggered: AppController.setScratchpadText(scratchField.text)
                }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spSm
                    PillButton {
                        objectName: "companion-extract-tasks"
                        text: I18n.t("companion.extractTasks")
                        onClicked: {
                            AppController.setScratchpadText(scratchField.text);
                            const nid = AppController.scratchpadNoteId();
                            const n = AppController.extractNoteActionItems(nid);
                            root._syncScratch();
                            root._refreshData();
                            AppController.showToast(n > 0 ? I18n.t("companion.extracted").arg(n) : I18n.t("companion.extractNone"));
                        }
                    }
                    Item { Layout.fillWidth: true }
                    PillButton {
                        objectName: "companion-open-notes"
                        text: I18n.t("companion.openInNotes")
                        onClicked: {
                            AppController.setScratchpadText(scratchField.text);
                            const nid = AppController.scratchpadNoteId();
                            if (nid) AppController.activeNoteId = nid;
                            root.hide();
                            root.openNotesRequested();
                        }
                    }
                }
            }
        }
    }

    QQC.Popup {
        id: switchTaskPopup
        objectName: "companion-switch-popup"
        property var candidates: []
        x: Theme.spLg
        y: Theme.px(88)
        width: root.width - 2 * Theme.spLg
        padding: Theme.spSm
        modal: false
        focus: true
        closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutside
        background: Rectangle {
            radius: Theme.radiusMd
            color: Theme.bg
            border.width: 1
            border.color: Theme.borderStrong
        }
        contentItem: ColumnLayout {
            spacing: Theme.sp2xs
            Text {
                visible: switchTaskPopup.candidates.length === 0
                Layout.fillWidth: true
                padding: Theme.spSm
                textFormat: Text.PlainText
                text: I18n.t("companion.switchEmpty")
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            Repeater {
                model: switchTaskPopup.candidates
                delegate: Rectangle {
                    id: swRow
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: Theme.px(28)
                    radius: Theme.radiusSm
                    color: swCA.hovered ? Theme.surfaceCardHover : "transparent"
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.spSm; anchors.rightMargin: Theme.spSm
                        spacing: Theme.spSm
                        Text {
                            textFormat: Text.PlainText
                            text: swRow.modelData.key
                            color: Theme.textDim
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsXs
                        }
                        Text {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: swRow.modelData.title
                            elide: Text.ElideRight
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                    }
                    ClickArea {
                        id: swCA
                        label: swRow.modelData.title
                        onActivated: {
                            AppController.startTaskTimer(swRow.modelData.id);
                            root._refreshData();
                            switchTaskPopup.close();
                        }
                    }
                }
            }
        }
    }
}
