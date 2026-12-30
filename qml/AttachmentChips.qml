pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// Attached files as a row of chips: what each is called, how big it is, and
// open / show in folder / remove. Used by the task editor (the task's own
// list) and the notes editor (the files the note links).
//
// Keyboard: every chip is one Tab stop. Enter or Space opens the file,
// Shift+Enter shows it in its folder, Delete or Backspace removes it. A file
// missing from the attachments folder is drawn as broken and cannot be
// opened; it can still be removed.
Flow {
    id: root

    // [{ id, name, sizeText, exists, isImage, … }] — from
    // AppController.taskAttachments / describeAttachments / markdownAttachments.
    property var model: []
    property bool removable: true
    // What "remove" means for the caller: the task editor detaches the file,
    // the notes editor takes the link out of the text.
    signal removeRequested(string attachmentId, string name)
    signal chipFocused(Item target)

    spacing: Theme.spSm

    // Opens through the controller, which asks first about a file that would
    // run something rather than show (a script, a program, a shortcut).
    function openLink(link, getMarkdown) {
        const match = /^attachments\/([0-9a-f]{32}(?:\.[a-z0-9]{1,12})?)(?:#L([1-9][0-9]{0,8})C([1-9][0-9]{0,8}))?$/.exec(link);
        if (!match) return false;
        const id = match[1];
        const chip = root.chipFor(id);
        let name = chip ? chip.attName : id;
        // Inline viewers have no chips. Read the source lazily, only for
        // actual attachments, and parse the line with the clicked anchor.
        if (!chip && typeof getMarkdown === "function") {
            const source = String(getMarkdown() || "");
            const at = source.indexOf(link);
            if (at >= 0) {
                const end = source.indexOf("\n", at);
                const line = source.slice(source.lastIndexOf("\n", at) + 1, end < 0 ? undefined : end);
                const file = AppController.markdownAttachments(line).find(f => f.id === id);
                // A custom label must not hide the file's real extension.
                const ext = id.lastIndexOf(".");
                if (file && ext >= 0 && String(file.name).toLowerCase().endsWith(id.slice(ext)))
                    name = String(file.name);
            }
        }
        if (match[2]) root._view(id, name, { line: Number(match[2]), column: Number(match[3]) });
        else root.open(id, name);
        return true;
    }
    function open(attachmentId, name) {
        const r = AppController.openAttachment(attachmentId, false);
        if (r === "confirm") root._askOpen(attachmentId, name || attachmentId);
        // A table or a text file: shown in the app (APP-315).
        else if (r === "view") root._view(attachmentId, name || attachmentId, {});
    }
    property var _viewer: null
    function _view(attachmentId, name, options) {
        if (!root._viewer) root._viewer = viewerComponent.createObject(root);
        root._viewer.show(attachmentId, name, options || {});
    }
    Component {
        id: viewerComponent
        FileViewerDialog {}
    }
    function reveal(attachmentId) {
        AppController.revealAttachment(attachmentId);
    }
    // The chip for an id, so a caller (or a test) can give it the keyboard.
    function chipFor(attachmentId) {
        for (let i = 0; i < rep.count; ++i) {
            const c = rep.itemAt(i);
            if (c && c.objectName === "att-chip-" + attachmentId) return c;
        }
        return null;
    }

    Repeater {
        id: rep
        model: root.model
        delegate: Rectangle {
            id: chip
            required property var modelData
            required property int index
            readonly property string attId: String(modelData.id || "")
            readonly property string attName: String(modelData.name || modelData.id || "")
            readonly property bool broken: !modelData.exists
            objectName: "att-chip-" + attId
            radius: Theme.radiusMd
            color: chipHover.hovered ? Theme.surfaceCardHover : Theme.surfaceCard
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            border.color: chip.broken ? Theme.danger : Theme.border
            border.width: 1
            readonly property bool compact: root.width > 0 && root.width < Theme.px(235)
            readonly property string hints: I18n.t(root.removable ? "att.chip.keys" : "att.chip.readKeys")
            implicitWidth: Math.min(root.width > 0 ? root.width : Infinity, chipRow.implicitWidth + 2 * Theme.spMd)
            implicitHeight: chipRow.implicitHeight + 2 * Theme.spXs
            activeFocusOnTab: true
            onActiveFocusChanged: if (activeFocus) root.chipFocused(chip)
            Accessible.role: Accessible.Button
            Accessible.name: chip.broken ? I18n.t("att.chip.missing").arg(chip.attName)
                                         : chip.attName + ", " + String(modelData.sizeText || "")
            Accessible.description: chip.broken ? (root.removable ? I18n.t("att.chip.remove") : "") : chip.hints
            Accessible.onPressAction: if (!chip.broken) root.open(chip.attId, chip.attName)
            QQC.ContextMenu.menu: AttachmentMenu {
                attachmentId: chip.attId
                fileName: chip.attName
                removable: root.removable
                onOpenRequested: root.open(chip.attId, chip.attName)
                onRemoveRequested: root.removeRequested(chip.attId, chip.attName)
            }
            Keys.onPressed: (event) => {
                const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter;
                if ((event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier)))) {
                    event.accepted = true;
                    if (!event.isAutoRepeat) chip.QQC.ContextMenu.menu.popup(chip, 0, chip.height);
                    return;
                }
                if ((enter || event.key === Qt.Key_Space) && event.isAutoRepeat) {
                    event.accepted = true;
                    return;
                }
                if (enter && (event.modifiers & Qt.ShiftModifier)) {
                    if (!chip.broken) root.reveal(chip.attId);
                    event.accepted = true;
                } else if (enter || event.key === Qt.Key_Space) {
                    if (!chip.broken) root.open(chip.attId, chip.attName);
                    event.accepted = true;
                } else if (root.removable && (event.key === Qt.Key_Delete || event.key === Qt.Key_Backspace)) {
                    // Once per press: the neighbour gets the keyboard, and a
                    // held key would take it too (IDIOT-TASKS-3).
                    event.accepted = true;
                    if (event.isAutoRepeat) return;
                    // The chip is about to go: hand the keyboard to a neighbour.
                    const next = chip.nextItemInFocusChain(true);
                    root.removeRequested(chip.attId, chip.attName);
                    if (next && next !== chip) next.forceActiveFocus(Qt.TabFocusReason);
                    event.accepted = true;
                }
            }
            HoverHandler { id: chipHover }
            FocusRing {}
            QQC.ToolTip.visible: chipHover.hovered || (chip.activeFocus && AppController.keyboardNavigation)
            QQC.ToolTip.delay: 500
            QQC.ToolTip.text: chip.broken ? I18n.t("att.chip.missing").arg(chip.attName)
                                         : (fileLabel.truncated || chip.compact ? chip.Accessible.name + "\n" : "") + chip.hints

            // The whole file target is clickable. Buttons inside chipRow
            // take precedence and the context menu owns the right button.
            MouseArea {
                id: openArea
                anchors.fill: parent
                enabled: !chip.broken
                acceptedButtons: Qt.LeftButton
                cursorShape: Qt.PointingHandCursor
                property string owner: ""
                property string pressedId: ""
                onPressed: {
                    openArea.owner = AppController.activeProfileId;
                    openArea.pressedId = chip.attId;
                }
                onClicked: if (openArea.owner === AppController.activeProfileId && openArea.pressedId === chip.attId)
                    root.open(chip.attId, chip.attName)
            }

            RowLayout {
                id: chipRow
                anchors.centerIn: parent
                width: Math.max(1, chip.width - 2 * Theme.spMd)
                spacing: chip.compact ? Theme.spXs : Theme.spSm
                Icon {
                    name: chip.broken ? "warning" : (chip.modelData.isImage ? "image" : "doc")
                    color: chip.broken ? Theme.danger : chipHover.hovered ? Theme.accentStrong : Theme.textMuted
                    size: Theme.px(15)
                }
                Text {
                    id: fileLabel
                    objectName: "att-name"
                    text: chip.attName
                    textFormat: Text.PlainText
                    color: chip.broken ? Theme.danger : Theme.text
                    font.family: Theme.fontUi
                    font.weight: Theme.fwTitle
                    font.pixelSize: Theme.fsSm
                    font.strikeout: chip.broken
                    elide: Text.ElideMiddle
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.maximumWidth: Theme.px(220)
                }
                Text {
                    visible: !chip.compact || chip.broken
                    textFormat: Text.PlainText
                    text: chip.broken ? I18n.t("att.chip.missingShort") : String(chip.modelData.sizeText || "")
                    color: chip.broken ? Theme.danger : Theme.textMuted
                    font.features: Theme.tabularNums
                    font.pixelSize: Theme.fsXs
                }
                ChipButton {
                    objectName: "att-reveal"
                    visible: !chip.broken
                    glyph: "folder"
                    tip: I18n.t("att.chip.reveal")
                    onActivated: root.reveal(chip.attId)
                }
                ChipButton {
                    objectName: "att-remove"
                    visible: root.removable
                    glyph: "close"
                    tip: I18n.t("att.chip.remove")
                    onActivated: root.removeRequested(chip.attId, chip.attName)
                }
            }
        }
    }

    // A glyph that acts on a click. Not a Tab stop of its own: the chip's keys
    // do the same, and three stops per file would make the row a slog.
    component ChipButton: Item {
        id: cb
        property string glyph
        property string tip
        signal activated()
        implicitWidth: Theme.px(24)
        implicitHeight: implicitWidth
        // Not a Tab stop, but a screen reader can still name and press it.
        Accessible.role: Accessible.Button
        Accessible.name: cb.tip
        Accessible.onPressAction: cb.activated()
        Icon {
            anchors.centerIn: parent
            size: Theme.px(15)
            name: cb.glyph
            color: cbMA.containsMouse ? Theme.text : Theme.textDim
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        }
        MouseArea {
            id: cbMA
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: cb.activated()
        }
        QQC.ToolTip.visible: cbMA.containsMouse
        QQC.ToolTip.delay: 400
        QQC.ToolTip.text: cb.tip
    }

    // "Open this file?" for a type that would run rather than show. Built on
    // first use rather than declared as a child: a child of a Flow is one of
    // the items it lays out.
    property var _confirm: null
    function _askOpen(attachmentId, name) {
        if (!root._confirm) root._confirm = confirmComponent.createObject(root);
        root._confirm.ask(attachmentId, name);
    }
    Component {
        id: confirmComponent
        AttachmentOpenDialog {}
    }
}
