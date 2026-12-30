pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import "MarkdownSource.js" as Source
import TodoCpp

// Ctrl+Tab in Notes (dogfood 2026-10-20): the notes opened last, as a
// browser's tabs or an editor's files. A tap of Ctrl+Tab goes to the note
// before and a second tap comes back; with Ctrl held, every Tab steps one
// further (Shift+Tab one back) and letting go of Ctrl opens the marked
// note. Esc keeps the note that was open. The list shows itself only after
// a moment, so a quick tap does not flash it.
Popup {
    id: root
    objectName: "note-switcher"

    // [{ id, title, folder, fresh }], the open note first.
    property var entries: []
    readonly property var _hints: root.opened && root._drawn ? Source.noteHints(root.entries, AppController.notes) : ({})
    property int index: 0
    // The modifiers of the key that opened it: letting go of all of them
    // opens the marked note. None (a bare key bound): it opens at once.
    property int holdModifiers: Qt.ControlModifier
    property bool _drawn: false
    property Item _returnFocus: null
    property string _owner: ""

    signal chosen(string noteId)

    // False when there is nothing to switch to (no other note).
    function start(direction: int, holdMods: int): bool {
        const list = AppController.recentNotes(12);
        if (list.length < 2) return false;
        root._owner = AppController.activeProfileId;
        root.entries = list;
        root.holdModifiers = holdMods;
        root.index = direction < 0 ? list.length - 1 : 1;
        if (holdMods === 0) {
            root.chosen(list[root.index].id);
            return true;
        }
        root._returnFocus = root.parent && root.parent.Window ? root.parent.Window.activeFocusItem : null;
        root._drawn = false;
        drawTimer.restart();
        root.open();
        return true;
    }
    function step(delta: int) {
        if (root.entries.length === 0) return;
        root.index = (root.index + delta + root.entries.length) % root.entries.length;
    }
    function commit() {
        if (!root.opened) return;
        const e = root.entries[root.index];
        root._returnFocus = null;
        root.close();
        if (e && root._owner === AppController.activeProfileId && AppController.notes.indexOfId(e.id) >= 0)
            root.chosen(e.id);
    }
    function cancel() {
        if (!root.opened) return;
        const back = root._returnFocus;
        root._returnFocus = null;
        root.close();
        if (back && back.visible) back.forceActiveFocus();
    }
    function _holdKey(key: int): bool {
        return (key === Qt.Key_Control && (root.holdModifiers & Qt.ControlModifier))
            || (key === Qt.Key_Alt && (root.holdModifiers & Qt.AltModifier))
            || (key === Qt.Key_Meta && (root.holdModifiers & Qt.MetaModifier));
    }

    Connections {
        target: AppController
        function onActiveProfileChanged() {
            if (root._owner === AppController.activeProfileId) return;
            root._returnFocus = null;
            root.close();
            root.entries = [];
        }
    }

    Timer {
        id: drawTimer
        interval: 150
        onTriggered: root._drawn = true
    }

    modal: false
    focus: true
    // Esc is the list's own (cancel); a click elsewhere puts it away too.
    closePolicy: Popup.CloseOnPressOutside
    onClosed: drawTimer.stop()
    opacity: root._drawn ? 1 : 0
    readonly property int rowHeight: Theme.px(root.parent && root.parent.height < Theme.px(560) ? 32 : 38)
    padding: Theme.spSm
    width: Theme.popupWidth(Theme.px(486), root.parent)
    x: root.parent ? Math.round((root.parent.width - root.width) / 2) : 0
    y: root.parent ? Math.min(Theme.px(72), Math.max(Theme.spSm, (root.parent.height - height) / 2)) : Theme.spSm

    background: PopupSurface {}

    contentItem: Column {
        id: content
        focus: true
        spacing: 0

        // Every chord is the list's while it is up: Ctrl+K or Ctrl+W behind
        // it would act on a note nobody can see.
        Keys.onShortcutOverride: (event) => { event.accepted = true; }
        Keys.onPressed: (event) => {
            event.accepted = true;
            // The opening shortcut is disabled while this popup has focus.
            // Its next press still advances, even with a custom keymap.
            const matches = id => AppController.keyMatches(id, event.key, event.modifiers, event.text, event.nativeScanCode);
            if (matches("notes.recentBack")) { root.step(-1); return; }
            if (matches("notes.recent")) { root.step(1); return; }
            const back = event.key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier) !== 0;
            switch (event.key) {
            case Qt.Key_Tab:
            case Qt.Key_Backtab:
                root.step(back ? -1 : 1);
                return;
            case Qt.Key_Home:
                root.index = 0;
                return;
            case Qt.Key_End:
                root.index = Math.max(0, root.entries.length - 1);
                return;
            case Qt.Key_Down:
                root.step(1);
                return;
            case Qt.Key_Up:
                root.step(-1);
                return;
            case Qt.Key_Return:
            case Qt.Key_Enter:
                root.commit();
                return;
            case Qt.Key_Escape:
                root.cancel();
                return;
            case Qt.Key_Control:
            case Qt.Key_Shift:
            case Qt.Key_Alt:
            case Qt.Key_Meta:
                return;
            }
            // Any other key with the hold let go of: the marked note, as if
            // the release had come (it went to another window).
            if ((event.modifiers & root.holdModifiers) === 0) root.commit();
        }
        // Letting go of the held key (Ctrl) opens the marked note. Only that
        // release: a Tab's own release says nothing about Ctrl.
        Keys.onReleased: (event) => {
            event.accepted = true;
            if (root._holdKey(event.key)) root.commit();
        }

        Text {
            id: headline
            width: content.width
            leftPadding: Theme.spMd
            topPadding: Theme.spSm
            bottomPadding: Theme.spMd
            textFormat: Text.PlainText
            text: I18n.t("notes.switcher.title")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.weight: Theme.fwTitle
            font.pixelSize: Theme.fsSm
        }
        ListView {
            id: recent
            objectName: "note-switcher-list"
            width: content.width
            Accessible.role: Accessible.List
            Accessible.name: headline.text
            height: Math.min(root.rowHeight * count, Math.max(root.rowHeight,
                (root.parent ? root.parent.height : Theme.px(460)) - headline.height - 2 * (root.padding + Theme.spSm)))
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            keyNavigationEnabled: false
            currentIndex: root.index
            highlightMoveDuration: 0
            ScrollBar.vertical: ThinScrollBar { cue: true }
            model: root.entries
            delegate: Rectangle {
                id: row
                required property var modelData
                required property int index
                readonly property bool marked: row.index === root.index
                objectName: "note-switcher-row"
                width: Math.max(0, recent.width - (recent.contentHeight > recent.height ? Theme.spMd : 0))
                height: root.rowHeight
                radius: Theme.radiusMd
                color: row.marked ? Theme.workFill : hot.hovered ? Theme.surfaceCardHover : "transparent"
                border.color: row.marked ? Theme.workEdge : "transparent"
                Accessible.role: Accessible.ListItem
                Accessible.selected: row.marked
                Accessible.name: [title.text, folder.text].filter(Boolean).join(" · ")
                Accessible.onPressAction: row.choose()
                function choose() {
                    root.index = row.index;
                    root.commit();
                }
                HoverHandler { id: hot; cursorShape: Qt.PointingHandCursor }
                ToolTip.visible: hot.hovered && (title.truncated || folder.truncated)
                ToolTip.delay: 450
                ToolTip.text: row.Accessible.name
                Icon {
                    id: icon
                    anchors.left: parent.left
                    anchors.leftMargin: Theme.spMd
                    anchors.verticalCenter: parent.verticalCenter
                    name: "notebook"
                    size: Theme.fsMd
                    color: row.marked ? Theme.accentStrong : Theme.textMuted
                }
                Text {
                    id: title
                    anchors.left: icon.right
                    anchors.leftMargin: Theme.spMd
                    anchors.right: folder.left
                    anchors.rightMargin: Theme.spSm
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: row.modelData.title
                    elide: Text.ElideRight
                    color: row.marked ? Theme.textStrong : Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    font.weight: row.marked ? Theme.fwTitle : Theme.fwBody
                }
                Text {
                    id: folder
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.spSm
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: root._hints[row.modelData.id] || row.modelData.folder
                    width: Math.min(implicitWidth, row.width * 0.4)
                    elide: Text.ElideMiddle
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                TapHandler { onTapped: row.choose() }
            }
        }
    }
}
