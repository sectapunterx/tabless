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
ToolWindow {
    id: root
    objectName: "companion-window"
    preferredWidth: Theme.px(440)
    preferredHeight: Math.min(Theme.px(560), Math.max(Theme.px(320), cardCol.implicitHeight + 2 * Theme.spXl))
    property string activeTab: "now" // "now" | "scratchpad"
    property bool _wasActive: false

    signal openMainRequested()
    signal openTaskRequested(string taskId)
    signal openCommandLineRequested()
    signal openMeetingNoteRequested(string eventId, var date, string sourceDay)
    signal openNotesRequested()
    signal captured(string title, string body, string taskId)
    signal quickCaptureRequested(string raw)

    function _switchCandidates() {
        const out = [];
        const m = AppController.tasks;
        const rId = m.roleOf("id"), rTitle = m.roleOf("title"),
              rStatus = m.roleOf("status"), rArch = m.roleOf("archived"),
              rKey = m.roleOf("externalKey");
        const curId = root.activeTask ? String(root.activeTask.id || "") : "";
        for (let i = 0; i < m.rowCount(); i++) {
            const idx = m.index(i, 0);
            if (m.data(idx, rArch)) continue;
            if (AppController.statusCategory(String(m.data(idx, rStatus))) === "done") continue;
            const id = String(m.data(idx, rId));
            if (id === curId && root.activeTask.profileId === AppController.activeProfileId) continue;
            const key = String(m.data(idx, rKey) || "");
            out.push({ id: id, key: key || id, title: String(m.data(idx, rTitle) || id) });
            if (out.length >= 8) break;
        }
        return out;
    }

    FocusState {
        id: focusState
        enabled: root.visible && root.visibility !== Window.Minimized && root.activeTab === "now"
        includeWaits: true
    }
    readonly property var stateData: focusState.data
    readonly property var activeTask: stateData.activeTask || null
    readonly property var checklist: focusState.nextSteps
    readonly property var nextMeeting: focusState.meeting
    readonly property var waits: stateData.waits || []

    function _syncScratch() { scratchBinding.reload(); }

    function summon() {
        focusState.refresh();
        if (root.visible && root.active) {
            root.hide();
            return;
        }
        root.positionForHost(0.14, 0);
        root._wasActive = false;
        root.show();
        root.raise();
        root.requestActivate();
        if (root.activeTab === "scratchpad") {
            root._syncScratch();
            scratchField.forceActiveFocus();
        } else {
            quickField.forceActiveFocus();
        }
    }

    function _submitQuick() {
        const raw = quickField.text.trim();
        if (raw.length === 0) return;
        const now = new Date();
        const parsed = AppController.captureParse(raw, now, []);
        if (parsed.profileId || parsed.profileAmbiguous || parsed.ticketTaken || AppController.reminderCapture(raw, now, []).found
                || AppController.classifyTaskKind(raw) === "contact") {
            quickField.clear();
            root.hide();
            root.quickCaptureRequested(raw);
            return;
        }
        const draft = AppController.quickTaskDraft(raw, now);
        if (String(draft.title || "").trim().length === 0) return;
        if (AppController.saveCapturedTask(draft, {})) {
            quickField.text = "";
            focusState.refresh();
            root.captured(I18n.t("capture.done").arg(draft.id), draft.title, draft.id);
        }
    }

    onActiveChanged: {
        if (root.active) { root._wasActive = true; return; }
        if (root._wasActive && root.visible) {
            if (root.activeTab === "scratchpad") scratchBinding.flush();
            root.hide();
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.radiusXl
        color: Theme.bg
        border.width: 1
        border.color: Theme.borderStrong

        Keys.onPressed: (e) => {
            if (e.key === Qt.Key_Escape) {
                if (root.activeTab === "scratchpad") scratchBinding.flush();
                root.hide();
                e.accepted = true;
            } else if ((e.modifiers & Qt.ControlModifier) && e.key === Qt.Key_K) {
                root.hide();
                root.openCommandLineRequested();
                e.accepted = true;
            }
        }

        Flickable {
            id: cardScroll
            objectName: "companion-scroll"
            anchors.fill: parent
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            contentWidth: width
            contentHeight: cardCol.implicitHeight + 2 * Theme.spXl
            QQC.ScrollBar.vertical: ThinScrollBar {}

            function reveal() {
                const child = root.activeFocusItem;
                if (!child || !root.visible || height <= 0) return;
                let parentItem = child.parent;
                while (parentItem && parentItem !== cardCol) parentItem = parentItem.parent;
                if (!parentItem) return;
                const y0 = child.mapToItem(cardCol, 0, 0).y + Theme.spXl;
                const y1 = y0 + child.height;
                if (y0 < contentY || y1 > contentY + height)
                    contentY = Math.max(0, Math.min(contentHeight - height, y0 - Theme.spMd, y1 + Theme.spMd - height));
            }
            onHeightChanged: Qt.callLater(cardScroll.reveal)
            onContentHeightChanged: Qt.callLater(cardScroll.reveal)
            Connections {
                target: root
                function onActiveFocusItemChanged() { Qt.callLater(cardScroll.reveal); }
            }
        }

        ColumnLayout {
            id: cardCol
            parent: cardScroll.contentItem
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
                                    if (root.activeTab === "scratchpad") scratchBinding.flush();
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
                                visible: !!root.activeTask && (root.activeTask.elapsed > 0 || root.activeTask.isTiming)
                                textFormat: Text.PlainText
                                text: root.activeTask ? focusState.clockText : ""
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
                                    focusState.act("done");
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
                                    focusState.toggleTimer();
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
                            StatusRing { category: focusState.task.category || "todo" }
                            Text {
                                id: activeTaskTitle
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: root.activeTask ? (root.activeTask.profileId !== AppController.activeProfileId
                                        ? root.activeTask.profile + " · " : "") + (root.activeTask.title || "") : ""
                                elide: Text.ElideRight
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsMd
                                font.weight: Theme.fwTitle
                                ClickArea {
                                    label: activeTaskTitle.text
                                    onActivated: {
                                        if (!root.activeTask) return;
                                        const t = root.activeTask;
                                        root.hide();
                                        AppController.focusTaskAction("open", t.id, t.profileId);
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
                        Text {
                            Layout.fillWidth: true
                            visible: !!focusState.breadcrumb
                            text: focusState.breadcrumb
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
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
                                        focusState.act("check", ckItem.modelData.id);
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
                                    const sourceDay = String(root.nextMeeting.sourceDay || "");
                                    root.hide();
                                    root.openMeetingNoteRequested(eid, dt, sourceDay);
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
                            ScratchpadBinding { id: scratchBinding; editor: scratchField }
                            Component.onDestruction: scratchBinding.flush()
                        }
                    }
                }
                PillButton {
                    objectName: "companion-legacy-scratchpad"
                    visible: !!scratchBinding.candidate && !scratchBinding.dirty
                    text: I18n.t("companion.resumePinned").arg(scratchBinding.candidate)
                    onClicked: {
                        AppController.usePinnedScratchpad(scratchBinding.document);
                        scratchBinding.reload();
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spSm
                    PillButton {
                        objectName: "companion-extract-tasks"
                        text: I18n.t("companion.extractTasks")
                        onClicked: {
                            scratchBinding.extract();
                            focusState.refresh();
                        }
                    }
                    Item { Layout.fillWidth: true }
                    PillButton {
                        objectName: "companion-open-notes"
                        text: I18n.t("companion.openInNotes")
                        onClicked: {
                            if (!scratchBinding.flush()) return;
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
                            focusState.refresh();
                            switchTaskPopup.close();
                        }
                    }
                }
            }
        }
    }
}
