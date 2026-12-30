pragma ComponentBehavior: Bound

import QtQuick
import "DesktopKeys.js" as DesktopKeys
import "PopupStack.js" as PopupStack
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp

// The standup draft (APP-170, X-Dlg-Recap): "Yesterday / Today / Blockers",
// built by AppController.standupDraft() from what Tabless already knows, in a
// field the person edits before copying it. Only edits go into the profile's
// local draft store. A shared recap must never replace a personal report.
Popup {
    PopupArrival { popup: root }
    id: root
    objectName: "standup-draft"
    modal: true
    Overlay.modal: ModalScrim {}
    focus: true
    anchors.centerIn: Overlay.overlay
    parent: Overlay.overlay
    padding: 0
    width: Theme.popupWidth(Theme.px(676), Overlay.overlay)
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    closePolicy: Popup.NoAutoClose
    Overlay.onPressed: if (PopupStack.isTopmost(root, Overlay.overlay)
            && PopupStack.pressedOutside(root, AppController.lastPressGlobalPos())) root.dismissTop()

    property string owner: ""
    property string heading: ""
    property bool weekly: false
    property string noteTitle: ""
    property string draftKey: ""
    property string _original: ""
    property string _stored: ""
    property int _storedCursor: 0
    property bool _conflict: false
    property bool _noteFailed: false
    readonly property bool edited: draftField.text !== root._original
    readonly property bool storageIssue: ["writeFailed", "unreadable", "tooNew"].includes(AppController.storageState)
    signal noteCreated(string id)
    Connections {
        target: Qt.application
        function onAboutToQuit() { if (root.visible) root._checkpoint(); }
    }
    Connections {
        target: AppController
        function onFlushEditorsRequested() { if (root.visible) root._checkpoint(); }
        function onAboutToChangeActiveNote() { if (root.visible) root._checkpoint(); }
        function onActiveProfileChanged() {
            if (!root.visible || root.owner === AppController.activeProfileId) return;
            discardPrompt.close();
            root.close();
        }
    }
    function showNow() {
        const day = Qt.formatDate(AppController.today, "yyyy-MM-dd");
        root.showReport(I18n.t("standup.title") + " · " + I18n.fmtDate(AppController.today, "dayMonth"), AppController.standupDraft(),
                        AppController.activeProfileId, false, "", day);
    }
    function showReport(title, markdown, profile, weekly = true, noteTitle = "", scope = "") {
        if (!profile || profile !== AppController.activeProfileId) return;
        if (root.visible) return;
        root.owner = profile;
        root.heading = title;
        root.weekly = weekly;
        root.noteTitle = noteTitle;
        root.draftKey = "report/" + (noteTitle ? "retro" : weekly ? "week" : "day") + "/" + (scope || title);
        root._original = markdown;
        root._load();
        root.open();
    }
    function _load(discardConflict = false) {
        const saved = Object.assign({}, AppController.captureDraftFor(root.owner, root.draftKey));
        if (discardConflict && saved.conflictingReport) {
            delete saved.conflictingReport;
            if (!AppController.saveCaptureDraft(root.owner, saved, root.draftKey, saved.text)) return;
        }
        root._stored = saved.text || "";
        root._storedCursor = saved.conflictingReport ? saved.conflictingReport.cursor : saved.cursor || 0;
        root._conflict = !!saved.conflictingReport;
        root._noteFailed = false;
        draftField.text = saved.conflictingReport ? saved.conflictingReport.text : root._stored || root._original;
        draftScroll.contentItem.contentY = 0;
        draftField.cursorPosition = Math.min(draftField.length, root._storedCursor);
        Qt.callLater(root._revealCursor);
        writeLater.stop();
    }
    function _revealCursor() {
        if (!root.opened || draftField.cursorPosition === 0) return;
        const view = draftScroll.contentItem as Flickable;
        if (!view) return;
        const rect = draftField.cursorRectangle;
        if (rect.y < view.contentY || rect.y + rect.height > view.contentY + view.height)
            view.contentY = Math.max(0, Math.min(view.contentHeight - view.height, rect.y - view.height / 2));
    }
    function _store() {
        writeLater.stop();
        if (root.owner !== AppController.activeProfileId || root._conflict) return false;
        const text = root.edited && draftField.text.trim() ? draftField.text : "";
        if (text === root._stored && (!text || draftField.cursorPosition === root._storedCursor)) return true;
        // Check the empty-to-new case as well. expectedText alone only
        // guards overwriting or clearing an already populated slot.
        if ((AppController.captureDraftFor(root.owner, root.draftKey).text || "") !== root._stored) {
            root._conflict = true;
            return false;
        }
        const next = text ? {text: text, cursor: draftField.cursorPosition} : {};
        root._conflict = !AppController.saveCaptureDraft(root.owner, next, root.draftKey, root._stored);
        if (!root._conflict) {
            root._stored = text;
            root._storedCursor = draftField.cursorPosition;
        }
        return !root._conflict;
    }
    // A profile switch or shutdown cannot wait for the user to resolve
    // a conflict. Keep both versions in the original profile's draft.
    function _checkpoint() {
        if (root._store() || !root._conflict || root.owner !== AppController.activeProfileId) return;
        const saved = AppController.captureDraftFor(root.owner, root.draftKey);
        const local = {text: draftField.text, cursor: draftField.cursorPosition};
        const keep = saved.text ? Object.assign({}, saved, {conflictingReport: local}) : local;
        AppController.saveCaptureDraft(root.owner, keep, root.draftKey, saved.text || "");
    }
    function dismissTop() {
        if (discardPrompt.visible) {
            discardPrompt.close();
        } else if (root._store()) {
            root.close();
        }
        return true;
    }
    // Colour only the headings already present in the generated draft.
    // The editor and the clipboard keep identical, editable plain text.
    function titleSpans() {
        const original = root._original;
        const text = draftField.text;
        if (!text || text.length > 64000 || !original || original.length > 64000) return [];
        const names = new Set(original.split(/\n\s*\n/).map(section => section.split("\n", 1)[0].replace(/ —$/, "")));
        let pos = 0;
        const spans = [];
        for (const line of text.split("\n")) {
            if (line && line.length <= 110 && (root.weekly ? /^#{1,4}\s/.test(line) : names.has(line.replace(/ —$/, "")))) {
                spans.push({ start: pos, end: pos + line.length, kind: "title" });
                if (spans.length >= 30) break;
            }
            pos += line.length + 1;
        }
        return spans;
    }
    function copy() {
        if (!root.owner || root.owner !== AppController.activeProfileId || !draftField.text.trim()) return;
        AppController.copyToClipboard(draftField.text);
        AppController.toast(I18n.t(root.noteTitle ? "settings.theme.copied" : (root.weekly ? "recap.copied" : "standup.copied")));
        root.dismissTop();
    }
    Timer {
        id: writeLater
        interval: 300
        onTriggered: root._store()
    }
    onAboutToHide: root._checkpoint()
    DiscardPrompt {
        id: discardPrompt
        fact: I18n.t("report.discard")
        onClosed: if (root.visible) draftField.forceActiveFocus()
    }

    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: 0
        Keys.onEscapePressed: (e) => {
            e.accepted = true;
            if (!e.isAutoRepeat) root.dismissTop();
        }
        RowLayout {
            Layout.topMargin: Theme.inset
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            spacing: Theme.spMd
            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                text: root.heading
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: Theme.text
                font.family: Theme.fontDisplay
                font.pixelSize: Theme.fsXl
                font.weight: Theme.fwHeading
                Accessible.role: Accessible.Heading
            }
            Text {
                visible: !root.noteTitle
                Layout.maximumWidth: root.availableWidth * 0.32
                text: AppController.profileById(root.owner).name || ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
        }
        Text {
            Layout.topMargin: Theme.spXs
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: root.noteTitle ? I18n.t("retro.noteTarget").arg(AppController.profileById(root.owner).name || root.owner)
                                 : I18n.t(root.weekly ? "recap.draft" : "standup.note")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
        }
        RowLayout {
            Layout.topMargin: Theme.spMd
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            visible: root.edited || root._noteFailed || root._conflict
            Text {
                objectName: "standup-draft-status"
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t(root._conflict ? "report.conflict" : root._noteFailed ? "report.failedNote"
                             : root.storageIssue ? "report.memory" : "standup.local")
                color: root._conflict || root._noteFailed || root.storageIssue ? Theme.danger : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }
            PillButton {
                objectName: "standup-draft-reset"
                visible: root.edited || root._conflict
                small: true
                text: I18n.t(root._conflict ? "report.reload" : "report.reset")
                onClicked: discardPrompt.ask(() => {
                    if (root.owner !== AppController.activeProfileId) return;
                    if (root._conflict) {
                            root._load(true);
                    } else {
                        draftField.text = root._original;
                        draftField.cursorPosition = 0;
                        root._store();
                    }
                })
            }
        }
        ScrollView {
            id: draftScroll
            Layout.topMargin: Theme.spLg
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(Theme.px(520), Math.max(Theme.px(120), draftField.implicitHeight + 2),
                                             root.parent ? root.parent.height * 0.55 : Theme.px(520))
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            clip: true
            TextArea {
                id: draftField
                ContextMenu.menu: TextEditMenu { editor: draftField }
                objectName: "standup-draft-text"
                Accessible.name: root.heading
                onTextChanged: if (root.visible) {
                    writeLater.restart();
                    refreshHeadings.restart();
                }
                SpanHighlighter {
                    id: headings
                    target: draftField.textDocument
                    colors: ({ title: Theme.accentStrong })
                }
                Timer {
                    id: refreshHeadings
                    interval: 160
                    onTriggered: headings.spans = root.titleSpans()
                }
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.Wrap
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                color: Theme.text
                selectByMouse: true
                // 12/14 padding, 22px lines (N-Dlg-Recap, R4-059).
                topPadding: Theme.spXl; bottomPadding: Theme.spXl
                leftPadding: Theme.px(14); rightPadding: Theme.px(14)
                TextLeading { target: draftField.textDocument; lineHeight: Math.round(draftField.font.pixelSize * 1.7) }
                background: Rectangle {
                    radius: Theme.radiusMd
                    color: Theme.panel2
                    border.width: 1
                    border.color: draftField.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.fieldBorder
                }
                Keys.onPressed: (e) => {
                    if (DesktopKeys.atEdge(draftField, e)) return;
                    if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && (e.modifiers & Qt.ControlModifier)) {
                        if (!e.isAutoRepeat) root.copy();
                        e.accepted = true;
                    }
                }
            }
        }
        DialogFooter {
            Layout.fillWidth: true
            PillButton {
                objectName: "standup-draft-close"
                text: I18n.t("common.close")
                onClicked: root.dismissTop()
            }
            PillButton {
                objectName: "retro-save-note"
                text: I18n.t("retro.saveNote")
                visible: root.noteTitle.length > 0
                enabled: copyBtn.enabled && visible
                onClicked: {
                    if (!enabled) return;
                    const id = AppController.saveBragDocumentNote(root.noteTitle, draftField.text);
                    if (id) {
                        root.close();
                        root.noteCreated(id);
                    } else {
                        root._noteFailed = true;
                    }
                }
            }
            PillButton {
                id: copyBtn
                objectName: "standup-draft-copy"
                text: I18n.t(root.noteTitle ? "retro.copyBrag" : (root.weekly ? "recap.copyMarkdown" : "standup.copy"))
                enabled: draftField.text.trim().length > 0 && root.owner === AppController.activeProfileId
                primary: true
                solid: Style.fills
                keyHint: !root.noteTitle && root.width >= Theme.px(438) ? AppController.keyText("Ctrl+Enter") : ""
                onClicked: root.copy()
            }
        }
    }
    onOpened: {
        headings.spans = root.titleSpans();
        draftField.forceActiveFocus();
        Qt.callLater(root._revealCursor);
    }
}
