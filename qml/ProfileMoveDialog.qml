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

    property var taskIds: []
    property string query: ""
    property int current: 0
    property string ownerId: ""
    property var destination: null
    // Tracker cards among them stay where they are; said before Enter.
    property var _trackerKeys: []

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
                                                   && p.createdAt === destination.createdAt);
    }
    function select(index) {
        root.current = root.choices[index] ? index : -1;
        root.destination = root.choices[root.current] || null;
    }

    title: I18n.t("moveProfile.title")
    fact: {
        const ids = root.taskIds || [];
        if (ids.length === 1) {
            const t = AppController.taskById(ids[0]);
            return t && t.id ? t.id + " · " + (t.title || "") : ids[0];
        }
        return I18n.count(Math.max(0, ids.length - root._trackerKeys.length), "moveProfile.count");
    }
    factColor: (root.taskIds || []).length === 1 ? Theme.textMuted : Theme.textDim

    function openFor(ids) {
        root.ownerId = AppController.activeProfileId;
        root.taskIds = (ids || []).slice();
        const kept = [];
        for (const id of root.taskIds) {
            const t = AppController.taskById(id);
            if (t && t.ticket && t.ticket.provider) kept.push(t.ticket.key || t.id);
        }
        root._trackerKeys = kept;
        // Only tracker cards: nothing can move, so no picker with a Move
        // button that cannot happen (F1-new-6). The controller's refusal says
        // why at once — it moves nothing when every id is a tracker card.
        if (kept.length > 0 && kept.length === root.taskIds.length) {
            const all = AppController.profiles || [];
            for (let i = 0; i < all.length; i++) {
                if (all[i].id === AppController.activeProfileId) continue;
                AppController.moveTasksToProfile(root.taskIds, all[i].id);
                break;
            }
            return;
        }
        root.query = "";
        filterField.text = "";
        root.select(0);
        open();
        filterField.focusField();
    }

    function move(delta) {
        if (root.choices.length === 0) return;
        root.select(root.current < 0 ? 0 : (root.current + delta + root.choices.length) % root.choices.length);
    }

    function submit() {
        if (!root.opened) return;
        const p = root.choices[root.current];
        if (!p || !root.destination || p.id !== root.destination.id) return;
        if (root.ownerId !== AppController.activeProfileId) {
            root.close();
            AppController.showToast(I18n.t("profile.err.changed"));
            return;
        }
        const ids = root.taskIds;
        const result = AppController.moveTasksToProfile(ids, p.id);
        if (result.error && result.error !== "tracker") AppController.showToast(I18n.t("profile.err.changed"));
        root.close();
    }
    onAccepted: root.submit()

    DialogField {
        id: filterField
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
        Layout.preferredHeight: Math.min(root.choices.length * Theme.px(32),
                                         Math.max(Theme.px(64), (Overlay.overlay ? Overlay.overlay.height : 480) * 0.4))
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
            width: choicesList.width - Theme.spMd
            height: Theme.px(32)
            Rectangle {
                anchors.fill: parent
                radius: Theme.radiusSm
                color: row.on ? Theme.panel3 : "transparent"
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
                    text: I18n.count(row.modelData.tasks || 0, "moveProfile.count")
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.features: Theme.tabularNums
                    font.pixelSize: Theme.fsXs
                }
            }
            ClickArea {
                id: choose
                label: row.modelData.name || ""
                activeFocusOnTab: false
                role: Accessible.ListItem
                Accessible.selected: row.on
                onActivated: { root.select(row.index); root.submit(); }
            }
        }
    }

    Text {
        objectName: "profile-move-tracker"
        visible: root._trackerKeys.length > 0
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: I18n.t("moveProfile.trackerNote").arg(root._trackerKeys.slice(0, 3).join(", ")
              + (root._trackerKeys.length > 3 ? " +" + (root._trackerKeys.length - 3) : ""))
        color: Theme.textDim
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
            objectName: "profile-move-ok"
            enabled: root.current >= 0 && !!root.destination
            text: I18n.t("moveProfile.move")
            onClicked: root.submit()
        }
    ]
}
