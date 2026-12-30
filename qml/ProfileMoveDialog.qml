pragma ComponentBehavior: Bound
// "Перенести в профиль" (A5-14, sheet X/N-Dlg-Small): the task or the
// selection, the other profiles under a field that filters them; the arrows
// walk the list, Enter moves to the highlighted one, Esc leaves it. One undo
// step, in this profile and in the one it went to.
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp

SmallDialog {
    id: root
    objectName: "profile-move-dialog"

    preferredWidth: Theme.px(508)
    readonly property int rowHeight: Math.max(Theme.px(42), Theme.fsMd + Theme.spLg)
    property var taskIds: []
    property string originalTasks: ""
    property string singleTask: ""
    property string query: ""
    property int current: 0
    property string ownerId: ""
    property var destination: null
    // Tracker cards among them stay where they are; said before Enter.
    property var _trackerKeys: []

    readonly property bool singleDestination: !root.query && root.choices.length === 1
    readonly property string sourceName: String(((AppController.profiles || []).find(p => p.id === root.ownerId) || {}).name || "")
    readonly property var choices: {
        const q = root.query.trim().toLowerCase();
        const all = AppController.profiles || [];
        const out = [];
        for (let i = 0; i < all.length; i++) {
            const p = all[i];
            if (p.id === root.ownerId) continue;
            if (q.length > 0 && String(p.name || "").toLowerCase().indexOf(q) < 0) continue;
            out.push(p);
        }
        // A name that starts with what was typed first.
        if (q.length > 0)
            out.sort((a, b) => (String(a.name).toLowerCase().indexOf(q) === 0 ? 0 : 1)
                             - (String(b.name).toLowerCase().indexOf(q) === 0 ? 0 : 1));
        return out;
    }
    // A profile may be removed, renamed or reordered while the picker
    // is open. Never move to the new occupant of a previously selected row.
    onChoicesChanged: {
        if (!root.destination || !root.opened) return;
        root.current = root.choices.findIndex(p => p.id === destination.id && p.name === destination.name
                                                   && String(p.createdAt || "") === String(destination.createdAt || ""));
    }
    function select(index) {
        root.current = root.choices[index] ? index : -1;
        root.destination = root.choices[root.current] || null;
    }

    title: I18n.t("moveProfile.title")
    fact: {
        const ids = root.taskIds || [];
        if (root.singleTask) return root.singleTask;
        return I18n.count(Math.max(0, ids.length - root._trackerKeys.length), "moveProfile.count");
    }
    factColor: Theme.textMuted

    // The title, branch and tracker address identify what the user
    // selected. A removed row must never turn a move into a partial one.
    function snapshot(ids) {
        const tasks = [];
        const kept = [];
        let movable = "";
        for (const id of ids) {
            const t = AppController.taskById(id);
            if (!t || !t.id) return { signature: "", kept: [] };
            const ticket = t.ticket || {};
            if (ticket.provider) kept.push(ticket.key || t.id);
            else movable = t.title || t.id;
            tasks.push([id, t.title, t.branch, t.archived, ticket.createdAt, ticket.provider, ticket.key, ticket.url]);
        }
        return { signature: tasks.length ? JSON.stringify(tasks) : "", kept, single: tasks.length - kept.length === 1 ? movable : "" };
    }

    function openFor(ids) {
        root.ownerId = AppController.activeProfileId;
        root.taskIds = Array.from(new Set(ids || []));
        const source = root.snapshot(root.taskIds);
        root.originalTasks = source.signature;
        root.singleTask = source.single || "";
        root._trackerKeys = source.kept;
        if (!root.originalTasks) {
            AppController.showToast(I18n.t("moveProfile.sourceChanged"));
            return;
        }
        // Report the restriction directly. Asking the controller to move
        // everything to an arbitrary profile is not a read-only check.
        if (source.kept.length === root.taskIds.length) {
            AppController.showToast(I18n.t("moveProfile.trackerOnly"));
            return;
        }
        root.query = "";
        filterField.text = "";
        root.select(0);
        open();
        if (!root.singleDestination) filterField.focusField();
    }

    function move(delta) {
        if (root.choices.length === 0) return;
        root.select(root.current < 0 ? 0 : (root.current + delta + root.choices.length) % root.choices.length);
    }

    function submit() {
        if (!root.opened) return;
        const p = root.choices[root.current];
        if (!p || !root.destination || p.id !== root.destination.id || p.name !== root.destination.name
                || String(p.createdAt || "") !== String(root.destination.createdAt || "")) return;
        if (root.ownerId !== AppController.activeProfileId) {
            root.close();
            AppController.showToast(I18n.t("profile.err.changed"));
            return;
        }
        const ids = root.taskIds;
        if (root.snapshot(ids).signature !== root.originalTasks) {
            root.close();
            AppController.showToast(I18n.t("moveProfile.sourceChanged"));
            return;
        }
        const result = AppController.moveTasksToProfile(ids, p.id);
        if (result.error && result.error !== "tracker") AppController.showToast(I18n.t("profile.err.changed"));
        root.close();
    }
    onAccepted: root.submit()
    onOpened: if (root.singleDestination) moveButton.forceActiveFocus(Qt.TabFocusReason)

    DialogField {
        id: filterField
        visible: !root.singleDestination
        fieldName: "profile-move-filter"
        label: I18n.t("moveProfile.field")
        placeholderText: I18n.t("moveProfile.ph")
        onTextChanged: { root.query = filterField.text; root.select(0); }
        onAccepted: root.submit()
        // The field keeps the keyboard; the arrows walk the list from it.
        Connections {
            target: filterField.input.Keys
            function onPressed(event) {
                if (filterField.input.inputMethodComposing || event.modifiers !== Qt.NoModifier) return;
                if (event.key !== Qt.Key_PageUp && event.key !== Qt.Key_PageDown
                        && (filterField.text.length || (event.key !== Qt.Key_Home && event.key !== Qt.Key_End))) return;
                event.accepted = true;
                root.select(choicesList.destination(event.key));
            }
        }
        Keys.onDownPressed: event => { if (!filterField.input.inputMethodComposing) root.move(1); else event.accepted = false; }
        Keys.onUpPressed: event => { if (!filterField.input.inputMethodComposing) root.move(-1); else event.accepted = false; }
    }

    Text {
        objectName: "profile-move-none"
        visible: root.choices.length === 0
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: I18n.t("moveProfile.none")
        color: Theme.textDim
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsMd
        wrapMode: Text.Wrap
    }

    ChoiceList {
        id: choicesList
        objectName: "profile-move-list"
        visible: root.choices.length > 0
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(root.choices.length * root.rowHeight,
                                         Math.max(2 * root.rowHeight, (Overlay.overlay ? Overlay.overlay.height : 480) * 0.4))
        activeFocusOnTab: false
        keyNavigationEnabled: false
        currentIndex: root.current
        model: root.choices
        delegate: Item {
            id: row
            required property var modelData
            required property int index
            readonly property bool on: row.index === root.current
            objectName: "profile-move-row-" + row.modelData.id
            width: Math.max(0, choicesList.width - (choicesList.contentHeight > choicesList.height ? Theme.spMd : 0))
            height: root.rowHeight
            Rectangle {
                anchors.fill: parent
                radius: Theme.radiusMd
                color: row.on ? Theme.workFill : choose.hovered ? Theme.rowHighlight : "transparent"
                border.color: row.on ? Theme.workEdge : "transparent"
            }
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.spMd
                anchors.rightMargin: Theme.spMd
                spacing: Theme.spMd
                Rectangle {
                    implicitWidth: Theme.spSm
                    implicitHeight: Theme.spSm
                    radius: width / 2
                    color: Theme.profileInk(row.modelData.color)
                }
                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    Layout.minimumWidth: 0
                    text: row.modelData.name || ""
                    elide: Text.ElideMiddle
                    ToolTip.visible: truncated && choose.hovered
                    ToolTip.text: text
                    ToolTip.delay: 450
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    font.weight: row.on ? Theme.fwTitle : Theme.fwBody
                }
                Text {
                    textFormat: Text.PlainText
                    visible: row.width > Theme.px(246)
                    text: I18n.count(row.modelData.tasks || 0, "moveProfile.count")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.features: Theme.tabularNums
                    font.pixelSize: Theme.fsSm
                }
                Icon { name: "check"; size: Theme.fsMd; color: Theme.text; opacity: row.on ? 1 : 0 }
            }
            ClickArea {
                id: choose
                label: row.modelData.name || ""
                activeFocusOnTab: false
                role: Accessible.ListItem
                Accessible.selected: row.on
                onActivated: {
                    root.select(row.index);
                    if (root.singleDestination) moveButton.forceActiveFocus(Qt.MouseFocusReason);
                    else filterField.input.forceActiveFocus(Qt.MouseFocusReason);
                }
                onDoubleActivated: if (row.on) root.submit()
            }
        }
    }

    Text {
        objectName: "profile-move-tracker"
        visible: root._trackerKeys.length > 0
        Layout.fillWidth: true
        textFormat: Text.PlainText
        readonly property string keys: root._trackerKeys.slice(0, 3).join(", ")
            + (root._trackerKeys.length > 3 ? " +" + (root._trackerKeys.length - 3) : "")
        text: root.sourceName ? I18n.t(root._trackerKeys.length === 1 ? "moveProfile.oneInSource" : "moveProfile.trackerInSource")
                                 .arg(root.sourceName).arg(keys)
                             : I18n.t("moveProfile.trackerNote").arg(keys)
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        wrapMode: Text.Wrap
    }

    buttons: [
        PillButton {
            objectName: "profile-move-cancel"
            text: I18n.t("common.cancel")
            onClicked: root.close()
        },
        PillButton {
            id: moveButton
            objectName: "profile-move-ok"
            enabled: root.current >= 0 && !!root.destination
            primary: true
            text: I18n.t("moveProfile.move")
            actionHint: root.destination ? text + " · " + root.destination.name : text
            onClicked: root.submit()
        }
    ]
}
