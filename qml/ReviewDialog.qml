pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp
import "DesktopKeys.js" as DesktopKeys

// One versioned view over a review. All state which can route a server
// action is captured when the confirmation opens and rechecked in C++.
QQC.Popup {
    id: root
    objectName: "review-dialog"
    modal: true
    focus: true
    anchors.centerIn: QQC.Overlay.overlay
    QQC.Overlay.modal: ModalScrim {}
    width: Theme.popupWidth(Theme.px(860), QQC.Overlay.overlay)
    height: Math.min(Theme.px(690), (QQC.Overlay.overlay ? QQC.Overlay.overlay.height : Theme.px(720)) - Theme.spXl)
    padding: Theme.inset
    closePolicy: draftsOpen && !localOnly ? QQC.Popup.NoAutoClose : QQC.Popup.CloseOnEscape
    background: ModalSurface {}
    PopupArrival { popup: root }

    property string taskId: ""
    property string targetKey: ""
    property string initialThread: ""
    property string section: "files"
    property bool ciOpen: false
    property bool ciLoaded: false
    property string threadId: ""
    property var version: ({})
    property var selection: ({})
    property var pending: ({})
    property var pendingReply: ({})
    readonly property bool uncertain: root.inThread && !!root.pendingReply.id
    readonly property bool needsCheck: root.uncertain && (!root.thread.last || root.pendingReply.checkedLast !== root.thread.last
        || root.pendingReply.checkedHead !== root.head || root.pendingReply.checkedTarget !== root.targetKey)
    property string feedback: ""
    property bool failed: false
    property bool loading: false
    property bool restoring: false
    property string draftHead: ""
    property bool localOnly: false
    property bool draftsOpen: false
    property var draftRows: []
    property string jumpToDraft: ""
    readonly property var saved: root.draftRows[draftBox.currentIndex] || ({})
    readonly property var target: root.visible && root.taskId && AppController.mrRevision >= 0
        ? AppController.reviewTarget(root.taskId) : ({})
    readonly property bool busy: root.loading || root.target.reviewBusy === true
    readonly property string head: String(root.version.head || "")
    readonly property bool moved: !!root.head && (root.target.head !== root.head || !!root.target.moved)
    readonly property bool oldDraft: draft.text.length > 0 && root.head !== root.draftHead
    readonly property var discussions: root.visible && AppController.mrThreadsRevision >= 0
        ? AppController.reviewConversations(root.taskId) : []
    readonly property var thread: root.discussions.find(t => t.id === root.threadId) || ({})
    property var earlier: ({})
    readonly property string historyKey: JSON.stringify([root.targetKey, root.head, root.threadId, root.thread.last, root.thread.before])
    readonly property bool general: root.inThread && root.target.provider === "github" && root.threadId === "conversation"
    readonly property string before: root.earlier.key === root.historyKey ? root.earlier.before : String(root.thread.before || "")
    readonly property var conversation: {
        const current = Array.from(root.thread.notes || []);
        if (root.earlier.key !== root.historyKey) return current;
        const seen = new Set(current.map(n => n.id));
        return root.earlier.notes.filter(n => !seen.has(n.id)).concat(current);
    }
    readonly property var files: root.version.files || []
    readonly property var file: root.files[filesCombo.currentIndex] || ({})
    readonly property bool line: !!root.selection.side
    readonly property bool inThread: root.section === "conversation"
    readonly property var ci: root.visible && root.taskId && AppController.mrRevision >= 0
        ? AppController.ciOf(root.taskId) : ({})
    readonly property bool canSend: !root.ciOpen && !root.draftsOpen && !root.localOnly && !!root.head && !root.busy
                                    && !root.moved && !root.oldDraft && !root.needsCheck && root.target.key === root.targetKey
    readonly property string place: root.line ? root.selection.path + ":" + root.selection.line :
                                    root.inThread ? String(root.thread.place || I18n.t("threads.general")) : I18n.t("review.decision")

    function start(id, addressedThread, showCi) {
        const target = AppController.reviewTarget(id);
        const local = !target.connected || !target.open;
        if (local && !target.draftCount) return;
        root.localOnly = local;
        root.taskId = id;
        root.targetKey = target.key;
        root.initialThread = addressedThread || "";
        root.earlier = {};
        root.version = ({});
        root.threadId = "";
        root.pendingReply = {};
        root.selection = ({});
        root.restoring = true;
        draft.clear();
        root.restoring = false;
        root.section = addressedThread ? "conversation" : "files";
        root.ciOpen = !local && !!showCi;
        root.ciLoaded = root.ciOpen;
        root.feedback = "";
        root.failed = false;
        root.open();
        if (local) root.showDrafts("");
        else if (!root.ciOpen) root.load(1);
    }
    // A CI detour keeps the selected line, scroll position and draft.
    // Opening straight into CI does not fetch files until requested.
    function showSection(name) {
        if (root.localOnly) return;
        root.draftsOpen = false;
        if (name === "ci") {
            root.ciLoaded = true;
            root.ciOpen = true;
            return;
        }
        root.ciOpen = false;
        if (root.section !== name) {
            if (name === "files") root.chooseFile();
            else if (root.discussions.length > 0) root.chooseThread(root.discussions[0].id);
        }
        if (!root.head && !root.busy && root.taskId) root.load(1);
    }
    function load(page) {
        if (root.localOnly) return;
        root.loading = true;
        root.feedback = "";
        root.failed = false;
        AppController.fetchReviewPage(root.taskId, root.targetKey, page);
    }
    function restore(id) {
        root.threadId = id;
        const saved = AppController.reviewDraft(root.taskId, root.targetKey, id);
        root.pendingReply = saved.pendingReply || {};
        root.restoring = true;
        root.draftHead = String(saved.head || root.head);
        draft.text = String(saved.body || "");
        root.restoring = false;
    }
    function storeDraft() {
        if (!root.restoring && !root.localOnly && root.visible && root.taskId && root.target.key === root.targetKey)
            AppController.saveReviewDraft(root.taskId, root.targetKey, root.threadId, root.draftHead, draft.text, root.version.page || 0);
    }
    function draftLabel(item) {
        if (item.localKey) {
            const location = item.path ? item.path + ":" + item.line : (item.thread || I18n.t("review.decision"));
            return item.url + " · " + location;
        }
        if (item.path) return item.path + ":" + item.line + (item.side === "LEFT" ? " −" : " +");
        if (!item.thread) return I18n.t("review.decision");
        const discussion = root.discussions.find(t => t.id === item.thread);
        return (discussion && discussion.place || I18n.t("threads.general")) + " · " + item.thread;
    }
    function showDrafts(thread) {
        root.draftRows = AppController.reviewDraftsForTarget(root.taskId, root.targetKey);
        if (!root.draftRows.length) {
            if (root.localOnly) root.close();
            else root.leaveDrafts();
            return;
        }
        root.draftsOpen = true;
        draftBox.currentIndex = Math.max(0, root.draftRows.findIndex(row => !row.localKey && row.thread === thread));
        draftBox.forceActiveFocus();
    }
    function leaveDrafts() {
        root.draftsOpen = false;
        root.jumpToDraft = "";
        root.draftRows = [];
        if (draft.visible && draft.enabled) draft.forceActiveFocus();
        else root.contentItem.forceActiveFocus();
    }
    function unchanged(item) {
        if (!item.body || root.target.key !== root.targetKey) return false;
        if (item.localKey) {
            if (AppController.reviewDraftsForTarget(root.taskId, root.targetKey).some(row => row.localKey === item.localKey))
                return true;
        } else {
            const stored = AppController.reviewDraft(root.taskId, root.targetKey, item.thread);
            if (stored.body === item.body && stored.head === item.head) return true;
        }
        root.showDrafts(item.thread);
        AppController.showToast(I18n.t("review.draftChanged"));
        return false;
    }
    function discardSaved(item) {
        if (!root.draftsOpen || root.busy || !root.unchanged(item)) return;
        AppController.saveReviewDraft(root.taskId, item.localKey || root.targetKey, item.thread, "", "");
        if (!item.localKey && root.threadId === item.thread) root.restore(item.thread);
        root.showDrafts(root.threadId);
    }
    // Load the original page only for the same revision. On a new revision
    // never infer that an old file offset refers to the same code.
    function destination(item) {
        if (!item.body || item.localKey || root.localOnly || root.busy || !root.head || root.moved) return null;
        if (!item.thread) return {kind:"decision"};
        if (!item.path) return item.uncertain || root.discussions.some(t => t.id === item.thread) ? {kind:"thread"} : null;
        if (item.head !== root.head) return null;
        const index = root.files.findIndex(f => f.path === item.path);
        if (index < 0) return item.page > 0 && item.page !== root.version.page ? {kind:"page"} : null;
        const lines = root.rows(root.files[index].patch || "");
        const row = lines.findIndex(r => r.line === item.line && r.side === item.side);
        return row < 0 ? null : {kind:"line", file:index, index:row, row:lines[row]};
    }
    readonly property var original: root.draftsOpen ? root.destination(root.saved) : null
    function openOriginal() {
        const item = root.saved;
        const dest = root.original;
        if (!dest || !root.unchanged(item)) return;
        if (dest.kind === "page") {
            root.jumpToDraft = item.thread;
            root.load(item.page);
            return;
        }
        root.leaveDrafts();
        if (dest.kind === "decision") root.chooseFile();
        else if (dest.kind === "thread") root.chooseThread(item.thread);
        else {
            filesCombo.currentIndex = dest.file;
            root.section = "files";
            root.chooseLine(dest.row);
            fileView.positionViewAtIndex(dest.index, ListView.Center);
        }
        draft.forceActiveFocus();
    }
    readonly property bool canReuse: root.draftsOpen && !root.localOnly && !root.busy && !root.moved && !root.oldDraft
        && !!root.head && !!root.saved.body && !root.saved.localKey && !root.saved.uncertain && root.saved.thread !== root.threadId
        && (!root.inThread || root.thread.reply === true || root.general)
    function reuseSaved() {
        const item = root.saved;
        if (!root.canReuse || !root.unchanged(item)) return;
        const current = AppController.reviewDraft(root.taskId, root.targetKey, root.threadId);
        if ((current.body || "") !== draft.text || (!!draft.text && current.head !== root.draftHead)) {
            root.restore(root.threadId);
            AppController.showToast(I18n.t("review.draftChanged"));
            return;
        }
        root.leaveDrafts();
        root.draftHead = root.head;
        draft.insert(draft.length, (draft.length ? "\n\n" : "") + item.body);
        draft.cursorPosition = draft.length;
        draft.forceActiveFocus();
    }
    function chooseFile() {
        root.section = "files";
        root.selection = ({});
        root.restore("");
        fileView.positionViewAtBeginning();
    }
    function chooseThread(id) {
        root.section = "conversation";
        root.selection = ({});
        root.restore(id);
        notes.positionViewAtEnd();
    }
    function chooseLine(row) {
        if (!row.side || root.busy) return;
        root.selection = {path:root.file.path, oldPath:root.file.oldPath, side:row.side, line:row.line};
        root.restore("line:" + JSON.stringify([root.file.path, row.side, row.line]));
        draft.forceActiveFocus();
    }
    function ask(action) {
        if (!root.canSend || confirmation.visible) return;
        root.pending = {action:action, head:root.head, base:root.version.base || "", start:root.version.start || "", target:root.version.target || "",
                        thread:root.threadId, last:root.thread.last || "", body:action === "resolve" ? "" : draft.text,
                        receipt:action === "reply" ? root.pendingReply.id || "" : "",
                        path:root.selection.path || "", oldPath:root.selection.oldPath || "",
                        line:root.selection.line || 0, side:root.selection.side || "", place:root.place};
        confirmation.open();
    }
    // Diff headers and context are not comment targets. Each new hunk has
    // independent left and right line numbers, including a zero-length side.
    function rows(patch) {
        if (!patch) return [];
        let oldLine = 0, newLine = 0, active = false;
        return patch.split("\n").map(function(value) {
            const h = /^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/.exec(value);
            let line = 0, side = "";
            if (h) {
                oldLine = Number(h[1]);
                newLine = Number(h[2]);
                active = true;
            } else if (active && value.startsWith("+")) {
                side = "RIGHT"; line = newLine++;
            } else if (active && value.startsWith("-")) {
                side = "LEFT"; line = oldLine++;
            } else if (active && value.startsWith(" ")) {
                oldLine++; newLine++;
            }
            return {text:value, side:side, line:line};
        });
    }

    onClosed: {
        confirmation.close();
        discardDraft.close();
        root.draftRows = [];
        root.draftsOpen = false;
        root.jumpToDraft = "";
        root.localOnly = false;
        root.pending = ({});
        root.pendingReply = {};
        root.restoring = true;
        draft.clear();
        root.restoring = false;
        root.ciLoaded = false;
        root.ciOpen = false;
        root.loading = false;
        root.taskId = "";
        root.version = ({});
    }
    onTargetChanged: {
        if (root.visible && root.targetKey && root.target.key !== root.targetKey) root.close();
    }
    onMovedChanged: if (root.moved) confirmation.close()

    Connections {
        target: AppController
        enabled: root.visible
        function onActiveProfileChanged() { root.close(); }
        function onReviewHistoryReady(id: string, key: string, thread: string, last: string, before: string,
                                      history: var, error: string) {
            if (id !== root.taskId || key !== root.targetKey || thread !== root.threadId ||
                last !== root.thread.last || before !== root.before || !root.inThread || root.moved) return;
            root.failed = !!error;
            root.feedback = error;
            if (error) return;
            const previous = root.earlier.key === root.historyKey ? root.earlier.notes : [];
            const seen = new Set(previous.map(n => n.id));
            const incoming = Array.from(history.notes || []).filter(n => !seen.has(n.id));
            root.earlier = {key:root.historyKey, before:String(history.before || ""), notes:incoming.concat(previous)};
            notes.positionViewAtIndex(Math.max(0, incoming.length - 1), ListView.End);
        }
        function onReviewPageReady(id, key, page, error) {
            if (id !== root.taskId || key !== root.targetKey) return;
            const jump = root.jumpToDraft;
            root.jumpToDraft = "";
            root.loading = false;
            root.failed = !!error;
            root.feedback = error;
            if (error) {
                root.version = ({});
                return;
            }
            root.version = page;
            filesCombo.currentIndex = root.files.length ? 0 : -1;
            const requested = root.initialThread || (root.inThread ? root.threadId : "");
            root.initialThread = "";
            if (requested) root.chooseThread(requested);
            else root.chooseFile();
            if (jump && root.draftsOpen && jump === root.saved.thread && root.original && root.original.kind === "line")
                root.openOriginal();
        }
        function onReviewFinished(id, key, message, ok) {
            if (id !== root.taskId || key !== root.targetKey) return;
            root.failed = !ok;
            root.feedback = message;
            if (ok) root.restore(root.threadId);
            else root.pendingReply = AppController.reviewDraft(root.taskId, root.targetKey, root.threadId).pendingReply || {};
        }
    }

    DiscardPrompt {
        id: discardDraft
        objectName: "review-discard-draft"
        fact: root.draftLabel(root.saved) + "\n" + (root.saved.body || "")
    }
    SmallDialog {
        id: confirmation
        objectName: "review-confirm"
        title: root.pending.receipt ? I18n.t("review.replyRetry") + "?"
               : root.pending.action ? I18n.t("review." + root.pending.action) + "?" : ""
        eyebrow: [root.target.account, root.target.url].filter(Boolean).join(" · ")
        fact: String(root.pending.place || "") + " · " + String(root.pending.head || "").slice(0, 12)
              + (root.pending.target ? " → " + root.pending.target : "")
              + (root.pending.body ? "\n\n" + root.pending.body : "")
        onOpened: cancel.forceActiveFocus(Qt.TabFocusReason)
        onAccepted: confirmation.close()
        buttons: [
            PillButton {
                id: cancel
                text: I18n.t("common.cancel")
                primary: true
                onClicked: confirmation.close()
            },
            PillButton {
                objectName: "review-confirm-send"
                text: I18n.t("review.confirm")
                enabled: confirmation.opened && root.canSend && root.pending.head === root.head
                onClicked: {
                    if (!enabled) return;
                    confirmation.close();
                    AppController.publishReview(root.taskId, root.targetKey, root.pending);
                }
            }
        ]
    }
    component Caption: Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        color: Theme.textMuted
        wrapMode: Text.Wrap
    }

    contentItem: ColumnLayout {
        spacing: Theme.spSm
        Keys.onEscapePressed: event => {
            if (root.draftsOpen && !root.localOnly && !draftBox.popup.visible && !discardDraft.visible)
                root.leaveDrafts();
            else event.accepted = false;
        }
        RowLayout {
            Layout.fillWidth: true
            Caption {
                color: Theme.text
                font.weight: Theme.fwTitle
                text: root.draftsOpen && root.saved.localKey
                      ? [root.target.profileName, root.saved.account, root.saved.url].filter(Boolean).join(" · ")
                      : [root.target.profileName, root.target.account, root.target.url, root.target.branch].filter(Boolean).join(" · ")
                      + ((root.ciOpen ? root.target.head : root.head) ? " · " + (root.ciOpen ? root.target.head : root.head).slice(0, 12) : "")
                      + (root.version.target ? " → " + root.version.target : "")
            }
            PillButton {
                objectName: "review-drafts-open"
                small: true
                visible: !root.ciOpen && !root.localOnly && (root.target.draftCount > 0 || root.draftsOpen)
                text: I18n.t("review.drafts") + " · " + (root.target.draftCount || 0)
                selected: root.draftsOpen
                onClicked: {
                    if (root.draftsOpen) root.leaveDrafts();
                    else root.showDrafts(root.threadId);
                }
            }
            PillButton {
                small: true
                visible: !root.ciOpen && !root.draftsOpen && !root.localOnly
                enabled: !root.busy
                text: I18n.t("review.refresh")
                onClicked: root.load(1)
            }
            PillButton { small: true; text: I18n.t("review.close"); onClicked: root.close() }
        }
        RowLayout {
            Layout.fillWidth: true
            visible: !root.localOnly && !root.draftsOpen
            PillButton {
                small: true
                objectName: "review-tab-files"
                selected: !root.ciOpen && !root.inThread
                text: I18n.t("review.files")
                onClicked: root.showSection("files")
            }
            PillButton {
                small: true
                objectName: "review-tab-threads"
                selected: !root.ciOpen && root.inThread
                visible: root.discussions.length > 0 || root.inThread
                enabled: root.discussions.length > 0
                text: I18n.t("review.discuss") + " · " + root.discussions.length
                onClicked: root.showSection("conversation")
            }
            PillButton {
                objectName: "review-tab-ci"
                small: true
                selected: root.ciOpen
                visible: root.ciOpen || root.target.canReadCi === true || !!root.ci.state
                text: root.ci.state && root.ci.state !== "unknown" ? I18n.t("ci.state." + root.ci.state) : I18n.t("inbox.ci")
                onClicked: root.showSection("ci")
            }
            Item { Layout.fillWidth: true }
            PillButton {
                small: true
                visible: !root.ciOpen && !root.inThread && root.version.page > 1
                enabled: !root.busy
                text: I18n.t("review.back")
                onClicked: root.load(root.version.page - 1)
            }
            PillButton {
                small: true
                visible: !root.ciOpen && !root.inThread && root.version.next === true
                enabled: !root.busy
                text: I18n.t("review.next")
                onClicked: root.load(root.version.page + 1)
            }
        }
        ColumnLayout {
            visible: root.draftsOpen
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Theme.spMd
            AppComboBox {
                id: draftBox
                objectName: "review-drafts-list"
                Layout.fillWidth: true
                model: root.draftRows.map(row => root.draftLabel(row) + (row.head ? " · " + row.head.slice(0, 12) : ""))
                Accessible.name: I18n.t("review.drafts")
                enabled: !root.jumpToDraft
            }
            Caption {
                visible: !!text
                text: root.localOnly || root.saved.localKey ? I18n.t("review.draftsLocal")
                      : root.loading ? I18n.t("review.loading")
                      : root.failed && root.feedback ? root.feedback
                      : !root.original ? I18n.t("review.draftDetached") : ""
            }
            QQC.ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                QQC.TextArea {
                    id: draftPreview
                    objectName: "review-draft-preview"
                    text: root.saved.body || ""
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    readOnly: true
                    selectByMouse: true
                    selectByKeyboard: true
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    onTextChanged: cursorPosition = 0
                    Keys.onPressed: event => { DesktopKeys.atEdge(draftPreview, event); }
                    QQC.ContextMenu.menu: TextEditMenu { editor: draftPreview }
                    background: Rectangle { color: Theme.panel2; radius: Theme.radiusMd }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                visible: root.canReuse
                Caption {
                    text: I18n.t("review.draftDestination").arg(root.place)
                    color: Theme.text
                }
                PillButton {
                    objectName: "review-draft-reuse"
                    text: I18n.t(draft.length ? "review.draftAppend" : "review.draftReuse")
                    onClicked: root.reuseSaved()
                }
            }
            RowLayout {
                Layout.fillWidth: true
                PillButton {
                    objectName: "review-draft-delete"
                    danger: true
                    enabled: !!root.saved.body && !root.busy
                    text: I18n.t("common.delete")
                    onClicked: {
                        const item = root.saved;
                        discardDraft.ask(() => root.discardSaved(item));
                    }
                }
                PillButton {
                    text: I18n.t("textmenu.copyAll")
                    enabled: !!root.saved.body
                    onClicked: {
                        AppController.copyToClipboard(root.saved.body);
                        AppController.showToast(I18n.t("settings.theme.copied"));
                    }
                }
                Item { Layout.fillWidth: true }
                PillButton {
                    objectName: "review-draft-open-original"
                    primary: true
                    visible: !!root.original
                    text: I18n.t("review.draftOriginal")
                    onClicked: root.openOriginal()
                }
            }
        }
        Flickable {
            id: ciScroll
            objectName: "review-ci-view"
            visible: root.ciOpen && !root.draftsOpen
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            contentWidth: width
            contentHeight: ciView.height
            QQC.ScrollBar.vertical: ThinScrollBar {}
            Loader {
                id: ciView
                active: root.ciLoaded && root.visible
                width: Math.max(0, ciScroll.width - Theme.spLg)
                sourceComponent: TaskCiPanel {
                    taskId: root.taskId
                }
            }
        }
        ColumnLayout {
            id: reviewBody
            visible: !root.ciOpen && !root.draftsOpen && !root.localOnly
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Theme.spSm
            AppComboBox {
                id: filesCombo
                Layout.fillWidth: true
                visible: !root.inThread && root.files.length > 0
                model: root.files.map(f => f.path)
                onActivated: root.chooseFile()
            }
            AppComboBox {
                visible: root.inThread && root.discussions.length > 0
                Layout.fillWidth: true
                model: root.discussions.map(t => [t.place || I18n.t("threads.general"), t.notes[0].author,
                                                 t.notes[t.notes.length - 1].body.slice(0, 80)].join(" · "))
                currentIndex: root.discussions.findIndex(t => t.id === root.threadId)
                onActivated: index => { if (index >= 0) root.chooseThread(root.discussions[index].id); }
            }
            Caption {
                visible: root.inThread && text.length > 0
                text: root.thread.resolved ? I18n.t("review.resolved") :
                      !root.thread.id ? I18n.t("review.missingThread") :
                      root.thread.count > root.conversation.length ? I18n.t("review.partial").arg(root.conversation.length).arg(root.thread.count) : ""
            }
            PillButton {
                objectName: "review-history"
                small: true
                visible: root.inThread && !!root.before
                enabled: !root.busy && !root.moved
                text: I18n.t("review.earlier")
                onClicked: AppController.fetchReviewHistory(root.taskId, root.targetKey, root.threadId, root.thread.last, root.before)
            }
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: Theme.codeBg
                radius: Theme.radiusMd
                clip: true
                Text {
                    anchors.centerIn: parent
                    visible: root.loading || (!root.inThread && !root.file.patch)
                    text: I18n.t(root.loading ? "review.loading" : "review.noDiff")
                    textFormat: Text.PlainText
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                ListView {
                    id: fileView
                    objectName: "review-diff"
                    visible: !root.inThread && !root.loading
                    anchors.fill: parent
                    anchors.margins: Theme.spXs
                    clip: true
                    model: root.rows(root.file.patch || "")
                    QQC.ScrollBar.vertical: ThinScrollBar {}
                    delegate: Rectangle {
                        id: row
                        required property var modelData
                        width: fileView.width
                        height: code.implicitHeight + 2 * Theme.sp2xs
                        color: root.line && root.selection.side === row.modelData.side && root.selection.line === row.modelData.line
                               ? Theme.segmentSelected : row.modelData.side
                               ? Theme.withAlpha(row.modelData.side === "LEFT" ? Theme.danger : Theme.accent, mark.hovered ? 0.18 : 0.08)
                               : "transparent"
                        Text {
                            id: code
                            width: parent.width - Theme.spSm
                            y: Theme.sp2xs
                            text: (row.modelData.line ? String(row.modelData.line) : " ").padStart(5, " ") + "  " + row.modelData.text
                            color: Theme.code
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsXs
                            wrapMode: Text.WrapAnywhere
                            textFormat: Text.PlainText
                        }
                        ClickArea {
                            id: mark
                            enabled: !!row.modelData.side && !root.busy
                            label: I18n.t("review.line") + " " + String(row.modelData.line)
                            onActivated: root.chooseLine(row.modelData)
                        }
                    }
                }
                ListView {
                    id: notes
                    visible: root.inThread && !root.loading
                    anchors.fill: parent
                    anchors.margins: Theme.spSm
                    clip: true
                    spacing: Theme.spMd
                    model: root.conversation
                    QQC.ScrollBar.vertical: ThinScrollBar {}
                    delegate: ColumnLayout {
                        id: note
                        required property var modelData
                        width: notes.width - Theme.spLg
                        spacing: Theme.sp2xs
                        Caption {
                            text: [note.modelData.author, note.modelData.at ? I18n.fmtDateTime(new Date(note.modelData.at), "dayMonth") : ""]
                                .filter(Boolean).join(" · ")
                        }
                        Caption { color: Theme.text; text: note.modelData.body }
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                Caption { text: root.place; color: Theme.text }
                PillButton { visible: root.line; small: true; text: I18n.t("review.decision"); onClicked: root.chooseFile() }
            }
            QQC.ScrollView {
                Layout.fillWidth: true
                Layout.preferredHeight: Theme.px(94)
                visible: !root.inThread || root.thread.reply === true || root.general || draft.text.length > 0
                clip: true
                QQC.TextArea {
                    id: draft
                    objectName: "review-draft"
                    enabled: !!root.head && !root.busy && !root.localOnly
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    placeholderText: I18n.t("review.draft")
                    placeholderTextColor: Theme.textDim
                    selectByMouse: true
                    QQC.ContextMenu.menu: TextEditMenu { editor: draft }
                    Keys.onPressed: event => {
                        if (!draft.inputMethodComposing && (event.modifiers & Qt.ControlModifier)
                            && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                            event.accepted = true;
                            if (event.isAutoRepeat || !root.canSend || !draft.text.trim() || !root.target.canComment) return;
                            if (root.line) root.ask("line");
                            else if (root.inThread && root.thread.reply === true) root.ask("reply");
                            else if (!root.inThread || root.general) root.ask("comment");
                            return;
                        }
                        DesktopKeys.atEdge(draft, event);
                    }
                    background: Rectangle {
                        color: Theme.panel2
                        border.color: draft.activeFocus ? Theme.focusRing : Theme.border
                        radius: Theme.radiusMd
                    }
                    onTextChanged: root.storeDraft()
                }
            }
            Caption {
                visible: text.length > 0
                color: root.failed || root.moved || root.oldDraft || root.uncertain ? Theme.warning : Theme.textMuted
                text: root.moved ? I18n.t("review.changed")
                      : root.uncertain && root.failed && root.feedback ? root.feedback
                      : root.needsCheck ? I18n.t("review.replyUnknown")
                      : root.oldDraft ? I18n.t("review.oldDraft").arg(root.draftHead.slice(0,12))
                      : root.uncertain ? I18n.t("review.replyMissing")
                      : root.feedback || (!root.target.canReview && !root.target.canComment ? I18n.t("review.readOnly") : "")
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                PillButton {
                    objectName: "review-reply-check"
                    visible: root.needsCheck
                    enabled: !root.busy && !root.moved && !!root.head && root.target.connected === true && root.target.key === root.targetKey
                    text: I18n.t("review.replyCheck")
                    primary: true
                    onClicked: AppController.publishReview(root.taskId, root.targetKey,
                        {action:"checkReply", head:root.head, thread:root.threadId, receipt:root.pendingReply.id})
                }
                PillButton {
                    visible: root.oldDraft && !root.needsCheck && !root.moved && !!root.head
                    text: I18n.t("review.keepDraft")
                    onClicked: { root.draftHead = root.head; root.storeDraft(); }
                }
                PillButton {
                    visible: root.inThread && !root.needsCheck && root.target.canReview === true && root.thread.resolve === true
                    enabled: root.canSend
                    text: I18n.t("review.resolve")
                    onClicked: root.ask("resolve")
                }
                PillButton {
                    visible: !root.needsCheck && root.target.canComment === true && (root.line || (root.inThread && root.thread.reply === true))
                    enabled: root.canSend && !!draft.text.trim()
                    text: I18n.t(root.line ? "review.line" : root.uncertain ? "review.replyRetry" : "review.reply")
                    actionHint: text + (Qt.platform.os === "osx" ? "  ⌘↵" : "  Ctrl+Enter")
                    primary: true
                    onClicked: root.ask(root.line ? "line" : "reply")
                }
                PillButton {
                    visible: (!root.inThread || root.general) && !root.line && root.target.canComment === true
                    enabled: root.canSend && !!draft.text.trim()
                    text: I18n.t("review.comment")
                    actionHint: text + (Qt.platform.os === "osx" ? "  ⌘↵" : "  Ctrl+Enter")
                    onClicked: root.ask("comment")
                }
                PillButton {
                    visible: !root.inThread && !root.line && root.target.canReview === true && root.target.provider === "github"
                    enabled: root.canSend && !!draft.text.trim()
                    text: I18n.t("review.requestChanges")
                    onClicked: root.ask("requestChanges")
                }
                PillButton {
                    visible: !root.inThread && !root.line && root.target.canReview === true
                    enabled: root.canSend && (root.target.provider === "github" || !draft.text.trim())
                    text: I18n.t("review.approve")
                    primary: true
                    onClicked: root.ask("approve")
                }
            }
        }
    }
}
