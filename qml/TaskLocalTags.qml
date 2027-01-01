pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp
import "TaskFormDraft.js" as Form
import "Mention.js" as Mention

// My tags on a card (APP-239), typed with completion from the tags already in
// use: "#after-release #quick". They are mine — on any card, from any tracker
// — and never go to a tracker. "Manage" renames (onto an existing tag =
// merge), recolours or removes a tag on every card of the profile.
ColumnLayout {
    id: root
    objectName: "task-doc-tags-editor"

    property string taskId: ""
    property int rev: 0
    // Tags the card has now: [{id, color}].
    property var tags: []
    signal done()
    signal revealRequested(Item field)

    // Building the catalogue walks every task. A closed editor should
    // neither retain it nor rebuild it on unrelated task changes.
    readonly property var catalog: root.visible && !!root._form && root.rev >= 0 ? AppController.localTagCatalog() : []
    property bool _manage: false
    property int _pick: -1
    property var _form: null
    property var _baseline: []
    property string _original: ""
    property var _entries: []

    spacing: Theme.spXs

    function open() {
        if (!root.visible) return;
        if (root._form) {
            field.forceActiveFocus();
            root.revealRequested(tagsForm);
            return;
        }
        const form = Form.context(AppController, root.taskId, "tags");
        if (!form) return;
        const draft = Form.snapshot(AppController, form);
        root._baseline = draft.origin || root.tags.map(tag => root.stamp(tag.id));
        root._original = root.tags.map(tag => "#" + tag.id).join(" ") + (root.tags.length > 0 ? " " : "");
        field.text = draft.text || root._original;
        root._form = form;
        field.forceActiveFocus();
        field.cursorPosition = field.length;
        root.revealRequested(tagsForm);
    }
    function stamp(id) { return Qt.md5(String(id).toLowerCase()); }
    function stash() {
        stashTimer.stop();
        if (root._form && field)
            Form.store(AppController, root._form, field.text === root._original ? "" : field.text, root._baseline);
    }
    function closeEditor(keep) {
        if (root._form) {
            if (keep) root.stash();
            else Form.clear(AppController, root._form);
        }
        root._form = null;
        field.focus = false;
        root._manage = false;
        root._entries = [];
        root._original = "";
        root._baseline = [];
        field.text = "";
        changeAll.close();
    }
    function handleBack() {
        if (!root._form) return false;
        if (root._manage) {
            root._manage = false;
            field.forceActiveFocus();
            return true;
        }
        root.closeEditor(true);
        root.done();
        return true;
    }
    Timer { id: stashTimer; interval: 450; onTriggered: root.stash() }
    Component.onDestruction: root.stash()
    Connections { target: Qt.application; function onAboutToQuit() { root.stash(); } }
    Connections {
        target: AppController
        function onActiveProfileChanged() { root.closeEditor(true); }
    }
    onTaskIdChanged: root.closeEditor(true)
    onVisibleChanged: if (!visible && root._form) root.closeEditor(true)
    function commit() {
        if (!Form.current(AppController, root._form) || field.inputMethodComposing) return;
        // Apply just the user's changes to a fresh copy. Do not silently
        // resurrect a tag that was renamed or removed in the catalogue.
        const live = (AppController.taskById(root.taskId).localTags || []).map(tag => tag.id);
        const here = new Set(live.map(id => root.stamp(id)));
        const was = new Set(root._baseline);
        const ids = field.text.split(/[\s,]+/).map(w => w.replace(/^#+/, "")).filter(id =>
            id.length > 0 && (!was.has(root.stamp(id)) || here.has(root.stamp(id))));
        for (const id of live) if (!was.has(root.stamp(id))) ids.push(id);
        AppController.setTaskLocalTags(root.taskId, ids);
        root.closeEditor(false);
        root.done();
    }
    // The word being typed and the catalogue entries that start with it.
    readonly property string _word: {
        const m = field.text.slice(0, field.cursorPosition).match(/#?([^\s,#]*)$/);
        return m ? m[1].toLowerCase() : "";
    }
    readonly property var _matches: {
        if (!root._form || root._manage || field.inputMethodComposing) return [];
        const have = field.text.toLowerCase().split(/[\s,]+/).map(w => w.replace(/^#+/, ""));
        return root.catalog.filter(c => c.id.toLowerCase().startsWith(root._word)
                                   && (have.indexOf(c.id.toLowerCase()) < 0 || c.id.toLowerCase() === root._word)).slice(0, 6);
    }
    function complete(id) {
        const start = field.text.slice(0, field.cursorPosition).replace(/#?[^\s,#]*$/, "").length;
        const end = field.cursorPosition + field.text.slice(field.cursorPosition).match(/^[^\s,#]*/)[0].length;
        const suffix = end < field.length && /[\s,]/.test(field.text.charAt(end)) ? "" : " ";
        if (Mention.commit(field, start, end, "#" + id + suffix) < 0) return;
        root._pick = -1;
    }
    function enter(event) {
        event.accepted = !field.inputMethodComposing;
        if (!event.accepted || event.isAutoRepeat) return;
        if (root._pick >= 0 && root._pick < root._matches.length) root.complete(root._matches[root._pick].id);
        else root.commit();
    }

    GridLayout {
        id: tagsForm
        objectName: "task-doc-tags-form"
        Layout.fillWidth: true
        columns: root.width >= Theme.px(570) ? 2 : 1
        rowSpacing: Theme.spXs
        columnSpacing: Theme.spSm
        onHeightChanged: if (visible && root._form) root.revealRequested(tagsForm)
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spSm
            DesktopField {
                id: field
                Accessible.name: I18n.t("local.tags.key")
                objectName: "task-doc-tags-field"
                Layout.fillWidth: true
                placeholderText: I18n.t("local.tags.ph")
                placeholderTextColor: Theme.textDim
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                leftPadding: Theme.spSm
                background: Rectangle { radius: Theme.radiusMd; color: Theme.panel2; border.width: 1; border.color: field.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.border }
                onTextChanged: {
                    root._pick = -1;
                    if (root._form && !field.inputMethodComposing) stashTimer.restart();
                }
                onActiveFocusChanged: if (!activeFocus) root.stash()
                Keys.onDownPressed: root._pick = Math.min(root._pick + 1, root._matches.length - 1)
                Keys.onUpPressed: root._pick = Math.max(-1, root._pick - 1)
                Keys.onTabPressed: (e) => {
                    if (root._matches.length > 0 && (root._word || root._pick >= 0))
                        root.complete(root._matches[Math.min(root._matches.length - 1, Math.max(0, root._pick))].id);
                    else e.accepted = false;
                }
                Keys.onReturnPressed: (event) => root.enter(event)
                Keys.onEnterPressed: (event) => root.enter(event)
                Keys.onEscapePressed: root.handleBack()
            }
        }
        RowLayout {
            Layout.fillWidth: tagsForm.columns === 1
            spacing: Theme.spXs
            Text {
                objectName: "task-doc-tags-manage"
                textFormat: Text.PlainText
                text: root._manage ? I18n.t("local.tags.manageDone") : I18n.t("local.tags.manage")
                Layout.minimumHeight: Theme.px(24)
                verticalAlignment: Text.AlignVCenter
                color: manCA.hovered || manCA.keyboardFocused ? Theme.text : Theme.textMuted
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                ClickArea {
                    id: manCA
                    label: parent.text
                    onActivated: {
                        if (!root._manage) root._entries = root.catalog;
                        root._manage = !root._manage;
                        if (!root._manage) field.forceActiveFocus();
                    }
                }
            }
            Item { Layout.fillWidth: true }
            PillButton {
                objectName: "task-doc-tags-cancel"
                small: true
                text: I18n.t("common.cancel")
                onClicked: { root.closeEditor(false); root.done(); }
            }
            PillButton {
                objectName: "task-doc-tags-save"
                small: true
                primary: true
                text: I18n.t("common.save")
                onClicked: root.commit()
            }
        }
    }

    // Completion: the tags in use that start with what is typed.
    Flow {
        Layout.fillWidth: true
        spacing: Theme.spSm
        visible: root._matches.length > 0
        Repeater {
            id: completions
            model: root._matches
            delegate: Text {
                id: m
                required property var modelData
                required property int index
                objectName: "task-doc-tags-match-" + m.index
                width: Math.min(implicitWidth, parent.width)
                height: Math.max(implicitHeight, Theme.px(24))
                elide: Text.ElideRight
                verticalAlignment: Text.AlignVCenter
                textFormat: Text.PlainText
                text: "#" + m.modelData.id + "  " + m.modelData.count
                font.underline: root._pick === m.index
                color: root._pick === m.index || mCA.hovered || mCA.keyboardFocused ? Theme.text : Theme.textMuted
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                ClickArea { id: mCA; label: m.text; onActivated: { root.complete(m.modelData.id); field.forceActiveFocus(); } }
            }
        }
    }

    on_PickChanged: if (root._pick >= 0 && root._pick < completions.count)
        root.revealRequested(completions.itemAt(root._pick))

    // Every tag of the profile: colour, rename (merge), remove.
    Repeater {
        model: root._manage ? root._entries : []
        delegate: RowLayout {
            id: tagRow
            required property var modelData
            required property int index
            Layout.fillWidth: true
            spacing: Theme.spSm
            Rectangle {
                implicitWidth: Theme.px(22); implicitHeight: Theme.px(22)
                radius: Theme.radiusPill
                color: tagRow.modelData.color || "transparent"
                border.width: 1
                border.color: Theme.borderStrong
                ClickArea {
                    label: I18n.t("local.tags.color") + " · " + tagRow.modelData.id
                    // The next swatch of the palette, round and round.
                    onActivated: {
                        if (!Form.current(AppController, root._form)) return;
                        const sw = Theme.swatches;
                        const i = sw.indexOf(String(tagRow.modelData.color));
                        AppController.setLocalTagColor(tagRow.modelData.id, i + 1 < sw.length ? sw[i + 1] : "");
                        root._entries = root.catalog;
                    }
                }
            }
            DesktopField {
                id: tagName
                objectName: "task-doc-tag-name-" + tagRow.index
                Accessible.name: I18n.t("ticket.tag.editName").arg(tagRow.modelData.id)
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: tagRow.modelData.id
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                color: Theme.text
                padding: 0
                leftPadding: Theme.spXs
                background: Rectangle { radius: Theme.radiusSm; color: "transparent"; border.width: parent.activeFocus ? 1 : 0; border.color: Theme.focusRing }
                onAccepted: root.askChange(tagRow.modelData, text)
                Keys.onEscapePressed: {
                    if (text !== tagRow.modelData.id) text = tagRow.modelData.id;
                    else root.handleBack();
                }
            }
            PillButton {
                objectName: "task-doc-tag-rename-" + tagRow.index
                visible: tagName.text.trim().replace(/^#+/, "") !== tagRow.modelData.id
                small: true
                text: I18n.t("ticket.tag.renameAction")
                enabled: !!tagName.text.trim() && !tagName.inputMethodComposing
                onClicked: root.askChange(tagRow.modelData, tagName.text)
            }
            Text {
                textFormat: Text.PlainText
                text: String(tagRow.modelData.count)
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            Text {
                textFormat: Text.PlainText
                text: "×"
                Layout.minimumWidth: Theme.px(24)
                Layout.minimumHeight: Theme.px(24)
                verticalAlignment: Text.AlignVCenter
                horizontalAlignment: Text.AlignHCenter
                color: Theme.textMuted
                font.pixelSize: Theme.fsSm
                ClickArea { label: I18n.t("local.tags.delete") + " · " + tagRow.modelData.id; onActivated: root.askChange(tagRow.modelData, null) }
            }
        }
    }
    function askChange(tag, name) {
        if (!Form.current(AppController, root._form)) return;
        const next = name === null ? "" : name.trim().replace(/^#+/, "");
        if (next === tag.id) return;
        if (name !== null && (!next || /[\s,#]/.test(next))) {
            AppController.showToast(I18n.t("ticket.tag.invalid"));
            return;
        }
        changeAll.source = tag.id;
        changeAll.next = next;
        changeAll.count = tag.count;
        changeAll.open();
    }
    SmallDialog {
        id: changeAll
        objectName: "task-doc-tag-confirm"
        property string source: ""
        property string next: ""
        property int count: 0
        title: I18n.t(changeAll.next ? "ticket.tag.rename" : "ticket.tag.delete")
        fact: "#" + changeAll.source + (changeAll.next ? " → #" + changeAll.next : "")
              + "\n" + I18n.t("ticket.tag.scope").arg(changeAll.count)
        onOpened: tagCancel.forceActiveFocus()
        buttons: [
            PillButton { id: tagCancel; text: I18n.t("common.cancel"); onClicked: changeAll.close() },
            PillButton {
                objectName: "task-doc-tag-confirm-action"
                primary: true
                danger: !changeAll.next
                text: I18n.t(changeAll.next ? "ticket.tag.renameAction" : "ticket.tag.removeAction")
                onClicked: {
                    if (!Form.current(AppController, root._form)) return;
                    const live = AppController.localTagCatalog().find(t => t.id === changeAll.source);
                    changeAll.close();
                    if (!live || live.count !== changeAll.count) AppController.showToast(I18n.t("ticketForm.changed"));
                    else if (changeAll.next) AppController.renameLocalTag(changeAll.source, changeAll.next);
                    else AppController.deleteLocalTag(changeAll.source);
                    root._entries = root.catalog;
                }
            }
        ]
    }
}
