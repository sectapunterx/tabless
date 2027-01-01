pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp
import "DesktopKeys.js" as DesktopKeys
import "ReviewDiff.js" as Diff
import "ReviewAddress.js" as Address

// One versioned view over a review. All state which can route a server
// action is captured when the confirmation opens and rechecked in C++.
QQC.Popup {
    id: root
    objectName: "review-dialog"
    modal: true
    focus: true
    anchors.centerIn: QQC.Overlay.overlay
    QQC.Overlay.modal: ModalScrim {}
    // A pipeline summary or empty conversation needs a small window. Keep
    // the same tabs and keyboard path while fitting the content we have.
    readonly property bool summary: root.ciOpen && !root.draftsOpen
    readonly property bool brief: !root.draftsOpen && !root.ciOpen && !root.editing
            && (root.inThread ? !root.discussions.length && root.target.threadCount === 0
                              : !root.loading && (!!root.head || root.failed) && !root.files.length)
    readonly property real chromeHeight: root.topPadding + root.bottomPadding
            + titleBar.implicitHeight + reviewTabs.implicitHeight + 2 * Theme.spSm
            + (reviewDetails.visible ? reviewDetails.implicitHeight + Theme.spSm : 0)
            + (writeAccess.visible ? writeAccess.implicitHeight + Theme.spSm : 0)
    // Fit a short conversation to what can actually be read. A long feed
    // stays the same size while Qt recycles and measures its delegates.
    readonly property bool shortFeed: root.inThread && !root.splitDiscussion && !root.draftsOpen && !root.ciOpen
                                      && notes.count > 0 && notes.count <= 3
    // Wide or long reviews can use the monitor, without making a tiny patch
    // or a short discussion open over a sheet of empty space.
    readonly property bool singleFile: root.files.length === 1 && !root.morePages && !root.version.limited
    readonly property bool longReview: root.files.length > 10 || root.morePages
        || root.files.some(f => (f.patch || "").length > 1160 || (f.patch || "").split("\n", 26).length > 25)
    readonly property real maxPatchHeight: Math.min(Theme.px(1120), Math.max(Theme.px(790),
        (QQC.Overlay.overlay ? QQC.Overlay.overlay.height : 0) * 0.94))
    readonly property real patchHeight: root.splitDiscussion && !root.longReview
            ? Math.min(root.maxPatchHeight, root.chromeHeight + Math.max(Theme.px(440),
                    Math.min(Theme.px(320), fileView.doc.length * fileView.pitch)
                        + Math.max(Theme.px(180), notes.contentHeight) + Theme.px(root.editing ? 250 : 100)))
            : (root.inThread && !root.splitDiscussion) || root.ciOpen || root.draftsOpen ? Theme.px(790)
            : root.longReview || root.editing || (root.loading && !root.extending) ? root.maxPatchHeight
            : root.singleFile ? Math.min(Theme.px(790), root.chromeHeight + reviewBody.implicitHeight
                + Math.max(Theme.px(82), fileView.naturalHeight - fileView.implicitHeight + Theme.spLg))
            : Math.min(Theme.px(790), root.chromeHeight + reviewBody.implicitHeight
                       + Math.max(Theme.px(204), root.files.length * Theme.px(47) + Theme.px(36), fileView.naturalHeight))
    readonly property real patchWidth: !root.longReview ? Theme.px(root.singleFile ? 865 : 1040) : Math.min(Theme.px(1610),
        Math.max(Theme.px(1040), (QQC.Overlay.overlay ? QQC.Overlay.overlay.width : 0) * 0.92))
    property bool expanded: false
    readonly property bool canMaximize: !root.summary && !root.brief && !root.draftsOpen && !root.localOnly
    width: Theme.popupWidth(root.expanded && root.canMaximize && QQC.Overlay.overlay ? QQC.Overlay.overlay.width
                            : root.summary ? Theme.px(570) : root.draftsOpen ? Theme.px(844)
                            : root.brief ? Theme.px(660) : root.splitDiscussion ? root.patchWidth
                            : root.inThread ? Theme.px(828) : root.patchWidth,
                            QQC.Overlay.overlay)
    height: Theme.popupHeight(root.expanded && root.canMaximize && QQC.Overlay.overlay ? QQC.Overlay.overlay.height
                                : root.summary ? root.chromeHeight + Math.max(Theme.px(86), ciView.implicitHeight)
                                : root.draftsOpen ? Math.min(Theme.px(710), root.chromeHeight + draftBox.naturalHeight)
                                : root.brief ? Math.max(Theme.px(208), root.chromeHeight + reviewBody.implicitHeight)
                                : root.shortFeed ? Math.min(Theme.px(790), root.chromeHeight + reviewBody.implicitHeight
                                                           + Math.max(Theme.px(116), notes.contentHeight + Theme.spXs))
                                : root.patchHeight, QQC.Overlay.overlay)
    padding: Theme.inset
    closePolicy: draftsOpen && !localOnly ? QQC.Popup.NoAutoClose
               : root.editing || root.busy ? QQC.Popup.CloseOnEscape
               : QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutside
    background: ModalSurface {}
    PopupArrival { popup: root }

    property string taskId: ""
    property string targetKey: ""
    property string openedAddress: ""
    property bool hadWriteAccess: false
    property bool detailsOpen: false
    property bool composing: false
    property bool composerFocus: false
    property var resumeLine: ({})
    property string reloadFile: ""
    property bool pickingFile: false
    property bool resumingFile: false
    onCompactChanged: if (!compact) pickingFile = false
    readonly property bool compact: width < Theme.px(745)
    readonly property bool editing: !root.comparing && (root.composing || root.line || root.uncertain || (root.inThread && !!draft.text))
    readonly property bool canDecide: !root.inThread && !root.line && root.target.canReview === true
    readonly property bool decisionText: root.canDecide && root.target.provider === "github"
    readonly property bool generalDraft: !root.inThread && !root.line && !!draft.text.trim()
    readonly property bool readOnly: !target.canReview && !target.canComment
    readonly property bool canConfigure: root.target.writeAvailable === true && (!root.target.canComment || !root.target.canReview)
    readonly property bool postingOff: !target.canComment && !(root.editing && root.decisionText)
    readonly property bool decisionsOff: !target.canReview && !root.editing && !root.draftsOpen
    readonly property string trackerName: String((AppController.providerBadges[root.target.provider] || {}).name || root.target.provider || "")
    readonly property var offlineAccount: root.visible && !root.target.writeAvailable && !root.target.canReadCi
        ? IntegrationActivity.reviewAccount(root.taskId, root.target.provider || "") : ({})
    readonly property var postingPause: root.visible && !root.target.writeAvailable && !root.offlineAccount.missing
        ? IntegrationActivity.postingPause(AppController, root.target.provider || "", true) : null
    readonly property string readReason: {
        if (!root.trackerName) return I18n.t("review.draftsLocal");
        if (root.moved) return I18n.t("review.changed");
        if (root.offlineAccount.missing) return I18n.t(root.offlineAccount.noSource ? "review.noSource" : "review.localCopy").arg(root.trackerName);
        if (root.localOnly && root.target.connected && !root.target.open) return I18n.t("local.draft.closedReview");
        if (root.postingPause) return IntegrationActivity.postingPauseText(root.postingPause, root.trackerName);
        if (!root.target.writeAvailable) {
            const row = IntegrationActivity.sourceRow(AppController, root.target.provider, root.offlineAccount);
            return row ? IntegrationActivity.connectionReason(row, root.trackerName) + " " + I18n.t("local.draft.stays")
                       : I18n.t("review.localCopy").arg(root.trackerName);
        }
        if (root.editing || root.draftsOpen) return I18n.t("review.localOnly");
        if (root.readOnly) return I18n.t("review.readOnly");
        return I18n.t(root.postingOff ? "review.commentsOff" : "review.decisionsOff");
    }
    readonly property var waits: root.visible && root.taskId && AppController.mrThreadsRevision >= 0
        ? AppController.mrThreadsOf(root.taskId) : []
    readonly property string source: WorkContext.reviewKey(root.target)
    // A confirmation must identify both the repository and the instance.
    // The full path remains available from the header and in Details.
    readonly property string sendTo: [
        target.provider === "github" ? "GitHub" : target.provider === "gitlab" ? "GitLab" : target.provider,
        root.source, target.account, target.site
    ].filter(Boolean).join(" · ")
    readonly property string revision: [target.branch, version.target || target.targetBranch].filter(Boolean).join(" → ")
    readonly property string identity: [target.profileName, target.account, root.offlineAccount.noSource ? "" : target.url, root.head || target.head]
        .filter(Boolean).join(" · ")
    property string section: "files"
    property bool ciOpen: false
    property bool ciLoaded: false
    property string threadId: ""
    property var version: ({})
    property var selection: ({})
    property var pending: ({})
    property var pendingReply: ({})
    property var pendingLine: ({})
    readonly property bool lineUnconfirmed: root.line && !!root.pendingLine.id
    readonly property bool uncertain: root.inThread && !!root.pendingReply.id
    readonly property bool needsCheck: root.uncertain && (!root.thread.last || root.pendingReply.checkedLast !== root.thread.last
        || root.pendingReply.checkedHead !== root.head || root.pendingReply.checkedTarget !== root.targetKey)
    property string feedback: ""
    property bool failed: false
    property bool loading: false
    property int fileSerial: 0
    property var pendingFile: null
    readonly property bool canExpand: !root.comparing && root.target.provider === "gitlab" && root.target.connected === true
        && root.target.open === true && !root.moved && !root.file.patch && root.file.reason === "collapsed"
        && !!root.head && !!root.version.base && !!root.version.start && !!root.version.target && !!root.file.oldPath
    function requestPatch() {
        if (!root.canExpand || root.busy || root.inThread || root.ciOpen || root.draftsOpen ||
                root.target.key !== root.targetKey || root.fileIndex < 0 || !root.head) return;
        const request = {requestId:String(Date.now()) + "-" + String(++root.fileSerial),
                         head:root.head, base:root.version.base, start:root.version.start, target:root.version.target,
                         path:root.file.path, oldPath:root.file.oldPath, reason:"collapsed", patch:""};
        root.pendingFile = request;
        root.feedback = "";
        root.failed = false;
        AppController.fetchReviewPage(root.taskId, root.targetKey, root.filePage, request);
    }
    function acceptPatch(requestId, data, error) {
        const request = root.pendingFile;
        if (!request || requestId !== request.requestId) return;
        root.pendingFile = null;
        if (!root.visible || root.target.key !== root.targetKey || root.file.path !== request.path ||
            root.file.oldPath !== request.oldPath) return;
        const stillCurrent = root.canExpand && data.patch && data.path === request.path && data.oldPath === request.oldPath &&
            ["head", "base", "start", "target"].every(k => data[k] === request[k] && root.version[k] === request[k]);
        if (error || !stillCurrent) {
            root.feedback = error || I18n.t("review.changed");
            root.failed = true;
            return;
        }
        // Replace only the explicitly requested file. The other server
        // response must not change the page order, thread target or draft.
        const items = root.files.slice();
        items[root.fileIndex] = Object.assign({}, root.file, {patch:data.patch, reason:"", partial:false});
        root.version = Object.assign({}, root.version, {files:items, partial:Diff.isPartial(root.version, items)});
        root.restoreReading();
        if (!root.inThread && !root.ciOpen && !root.editing) Qt.callLater(fileView.focusCode);
    }
    property bool restoring: false
    property string draftHead: ""
    property bool localOnly: false
    property bool draftsOpen: false
    property var draftRows: []
    property string jumpToDraft: ""
    readonly property var saved: root.draftRows[draftBox.currentIndex] || ({})
    readonly property var target: root.visible && root.taskId && AppController.mrRevision >= 0 && AppController.mrThreadsRevision >= 0
        && AppController.pausedFeatures.length >= 0
        ? AppController.reviewTarget(root.taskId) : ({})
    readonly property bool busy: versions.waiting || root.loading || !!root.pendingFile || root.target.reviewBusy === true
    readonly property string head: String(root.version.head || "")
    readonly property bool moved: !!root.head && (root.target.head !== root.head || !!root.target.moved)
    readonly property bool oldDraft: draft.text.length > 0 && root.head !== root.draftHead
    readonly property var discussions: root.visible && AppController.mrThreadsRevision >= 0
        ? AppController.reviewConversations(root.taskId) : []
    readonly property var thread: root.discussions.find(t => t.id === root.threadId) || ({})
    property var earlier: ({})
    readonly property bool general: root.inThread && root.target.provider === "github" && root.threadId === "conversation"
    readonly property var files: root.version.files || []
    property int fileIndex: -1
    readonly property var file: root.files[root.fileIndex] || ({})
    readonly property bool line: !!root.selection.side
    // Show cached threads immediately. Fetch the current page only when
    // the provider did not return the code with the discussion.
    readonly property bool needsContext: root.discussions.some(t => !!t.path && t.line > 0 && !t.hunk && !t.outdated)
    property int anchoredRow: -1
    // Only the active file and a few recent contexts need a parsed index.
    // Paging through many files must not retain a second copy of every diff.
    readonly property int fileCacheLimit: 10
    property var parsedFiles: new Map()
    onVersionChanged: {
        root.parsedFiles = new Map();
        root.anchoredRow = -1;
    }
    readonly property var emptyPatch: ReviewIndex.parse("")
    function fileRows(index) {
        // Resetting the cache in onVersionChanged wakes the current file
        // binding before the derived files property has necessarily updated.
        // Read the new snapshot here so an old file cannot repopulate it.
        const f = root.version.files?.[index];
        if (!f || !f.patch) return root.emptyPatch;
        const old = root.parsedFiles.get(index);
        if (old && old.patch === f.patch) return old.lines;
        const lines = ReviewIndex.parse(f.patch);
        if (root.parsedFiles.size >= root.fileCacheLimit && !old) {
            for (const key of root.parsedFiles.keys()) {
                if (key === root.fileIndex) continue;
                root.parsedFiles.delete(key);
                break;
            }
        }
        root.parsedFiles.set(index, {patch:f.patch, lines:lines});
        return lines;
    }
    function threadContext(thread, expanded) {
        const at = Diff.context(thread, root.target.provider, root.head, root.moved, root.files,
                                index => root.fileRows(index), hunk => ReviewIndex.parse(hunk), !!expanded);
        at.canLoad = root.morePages && at.absent;
        return at;
    }
    readonly property bool inThread: root.section === "conversation"
    readonly property var ci: root.visible && root.taskId && AppController.mrRevision >= 0
        ? AppController.ciOf(root.taskId) : ({})
    readonly property bool canSend: !root.comparing && !root.ciOpen && !root.draftsOpen && !root.localOnly && !!root.head && !root.busy
                                    && !root.moved && !root.oldDraft && !root.needsCheck && !root.lineUnconfirmed && root.target.key === root.targetKey
    function lineAddress(item) {
        const path = item.side === "LEFT" && item.oldPath ? item.oldPath : item.path;
        return path + ":" + (item.startLine ? item.startLine + "–" : "") + item.line;
    }
    readonly property string place: root.line ? root.lineAddress(root.selection) :
                                    root.inThread ? String(root.thread.place || I18n.t("threads.general")) : I18n.t("review.decision")

    // A permission change may rebuild the provider. Resume only the same
    // account, profile and review, obtaining a fresh key for all operations.
    property var returning: null
    property string originTask: ""
    property string _origin: ""
    property var _workRef: null
    property var _resumeDraft: null
    property bool _parkedDraft: false
    property string _readDiscussion: ""
    // ReviewReading owns file/page/row. Keep only the route and the caret
    // here, so a branch switch and a restart use the same validated path.
    function keepWork() {
        rememberWork.stop();
        if (!root._workRef || root._parkedDraft || !root.visible || root.comparing || root.localOnly || root.moved
                || !root.openedAddress || root.target.key !== root.targetKey || root.target.returnAddress !== root.openedAddress) return;
        const selected = root.draftsOpen ? root.saved : null;
        const hasDraft = !root.ciOpen && (selected ? !!selected.body && !selected.localKey : !!draft.text.trim() && (root.line || root.editing));
        if (root.busy && !hasDraft && !root.ciOpen) return;
        const pos = {
            section:root.ciOpen ? "ci" : root.draftsOpen ? "drafts" : root.inThread ? "discussion" : "files",
            review:WorkContext.hash(root.openedAddress), head:WorkContext.hash(root.head || root.target.head), origin:root._origin,
            discussion:WorkContext.hash(selected ? selected.thread : root.threadId || root.lineDiscussion || (root.inThread ? root._readDiscussion : "")),
            inThread:root.inThread, fromCode:root.backToCode, composing:root.composing, draft:hasDraft
        };
        if (root.backToCode && root.file.path) {
            pos.file = WorkContext.hash(root.file.path);
            pos.base = WorkContext.hash(JSON.stringify([root.version.base, root.version.start, root.version.target]));
            pos.page = root.filePage;
            pos.y = fileView.offset;
        }
        if (hasDraft && !selected) Object.assign(pos, WorkContext.caret(draft));
        if (root.ciOpen && ciView.panel) Object.assign(pos, ciView.panel.readingPlace());
        WorkContext.history.remember(root._workRef, pos);
    }
    Timer { id: rememberWork; interval: 550; onTriggered: { root.saveReading(); root.keepWork(); } }
    function saveLocation() {
        if (!root.visible || !root._workRef) return;
        root.finishInput();
        root.saveReading();
        root.keepWork();
    }
    Connections {
        target: Qt.application
        function onAboutToQuit() { root.saveLocation(); }
    }
    function continueWork(point) {
        if (!WorkContext.current(point)) return;
        const id = point.ref.id, mark = point.ref.position || {};
        const target = AppController.reviewTarget(id);
        const drafts = target.draftCount ? AppController.reviewDraftsForTarget(id, target.key) : [];
        const saved = drafts.find(row => !row.localKey && WorkContext.hash(row.thread) === point.discussion);
        const wantsReply = point.action === "reply";
        const thread = point.action === "discussion" || (wantsReply && saved && !saved.path && saved.thread)
            ? AppController.reviewConversations(id).find(row => WorkContext.hash(row.id) === point.discussion) : null;
        const unsafe = wantsReply && (!saved || saved.uncertain || target.moved || saved.head !== target.head
            || (saved.thread && !saved.path && !thread));
        if (wantsReply && !saved && !drafts.length) { AppController.showToast(I18n.t("work.changed")); return; }
        if (point.action === "drafts" || unsafe) {
            root.start(id, "", false, false);
            if (root.visible) root.showDrafts(saved ? saved.thread : "");
            return;
        }
        if (point.action === "ci") {
            root.start(id, "", true, false);
            if (ciView.panel) ciView.panel.restoreReading(mark);
            return;
        }
        if (point.action === "discussion" && !thread) {
            root.start(id, "", false, true);
            if (point.discussion) root.feedback = I18n.t("review.missingThread");
            return;
        }
        if (thread && mark.fromCode && mark.file && mark.head && mark.head === WorkContext.hash(target.head)) {
            root.start(id, "", false, false);
            if (!root.visible) return;
            root.returning = { head:target.head, address:target.returnAddress, file:mark.file, base:mark.base, page:mark.page,
                               lineDiscussion:thread.id, composing:wantsReply, offset:mark.y || 0 };
            if (wantsReply) root._resumeDraft = { thread:saved.thread, head:saved.head, position:mark };
            return;
        }
        root.start(id, thread ? thread.id : "", false, !!thread);
        if (!root.visible) return;
        if (wantsReply) {
            root._resumeDraft = { thread:saved.thread, head:saved.head, position:mark };
            if (saved.path) {
                root.showDrafts(saved.thread);
                root.jumpToDraft = saved.thread;
            } else root.editHere();
        }
    }
    function restoreDraftCaret() {
        const saved = root._resumeDraft;
        if (!saved || !root.visible || root.busy || root.draftsOpen || root.returning || root.afterPage || !root.head) return;
        root._resumeDraft = null;
        if (saved.thread !== root.threadId || saved.head !== root.head || root.moved || root.oldDraft) {
            root.showDrafts(saved.thread);
            root.feedback = I18n.t("work.moved");
            return;
        }
        if (draft.enabled && draft.visible && draft.text.length) {
            if (!WorkContext.restoreCaret(draft, saved.position)) draft.cursorPosition = draft.length;
            draft.forceActiveFocus(Qt.TabFocusReason);
        }
    }
    readonly property var hostWindow: root.contentItem.Window.window
    function openAccess() {
        if (root.comparing || root.moved || root.localOnly || root.ciOpen || draftBox.blocked) return;
        root.finishInput();
        const window = root.hostWindow;
        if (!window || !window.configureReviewAccess || (!root.canConfigure && !root.postingPause) || root.busy || root.target.key !== root.targetKey) return;
        window.configureReviewAccess(root, {
            taskId:root.taskId, address:root.target.returnAddress, provider:root.target.provider,
            permission:root.postingPause ? "" : root.postingOff ? "comments" : "reviews",
            drafts:root.draftsOpen, savedThread:root.draftsOpen ? draftBox.saved.thread : "",
            inThread:root.inThread, thread:root.inThread ? root.threadId || root.lineDiscussion : "",
            lineDiscussion:root.lineDiscussion,
            head:root.head, page:root.filePage || 1, path:root.file.path || "",
            selected:root.line ? root.threadId : "", composing:root.composing, offset:fileView.offset
        });
    }
    function resumeReview(point) {
        const live = AppController.reviewTarget(point.taskId);
        if (!point.address || live.returnAddress !== point.address || !live.connected || !live.open) return;
        const fromCode = !!point.lineDiscussion && point.inThread && point.head === live.head;
        root.start(point.taskId, fromCode ? "" : point.thread || "", !!point.ci, !!point.inThread && !fromCode);
        if (point.ci || !root.visible) return;
        if (point.drafts) { root.showDrafts(point.savedThread || ""); return; }
        if (point.inThread && !fromCode) {
            if (point.composing && root.thread.reply === true) root.editHere();
            return;
        }
        root.returning = point;
    }
    function restoreFile(point) {
        if (point.head !== root.head || point.address !== root.target.returnAddress || root.inThread || root.ciOpen) return;
        if (point.page > 1 && root.version.page === 1) {
            root.returning = point;
            root.load(point.page);
            return;
        }
        const index = root.files.findIndex(f => point.file ? WorkContext.hash(f.path) === point.file : f.path === point.path);
        if (index < 0 || (point.base && point.base !== WorkContext.hash(JSON.stringify([root.version.base, root.version.start, root.version.target])))) {
            if (point.lineDiscussion) {
                root.showSection("conversation");
                if (root.discussions.some(t => t.id === point.lineDiscussion)) root.chooseThread(point.lineDiscussion);
                root.feedback = I18n.t("review.missingSource");
            }
            return;
        }
        root.fileIndex = index;
        root.chooseFile();
        if (point.lineDiscussion) {
            const topic = root.discussions.find(t => t.id === point.lineDiscussion);
            if (!topic) { root.feedback = I18n.t("review.missingThread"); return; }
            root.openLineNote(topic);
            if (!root.backToCode) root.chooseThread(topic.id);
            if (point.composing && root.thread.reply === true) root.editHere();
            Qt.callLater(() => { if (root.backToCode) fileView.scrollTo(point.offset); });
            return;
        }
        if (point.selected) {
            const saved = AppController.reviewDraftsForTarget(root.taskId, root.targetKey)
                .find(item => !item.localKey && item.thread === point.selected && item.head === root.head);
            const dest = saved ? root.destination(saved) : null;
            if (dest && dest.kind === "line" && dest.file === index) {
                root.chooseLine(dest.row);
                Qt.callLater(() => fileView.center(dest.index));
                return;
            }
        }
        if (point.composing) root.editHere();
        Qt.callLater(() => fileView.scrollTo(point.offset));
    }
    function start(id, addressedThread, showCi, showThreads) {
        rememberWork.stop();
        root._parkedDraft = false;
        root._readDiscussion = "";
        root._resumeDraft = null;
        root._workRef = null;
        root.expanded = false;
        fileList.folded = new Set();
        versions.clear();
        root.liveReview = null;
        root.sentDecision = "";
        root.sentEditor = null;
        root.returning = null;
        const target = AppController.reviewTarget(id);
        const local = !target.connected || !target.open;
        if (local && !target.draftCount) return;
        root.anchoredRow = -1;
        root.localOnly = local;
        root.taskId = id;
        root._workRef = WorkContext.history.identify("review", id);
        root._origin = root.originTask ? WorkContext.history.identify("task", root.originTask).address || "" : "";
        root.openedAddress = String(target.returnAddress || "");
        root.hadWriteAccess = !!target.canComment || !!target.canReview;
        root.targetKey = target.key;
        root.detailsOpen = false;
        root.composing = false;
        root.composerFocus = false;
        root.resumeLine = {};
        root.reloadFile = "";
        root.pickingFile = false;
        root.fileIndex = -1;
        reading.leave();
        root.backToThread = "";
        root.lineDiscussion = "";
        fileQuery.clear();
        notes.reset();
        root.earlier = {};
        root.version = ({});
        root.threadId = "";
        root.pendingReply = {};
        root.pendingLine = {};
        root.selection = ({});
        root.restoring = true;
        draft.clear();
        root.restoring = false;
        root.section = addressedThread || showThreads ? "conversation" : "files";
        root.ciOpen = !local && !!showCi;
        root.ciLoaded = root.ciOpen;
        root.feedback = "";
        root.failed = false;
        root.open();
        if (local) root.showDrafts("");
        else if (!root.ciOpen) {
            if (root.inThread) root.chooseThread(addressedThread || "");
            if (!root.inThread || root.needsContext || target.threadCount < 0 ||
                    target.canReview || target.canComment || target.draftCount)
                root.load(1);
        }
    }
    // A CI detour keeps the selected line, scroll position and draft.
    // Opening straight into CI does not fetch files until requested.
    // Following an in-code thread is a detour, independent of the tabs.
    // Back returns to its origin once. A deliberate tab change ends it.
    property string backToThread: ""
    property string lineDiscussion: ""
    readonly property bool backToCode: root.inThread && !!root.lineDiscussion
    readonly property var pinnedThread: root.backToCode
            ? root.discussions.find(t => t.id === root.lineDiscussion) || null : null
    readonly property var pinnedPosition: root.pinnedThread && !root.moved
            ? root.threadContext(root.pinnedThread, false) : ({file:-1, at:-1})
    // The same feed and editor serve both the Discussions tab and a
    // single gutter thread. Keep code visible where it remains readable.
    readonly property bool splitDiscussion: root.backToCode && !root.ciOpen && !root.draftsOpen
            && root.pinnedPosition.file === root.fileIndex && root.pinnedPosition.at >= 0
            && !root.pinnedPosition.previous && !!QQC.Overlay.overlay
            && QQC.Overlay.overlay.width >= Theme.px(795)
            && QQC.Overlay.overlay.height >= Theme.px(480)
    function openLineNote(thread) {
        if (!thread || !thread.id || root.draftsOpen || root.ciOpen || root.comparing || root.moved) return;
        const at = root.threadContext(thread);
        if (at.at < 0 || at.file !== root.fileIndex || at.previous) return;
        if (root.line) root.resumeLine = Object.assign({head:root.head}, root.selection);
        root.backToThread = "";
        root.lineDiscussion = thread.id;
        root.chooseThread(thread.id);
        Qt.callLater(notes.focusAtSelection);
        if (root.splitDiscussion) Qt.callLater(fileView.revealDiscussion);
    }
    function backToOrigin() {
        if (root.backToCode && root.inThread) {
            const doc = fileView.doc;
            const place = root.splitDiscussion ? fileView.place() : null;
            root.showSection("files");
            fileView.focusCode();
            if (place) Qt.callLater(() => {
                if (root.visible && fileView.visible && doc === fileView.doc && !root.inThread) fileView.restoreScroll(place);
            });
            return true;
        }
        if (root.backToThread && !root.inThread) {
            const previous = root.backToThread;
            root.backToThread = "";
            root.chooseThread(previous);
            Qt.callLater(notes.focusAtSelection);
            return true;
        }
        return false;
    }
    function focusFiles() {
        if (root.backToCode) root.backToOrigin();
        if (root.singleFile) { fileView.focusCode(); return; }
        fileView.leaveSearch();
        root.pickingFile = root.compact;
        fileQuery.forceActiveFocus(Qt.ShortcutFocusReason);
        fileQuery.selectAll();
    }
    function finishPicking() {
        root.pickingFile = false;
        fileView.focusCode();
    }
    ReviewReading { id: reading; objectName: "review-reading" }
    // The form, draft address and scroll anchor belong to the live review.
    // A historical diff can be read, searched and marked but cannot host a
    // comment against today's line numbers.
    property var liveReview: null
    readonly property bool comparing: !!root.liveReview
    function openReading(version) {
        const address = root.target.returnAddress;
        const identity = [address, version.head, version.base, version.start, version.target];
        if (version.readOnly) identity.push(version.mode, version.from, version.to);
        reading.openRevision(address ? JSON.stringify(identity) : "", AppController.storageState === "ok");
    }
    function showComparison(data, extend) {
        if (!root.visible || root.moved || root.inThread || root.draftsOpen || root.ciOpen ||
                root.targetKey !== root.target.key || !data.readOnly) return;
        const next = extend ? Diff.extendPage(root.version, data) : data;
        if (!next) {
            root.feedback = I18n.t("review.changed");
            root.failed = true;
            return;
        }
        root.finishInput();
        root.saveReading(true);
        if (!root.comparing) {
            root.liveReview = {version:root.version, index:root.fileIndex, query:fileQuery.text,
                row:root.anchoredRow, place:fileView.place(), composer:root.composerFocus};
        }
        root.composerFocus = false;
        root.pickingFile = false;
        root.feedback = "";
        root.failed = false;
        const path = root.file.path;
        if (!extend) fileQuery.clear();
        root.version = next;
        root.openReading(next);
        const match = root.files.findIndex(f => f.path === path);
        root.fileIndex = match >= 0 ? match : root.files.length ? 0 : -1;
        fileView.reset();
        root.restoreReading();
        Qt.callLater(fileList.revealSelection);
        Qt.callLater(fileView.focusCode);
    }
    function leaveComparison(focus) {
        const live = root.liveReview;
        if (!live) return;
        root.saveReading();
        versions.cancel();
        versions.displayed = null;
        root.pickingFile = false;
        root.feedback = "";
        root.failed = false;
        root.version = live.version;
        root.openReading(root.version);
        root.fileIndex = live.index;
        fileQuery.text = live.query;
        fileView.reset();
        root.anchoredRow = live.row;
        root.liveReview = null;
        root.composerFocus = live.composer;
        if (live.place) fileView.restorePlace(live.place);
        Qt.callLater(fileList.revealSelection);
        if (focus) {
            if (live.composer) Qt.callLater(root.focusComposer);
            else Qt.callLater(fileView.focusCode);
        }
    }
    readonly property string comparisonDetails: {
        if (!root.comparing) return "";
        const v = root.version;
        const message = v.diverged ? I18n.t("review.rangeDiverged")
            : v.limited || v.timeout || (v.partial && !root.morePages) ? I18n.t("review.rangePartial") : "";
        const description = v.mode === "commit" ? versions.displayed?.to?.title
            : v.mode === "since" ? I18n.t("review.sinceLast") : I18n.t("review.compareVersions");
        return [description, message].filter(Boolean).join(" · ");
    }
    property string sentDecision: ""
    property var sentEditor: null
    function saveReading(fromHistory) {
        if (!root.file.path || !root.head || root.moved || (root.inThread && !root.splitDiscussion) || root.ciOpen ||
            root.draftsOpen || root.pickingFile || !fileView.ready || (root.busy && !fromHistory)) return;
        const place = fileView.place();
        if (place) reading.remember(root.file.path, root.filePage, place);
    }
    function restoreReading() {
        const pos = root.file.path ? reading.place(root.file.path) : {};
        fileView.restorePlace(pos.row === undefined ? null : pos);
    }
    function markFile(path) {
        if (path && !root.moved && !root.busy) reading.toggle(path);
    }
    readonly property bool viewed: reading.revision >= 0 && !!root.file.path && reading.viewed(root.file.path)
    readonly property int viewedCount: reading.revision < 0 ? 0 : root.files.filter(f => reading.viewed(f.path)).length
    readonly property var fileDiscussions: root.comparing ? new Map()
            : Diff.discussionsInFiles(root.discussions, root.target.provider, root.head, root.moved, root.files)
    readonly property var notesByLine: {
        const index = root.fileIndex;
        const result = {};
        if ((root.inThread && !root.splitDiscussion) || root.ciOpen || !root.fileDiscussions.has(index)) return result;
        const lines = root.fileRows(index);
        for (const discussion of root.fileDiscussions.get(index)) {
            const at = lines.anchor(discussion.side, discussion.line);
            if (at < 0) continue;
            if (!result[at]) result[at] = [];
            result[at].push(discussion);
        }
        return result;
    }
    function nextDiscussion() {
        if (root.busy || root.moved || root.editing || !reviewLayout.inFiles || !root.fileDiscussions.size) return;
        // Walk in tree order, including folded directories. Filtering is
        // respected. Only the next target may need a new patch parsed.
        const items = [];
        const order = fileList.tree.all;
        const here = order.indexOf(root.fileIndex);
        let nearest = -1;
        for (let i = 0; i < order.length; ++i) {
            const file = order[i];
            if (i >= here && nearest < 0 && root.fileDiscussions.has(file)) nearest = items.length;
            for (const note of root.fileDiscussions.get(file) || []) items.push({file:file, note:note});
        }
        if (!items.length) return;
        const previous = items.findIndex(row => row.note.id === root.lineDiscussion);
        const at = previous >= 0 ? (previous + 1) % items.length : Math.max(0, nearest);
        const item = items[at];
        const pin = root.threadContext(item.note);
        if (pin.file !== item.file || pin.at < 0 || pin.previous) {
            // A collapsed or partial patch may lack the line. Show the real
            // conversation (including its original excerpt, when provided).
            root.showSection("conversation");
            root.chooseThread(item.note.id);
            Qt.callLater(notes.focusAtSelection);
            return;
        }
        fileList.expandFile(item.file);
        if (item.file !== root.fileIndex) {
            root.saveReading();
            root.fileIndex = item.file;
            root.chooseFile();
        }
        fileList.revealSelection();
        root.openLineNote(item.note);
    }
    function showSection(name) {
        root._resumeDraft = null;
        root._parkedDraft = false;
        versions.cancel();
        root.leaveComparison(false);
        root.finishInput();
        root.saveReading();
        root.pickingFile = false;
        root.stopSeeking();
        const fromCode = root.backToCode ? root.lineDiscussion : "";
        root.backToThread = "";
        root.lineDiscussion = "";
        if (root.localOnly) return;
        if (fromCode && name === "conversation") notes.locate(fromCode);
        root.draftsOpen = false;
        if (name === "ci") {
            root.detailsOpen = false;
            root.ciLoaded = true;
            root.ciOpen = true;
            return;
        }
        root.ciOpen = false;
        if (root.section !== name) {
            if (name === "files") {
                root.section = "files";
                root.composing = false;
                const line = root.resumeLine;
                if (line.side && line.path === root.file.path && line.head === root.head) root.chooseLine(line);
                else {
                    root.selection = {};
                    root.restore("");
                }
            } else {
                if (root.line) root.resumeLine = Object.assign({head:root.head}, root.selection);
                root.chooseThread(root.lastThread);
            }
        }
        if (!root.head && !root.busy && root.taskId &&
                (!root.inThread || root.needsContext || root.target.threadCount < 0 || !root.readOnly || root.target.draftCount))
            root.load(1);
    }
    // The model coalesces changes and may clear reviewBusy one turn after
    // delivering a page. Resume only once the same review is interactive.
    property var afterPage: null
    onBusyChanged: if (!busy) {
        if (afterPage) Qt.callLater(applyNavigation);
        if (root._resumeDraft) Qt.callLater(root.restoreDraftCaret);
    }
    function applyNavigation() {
        const nav = root.afterPage;
        if (root.busy || !nav) return;
        root.afterPage = null;
        if (!root.visible || root.target.key !== root.targetKey || root.head !== nav.head || root.moved) return;
        if (nav.readPage && !root.inThread && !root.ciOpen && !root.draftsOpen) {
            root.load(nav.readPage, false, true);
            return;
        }
        if (nav.thread && root.inThread && !root.ciOpen && !root.draftsOpen) {
            const found = root.discussions.find(t => t.id === nav.thread);
            if (found && root.threadContext(found).canLoad) {
                root.seekFile(found);
                return;
            }
            root.stopSeeking();
            if (found && root.threadContext(found).file >= 0) root.locateFile(found);
            else root.feedback = I18n.t("review.missingSource");
        }
        if (nav.resume) root.restoreFile(nav.resume);
        if (nav.jump && root.draftsOpen && nav.jump === root.saved.thread) {
            if (root.original && (root.original.kind === "line" || root.original.kind === "page")) root.openOriginal();
            else if (root._resumeDraft) {
                root._resumeDraft = null;
                root.feedback = I18n.t("work.moved");
            }
        }
        if (root._resumeDraft) Qt.callLater(root.restoreDraftCaret);
    }
    property bool extending: false
    property string requestedThread: ""
    property var inspectedPages: new Set()
    property int seekingPage: 0
    function stopSeeking() {
        root.requestedThread = "";
        root.seekingPage = 0;
        root.inspectedPages.clear();
        if (root.afterPage && root.afterPage.thread) root.afterPage = null;
    }
    function seekFile(thread) {
        if (!root.inspectedPages.size) {
            for (let i = root.firstPage; i <= root.lastPage; ++i) root.inspectedPages.add(i);
        }
        const forward = root.version.next && !root.inspectedPages.has(root.lastPage + 1);
        const backward = root.firstPage > 1 && !root.inspectedPages.has(root.firstPage - 1);
        if (!forward && !backward) {
            root.stopSeeking();
            root.feedback = I18n.t("review.missingSource");
            return;
        }
        root.seekingPage = forward ? root.lastPage + 1 : root.firstPage - 1;
        root.inspectedPages.add(root.seekingPage);
        root.loadMore(!!forward, thread.id);
    }
    readonly property int firstPage: root.version.page || 1
    readonly property int lastPage: root.version.through || root.firstPage
    readonly property int filePage: root.file.page || root.version.page || 0
    readonly property bool morePages: root.firstPage > 1 || root.version.next === true
    function loadMore(forward, threadId) {
        if (root.busy || root.moved || (forward ? !root.version.next : root.firstPage <= 1)) return;
        if (root.comparing) {
            versions.pageOfRange(forward ? root.lastPage + 1 : root.firstPage - 1);
            return;
        }
        root.requestedThread = threadId || "";
        root.load(forward ? root.lastPage + 1 : root.firstPage - 1, true);
    }
    function load(page, extend, resuming) {
        if (root.localOnly) return;
        if (root.comparing) {
            root.leaveComparison(false);
            page = root.filePage || 1;
        }
        root.finishInput();
        root.afterPage = null;
        root.extending = !!extend;
        if (!extend) root.stopSeeking();
        root.reloadFile = extend || page === root.filePage ? String(root.file.path || "") : "";
        root.resumingFile = !!resuming;
        if (!resuming) root.saveReading();
        root.loading = true;
        root.feedback = "";
        root.failed = false;
        AppController.fetchReviewPage(root.taskId, root.targetKey, page);
    }
    function finishInput() {
        if (draft.activeFocus && draft.inputMethodComposing) InputMethod.commit();
    }
    function restore(id) {
        root.finishInput();
        root.threadId = id;
        const saved = root.inThread && !id ? {} : AppController.reviewDraft(root.taskId, root.targetKey, id);
        root.pendingReply = saved.pendingReply || {};
        root.pendingLine = saved.pendingLine || {};
        root.restoring = true;
        root.draftHead = String(saved.head || root.head);
        draft.text = String(saved.body || "");
        root.restoring = false;
    }
    function storeDraft() {
        if (!root.restoring && !root.comparing && !root.localOnly && root.visible && root.taskId && (!root.inThread || !!root.threadId)
            && root.target.key === root.targetKey)
            AppController.saveReviewDraft(root.taskId, root.targetKey, root.threadId, root.draftHead, draft.text, root.filePage,
                                          root.line && !root.oldDraft ? {base:root.version.base || "", start:root.version.start || "",
                                              target:root.version.target || "", oldPath:root.selection.oldPath || ""} : {});
    }
    function authorOf(discussion) {
        const note = discussion && discussion.notes && discussion.notes[0];
        return note ? note.displayName || note.author || "" : "";
    }
    function draftLabel(item) {
        if (item.summary) return (item.localKey ? item.url + " · " : "") + I18n.t("review.summary");
        if (item.localKey) {
            const location = item.path ? root.lineAddress(item) : (item.thread || I18n.t("review.decision"));
            return item.url + " · " + location;
        }
        if (item.path) return root.lineAddress(item) + (item.side === "LEFT" ? " −" : " +");
        if (!item.thread) return I18n.t("review.decision");
        const discussion = root.discussions.find(t => t.id === item.thread);
        const location = discussion && discussion.place || I18n.t("threads.general");
        const excerpt = String(item.body || "").trim().replace(/\s+/g, " ");
        return [root.authorOf(discussion), location, excerpt.length > 58 ? excerpt.slice(0, 57) + "…" : excerpt]
            .filter(Boolean).join(" · ");
    }
    function showDrafts(thread) {
        root._parkedDraft = false;
        versions.cancel();
        root.leaveComparison(false);
        root.finishInput();
        root.draftRows = AppController.reviewDraftsForTarget(root.taskId, root.targetKey);
        if (!root.draftRows.length) {
            if (root.localOnly) root.close();
            else root.leaveDrafts();
            return;
        }
        root.draftsOpen = true;
        draftBox.currentIndex = Math.max(0, root.draftRows.findIndex(row => !row.localKey && row.thread === thread));
        draftBox.focusList();
    }
    function leaveDrafts() {
        root.draftsOpen = false;
        root.jumpToDraft = "";
        if (!draftBox.request) draftBox.selected = [];
        root.draftRows = [];
        if (draft.visible && draft.enabled) draft.forceActiveFocus();
        else root.contentItem.forceActiveFocus();
    }
    function updateDrafts(preferred) {
        const message = draftBox.result;
        root.failed = draftBox.warning;
        root.feedback = message;
        if (!root.localOnly && !root.comparing) {
            root.restore(root.threadId);
            if (root.line && !draft.text.length) root.collapseComposer();
        }
        if (root.draftsOpen) root.showDrafts(preferred);
        if (!root.draftsOpen && message) AppController.showToast(message);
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
        if (!root.draftsOpen || root.busy || (!item.localKey && item.receipt) || !root.unchanged(item)) return;
        AppController.saveReviewDraft(root.taskId, item.localKey || root.targetKey, item.thread, "", "");
        if (!item.localKey && root.threadId === item.thread) root.restore(item.thread);
        root.showDrafts(root.threadId);
    }
    // Load the original page only for the same revision. On a new revision
    // never infer that an old file offset refers to the same code.
    function destination(item) {
        if (!item.body || item.summary || item.localKey || root.localOnly || root.busy || !root.head || root.moved) return null;
        if (!item.thread) return {kind:"decision"};
        if (!item.path) return item.uncertain || root.discussions.some(t => t.id === item.thread) ? {kind:"thread"} : null;
        return root.lineInFiles(item);
    }
    function lineInFiles(item) {
        if (item.head !== root.head) return null;
        if (["base", "start", "target"].some(key => item[key] && item[key] !== root.version[key])) return null;
        const index = root.files.findIndex(f => f.path === item.path);
        if (index < 0) return item.page > 0 && item.page !== root.version.page ? {kind:"page"} : null;
        if (item.oldPath && item.oldPath !== (root.files[index].oldPath || item.path)) return null;
        const lines = root.fileRows(index);
        const row = lines.anchor(item.side, item.line);
        if (row < 0 || lines.row(row).side !== item.side) return null;
        if (item.startLine) {
            const begin = lines.anchor(item.side, item.startLine);
            if (begin < 0 || begin >= row || lines.row(begin).group !== lines.row(row).group
                    || lines.row(begin).side !== item.side) return null;
        }
        return {kind:"line", file:index, index:row, row:Object.assign({}, lines.row(row), {startLine:item.startLine || 0})};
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
            root.fileIndex = dest.file;
            root.section = "files";
            root.chooseLine(dest.row);
            Qt.callLater(() => fileView.center(dest.index));
        }
        root.editHere();
    }
    readonly property bool canReuse: root.draftsOpen && !root.localOnly && !root.busy && !root.moved && !root.oldDraft
        && !!root.head && !!root.saved.body && !root.saved.summary && !root.saved.localKey && !root.saved.uncertain
        && root.saved.thread !== root.threadId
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
        root.editHere();
    }
    property string lastThread: ""
    function chooseFile() {
        root._parkedDraft = false;
        root.lineDiscussion = "";
        if (root.comparing) {
            root.anchoredRow = -1;
            fileView.reset();
            root.restoreReading();
            return;
        }
        root.finishInput();
        root.anchoredRow = -1;
        root.section = "files";
        root.selection = {};
        root.resumeLine = {};
        root.composing = false;
        root.composerFocus = false;
        root.restore("");
        root.backToThread = "";
        fileView.reset();
        root.restoreReading();
    }
    function chooseThread(id) {
        root._parkedDraft = false;
        root._readDiscussion = id || "";
        root.saveReading();
        if (id && id !== root.lineDiscussion) root.lineDiscussion = "";
        root.pickingFile = false;
        root.finishInput();
        root.section = "conversation";
        root.selection = {};
        root.composing = false;
        root.composerFocus = false;
        root.lastThread = id || root.lineDiscussion;
        root.restore(id || "");
        if (id) notes.locate(id);
    }
    function editHere() {
        root._parkedDraft = false;
        root.composing = true;
        root.composerFocus = true;
        if (!root.head && !root.busy && !root.localOnly) root.load(1);
        Qt.callLater(root.focusComposer);
    }
    function focusComposer() {
        if (root.composerFocus && draft.visible && draft.enabled) {
            root.composerFocus = false;
            draft.forceActiveFocus(Qt.TabFocusReason);
        }
    }
    function collapseComposer() {
        // Esc closes the editor before the review. The second Esc must
        // not replace an unfinished reply with the top of the file list.
        root.finishInput();
        const keep = !!draft.text.trim() && (root.composing || root.line);
        if (keep) root.keepWork();
        root._resumeDraft = null;
        root.composerFocus = false;
        if (root.inThread) {
            root.chooseThread("");
            notes.forceActiveFocus(Qt.TabFocusReason);
        } else {
            root.composing = false;
            root.resumeLine = {};
            root.selection = {};
            root.restore("");
            fileView.focusCode();
        }
        root._parkedDraft = keep;
    }
    function locateFile(thread) {
        if (root.busy || root.moved) return;
        if (root.backToCode && root.lineDiscussion === thread.id && root.pinnedPosition.file === root.fileIndex
                && root.pinnedPosition.at >= 0) {
            const row = root.pinnedPosition.at;
            root.backToOrigin();
            fileView.center(row);
            return;
        }
        const origin = root.threadContext(thread);
        if (origin.canLoad) root.seekFile(thread);
        if (origin.file < 0) return;
        // A jump is read-only. Retain the return point and keep the
        // reply draft on its thread, not on whichever diff line it mentions.
        root.lastThread = thread.id;
        root.pickingFile = false;
        root.fileIndex = origin.file;
        root.chooseFile();
        fileQuery.clear();
        fileList.expandFile(root.fileIndex);
        Qt.callLater(fileList.revealSelection);
        root.backToThread = thread.id;
        root.lineDiscussion = "";
        root.anchoredRow = origin.at;
        Qt.callLater(() => {
            if (!root.visible || root.inThread || root.ciOpen || root.anchoredRow !== origin.at) return;
            if (origin.at >= 0) fileView.center(origin.at);
            fileView.focusCode();
        });
    }
    function chooseLine(row) {
        if (root.comparing || !row.side || root.busy) return;
        if (root.backToCode) root.backToOrigin();
        root.anchoredRow = -1;
        root.finishInput();
        const address = [root.file.path, row.side, row.line];
        if (row.startLine) address.push(row.startLine);
        root.selection = {path:root.file.path, oldPath:root.file.oldPath || root.file.path,
            side:row.side, line:row.line, startLine:row.startLine || 0};
        root.restore("line:" + JSON.stringify(address));
        root.editHere();
    }
    function setThreadResolution(id, action) {
        if (root.busy || root.moved || confirmation.visible) return;
        root.chooseThread(id);
        if (!root.canSend) {
            // A local draft or a lost response belongs to this thread
            // only. Take the reader to the precise recovery control.
            if (root.needsCheck) checkReply.forceActiveFocus(Qt.TabFocusReason);
            else if (root.oldDraft) reviewCurrent.forceActiveFocus(Qt.TabFocusReason);
            else {
                root.failed = true;
                root.feedback = I18n.t("review.changed");
            }
            return;
        }
        root.ask(action);
    }
    function ask(action) {
        if (!root.canSend || confirmation.visible) return;
        if (root.inThread && (!root.thread.id || root.thread.id !== root.threadId)) return;
        root.finishInput();
        const resolution = action === "resolve" || action === "reopen";
        if (resolution && (!root.target.canReview || !root.inThread || root.thread[action] !== true)) return;
        const keepDraft = action === "approve" && root.target.provider === "gitlab" && root.generalDraft;
        root.pending = {action:action, head:root.head, base:root.version.base || "", start:root.version.start || "", target:root.version.target || "",
                        thread:root.threadId, last:root.thread.last || "", lastStamp:root.thread.lastStamp || "",
                        body:resolution || keepDraft ? "" : draft.text, keepDraft:keepDraft,
                        receipt:action === "reply" ? root.pendingReply.id || "" : "",
                        path:root.selection.path || "", oldPath:root.selection.oldPath || "",
                        line:root.selection.line || 0, startLine:root.selection.startLine || 0,
                        side:root.selection.side || "", place:root.place};
        confirmation.open();
    }

    onAboutToHide: root.saveLocation()
    onClosed: {
        rememberWork.stop();
        root._resumeDraft = null;
        root._workRef = null;
        versions.clear();
        root.liveReview = null;
        root.sentDecision = "";
        root.sentEditor = null;
        root.returning = null;
        root.afterPage = null;
        root.extending = false;
        root.stopSeeking();
        confirmation.close();
        discardDraft.close();
        draftBox.reset();
        root.draftRows = [];
        root.draftsOpen = false;
        root.jumpToDraft = "";
        root.localOnly = false;
        root.pending = ({});
        root.pendingFile = null;
        root.lastThread = "";
        root.lineDiscussion = "";
        root.composerFocus = false;
        root.earlier = {};
        root.composing = false;
        notes.reset();
        root.pendingReply = {};
        root.pendingLine = {};
        root.restoring = true;
        draft.clear();
        root.restoring = false;
        root.ciLoaded = false;
        root.ciOpen = false;
        root.loading = false;
        root.taskId = "";
        root.targetKey = "";
        root.openedAddress = "";
        root.hadWriteAccess = false;
        root.version = ({});
        root.fileIndex = -1;
        reading.leave();
    }
    onTargetChanged: {
        // A 403 may rotate the provider's request key while revoking write
        // access. Wait for the new binding to settle before mutating it.
        if (root.visible && root.targetKey && root.target.key !== root.targetKey)
            Qt.callLater(root.checkConnection);
    }
    function checkConnection() {
        if (!root.visible || !root.targetKey || root.target.key === root.targetKey) return;
        const live = root.target;
        if (!root.hadWriteAccess || !root.readOnly || !root.openedAddress || !live.key
            || !live.open || !live.connected || live.returnAddress !== root.openedAddress
            || !root.head || live.head !== root.head || root.moved || root.comparing) {
            root.close();
            return;
        }
        // Keep the reader at the same line. No consent, queued action or
        // in-flight request is allowed to outlive its original key.
        const preferred = root.saved.thread || "";
        const reason = root.failed ? root.feedback : "";
        confirmation.close();
        discardDraft.close();
        draftBox.reset();
        versions.clear();
        root.pending = {};
        root.sentDecision = "";
        root.sentEditor = null;
        root.pendingFile = null;
        root.afterPage = null;
        root.returning = null;
        root.loading = false;
        root.extending = false;
        root.stopSeeking();
        root.hadWriteAccess = false;
        root.targetKey = live.key;
        root.restore(root.threadId);
        root.failed = true;
        root.feedback = reason || I18n.t("review.accessRemoved");
        if (root.draftsOpen) {
            root.showDrafts(preferred);
            draftBox.warning = true;
            draftBox.result = root.feedback;
        } else if (root.editing) {
            root.composerFocus = true;
            Qt.callLater(root.focusComposer);
        }
    }
    onMovedChanged: if (root.moved) {
        confirmation.close();
        versions.clear();
    }

    Connections {
        target: AppController
        enabled: root.visible
        function onAboutToChangeActiveNote() { root.saveLocation(); }
        function onFlushEditorsRequested() { root.saveLocation(); }
        function onActiveProfileChanged() { root.close(); }
        function onReviewHistoryReady(id: string, key: string, thread: string, last: string, before: string,
                                      history: var, error: string) {
            if (id !== root.taskId || key !== root.targetKey || root.moved) return;
            const source = root.discussions.find(t => t.id === thread);
            if (!source || last !== source.last) return;
            const page = root.earlier[thread];
            const valid = page && page.cursor === source.before && page.last === last;
            if (before !== (valid ? page.before : source.before)) return;
            root.failed = !!error;
            root.feedback = error;
            if (error) return;
            const previous = valid ? page.notes : [];
            const seen = new Set(previous.concat(source.notes || []).map(n => n.id));
            const incoming = Array.from(history.notes || []).filter(n => {
                if (!n.id || seen.has(n.id)) return false;
                seen.add(n.id);
                return true;
            });
            const visited = valid && page.visited ? page.visited.concat(before) : [before];
            const next = String(history.before || "");
            const entry = {last:last, cursor:source.before, visited:visited,
                           before:incoming.length && !visited.includes(next) ? next : "", notes:incoming.concat(previous)};
            root.earlier = Object.assign({}, root.earlier, {[thread]:entry});
            notes.historyArrived(source);
        }
        function onReviewFileReady(id, key, requestId, data, error) {
            if (id === root.taskId && key === root.targetKey) root.acceptPatch(requestId, data, error);
        }
        function onReviewPageReady(id, key, page, error) {
            if (id !== root.taskId || key !== root.targetKey) return;
            const resume = root.returning;
            const previousFile = root.resumingFile;
            root.resumingFile = false;
            root.returning = null;
            const jump = root.jumpToDraft;
            root.jumpToDraft = "";
            root.loading = false;
            const extend = root.extending;
            const wanted = root.requestedThread;
            root.extending = false;
            root.requestedThread = "";
            const result = extend && !error ? Diff.extendPage(root.version, page) : page;
            root.failed = !!error || !result;
            root.feedback = error || (!result ? I18n.t("review.changed") : "");
            if (root.failed) {
                root.stopSeeking();
                if (!extend && !previousFile) root.version = ({});
                return;
            }
            const first = !root.head;
            const sameHead = root.head === result.head && root.version.base === result.base
                              && root.version.start === result.start && root.version.target === result.target;
            if (!sameHead) root.earlier = {};
            root.version = result;
            root.openReading(result);
            versions.syncMark();
            const saved = root.reloadFile ? root.files.findIndex(f => f.path === root.reloadFile) : -1;
            const last = (first || previousFile) && !resume && !jump ? reading.lastFile(root.files.map(f => f.path)) : -1;
            root.fileIndex = saved >= 0 ? saved : last >= 0 ? last : root.files.length ? 0 : -1;
            if (root.inThread) {
                if (!extend) root.restore(root.threadId);
            } else if (!sameHead || saved < 0) root.chooseFile();
            else root.restoreReading();
            if (first && !previousFile && !resume && !jump && !root.inThread && !root.ciOpen && !root.draftsOpen
                    && last < 0 && result.next && reading.page > 1) {
                root.afterPage = {head:root.head, readPage:reading.page};
                root.applyNavigation();
            }
            if (root.composerFocus) Qt.callLater(root.focusComposer);
            if (root.fileIndex >= 0) Qt.callLater(fileList.revealSelection);
            if (wanted || resume || jump) {
                root.afterPage = {head:root.head, thread:wanted, resume:resume, jump:jump};
                root.applyNavigation();
            }
        }
        function onReviewFinished(id, key, message, ok) {
            if (id !== root.taskId || key !== root.targetKey) return;
            root.failed = !ok;
            root.feedback = message;
            const decision = root.sentDecision;
            const sent = root.sentEditor;
            root.sentDecision = "";
            root.sentEditor = null;
            if (ok) {
                if (decision && decision === root.head && !root.moved) versions.mark(false);
                root.restore(root.threadId);
                if (!draft.text.length && root.line) root.collapseComposer();
                else if (!draft.text.length) root.composing = false;
            } else {
                const state = AppController.reviewDraft(root.taskId, root.targetKey, root.threadId);
                // The draft can change in another editor while consent is
                // open. Never let a rejected request put the old body back.
                if (sent && root.head === sent.head && root.threadId === sent.thread
                    && root.target.key === key && draft.text === sent.text && !draft.inputMethodComposing
                    && (state.body || "") !== sent.text) {
                    root.restore(sent.thread);
                } else {
                    root.pendingReply = state.pendingReply || {};
                    root.pendingLine = state.pendingLine || {};
                }
            }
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
        readonly property bool resolution: root.pending.action === "resolve" || root.pending.action === "reopen"
        readonly property bool stale: (resolution || root.pending.action === "reply")
                                        && (root.thread.id !== root.pending.thread
                                            || (root.thread.last || "") !== root.pending.last
                                            || (root.thread.lastStamp || "") !== root.pending.lastStamp
                                            || (resolution && root.thread[root.pending.action] !== true))
        readonly property string actionText: root.pending.keepDraft ? I18n.t("review.approveOnly")
            : root.pending.action === "approve" && String(root.pending.body || "").trim() ? I18n.t("review.approveText")
            : root.pending.action ? I18n.t("review." + root.pending.action) : ""
        title: resolution ? I18n.t(root.pending.action === "resolve" ? "review.resolveTarget" : "review.reopenTarget")
                                .arg(root.target.provider === "github" ? "GitHub" : "GitLab")
               : root.pending.receipt ? I18n.t("review.replyRetry") + "?"
               : actionText ? actionText + "?" : ""
        eyebrow: root.sendTo
        fact: stale ? I18n.t("review.reviewChanged")
              : String(root.pending.place || "") + " · " + String(root.pending.head || "").slice(0, 12)
              + (root.pending.target ? " → " + root.pending.target : "")
              + (root.pending.keepDraft ? "\n\n" + I18n.t("review.approveKeepsDraft")
                   : root.pending.body ? "\n\n" + root.pending.body : "")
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
                text: confirmation.actionText
                enabled: confirmation.opened && root.canSend && !confirmation.stale && root.pending.head === root.head
                onClicked: {
                    if (!enabled) return;
                    confirmation.close();
                    root.sentEditor = {head:root.pending.head, thread:root.pending.thread, text:draft.text};
                    root.sentDecision = ["approve", "requestChanges"].includes(root.pending.action) ? root.pending.head : "";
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

    // One row of destinations. The selected tab has a persistent underline,
    // leaving solid buttons for actions that change a review.
    component ReviewTab: PillButton {
        id: tab
        small: root.compact
        leftPadding: root.compact ? Theme.spSm : Theme.spMd
        rightPadding: leftPadding
        topPadding: Theme.spSm
        bottomPadding: topPadding + Theme.spXs
        property color tone: selected || hovered ? Theme.textStrong : Theme.textMuted
        Accessible.role: Accessible.PageTab
        Accessible.selected: selected
        background: Rectangle {
            radius: Theme.radiusSm
            color: tab.hovered ? Theme.panel2 : "transparent"
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: Theme.px(2)
                visible: tab.selected
                color: Theme.accent
            }
            FocusRing { visible: tab.visualFocus }
        }
        contentItem: Text {
            text: tab.text
            textFormat: Text.PlainText
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            font.family: Theme.fontUi
            font.pixelSize: tab.small ? Theme.fsSm : Theme.fsMd
            font.weight: tab.selected ? Theme.fwHeading : Theme.fwTitle
            color: tab.tone
        }
    }

    component FilePages: RowLayout {
        spacing: Theme.spXs
        visible: root.morePages
        PillButton {
            objectName: "review-more-before"
            visible: root.firstPage > 1
            small: true
            enabled: !root.busy && !root.moved
            text: I18n.t("review.back")
            onClicked: root.loadMore(false)
        }
        PillButton {
            objectName: "review-more-after"
            visible: !!root.version.next
            small: true
            enabled: !root.busy && !root.moved
            text: I18n.t(root.extending ? "review.loading" : "review.next")
            onClicked: root.loadMore(true)
        }
    }

    contentItem: ColumnLayout {
        spacing: Theme.spSm
        id: reviewLayout
        // Find and file navigation work on the first key after opening.
        focus: true
        readonly property bool topApproval: !root.editing && root.availableWidth >= Theme.px(875)
        readonly property bool inFiles: (!root.inThread || root.splitDiscussion) && !root.ciOpen && !root.draftsOpen && !root.localOnly
        function changeKey(event) {
            return event.key === Qt.Key_F7 && (event.modifiers === Qt.NoModifier || event.modifiers === Qt.ShiftModifier)
               && fileView.ready && fileView.doc.changeCount > 1 && !draft.activeFocus;
        }
        function inFileShortcut(event) {
            return reviewLayout.inFiles && root.files.length && (event.matches(StandardKey.Find) || reviewLayout.changeKey(event)
                || event.matches(StandardKey.FindNext) || event.matches(StandardKey.FindPrevious)
                   || (event.modifiers === Qt.ControlModifier && event.key === Qt.Key_P));
        }
        Keys.onShortcutOverride: event => {
            if (reviewLayout.inFileShortcut(event) || (ciScroll.visible && ciView.panel
                    && ciView.panel.canFindLog && event.matches(StandardKey.Find))) event.accepted = true;
        }
        Keys.onPressed: event => {
            if (ciScroll.visible && ciView.panel && ciView.panel.canFindLog && event.matches(StandardKey.Find)) {
                event.accepted = true;
                ciView.panel.searchLog();
                return;
            }
            if (!reviewLayout.inFileShortcut(event)) return;
            if (reviewLayout.changeKey(event)) fileView.stepChange(event.modifiers === Qt.ShiftModifier ? -1 : 1);
            else if (event.matches(StandardKey.Find)) fileView.search();
            else if (event.matches(StandardKey.FindNext) || event.matches(StandardKey.FindPrevious))
                fileView.findAgain(event.matches(StandardKey.FindPrevious) ? -1 : 1);
            else root.focusFiles();
            event.accepted = true;
        }
        Keys.onEscapePressed: event => {
            if (root.seekingPage) root.stopSeeking();
            else if (root.draftsOpen && !root.localOnly && !discardDraft.visible)
                root.leaveDrafts();
            else if (fileView.finding && reviewLayout.inFiles) fileView.leaveSearch();
            else if (fileQuery.text && !root.inThread && reviewLayout.inFiles) fileQuery.clear();
            else if (root.pickingFile && reviewLayout.inFiles) root.finishPicking();
            else if (versions.waiting) versions.cancel();
            else if (root.detailsOpen) root.detailsOpen = false;
            else if (root.comparing) root.leaveComparison(true);
            else if (!root.draftsOpen && !root.ciOpen && (root.composing || root.line) && !root.uncertain)
                root.collapseComposer();
            else if (!root.draftsOpen && !root.ciOpen) event.accepted = root.backToOrigin();
            else event.accepted = false;
        }
        RowLayout {
            id: titleBar
            Layout.fillWidth: true
            spacing: Theme.spSm
            Icon {
                visible: !root.saved.localKey && !!root.target.provider
                name: root.target.provider === "gitlab" ? "gitlab" : "github"
                color: root.target.provider === "gitlab" ? Theme.gitlabMark : Theme.text
                size: Theme.px(20)
            }
            Text {
                objectName: "review-project"
                Layout.fillWidth: root.compact || root.draftsOpen
                Layout.minimumWidth: 0
                Layout.maximumWidth: root.compact || root.draftsOpen ? Infinity : Math.max(Theme.px(175), root.width * 0.39)
                text: root.draftsOpen && root.saved.localKey
                      ? [root.saved.account, Address.fullSource(root.saved)].filter(Boolean).join(" · ")
                      : root.source || I18n.t("review.drafts")
                color: Theme.text
                font.family: Theme.fontUi
                font.weight: Theme.fwHeading
                font.pixelSize: root.compact ? Theme.fsMd : Theme.fsLg
                textFormat: Text.PlainText
                elide: Text.ElideLeft
                QQC.ToolTip.visible: projectHover.hovered
                QQC.ToolTip.delay: 400
                QQC.ToolTip.text: root.saved.localKey ? root.saved.url : root.identity
                HoverHandler { id: projectHover }
            }
            IconButton {
                objectName: "review-open-external"
                visible: !root.draftsOpen && !root.offlineAccount.noSource && !!root.target.url && root.availableWidth >= Theme.px(540)
                label: I18n.t("review.openExternal") + "\n" + root.target.url
                restColor: "transparent"
                border.width: 0
                onActivated: AppController.openExternalLink(root.target.url)
                Icon { anchors.centerIn: parent; name: "arrow-out"; size: Theme.fsMd; color: Theme.textMuted }
            }
            Text {
                objectName: "review-branch"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.rightMargin: Theme.spSm
                horizontalAlignment: Text.AlignRight
                visible: !root.compact && !root.draftsOpen
                text: root.comparing ? (root.version.mode === "commit" ? versions.displayed?.to?.title || "" :
                    I18n.t(root.version.mode === "since" ? "review.sinceLast" : "review.compareVersions")) : root.revision
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsXs
                elide: Text.ElideMiddle
                QQC.ToolTip.visible: branchHover.hovered && truncated
                QQC.ToolTip.text: text
                HoverHandler { id: branchHover }
            }
            PillButton {
                objectName: "review-info"
                small: true
                visible: !root.ciOpen && !root.localOnly && !root.draftsOpen
                selected: root.detailsOpen
                text: root.availableWidth < Theme.px(450) ? "…" : I18n.t(root.comparing ? "review.viewOnly" : "review.details")
                actionHint: root.comparing ? I18n.t("review.historicalRead") : root.identity
                onClicked: root.detailsOpen = !root.detailsOpen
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
                objectName: "review-refresh"
                visible: !root.ciOpen && !root.draftsOpen && !root.localOnly && !root.offlineAccount.missing
                enabled: !root.busy
                text: "↻"
                Accessible.name: I18n.t("review.refresh")
                actionHint: I18n.t("review.refresh")
                onClicked: root.load(root.inThread && !root.backToCode ? 1 : root.filePage || 1)
            }
            IconButton {
                objectName: "review-maximize"
                visible: root.canMaximize && (root.expanded || root.availableWidth >= Theme.px(700))
                label: I18n.t(root.expanded ? "review.exitFull" : "review.openFull")
                Layout.preferredWidth: Theme.px(28)
                Layout.preferredHeight: Theme.px(28)
                restColor: "transparent"
                border.width: 0
                onActivated: root.expanded = !root.expanded
                Icon {
                    anchors.centerIn: parent
                    name: root.expanded ? "collapse" : "expand"
                    size: Theme.fsMd
                    color: Theme.text
                }
            }
            IconButton {
                objectName: "review-close"
                Layout.preferredWidth: Theme.px(28)
                Layout.preferredHeight: Theme.px(28)
                restColor: "transparent"
                border.width: 0
                Icon { anchors.centerIn: parent; name: "close"; size: Theme.fsMd; color: Theme.text }
                label: I18n.t("review.close") + "  Esc"
                onActivated: root.close()
            }
        }
        RowLayout {
            id: reviewDetails
            Layout.fillWidth: true
            visible: !root.ciOpen && root.detailsOpen && !root.localOnly && !root.draftsOpen
            Caption {
                objectName: "review-meta-details"
                Layout.minimumWidth: 0
                text: [root.identity, root.compact ? root.revision : ""].filter(Boolean).join("\n")
            }
        }
        GridLayout {
            id: reviewTabs
            Layout.fillWidth: true
            visible: !root.localOnly && !root.draftsOpen
            rowSpacing: Theme.spXs
            columnSpacing: Theme.spSm
            columns: reviewTabs.width >= tabGroup.implicitWidth + actionGroup.implicitWidth + columnSpacing ? 2 : 1
            RowLayout {
                id: tabGroup
                Layout.fillWidth: true
                spacing: Theme.spXs
                ReviewTab {
                    id: changesTab
                    objectName: "review-tab-files"
                    KeyNavigation.right: discussionsTab
                    selected: !root.ciOpen && (!root.inThread || root.backToCode)
                    text: I18n.t("review.changes") + (!root.comparing && root.version.totalFiles ? " " + root.version.totalFiles
                          : !root.comparing && root.files.length && root.firstPage === 1
                            ? " " + root.files.length + (root.version.next || root.version.limited ? "+" : "") : "")
                    onClicked: root.showSection("files")
                }
                ReviewTab {
                    id: discussionsTab
                    objectName: "review-tab-threads"
                    KeyNavigation.right: pipelineTab.visible ? pipelineTab : changesTab
                    selected: !root.ciOpen && root.inThread && !root.backToCode
                    text: I18n.t("review.discuss") + (root.discussions.length ? " " + root.discussions.length : "")
                    onClicked: root.showSection("conversation")
                }
                ReviewTab {
                    id: pipelineTab
                    objectName: "review-tab-ci"
                    KeyNavigation.right: changesTab
                    tone: root.ci.state === "failed" ? Theme.danger : root.ci.state === "success" ? Theme.success
                          : selected || hovered ? Theme.textStrong : Theme.textMuted
                    selected: root.ciOpen
                    visible: root.ciOpen || root.target.canReadCi === true || !!root.ci.state
                    text: !root.ciOpen && !root.compact && root.ci.state && root.ci.state !== "unknown"
                          ? I18n.t("ci.state." + root.ci.state) : I18n.t("inbox.ci")
                    onClicked: root.showSection("ci")
                }
                Item { Layout.fillWidth: true }
            }
            RowLayout {
                id: actionGroup
                spacing: Theme.spXs
                visible: !root.ciOpen && (!root.inThread || (notes.canFilter && !root.backToCode)
                         || (root.splitDiscussion && !root.editing && fileList.canJump))
                Layout.alignment: reviewTabs.columns === 1 ? Qt.AlignLeft : Qt.AlignRight
                PillButton {
                    objectName: "review-next-discussion"
                    small: true
                    visible: reviewLayout.inFiles && !root.comparing && !root.editing && fileList.canJump
                    enabled: !root.busy && !root.moved
                    text: root.availableWidth < Theme.px(580) ? "↓" : I18n.t("review.nextThread") + " ↓"
                    Accessible.name: I18n.t("review.nextThread")
                    actionHint: I18n.t("review.nextThreadHint")
                    onClicked: root.nextDiscussion()
                }
                ReviewVersions {
                    id: versions
                    visible: reviewLayout.inFiles && !root.inThread && ready && !root.moved
                    taskId: root.taskId
                    targetKey: root.targetKey
                    provider: root.target.provider || ""
                    source: root.source
                    version: root.version
                    locked: root.busy || root.moved
                    compact: root.compact
                    onCurrent: root.leaveComparison(true)
                    onReport: (message, failed) => {
                        root.feedback = message;
                        root.failed = failed;
                    }
                    onResult: (data, extend) => root.showComparison(data, extend)
                }
                PillButton {
                    objectName: "review-leave-range"
                    visible: root.comparing
                    small: true
                    text: "← " + I18n.t("review.baselineBack")
                    actionHint: text + "  Esc"
                    onClicked: root.leaveComparison(true)
                }
                PillButton {
                    objectName: "review-open-comment"
                    primary: !root.canDecide && !!root.target.canComment
                    visible: !root.comparing && !root.ciOpen && !root.inThread && !root.editing && !!root.head
                    enabled: !root.busy && !root.moved
                    small: true
                    text: I18n.t(root.generalDraft ? "review.continueWriting" : root.decisionText && !root.target.canComment
                                 ? "review.writeDecision" : root.target.canComment ? "review.startComment" : "review.localDraft")
                    onClicked: root.editHere()
                }
                Item {
                    id: approvalTop
                    implicitWidth: approveButton.implicitWidth
                    implicitHeight: approveButton.implicitHeight
                    visible: root.canDecide && reviewLayout.topApproval
                }
                PillButton {
                    objectName: "review-mine"
                    small: true
                    visible: !root.ciOpen && root.inThread && !root.backToCode && notes.canFilter
                    selected: notes.onlyMine
                    text: I18n.t("review.waiting") + " " + notes.pending.size
                    onClicked: notes.onlyMine = !notes.onlyMine
                }
            }
        }
        ReviewDrafts {
            id: draftBox
            visible: root.draftsOpen
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            Layout.minimumHeight: 0
            review: root
            appending: draft.length > 0
            onDiscard: item => discardDraft.ask(() => root.discardSaved(item))
            onRefresh: preferred => root.updateDrafts(preferred)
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
                readonly property TaskCiPanel panel: item as TaskCiPanel
                active: root.ciLoaded && root.visible
                width: Math.max(0, ciScroll.width - Theme.spLg)
                sourceComponent: TaskCiPanel {
                    inspectFailure: true
                    taskId: root.taskId
                    onAccessRequested: row => {
                        const window = root.hostWindow;
                        if (!root.ciOpen || root.target.key !== root.targetKey || !window || !window.configureReviewAccess) return;
                        window.configureReviewAccess(root, {
                            taskId:root.taskId, address:root.target.returnAddress, provider:root.target.provider,
                            ci:true, focusName:row
                        });
                    }
                }
            }
        }
        ColumnLayout {
            id: reviewBody
            visible: !root.ciOpen && !root.draftsOpen && !root.localOnly
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Theme.spSm
            RowLayout {
                Layout.fillWidth: true
                visible: !root.inThread && !root.singleFile && root.files.length > 0 && root.compact && !root.pickingFile
                spacing: Theme.spXs
                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredHeight: Theme.px(29)
                    verticalAlignment: Text.AlignVCenter
                    text: (root.file.path || I18n.t("review.files")) + "  ▾"
                    textFormat: Text.PlainText
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fsSm
                    color: filePick.hovered ? Theme.link : Theme.text
                    elide: Text.ElideLeft
                    ClickArea {
                        id: filePick
                        objectName: "review-pick-file"
                        label: I18n.t("review.findFile") + "  " + AppController.keyText("Ctrl+P")
                        tip: root.file.path + "\n" + label
                        onActivated: root.focusFiles()
                    }
                }
                IconButton {
                    objectName: "review-compact-viewed"
                    visible: root.files.length > 1 || root.morePages
                    enabled: !root.busy && !root.moved
                    glyph: root.viewed ? "✓" : "○"
                    label: I18n.t(root.viewed ? "review.unmark" : "review.mark")
                    onActivated: root.markFile(root.file.path)
                }
                IconButton {
                    objectName: "review-compact-find"
                    visible: fileView.ready && !fileView.windowed && fileView.doc.changeCount < 2
                    label: I18n.t("review.findCode") + "  " + AppController.keyText("Ctrl+F")
                    glyph: "⌕"
                    onActivated: fileView.search()
                }
            }
            RowLayout {
                visible: root.inThread && root.seekingPage > 0
                Layout.fillWidth: true
                Caption {
                    text: I18n.t("review.seeking").arg(root.seekingPage)
                }
                Item { Layout.fillWidth: true }
                PillButton {
                    objectName: "review-stop-seeking"
                    small: true
                    text: I18n.t("common.cancel")
                    onClicked: root.stopSeeking()
                }
            }
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 0
                spacing: Theme.spMd
                ColumnLayout {
                    id: browser
                    visible: (!root.inThread || root.splitDiscussion) && !root.singleFile && (!root.compact || root.pickingFile) && root.files.length > 0
                    objectName: "review-file-pane"
                    Layout.fillWidth: root.compact
                    Layout.preferredWidth: root.compact ? reviewBody.width : Math.min(Theme.px(310), Math.max(Theme.px(205), root.width * 0.225))
                    Layout.maximumWidth: Layout.preferredWidth
                    Layout.minimumWidth: 0
                    Layout.fillHeight: true
                    spacing: Theme.spXs
                    DesktopField {
                        id: fileQuery
                        objectName: "review-file-filter"
                        Layout.fillWidth: true
                        Layout.preferredHeight: Theme.px(34)
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        color: Theme.text
                        placeholderText: I18n.t("review.findFile")
                        placeholderTextColor: Theme.textMuted
                        leftPadding: lens.width + 2 * Theme.spMd
                        rightPadding: clearFile.visible ? clearFile.width + Theme.spSm
                                      : fileShortcut.visible ? fileShortcut.width + Theme.spLg : Theme.spMd
                        background: FieldFrame { color: Theme.panel2 }
                        Icon {
                            id: lens
                            anchors.left: parent.left
                            anchors.leftMargin: Theme.spMd
                            anchors.verticalCenter: parent.verticalCenter
                            name: "search"
                            size: Theme.fsSm
                            color: Theme.textMuted
                        }
                        Text {
                            id: fileShortcut
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.spMd
                            anchors.verticalCenter: parent.verticalCenter
                            text: AppController.keyText("Ctrl+P")
                            visible: !fileQuery.text && !fileQuery.activeFocus && fileQuery.width > Theme.px(200)
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                            color: Theme.textMuted
                        }
                        Keys.onEscapePressed: event => {
                            if (fileQuery.inputMethodComposing) { event.accepted = false; return; }
                            if (root.pickingFile && !fileQuery.text) root.finishPicking();
                            else {
                                fileQuery.clear();
                                fileList.forceActiveFocus(Qt.TabFocusReason);
                            }
                        }
                        function pick(finish) {
                            if (!fileList.count || root.busy) return;
                            fileList.selectEdge(1);
                            if (root.pickingFile && finish) root.finishPicking();
                            else fileList.forceActiveFocus(Qt.TabFocusReason);
                        }
                        Keys.onDownPressed: fileQuery.pick(false)
                        onAccepted: fileQuery.pick(true)
                        QQC.ToolTip.visible: hovered && !activeFocus
                        QQC.ToolTip.text: I18n.t("review.findFile") + "  " + AppController.keyText("Ctrl+P")
                        IconButton {
                            id: clearFile
                            visible: !!fileQuery.text
                            glyph: "×"
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.spXs
                            anchors.verticalCenter: parent.verticalCenter
                            label: I18n.t("review.clearFilter")
                            onActivated: {
                                fileQuery.clear();
                                fileQuery.forceActiveFocus(Qt.MouseFocusReason);
                            }
                        }
                    }
                    Caption {
                        visible: !fileList.count
                        text: I18n.t(root.morePages ? "review.noFileHere" : "review.noFile")
                    }
                    ListView {
                        id: fileList
                        objectName: "review-file-list"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumHeight: 0
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        spacing: Theme.sp2xs
                        activeFocusOnTab: true
                        Accessible.name: I18n.t("review.files")
                        property var folded: new Set()
                        readonly property var tree: Diff.fileTree(root.files, fileQuery.text, folded)
                        readonly property bool canJump: root.fileDiscussions.size > 0 && tree.all.some(file =>
                                (root.fileDiscussions.get(file) || []).some(note => note.id !== root.lineDiscussion))
                        model: tree.order
                        currentIndex: model.indexOf(root.fileIndex)
                        keyNavigationEnabled: false
                        function revealSelection() {
                            if (fileList.visible && currentIndex >= 0 && currentIndex < fileList.count)
                                fileList.positionViewAtIndex(currentIndex, ListView.Contain);
                        }
                        function toggleFolder(folder) {
                            if (!folder || tree.searching) return;
                            const next = new Set(folded);
                            if (next.has(folder)) next.delete(folder);
                            else next.add(folder);
                            folded = next;
                        }
                        function expandFile(index) {
                            const dir = Diff.directory((root.files[index] || {}).path || "");
                            if (folded.has(dir)) toggleFolder(dir);
                        }
                        function select(index) {
                            if (root.busy || index < 0 || index >= count) return;
                            const original = fileList.model[index];
                            if (tree.hidden.has(original)) return;
                            if (root.fileIndex !== original || root.backToCode) {
                                root.saveReading();
                                if (root.fileIndex === original) root.backToOrigin();
                                else {
                                    root.fileIndex = original;
                                    root.chooseFile();
                                }
                            }
                            fileList.positionViewAtIndex(index, ListView.Contain);
                        }
                        function advance(from, delta) {
                            for (let i = from; i >= 0 && i < count; i += delta) {
                                if (!tree.hidden.has(fileList.model[i])) {
                                    fileList.select(i);
                                    return;
                                }
                            }
                        }
                        function selectEdge(delta) {
                            if (!count) return;
                            const edge = delta > 0 ? 0 : count - 1;
                            if (tree.hidden.size === count) expandFile(fileList.model[edge]);
                            advance(delta > 0 ? 0 : count - 1, delta);
                        }
                        function walk(delta) {
                            if (currentIndex < 0) selectEdge(delta);
                            else advance(currentIndex + delta, delta);
                        }
                        Keys.onDownPressed: fileList.walk(1)
                        Keys.onUpPressed: fileList.walk(-1)
                        Keys.onRightPressed: root.finishPicking()
                        Keys.onReturnPressed: root.finishPicking()
                        Keys.onEnterPressed: root.finishPicking()
                        Keys.onPressed: event => {
                            if (event.key === Qt.Key_Home || event.key === Qt.Key_End) {
                                fileList.selectEdge(event.key === Qt.Key_Home ? 1 : -1);
                                event.accepted = true;
                            }
                        }
                        QQC.ScrollBar.vertical: ThinScrollBar {}
                        delegate: Column {
                            id: filename
                            required property int index
                            required property int modelData
                            readonly property string path: String((root.files[modelData] || {}).path || "")
                            readonly property string name: path.slice(path.lastIndexOf("/") + 1)
                            readonly property string type: {
                                const dot = name.lastIndexOf(".");
                                if (dot <= 0) return "";
                                const ext = name.slice(dot + 1).toLowerCase();
                                if (ext === "cpp" || ext === "cc" || ext === "cxx") return "C++";
                                return ext.length <= 3 ? ext.toUpperCase() : "";
                            }
                            readonly property string folder: fileList.tree.headings.get(modelData) || ""
                            readonly property bool folded: fileList.tree.hidden.has(modelData)
                            readonly property bool chosen: modelData === root.fileIndex
                            readonly property bool seen: reading.revision >= 0 && reading.viewed(path)
                            readonly property int conversations: (root.fileDiscussions.get(modelData) || []).length
                            width: Math.max(0, fileList.width - Theme.spSm)
                            Rectangle {
                                objectName: "review-directory-" + filename.modelData
                                visible: !!filename.folder
                                width: parent.width
                                height: folderText.implicitHeight + 2 * Theme.spSm
                                radius: Theme.radiusSm
                                color: folderClick.hovered ? Theme.panel2 : "transparent"
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: Theme.spXs
                                    anchors.rightMargin: Theme.spXs
                                    spacing: Theme.spSm
                                    Icon {
                                        visible: folderClick.enabled
                                        name: filename.folded ? "chevron-right" : "chevron-down"
                                        size: Theme.fsXs
                                        color: Theme.textMuted
                                    }
                                    Icon { name: "folder"; size: Theme.fsSm; color: Theme.textMuted }
                                    Text {
                                        id: folderText
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        text: filename.folder.replace(/\//g, " / ")
                                        textFormat: Text.PlainText
                                        color: Theme.textMuted
                                        elide: Text.ElideMiddle
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsSm
                                        font.weight: Theme.fwTitle
                                    }
                                }
                                ClickArea {
                                    id: folderClick
                                    enabled: !fileList.tree.searching
                                    label: I18n.t(filename.folded ? "review.expandFolder" : "review.collapseFolder").arg(filename.folder)
                                    onActivated: {
                                        const keyboard = keyboardFocused;
                                        fileList.toggleFolder(filename.folder);
                                        if (keyboard) fileList.forceActiveFocus(Qt.TabFocusReason);
                                    }
                                }
                            }
                            Rectangle {
                                objectName: "review-file-" + filename.modelData
                                visible: !filename.folded
                                width: parent.width
                                height: Math.max(Theme.px(34), nameText.implicitHeight + 2 * Theme.spSm)
                                radius: Theme.radiusMd
                                color: filename.chosen ? Theme.workFill : fileMouse.hovered ? Theme.panel2 : "transparent"
                                border.color: fileList.activeFocus && filename.chosen ? Theme.focusRing
                                            : filename.chosen ? Theme.workEdge : "transparent"
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: filename.path.includes("/") && filename.width >= Theme.px(230)
                                                        ? Theme.spLg : Theme.spSm
                                    anchors.rightMargin: Theme.spXs
                                    spacing: Theme.spXs
                                    Item {
                                        implicitWidth: filename.width >= Theme.px(230) ? Theme.px(28) : Theme.fsSm
                                        implicitHeight: Theme.fsSm
                                        Text {
                                            id: extension
                                            anchors.centerIn: parent
                                            visible: !!text && implicitWidth <= parent.width
                                            text: filename.type
                                            textFormat: Text.PlainText
                                            color: filename.chosen ? Theme.link : Theme.textMuted
                                            font.family: Theme.fontUi
                                            font.pixelSize: Theme.fsXs
                                            font.weight: Theme.fwTitle
                                        }
                                        Icon {
                                            anchors.centerIn: parent
                                            visible: !extension.visible
                                            name: "doc"
                                            color: filename.chosen ? Theme.link : Theme.textMuted
                                            size: Theme.fsSm
                                        }
                                    }
                                    Text {
                                        id: nameText
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        text: filename.name
                                        textFormat: Text.PlainText
                                        elide: Text.ElideMiddle
                                        color: filename.chosen ? Theme.textStrong : filename.seen ? Theme.textMuted : Theme.text
                                        font.family: Theme.fontUi
                                        font.weight: filename.chosen ? Theme.fwHeading : Theme.fwTitle
                                        font.pixelSize: Theme.fsSm
                                    }
                                    Row {
                                        visible: filename.conversations > 0
                                        spacing: Theme.sp2xs
                                        Icon {
                                            name: "message"
                                            color: Theme.link
                                            size: Theme.fsXs
                                            anchors.verticalCenter: parent.verticalCenter
                                        }
                                        Text {
                                            text: filename.conversations
                                            color: Theme.link
                                            font.family: Theme.fontUi
                                            font.pixelSize: Theme.fsXs
                                        }
                                    }
                                    Item { implicitWidth: fileMark.width }
                                }
                                ClickArea {
                                    id: fileMouse
                                    activeFocusOnTab: false
                                    label: [filename.path, filename.conversations
                                           ? I18n.t("review.fileThreads").arg(filename.conversations) : ""].filter(Boolean).join("\n")
                                    onActivated: {
                                        fileList.forceActiveFocus(Qt.MouseFocusReason);
                                        fileList.select(filename.index);
                                        if (root.pickingFile) root.finishPicking();
                                    }
                                }
                                IconButton {
                                    id: fileMark
                                    objectName: "review-mark-" + filename.modelData
                                    anchors.right: parent.right
                                    anchors.rightMargin: Theme.spXs
                                    anchors.verticalCenter: parent.verticalCenter
                                    enabled: !root.busy && !root.moved
                                    activeFocusOnTab: false
                                    revealed: filename.seen || filename.chosen || fileMouse.hovered || hot
                                    glyph: filename.seen ? "✓" : "○"
                                    restColor: "transparent"
                                    label: I18n.t(filename.seen ? "review.unmark" : "review.mark")
                                    onActivated: root.markFile(filename.path)
                                }
                            }
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        visible: root.files.length > 1
                        spacing: Theme.spXs
                        Caption {
                            objectName: "review-read-count"
                            Layout.fillWidth: true
                            text: I18n.t("review.seenCount").arg(root.viewedCount).arg(root.files.length)
                        }
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(3)
                            radius: Theme.radiusXs
                            color: Theme.panel3
                            Rectangle {
                                width: root.files.length ? parent.width * root.viewedCount / root.files.length : 0
                                height: parent.height
                                radius: parent.radius
                                color: Theme.accent
                            }
                        }
                    }
                    Caption {
                        objectName: "review-file-limit"
                        Layout.fillWidth: true
                        visible: !!root.version.limited || (root.morePages && !!root.version.totalFiles)
                        text: root.version.limited ? I18n.t("review.limited")
                             : I18n.t("review.filesLoaded").arg(root.files.length).arg(root.version.totalFiles || 0)
                    }
                    FilePages { Layout.alignment: Qt.AlignHCenter }
                }
                ReviewPatch {
                    id: fileView
                    objectName: "review-patch"
                    visible: root.splitDiscussion || (!root.inThread && (!root.compact || !root.pickingFile))
                    canExpand: root.canExpand
                    partial: root.file.partial === true
                    onExpand: root.requestPatch()
                    emptyReason: root.comparing && !root.files.length ? I18n.t("review.rangeEmpty")
                        : root.file.reason ? I18n.t("review.diff." + root.file.reason) : ""
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 0
                    Layout.minimumWidth: 0
                    path: root.file.path || ""
                    lines: root.fileRows(root.fileIndex)
                    comments: root.notesByLine
                    discussionRow: root.splitDiscussion ? root.pinnedPosition.at : -1
                    discussionHeight: root.splitDiscussion ? Math.ceil(returnBar.implicitHeight
                            + Theme.spXs + Math.max(Theme.px(128), notes.contentHeight)) : 0
                    busy: root.busy || root.moved || root.comparing
                    loading: !!root.pendingFile || (root.loading && !root.extending)
                    failed: root.failed
                    anchorRow: root.splitDiscussion ? root.pinnedPosition.at : root.anchoredRow
                    selection: root.selection
                    canComment: !root.comparing && root.target.canComment === true
                    showPath: root.singleFile || !root.compact
                    showFilename: browser.visible
                    showMark: (root.singleFile || !root.compact || root.splitDiscussion) && !root.comparing
                    marked: root.viewed
                    onMark: root.markFile(root.file.path)
                    onComment: row => root.chooseLine(row)
                    onRead: thread => root.openLineNote(thread)
                    onNextFile: step => {
                        if (root.backToCode) root.backToOrigin();
                        fileList.walk(step);
                    }
                }
                Item {
                    id: sideDock
                    visible: root.inThread && !root.splitDiscussion
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 0
                    Layout.minimumWidth: 0
                    ColumnLayout {
                        id: topicPanel
                        objectName: "review-topic-panel"
                        parent: root.splitDiscussion ? fileView.discussionDock : sideDock
                        anchors.fill: parent
                        visible: root.inThread
                        spacing: Theme.spXs
                        RowLayout {
                            id: returnBar
                            visible: root.backToCode
                            Layout.fillWidth: true
                            PillButton {
                                objectName: "review-back-to-code"
                                small: true
                                text: root.splitDiscussion ? I18n.t("review.collapseThread")
                                      : "← " + I18n.t(root.singleFile ? "review.returnToCode" : "review.returnToFiles")
                                actionHint: text + "  Esc"
                                onClicked: root.backToOrigin()
                            }
                            Caption {
                                text: root.splitDiscussion && root.pinnedThread && root.pinnedThread.line
                                      ? (root.pinnedThread.startLine
                                        ? I18n.t("review.atRange").arg(root.pinnedThread.startLine).arg(root.pinnedThread.line)
                                        : I18n.t("review.atLine").arg(root.pinnedThread.line))
                                      : root.pinnedThread && root.pinnedThread.place ? root.pinnedThread.place : I18n.t("review.one")
                                font.underline: anchorClick.hovered
                                color: root.splitDiscussion ? Theme.link : Theme.textMuted
                                ClickArea {
                                    id: anchorClick
                                    objectName: "review-pinned-anchor"
                                    enabled: root.splitDiscussion
                                    label: I18n.t("review.showLine")
                                    tip: root.pinnedThread && root.pinnedThread.place || ""
                                    onActivated: {
                                        fileView.center(root.pinnedPosition.at);
                                        fileView.focusCode();
                                    }
                                }
                                font.family: Theme.fontMono
                                elide: Text.ElideLeft
                                horizontalAlignment: Text.AlignRight
                                maximumLineCount: 1
                                Layout.minimumWidth: 0
                            }
                        }
                        Caption {
                            objectName: "review-incomplete-threads"
                            visible: !root.backToCode && !!root.target.discussionPartial
                            Layout.fillWidth: true
                            text: I18n.t("review.incompleteThreads")
                            wrapMode: Text.Wrap
                        }
                        ReviewFeed {
                            id: notes
                            onMovementEnded: {
                                if (root.threadId || root.backToCode) return;
                                const at = notes.indexAt(notes.width / 2, notes.contentY + Theme.spLg);
                                const topic = notes.ordered[at];
                                if (topic) {
                                    root._readDiscussion = topic.id;
                                    root._parkedDraft = false;
                                    rememberWork.restart();
                                }
                            }
                            function focusAtSelection() {
                                if (visible) notes.forceActiveFocus(Qt.TabFocusReason);
                            }
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: 0
                            Layout.minimumWidth: 0
                            discussions: root.discussions
                            pinnedId: root.lineDiscussion
                            alongside: root.splitDiscussion
                            waits: root.waits
                            target: root.target
                            postingHint: root.readReason
                            selected: root.threadId
                            contextFor: (thread, expanded) => root.threadContext(thread, expanded)
                            history: root.earlier
                            locked: root.busy || root.moved
                            fetching: root.loading
                            onCompose: thread => {
                                root.chooseThread(thread);
                                root.editHere();
                            }
                            blockedResolution: root.inThread && (root.needsCheck || root.oldDraft) ? root.threadId : ""
                            onResolve: thread => root.setThreadResolution(thread, "resolve")
                            onReopen: thread => root.setThreadResolution(thread, "reopen")
                            onEarlier: (thread, last, before) => AppController.fetchReviewHistory(root.taskId, root.targetKey, thread, last, before)
                            onInspectFile: thread => root.locateFile(thread)
                        }
                        Caption {
                            visible: !root.backToCode && !!root.threadId && !root.thread.id && !root.loading
                            text: I18n.t("review.missingThread")
                        }
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                visible: root.editing
                Caption {
                    text: root.inThread && root.thread.id
                          ? [root.authorOf(root.thread), root.place].filter(Boolean).join(" · ") : root.place
                    color: Theme.text
                    maximumLineCount: 1
                    elide: Text.ElideMiddle
                }
                PillButton {
                    objectName: "review-compose-keep"
                    visible: !root.uncertain && !root.lineUnconfirmed && !!draft.text.trim()
                    enabled: !root.busy
                    small: true
                    text: I18n.t("review.keepLocal")
                    onClicked: {
                        root.finishInput();
                        const stored = AppController.reviewDraft(root.taskId, root.targetKey, root.threadId);
                        if (stored.body !== draft.text || stored.head !== root.draftHead) {
                            root.failed = true;
                            root.feedback = I18n.t("review.draftChanged");
                            return;
                        }
                        root.collapseComposer();
                        root.failed = false;
                        root.feedback = I18n.t("review.draftKept");
                    }
                }
                IconButton {
                    objectName: "review-compose-close"
                    visible: !root.uncertain && (!draft.text.trim() || root.lineUnconfirmed)
                    glyph: "×"
                    label: I18n.t(draft.text.trim().length ? "review.keepLocal" : "review.hideDraft")
                    onActivated: root.collapseComposer()
                }
            }
            QQC.ScrollView {
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(Theme.px(100), Math.max(Theme.px(56),
                                         (root.shortFeed && QQC.Overlay.overlay ? QQC.Overlay.overlay.height : root.height) * 0.14))
                visible: root.editing && (!root.inThread || root.thread.reply === true || root.general || draft.text.length > 0)
                clip: true
                QQC.TextArea {
                    id: draft
                    objectName: "review-draft"
                    enabled: !!root.head && !root.busy && !root.localOnly
                    onEnabledChanged: if (enabled && root.composerFocus) Qt.callLater(root.focusComposer)
                    onVisibleChanged: if (visible && root.composerFocus) Qt.callLater(root.focusComposer)
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    Accessible.description: writeAccess.visible ? writeAccess.message : ""
                    placeholderText: I18n.t(root.decisionText && !root.target.canComment ? "review.decisionPlaceholder"
                                        : !root.target.canComment ? "review.draft"
                                                       : root.line ? "review.writeLine" : root.inThread ? "review.writeReply" : "review.writeComment")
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
                    readOnly: root.lineUnconfirmed
                    onTextChanged: {
                        root.storeDraft();
                        if (!root.restoring && root.visible && draft.activeFocus) rememberWork.restart();
                    }
                    onCursorPositionChanged: if (!root.restoring && root.visible && draft.activeFocus) rememberWork.restart()
                }
            }
            Caption {
                visible: text.length > 0
                color: root.failed || root.moved || root.oldDraft || root.uncertain ? Theme.warning : Theme.textMuted
                text: root.moved ? I18n.t("review.changed")
                      : root.comparing ? root.feedback || (root.compact || root.version.diverged || root.version.limited
                        || root.version.timeout || (root.version.partial && !root.morePages) ? root.comparisonDetails : "")
                      : root.lineUnconfirmed ? I18n.t("review.batchUnknown")
                      : root.uncertain && root.failed && root.feedback ? root.feedback
                      : root.needsCheck ? I18n.t("review.replyUnknown")
                      : root.oldDraft ? I18n.t("review.oldDraft").arg(root.draftHead.slice(0,12))
                      : root.uncertain ? I18n.t("review.replyMissing")
                      : root.feedback || (root.editing && !root.target.canComment && root.decisionText
                         ? I18n.t("review.decisionHint") : "")
            }
            DialogFooter {
                Layout.fillWidth: true
                inset: 0
                topGap: 0
                visible: !root.comparing && (root.editing || root.needsCheck || (root.canDecide && !reviewLayout.topApproval))
                PillButton {
                    id: checkReply
                    objectName: "review-reply-check"
                    visible: root.needsCheck
                    enabled: !root.busy && !root.moved && !!root.head && root.target.connected === true && root.target.key === root.targetKey
                    text: I18n.t("review.replyCheck")
                    primary: true
                    onClicked: AppController.publishReview(root.taskId, root.targetKey,
                        {action:"checkReply", head:root.head, thread:root.threadId, receipt:root.pendingReply.id})
                }
                PillButton {
                    id: reviewCurrent
                    objectName: "review-confirm-current-head"
                    visible: root.oldDraft && !root.needsCheck && !root.moved && !!root.head
                    text: I18n.t("review.keepDraft")
                    onClicked: { root.draftHead = root.head; root.storeDraft(); }
                }
                PillButton {
                    visible: root.lineUnconfirmed
                    enabled: !root.busy
                    text: I18n.t("review.inspectDraft")
                    onClicked: root.showDrafts(root.threadId)
                }
                PillButton {
                    visible: !root.lineUnconfirmed && !root.needsCheck && root.target.canComment === true && (root.line || (root.inThread && root.thread.reply === true))
                    enabled: root.canSend && !!draft.text.trim()
                    objectName: "review-compose-send"
                    solid: enabled
                    keyHint: enabled && root.width >= Theme.px(790) ? AppController.keyText("Ctrl+Enter") : ""
                    text: I18n.t(root.line ? "review.line" : root.uncertain ? "review.replyRetry" : "review.reply")
                    actionHint: text + (Qt.platform.os === "osx" ? "  ⌘↵" : "  Ctrl+Enter")
                    primary: true
                    onClicked: root.ask(root.line ? "line" : "reply")
                }
                PillButton {
                    visible: root.editing && (!root.inThread || root.general) && !root.line && root.target.canComment === true
                    enabled: root.canSend && !!draft.text.trim()
                    objectName: "review-post-general"
                    solid: enabled
                    text: I18n.t("review.comment")
                    actionHint: text + (Qt.platform.os === "osx" ? "  ⌘↵" : "  Ctrl+Enter")
                    onClicked: root.ask("comment")
                }
                PillButton {
                    visible: root.editing && root.decisionText
                    enabled: root.canSend && !!draft.text.trim()
                    objectName: "review-request-changes"
                    text: I18n.t("review.requestChanges")
                    onClicked: root.ask("requestChanges")
                }
                Item {
                    id: approvalBottom
                    visible: root.canDecide && !reviewLayout.topApproval
                    implicitWidth: approveButton.implicitWidth
                    implicitHeight: approveButton.implicitHeight
                    PillButton {
                        id: approveButton
                        parent: reviewLayout.topApproval ? approvalTop : approvalBottom
                        anchors.fill: parent
                        enabled: root.canSend
                        objectName: "review-approve"
                        small: reviewLayout.topApproval
                        text: I18n.t(!root.generalDraft ? "review.approve"
                                     : root.decisionText ? "review.approveText" : "review.approveOnly")
                        primary: true
                        onClicked: root.ask("approve")
                    }
                }
            }
        }
        // Keep access visible when the conversation or diff is scrolled,
        // next to the composer when one is open. Never offer a grant for
        // a historical diff, a detached draft or an unavailable revision.
        WriteAccessHint {
            id: writeAccess
            objectName: "review-write-access"
            visible: !root.localOnly && !root.ciOpen && !root.comparing && !root.moved
                     && (root.target.connected === true || !!root.postingPause) && root.target.open === true
                     && (root.postingOff || root.decisionsOff)
                     && (!root.draftsOpen || (!draftBox.saved.localKey && !!root.original))
            message: root.readReason
            actionName: "review-permissions"
            actionText: (root.canConfigure || !!root.postingPause) && AppController.currentView !== "settings"
                        && root.hostWindow && root.hostWindow.configureReviewAccess
                        ? I18n.t(root.postingPause ? "local.draft.connection"
                                 : root.readOnly && !root.editing && !root.draftsOpen ? "review.permissions"
                                 : root.postingOff ? "local.draft.settings" : "review.configureDecisions") : ""
            actionEnabled: !root.busy && !draftBox.blocked && root.target.key === root.targetKey
            onConfigure: root.openAccess()
        }
    }
}
