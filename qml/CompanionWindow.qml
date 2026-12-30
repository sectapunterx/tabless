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
    preferredWidth: Theme.px(468)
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

    property bool showAllSteps: false
    property string quickOwner: ""
    property string quickError: ""
    property string extractionResult: ""
    readonly property string draftKey: "companion/quick"
    function storeQuick() {
        if (!root.quickOwner || root.quickOwner !== AppController.activeProfileId) return;
        if (!AppController.saveCaptureDraft(root.quickOwner, { text: quickField.text }, root.draftKey))
            root.quickError = I18n.t("companion.saveFailed");
    }
    function loadQuick() {
        root.quickOwner = "";
        const owner = AppController.activeProfileId;
        quickField.text = AppController.captureDraftFor(owner, root.draftKey).text || "";
        root.quickOwner = owner;
        root.quickError = "";
    }
    Component.onCompleted: root.loadQuick()
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            switchTaskPopup.close();
            root.loadQuick();
            root.extractionResult = "";
            root.showAllSteps = false;
        }
    }
    Connections {
        target: focusState
        function onTaskIdChanged() { root.showAllSteps = false; }
    }

    FocusState {
        id: focusState
        enabled: root.visible && root.visibility !== Window.Minimized && root.activeTab === "now"
        showSessionClock: false
    }
    readonly property var stateData: focusState.data
    readonly property var activeTask: stateData.activeTask || null
    readonly property var checklist: focusState.nextSteps
    readonly property var nextMeeting: focusState.meeting

    function _syncScratch() { scratchBinding.reload(); }

    function summon() {
        focusState.refresh();
        if (root.visible && root.active) {
            root.dismissTool();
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
        if (raw.length === 0 || root.quickOwner !== AppController.activeProfileId) return;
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
        if (String(draft.title || "").trim().length === 0) {
            root.quickError = I18n.t("quick.hint.empty");
            quickField.forceActiveFocus();
            return;
        }
        if (AppController.saveCapturedTask(draft, {})) {
            quickField.text = "";
            focusState.refresh();
            root.captured(I18n.t("capture.done").arg(draft.id), draft.title, draft.id);
        } else {
            root.quickError = I18n.t("companion.saveFailed");
            quickField.forceActiveFocus();
        }
    }

    onVisibleChanged: {
        if (!root.visible) {
            if (switchTaskPopup.visible) switchTaskPopup.close();
            if (timerChoice.visible) timerChoice.close();
            if (root.activeTab === "scratchpad") scratchBinding.flush();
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
                if (e.isAutoRepeat) { e.accepted = true; return; }
                root.dismissTool();
                e.accepted = true;
            } else if (AppController.keyMatches("palette.open", e.key, e.modifiers, e.text, e.nativeScanCode)
                       || AppController.keyMatches("palette.open.alt", e.key, e.modifiers, e.text, e.nativeScanCode)) {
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
                    small: true
                    contentItem: Icon { name: "search"; size: Theme.fsMd; color: Theme.text }
                    shortcutId: I18n.shortcut("palette.open") ? "palette.open" : "palette.open.alt"
                    actionHint: I18n.t("companion.commandLine")
                    onClicked: { root.hide(); root.openCommandLineRequested(); }
                }
                PillButton {
                    objectName: "companion-open-main"
                    small: true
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
                    color: root.activeTask ? Theme.workFill : "transparent"
                    border.width: 1
                    border.color: root.activeTask ? Theme.workEdge : Theme.border
                    ColumnLayout {
                        id: activeCol
                        anchors.left: parent.left; anchors.right: parent.right
                        anchors.top: parent.top; anchors.margins: Theme.spLg
                        spacing: Theme.spSm
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spSm
                            StatusRing { visible: !!root.activeTask; category: focusState.task.category || "todo" }
                            Text {
                                id: currentKey
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                textFormat: Text.PlainText
                                text: root.activeTask
                                    ? [root.activeTask.profile, root.activeTask.key || root.activeTask.id, root.activeTask.branch]
                                        .filter(Boolean).join(" · ") : I18n.t("companion.now")
                                elide: Text.ElideRight
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                QQC.ToolTip.visible: truncated && keyHover.hovered
                                QQC.ToolTip.text: text
                                HoverHandler { id: keyHover }
                            }
                            Text {
                                visible: !!root.activeTask && (root.activeTask.elapsed > 0 || root.activeTask.isTiming)
                                textFormat: Text.PlainText
                                text: root.activeTask ? focusState.clockText : ""
                                color: root.activeTask && root.activeTask.isTiming ? Theme.signalNowText : Theme.textMuted
                                font.family: Theme.fontUi
                                font.features: Theme.tabularNums
                                font.pixelSize: Theme.fsMd
                            }
                            PillButton {
                                id: switchButton
                                objectName: "companion-switch-btn"
                                small: true
                                text: I18n.t(root.activeTask ? "companion.switch" : "companion.pickTask")
                                actionHint: I18n.t("companion.pickTimer")
                                onClicked: switchTaskPopup.showAt(switchButton)
                            }
                        }
                        Text {
                            id: activeTaskTitle
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            textFormat: Text.PlainText
                            text: root.activeTask ? (root.activeTask.title || root.activeTask.id) : I18n.t("companion.noActive")
                            wrapMode: Text.Wrap
                            maximumLineCount: 3
                            elide: Text.ElideRight
                            color: root.activeTask ? Theme.text : Theme.textMuted
                            font.family: root.activeTask ? Theme.fontDisplay : Theme.fontUi
                            font.pixelSize: root.activeTask ? Theme.fsXl : Theme.fsMd
                            font.weight: root.activeTask ? Theme.fwHeading : Theme.fwBody
                            font.underline: !!root.activeTask && titleArea.hovered
                            ClickArea {
                                id: titleArea
                                enabled: !!root.activeTask
                                label: I18n.t("taskmenu.open") + " · " + activeTaskTitle.text
                                onActivated: {
                                    if (!root.activeTask) return;
                                    const t = root.activeTask;
                                    root.hide();
                                    AppController.focusTaskAction("open", t.id, t.profileId);
                                }
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: !!focusState.breadcrumb
                            text: focusState.breadcrumb
                            textFormat: Text.PlainText
                            maximumLineCount: 2
                            wrapMode: Text.Wrap
                            elide: Text.ElideRight
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                        }
                        Repeater {
                            model: root.showAllSteps ? root.checklist : root.checklist.slice(0, 3)
                            delegate: Item {
                                id: ckItem
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: Math.max(Theme.px(24), ckRow.implicitHeight + Theme.sp2xs)
                                RowLayout {
                                    id: ckRow
                                    anchors.left: parent.left; anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: Theme.spSm
                                    ChecklistMark { size: Theme.fsSm; done: !!ckItem.modelData.done }
                                    Text {
                                        Layout.fillWidth: true
                                        textFormat: Text.PlainText
                                        text: String(ckItem.modelData.text || "")
                                        elide: Text.ElideRight
                                        maximumLineCount: 2
                                        wrapMode: Text.Wrap
                                        color: ckItem.modelData.done ? Theme.textDim : Theme.text
                                        font.strikeout: !!ckItem.modelData.done
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsMd
                                    }
                                }
                                ClickArea {
                                    label: String(ckItem.modelData.text || "")
                                    role: Accessible.CheckBox
                                    checkable: true
                                    checked: !!ckItem.modelData.done
                                    onActivated: {
                                        if (!root.activeTask) return;
                                        focusState.act("check", ckItem.modelData.id);
                                    }
                                }
                            }
                        }
                        PillButton {
                            visible: root.checklist.length > 3
                            small: true
                            text: root.showAllSteps ? I18n.t("companion.lessSteps")
                                : I18n.t("week.more").arg(root.checklist.length - 3)
                            onClicked: root.showAllSteps = !root.showAllSteps
                        }
                        Flow {
                            visible: !!root.activeTask
                            Layout.topMargin: Theme.spSm
                            Layout.fillWidth: true
                            spacing: Theme.spSm
                            PillButton {
                                objectName: "companion-timer-btn"
                                small: true
                                primary: !(root.nextMeeting && root.nextMeeting.url
                                    && (root.nextMeeting.ongoing || root.nextMeeting.inMinutes <= 15))
                                text: root.activeTask && root.activeTask.isTiming ? I18n.t("today.stopTimer") : I18n.t("today.startTimer")
                                onClicked: if (root.activeTask) focusState.toggleTimer()
                            }
                            PillButton {
                                visible: !!root.activeTask && root.activeTask.category !== "done"
                                objectName: "companion-done-btn"
                                small: true
                                text: I18n.t(IntegrationActivity.taskCompletionKey(root.activeTask, false, true))
                                actionHint: I18n.t(IntegrationActivity.taskCompletionKey(root.activeTask, false, false))
                                onClicked: if (root.activeTask) focusState.act("done")
                            }
                        }
                    }
                }

                // Next / ongoing meeting with 1-click Join and Note
                Rectangle {
                    objectName: "companion-meeting-card"
                    Layout.fillWidth: true
                    implicitHeight: meetCol.implicitHeight + (root.nextMeeting ? 2 * Theme.spMd : 0)
                    radius: Theme.radiusLg
                    color: root.nextMeeting ? Theme.surfaceCard : "transparent"
                    border.width: root.nextMeeting ? 1 : 0
                    border.color: root.nextMeeting && root.nextMeeting.ongoing ? Theme.signalNow : Theme.border
                    ColumnLayout {
                        id: meetCol
                        anchors.left: parent.left; anchors.right: parent.right
                        anchors.top: parent.top; anchors.margins: root.nextMeeting ? Theme.spMd : 0
                        spacing: Theme.spXs
                        RowLayout {
                            visible: !!root.nextMeeting
                            Layout.fillWidth: true
                            spacing: Theme.spSm
                            Text {
                                textFormat: Text.PlainText
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: I18n.t("companion.nextMeeting")
                                wrapMode: Text.Wrap
                                color: Theme.textMuted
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
                                wrapMode: Text.Wrap
                                maximumLineCount: 3
                                elide: Text.ElideRight
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsMd
                            }
                            PillButton {
                                objectName: "companion-meeting-note"
                                visible: !!root.nextMeeting
                                small: true
                                text: I18n.t("today.note")
                                actionHint: I18n.t("today.meetingNote")
                                onClicked: {
                                    const current = focusState.currentMeeting();
                                    if (!current) return;
                                    const eid = String(current.id || "");
                                    const dt = current.date || AppController.today;
                                    const sourceDay = String(current.sourceDay || "");
                                    root.hide();
                                    root.openMeetingNoteRequested(eid, dt, sourceDay);
                                }
                            }
                            PillButton {
                                objectName: "companion-meeting-join"
                                visible: !!root.nextMeeting && String(root.nextMeeting.url || "").length > 0
                                small: true
                                primary: !!root.nextMeeting && (root.nextMeeting.ongoing || root.nextMeeting.inMinutes <= 15)
                                text: I18n.t("today.join")
                                onClicked: {
                                    if (focusState.joinMeeting()) root.hide();
                                }
                            }
                        }
                    }
                }

                // The same review queue as Today. Hidden windows do no work.
                Loader {
                    objectName: "companion-reviews"
                    Layout.fillWidth: true
                    active: focusState.enabled
                    visible: !!item && (item as SidebarWaits).hasAny
                    sourceComponent: SidebarWaits {
                        limit: 3
                        onTaskRequested: id => {
                            root.openTaskRequested(id);
                            root.hide();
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
                            placeholderText: I18n.t("task.add")
                            placeholderTextColor: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            selectByMouse: true
                            Accessible.name: I18n.t("task.add")
                            onTextChanged: {
                                root.quickError = "";
                                root.storeQuick();
                            }
                            onAccepted: root._submitQuick()
                        }
                        PillButton {
                            objectName: "companion-add"
                            visible: !!quickField.text.trim()
                            text: I18n.t("common.add")
                            keyHint: "Enter"
                            small: true
                            onClicked: root._submitQuick()
                        }
                    }
                }
                Text {
                    visible: root.quickError.length > 0
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: root.quickError
                    color: Theme.danger
                    wrapMode: Text.Wrap
                    font.pixelSize: Theme.fsSm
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
                            onTextChanged: root.extractionResult = ""
                            ScratchpadBinding { id: scratchBinding; editor: scratchField; inlineFeedback: true }
                            Component.onDestruction: scratchBinding.flush()
                        }
                    }
                }
                PillButton {
                    objectName: "companion-legacy-scratchpad"
                    visible: !!scratchBinding.candidate && !scratchBinding.dirty
                    Layout.maximumWidth: cardCol.width
                    text: I18n.t("companion.resumePinned").arg(scratchBinding.candidate)
                    actionHint: text
                    onClicked: {
                        AppController.usePinnedScratchpad(scratchBinding.document);
                        scratchBinding.reload();
                    }
                }
                Text {
                    Layout.fillWidth: true
                    text: root.extractionResult || I18n.t("companion.extractHint")
                    textFormat: Text.PlainText
                    color: root.extractionResult ? Theme.text : Theme.textMuted
                    wrapMode: Text.Wrap
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: Theme.spSm
                    PillButton {
                        objectName: "companion-extract-tasks"
                        small: true
                        text: I18n.t("companion.extractTasks")
                        onClicked: {
                            root.extractionResult = scratchBinding.extract();
                            focusState.refresh();
                        }
                    }
                    PillButton {
                        objectName: "companion-open-notes"
                        small: true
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

    WorkItemPicker {
        id: switchTaskPopup
        objectName: "companion-switch-popup"
        openOnly: true
        title: I18n.t("companion.pickTimer")
        selectedId: root.activeTask && root.activeTask.profileId === AppController.activeProfileId
            ? root.activeTask.id : ""
        onPicked: id => timerChoice.start(id, false)
        onClosed: if (root.visible && !timerChoice.visible) switchButton.forceActiveFocus()
    }
    TimerSwitchDialog {
        id: timerChoice
        objectName: "companion-switch-timer"
        onChanged: focusState.refresh()
        onClosed: if (root.visible) switchButton.forceActiveFocus()
    }
}
