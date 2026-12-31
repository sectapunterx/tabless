pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp
import "DesktopKeys.js" as DesktopKeys

// One queue for local and connected reviews. Selecting a row only
// previews it. Publication always requires explicitly checked comments.
ColumnLayout {
    id: box
    required property var review
    required property bool appending
    signal discard(var item)
    signal refresh(string preferred)
    property alias currentIndex: list.currentIndex
    readonly property var rows: review.draftRows
    readonly property var saved: rows[list.currentIndex] || ({})
    readonly property bool gitHub: review.target.provider === "github"
    readonly property bool canPost: !review.localOnly && !review.moved && !!review.head
            && review.target.connected === true && review.target.canComment === true
            && review.target.key === review.targetKey && (gitHub || review.target.provider === "gitlab")
    readonly property bool unconfirmed: !saved.localKey && !!saved.receipt
    readonly property bool blocked: review.busy || !!request
    readonly property bool stack: width < Theme.px(600)
    readonly property real naturalHeight: Theme.px(stack ? 208 : 145)
            + (batchChoice.visible ? batchChoice.implicitHeight + box.spacing : 0) + Math.max(Theme.px(71),
            Math.min(Theme.px(400), Math.max(preview.contentHeight, list.contentHeight))) + (notice.visible ? notice.implicitHeight : 0)
    property var selected: []
    readonly property var eligibleRows: rows.filter(row => eligible(row))
    readonly property var checkedKeys: new Set(selected)
    readonly property var included: eligibleRows.filter(row => checkedKeys.has(row.thread))
    readonly property bool allIncluded: eligibleRows.length > 0 && included.length === eligibleRows.length
    property var pending: null
    property string request: ""
    property string result: ""
    property bool warning: false
    spacing: Theme.spSm

    function eligible(row) {
        return box.canPost && !!row.path && !!row.oldPath && !!row.body.trim() && !row.localKey
            && !row.uncertain && row.page > 0 && row.head === review.head && !!row.base
            && row.base === review.version.base && row.start === (review.version.start || "")
            && !!row.target && row.target === review.version.target;
    }
    function toggle(row) {
        if (box.blocked || !box.eligible(row)) return;
        box.selected = box.selected.includes(row.thread)
            ? box.selected.filter(key => key !== row.thread) : box.selected.concat([row.thread]);
    }
    function selectLines(all) {
        if (box.blocked) return;
        box.selected = all ? box.eligibleRows.map(row => row.thread) : [];
    }
    function focusList() {
        list.forceActiveFocus(Qt.TabFocusReason);
        list.positionViewAtIndex(list.currentIndex, ListView.Contain);
    }
    function reset() {
        confirm.close();
        resolve.close();
        box.selected = [];
        box.pending = null;
        box.request = "";
        box.result = "";
        box.warning = false;
        summary.clear();
    }
    // A summary belongs to one exact selection. Do not copy a general
    // comment or another review's summary into an unrelated submission.
    readonly property bool pendingCurrent: !!pending?.items && review.visible && review.draftsOpen
        && pending.taskId === review.taskId && pending.targetKey === review.targetKey
        && pending.profile === AppController.activeProfileId && review.target.key === pending.targetKey
        && pending.provider === review.target.provider && pending.head === review.head
        && pending.base === review.version.base && pending.start === (review.version.start || "")
        && pending.target === review.version.target
    onPendingCurrentChanged: if (!box.pendingCurrent && confirm.visible) confirm.close()
    function storeSummary() {
        if (!confirm.visible || !box.pendingCurrent || !box.gitHub || !box.pending.summaryThread) return;
        const data = box.pending;
        AppController.saveReviewDraft(data.taskId, data.targetKey, data.summaryThread, data.head, summary.text);
    }
    function prepare() {
        if (box.blocked || !box.included.length || confirm.visible) return;
        const items = box.included.slice();
        const data = {taskId:review.taskId, targetKey:review.targetKey, profile:AppController.activeProfileId,
            provider:review.target.provider, head:review.head, base:review.version.base,
            start:review.version.start || "", target:review.version.target, items:items};
        if (box.gitHub) {
            data.summaryThread = "summary:" + JSON.stringify([data.head, data.base, data.start, data.target,
                items.map(row => row.thread).sort()]);
            const draft = AppController.reviewDraft(data.taskId, data.targetKey, data.summaryThread);
            summary.text = draft.head === data.head ? draft.body || "" : "";
        }
        box.pending = data;
        if (!box.pendingCurrent) return;
        confirm.open();
    }
    function send(data) {
        if (box.blocked || !data || !review.visible || !review.draftsOpen) return;
        box.request = "drafts-" + Date.now() + "-" + Math.random();
        box.result = "";
        AppController.publishReviewBatch(review.taskId, review.targetKey,
            Object.assign({}, data, {requestId:box.request}));
    }
    function finish(outcome, error) {
        const sent = outcome.sent || [];
        const unknown = outcome.unknown || [];
        const remaining = outcome.remaining || [];
        const messages = [];
        if (sent.length) messages.push(I18n.t(outcome.checking ? "review.foundCount" : "review.sentCount").arg(sent.length));
        if (remaining.length && sent.length) messages.push(I18n.t("review.unsentCount").arg(remaining.length));
        if (error) messages.push(error);
        else if (unknown.length) messages.push(I18n.t("review.batchUnknown"));
        if ((outcome.changed || []).length && !messages.includes(I18n.t("review.batchEdited")))
            messages.push(I18n.t("review.newEdits"));
        box.request = "";
        box.selected = [];
        box.warning = !!error || !!unknown.length;
        box.result = messages.join(" ");
        box.refresh(unknown[0] || remaining[0] || box.saved.thread || "");
    }
    function askReceipt(posted) {
        if (!box.unconfirmed || !box.saved.checked || box.blocked) return;
        box.pending = {posted:posted, item:box.saved};
        resolve.open();
    }

    Connections {
        target: AppController
        function onReviewBatchFinished(id, key, requestId, result, error) {
            if (!box.request || box.request !== requestId || id !== box.review.taskId || key !== box.review.targetKey) return;
            box.finish(result, error);
        }
    }

    component Label: Text {
        Layout.fillWidth: true
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        textFormat: Text.PlainText
        color: Theme.textMuted
        wrapMode: Text.Wrap
    }

    GridLayout {
        id: batchChoice
        visible: box.eligibleRows.length > 1
        Layout.fillWidth: true
        columns: box.width > Theme.px(420) ? 2 : 1
        rowSpacing: Theme.spXs
        columnSpacing: Theme.spSm
        PillButton {
            objectName: "review-batch-toggle-all"
            enabled: !box.blocked
            small: true
            text: I18n.t(box.allIncluded ? "review.clearLineDrafts" : "review.allLineDrafts")
            onClicked: box.selectLines(!box.allIncluded)
        }
        Label {
            text: I18n.t("review.selectedLineDrafts").arg(box.included.length).arg(box.eligibleRows.length)
        }
    }
    GridLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        columns: box.stack ? 1 : 2
        columnSpacing: Theme.spMd
        rowSpacing: Theme.spSm
        ListView {
            id: list
            objectName: "review-drafts-list"
            readonly property string currentText: box.saved.body ? box.review.draftLabel(box.saved) : ""
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: Theme.px(348)
            Layout.preferredHeight: Theme.px(140)
            Layout.maximumHeight: box.stack && box.rows.length <= 1 ? Theme.px(68) : Infinity
            Layout.minimumHeight: Theme.px(48)
            model: box.rows
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            activeFocusOnTab: true
            keyNavigationEnabled: true
            enabled: !box.review.jumpToDraft && !box.blocked
            Accessible.name: I18n.t("review.drafts")
            QQC.ScrollBar.vertical: ThinScrollBar {}
            spacing: Theme.sp2xs
            Keys.onPressed: event => {
                if (event.matches(StandardKey.SelectAll) && box.eligibleRows.length) {
                    event.accepted = true;
                    box.selectLines(true);
                }
            }
            Keys.onSpacePressed: e => { if (!e.isAutoRepeat && box.saved.body) box.toggle(box.saved); }
            Keys.onReturnPressed: e => { if (!e.isAutoRepeat && box.review.original) box.review.openOriginal(); }
            Keys.onEnterPressed: e => { if (!e.isAutoRepeat && box.review.original) box.review.openOriginal(); }
            delegate: Rectangle {
                id: row
                required property int index
                required property var modelData
                readonly property bool picked: box.checkedKeys.has(modelData.thread) && box.eligible(modelData)
                readonly property bool current: ListView.isCurrentItem
                width: list.width - Theme.spXs
                height: rowText.implicitHeight + 2 * Theme.spSm
                radius: Theme.radiusMd
                color: current ? Theme.workFill : pick.hovered ? Theme.surfaceCardHover : "transparent"
                border.color: current ? (list.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.workEdge) : "transparent"
                ClickArea {
                    id: pick
                    activeFocusOnTab: false
                    label: address.text + " · " + excerpt.text
                    onActivated: { list.currentIndex = row.index; list.forceActiveFocus(Qt.MouseFocusReason); }
                    onDoubleActivated: if (box.review.original) box.review.openOriginal()
                }
                RowLayout {
                    anchors.fill: parent
                    anchors.margins: Theme.spSm
                    spacing: Theme.spSm
                    Rectangle {
                        visible: box.eligible(row.modelData)
                        implicitWidth: Theme.px(19)
                        implicitHeight: implicitWidth
                        radius: Theme.radiusSm
                        border.color: choose.hovered || row.picked ? Theme.accent : Theme.textMuted
                        color: row.picked ? Theme.accent : Theme.panel
                        Text {
                            anchors.centerIn: parent
                            visible: row.picked
                            text: "✓"
                            font.pixelSize: Theme.fsSm
                            color: Theme.textOnAccent
                        }
                        ClickArea {
                            id: choose
                            objectName: "review-batch-choose-" + row.index
                            activeFocusOnTab: false
                            checkable: true
                            checked: row.picked
                            role: Accessible.CheckBox
                            label: I18n.t("review.includeLine").arg(address.text)
                            onActivated: { list.currentIndex = row.index; box.focusList(); box.toggle(row.modelData); }
                        }
                    }
                    ColumnLayout {
                        id: rowText
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: Theme.sp2xs
                        Label {
                            id: address
                            text: box.review.draftLabel(row.modelData)
                            wrapMode: Text.NoWrap
                            elide: Text.ElideMiddle
                            color: row.current ? Theme.textStrong : Theme.text
                            font.weight: Theme.fwTitle
                        }
                        Label {
                            id: excerpt
                            text: row.modelData.uncertain ? I18n.t("review.unconfirmed") : row.modelData.body.trim().replace(/\s+/g," ")
                            wrapMode: Text.NoWrap
                            elide: Text.ElideRight
                            color: row.modelData.uncertain ? Theme.warning : row.current ? Theme.text : Theme.textMuted
                        }
                    }
                }
            }
        }
        QQC.ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            Layout.minimumHeight: Theme.px(42)
            Layout.preferredHeight: Theme.px(135)
            Layout.preferredWidth: Theme.px(417)
            clip: true
            QQC.TextArea {
                id: preview
                objectName: "review-draft-preview"
                Accessible.name: list.currentText
                padding: Theme.spLg
                text: box.saved.body || ""
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.Wrap
                readOnly: true
                selectByMouse: true
                selectByKeyboard: true
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                onTextChanged: cursorPosition = 0
                Keys.onPressed: event => { DesktopKeys.atEdge(preview, event); }
                QQC.ContextMenu.menu: TextEditMenu { editor: preview }
                background: Rectangle {
                    color: Theme.surfaceCard
                    radius: Theme.radiusMd
                    border.color: preview.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.border
                }
            }
        }
    }

    Label {
        id: notice
        objectName: "review-batch-status"
        visible: !!text
        text: box.request ? I18n.t("review.verifying")
              : box.saved.localKey ? I18n.t("review.draftsLocal")
              : box.review.localOnly ? box.review.readReason
              : box.review.loading ? I18n.t("review.loading")
              : box.unconfirmed && box.saved.checked ? I18n.t("review.checkMissing")
              : box.result || (box.unconfirmed ? I18n.t("review.batchUnknown")
                  : box.review.failed && box.review.feedback ? box.review.feedback
                  : !box.review.original ? I18n.t("review.draftDetached")
                  : box.saved.head && box.saved.head !== box.review.head ? I18n.t("review.oldDraft").arg(box.saved.head.slice(0,12)) : "")
        color: box.unconfirmed || box.warning || box.review.failed ? Theme.warning : Theme.textMuted
    }
    Flow {
        Layout.fillWidth: true
        Layout.preferredHeight: implicitHeight
        spacing: Theme.spXs
        PillButton {
            objectName: "review-draft-open-original"
            small: box.stack
            visible: !!box.review.original && !box.unconfirmed
            text: I18n.t("review.draftOriginal")
            onClicked: box.review.openOriginal()
        }
        PillButton {
            objectName: "review-draft-reuse"
            small: box.stack
            visible: box.review.canReuse
            text: I18n.t(box.appending ? "review.draftAppend" : "review.draftReuse")
            actionHint: I18n.t("review.draftDestination").arg(box.review.place)
            onClicked: box.review.reuseSaved()
        }
        PillButton {
            objectName: "review-draft-copy"
            small: box.stack
            text: I18n.t("review.copy")
            enabled: !!box.saved.body
            onClicked: {
                AppController.copyToClipboard(box.saved.body);
                AppController.showToast(I18n.t("review.draftCopied"));
            }
        }
        PillButton {
            objectName: "review-draft-delete"
            small: box.stack
            danger: true
            visible: !box.unconfirmed
            enabled: !!box.saved.body && !box.blocked
            text: I18n.t("common.delete")
            onClicked: box.discard(box.saved)
        }
    }
    Flow {
        Layout.fillWidth: true
        Layout.preferredHeight: implicitHeight
        spacing: Theme.spXs
        visible: box.unconfirmed || box.included.length > 0
        PillButton {
            objectName: "review-batch-check"
            visible: box.unconfirmed
            small: box.stack
            enabled: !box.blocked && box.review.target.connected === true && !box.review.localOnly
            primary: true
            text: I18n.t("review.replyCheck")
            onClicked: box.send({check:true, items:[box.saved]})
        }
        PillButton {
            objectName: "review-batch-did-post"
            visible: box.unconfirmed && box.saved.checked === true
            small: box.stack
            enabled: !box.blocked
            text: I18n.t("review.postedAlready")
            onClicked: box.askReceipt(true)
        }
        PillButton {
            objectName: "review-batch-did-not-post"
            visible: box.unconfirmed && box.saved.checked === true
            small: box.stack
            enabled: !box.blocked
            text: I18n.t("review.retryLater")
            onClicked: box.askReceipt(false)
        }
        PillButton {
            objectName: "review-batch-prepare"
            small: box.stack
            visible: box.included.length > 0
            enabled: !box.blocked
            primary: true
            text: I18n.t("review.prepareCount").arg(box.included.length)
            onClicked: box.prepare()
        }
    }

    SmallDialog {
        id: confirm
        objectName: "review-batch-confirm"
        preferredWidth: Theme.px(600)
        title: I18n.t(box.gitHub ? "review.sendGitHub" : "review.sendGitLab")
        eyebrow: [box.review.sendTo, box.pending?.head?.slice(0,12)].filter(Boolean).join(" · ")
        fact: I18n.t(box.gitHub ? "review.oneReview" : "review.separateComments")
        onOpened: box.gitHub ? summary.forceActiveFocus(Qt.TabFocusReason) : cancel.forceActiveFocus(Qt.TabFocusReason)
        onAboutToHide: if (summary.activeFocus && summary.inputMethodComposing) InputMethod.commit()
        onClosed: summary.clear()
        onAccepted: confirm.close()
        Label {
            visible: box.gitHub
            text: I18n.t("review.summary")
        }
        QQC.ScrollView {
            visible: box.gitHub
            Layout.fillWidth: true
            Layout.preferredHeight: Theme.px(84)
            clip: true
            QQC.TextArea {
                id: summary
                objectName: "review-batch-summary"
                Accessible.name: I18n.t("review.summary")
                onTextChanged: box.storeSummary()
                selectByMouse: true
                wrapMode: TextEdit.Wrap
                textFormat: TextEdit.PlainText
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                placeholderText: I18n.t("review.summaryExample")
                placeholderTextColor: Theme.textMuted
                QQC.ContextMenu.menu: TextEditMenu { editor: summary }
                Keys.onPressed: event => { DesktopKeys.atEdge(summary, event); }
                background: Rectangle {
                    color: Theme.panel2
                    border.color: summary.activeFocus ? Theme.focusRing : Theme.border
                    radius: Theme.radiusMd
                }
            }
        }
        // Display the snapshot the user is about to submit. A second
        // controller-side comparison rejects edits made while this is open.
        Label {
            objectName: "review-batch-preview"
            text: (box.pending?.items || []).map(item => box.review.draftLabel(item) + "\n" + item.body).join("\n\n")
            color: Theme.text
        }
        buttons: [
            PillButton {
                id: cancel
                text: I18n.t("common.cancel")
                onClicked: confirm.close()
            },
            PillButton {
                objectName: "review-batch-publish"
                text: I18n.t(box.gitHub ? "review.publishReview" : "review.publishCount").arg(box.pending?.items?.length || 0)
                primary: true
                enabled: confirm.opened && !box.blocked && box.canPost && box.pendingCurrent
                    && !!box.pending?.items?.length && (!box.gitHub || !!summary.text.trim().length)
                onClicked: {
                    if (!enabled) return;
                    if (summary.inputMethodComposing) InputMethod.commit();
                    const request = Object.assign({}, box.pending, {summary:box.gitHub ? summary.text : ""});
                    if (box.gitHub) {
                        const saved = AppController.reviewDraft(request.taskId, request.targetKey, request.summaryThread);
                        if (!saved.summaryId || saved.body !== request.summary || saved.head !== request.head) {
                            AppController.showToast(I18n.t("review.draftChanged"));
                            return;
                        }
                        request.summaryId = saved.summaryId;
                    }
                    confirm.close();
                    box.send(request);
                }
            }
        ]
    }
    SmallDialog {
        id: resolve
        objectName: "review-batch-receipt"
        preferredWidth: Theme.px(515)
        title: I18n.t(box.pending?.posted ? "review.markPosted" : "review.allowRetry")
        eyebrow: box.pending?.item ? box.review.draftLabel(box.pending.item) : ""
        fact: I18n.t(box.pending?.posted ? "review.forgetSent" : "review.unlockComment")
            + "\n\n" + (box.pending?.item?.pendingBody || "")
        onOpened: receiptCancel.forceActiveFocus(Qt.TabFocusReason)
        onAccepted: resolve.close()
        buttons: [
            PillButton {
                id: receiptCancel
                text: I18n.t("common.cancel")
                onClicked: resolve.close()
            },
            PillButton {
                objectName: "review-batch-receipt-confirm"
                text: I18n.t(box.pending?.posted ? "review.markPostedShort" : "review.unlock")
                enabled: resolve.opened && !box.blocked && !!box.pending?.item?.receipt
                onClicked: {
                    if (!enabled) return;
                    const row = box.pending.item;
                    const posted = box.pending.posted;
                    resolve.close();
                    const ok = AppController.resolveReviewLine(box.review.taskId, box.review.targetKey, row.thread, row.receipt, posted);
                    box.warning = !ok;
                    box.result = I18n.t(!ok ? "review.draftChanged" : posted ? "review.markedPosted" : "review.unlocked");
                    box.refresh(row.thread);
                }
            }
        ]
    }
}
