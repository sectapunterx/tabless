pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import TodoCpp

// A pick opens the task document's confirmation. A reply is usable only
// for the same query, task, account and revision shown when the picker opened.
Popup {
    id: root
    objectName: "tracker-assignee-picker"

    property var api: null
    property string taskId: ""
    property string current: ""
    signal picked(var who)

    property var users: []
    property string error: ""
    property bool searching: false
    property string _asked: ""
    property string _owner: ""
    property string _ticket: ""
    property string _preview: ""
    property int currentIndex: -1
    readonly property string query: field.text.trim()
    readonly property var rows: !root.query && root.current
        ? [{id:"", name:I18n.t("taskdoc.edit.unassign"), unassign:true}] : root.users
    readonly property var duplicates: {
        const labels = new Set();
        const repeated = new Set();
        for (const user of root.users) {
            if (labels.has(user.name)) repeated.add(user.name);
            labels.add(user.name);
        }
        return repeated;
    }
    function preview() {
        return String(AppController.trackerEditPreview(root.taskId, "assignee").key || "");
    }
    function valid() {
        return root.visible && root.taskId === root._ticket && root._owner === AppController.activeProfileId
            && root._preview === root.preview() && (root.api !== AppController || !!root._preview);
    }
    function openAt(anchor) {
        if (root.visible || !root.taskId) return;
        root._ticket = root.taskId;
        root._owner = AppController.activeProfileId;
        root._preview = root.preview();
        root.users = [];
        root.error = "";
        root.searching = false;
        root._asked = "";
        field.text = "";
        root.currentIndex = root.current ? 0 : -1;
        if (anchor) root.parent = anchor;
        root.open();
        root.reposition();
        field.forceActiveFocus(Qt.TabFocusReason);
    }
    function reposition() {
        const overlay = root.Overlay.overlay;
        const anchor = root.parent;
        if (!root.visible || !overlay || !anchor) return;
        const p = anchor.mapToItem(overlay, 0, 0);
        const below = p.y + anchor.height + Theme.spXs;
        const above = p.y - root.height - Theme.spXs;
        const y = below + root.height + root.margins <= overlay.height || above < root.margins ? below : above;
        const local = anchor.mapFromItem(overlay,
            Math.max(root.margins, Math.min(overlay.width - root.width - root.margins, p.x)),
            Math.max(root.margins, Math.min(overlay.height - root.height - root.margins, y)));
        root.x = Math.round(local.x);
        root.y = Math.round(local.y);
    }
    function schedule() {
        askTimer.stop();
        root._asked = "";
        root.users = [];
        root.error = "";
        root.currentIndex = !root.query && root.current ? 0 : -1;
        root.searching = root.visible && !!root.query && !field.inputMethodComposing;
        if (root.searching) askTimer.restart();
    }
    function _ask() {
        askTimer.stop();
        if (!root.valid() || !root.api) {
            root.close();
            return;
        }
        if (!root.query || field.inputMethodComposing) return;
        root._asked = root.query;
        root.searching = true;
        root.api.searchTrackerAssignees(root.taskId, root.query);
    }
    function _accept() {
        if (!root.opened || field.inputMethodComposing) return;
        if (!root.valid()) { root.close(); return; }
        if (askTimer.running || root.error || (root.query && root._asked !== root.query)) {
            root._ask();
            return;
        }
        if (root.searching) return;
        const r = root.rows[root.currentIndex];
        if (!r || (r.unassign ? !!root.query : (!r.id || root._asked !== root.query))) return;
        root.picked(r.unassign ? ({}) : ({id:String(r.id), name:String(r.name || r.id)}));
        root.close();
    }
    function _move(d) {
        if (root.rows.length === 0 || field.inputMethodComposing) return;
        root.currentIndex = Math.max(0, Math.min(root.rows.length - 1, root.currentIndex + d));
        list.positionViewAtIndex(root.currentIndex, ListView.Contain);
    }
    function _page(direction) {
        if (!root.rows.length || list.height <= 0 || field.inputMethodComposing) return;
        const edge = list.indexAt(1, list.contentY + (direction > 0 ? list.height - 1 : 1));
        // A partly visible entry still belongs to the next page. Keep it
        // in view instead of jumping over it when changing pages.
        const next = edge >= 0 ? (edge === root.currentIndex ? edge + direction : edge)
                              : direction > 0 ? root.rows.length - 1 : 0;
        root.currentIndex = Math.max(0, Math.min(root.rows.length - 1, next));
        list.positionViewAtIndex(root.currentIndex, direction > 0 ? ListView.Beginning : ListView.End);
    }

    onQueryChanged: root.schedule()
    onOpened: field.forceActiveFocus(Qt.TabFocusReason)
    onTaskIdChanged: if (visible && taskId !== _ticket) close()
    onCurrentChanged: if (visible) close()
    onHeightChanged: if (visible) Qt.callLater(root.reposition)
    onWidthChanged: if (visible) Qt.callLater(root.reposition)
    onAboutToHide: {
        askTimer.stop();
        root._asked = "";
        root.searching = false;
    }
    onClosed: {
        root.users = [];
        field.text = "";
        root.error = "";
        root._preview = "";
        root._ticket = "";
    }
    Connections {
        target: AppController
        enabled: root.visible
        function onActiveProfileChanged() { root.close(); }
        function onMrRevisionChanged() { if (!root.valid()) root.close(); }
    }
    Connections {
        target: root.api
        enabled: root.visible
        ignoreUnknownSignals: true
        function onTrackerAssigneesFound(taskId, query, users, error) {
            if (!root.searching || taskId !== root.taskId || query !== root._asked || query !== root.query) return;
            if (!root.valid()) { root.close(); return; }
            root.searching = false;
            root.error = error || "";
            root.users = root.error ? [] : (users || []).filter(user => user && user.id);
            root.currentIndex = root.users.length ? 0 : -1;
            list.positionViewAtBeginning();
        }
    }
    Timer { id: askTimer; interval: 350; onTriggered: root._ask() }

    modal: false
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    margins: Theme.spSm
    width: Theme.popupWidth(Theme.px(366), Overlay.overlay)
    height: Theme.popupHeight(Math.min(implicitHeight, Theme.px(400)), Overlay.overlay)
    padding: Theme.spSm
    background: PopupSurface {}

    contentItem: ColumnLayout {
        spacing: Theme.spXs
        DesktopField {
            id: field
            objectName: "tracker-assignee-field"
            Layout.fillWidth: true
            placeholderText: I18n.t("taskdoc.edit.assigneePh")
            Accessible.name: placeholderText
            Accessible.description: stateLabel.text || String((root.rows[root.currentIndex] || {}).name || "")
            placeholderTextColor: Theme.textDim
            color: Theme.text
            selectByMouse: true
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            background: FieldFrame {}
            onInputMethodComposingChanged: root.schedule()
            Keys.onPressed: event => {
                if (field.inputMethodComposing || event.modifiers !== Qt.NoModifier) return;
                if (event.key === Qt.Key_Down || event.key === Qt.Key_Up)
                    root._move(event.key === Qt.Key_Down ? 1 : -1);
                else if (event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp)
                    root._page(event.key === Qt.Key_PageDown ? 1 : -1);
                else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    if (!event.isAutoRepeat) root._accept();
                } else return;
                event.accepted = true;
            }
        }
        ScrollView {
            id: stateViewport
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: stateLabel.implicitHeight
            visible: stateLabel.text.length > 0
            contentWidth: availableWidth
            clip: true
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            Text {
                id: stateLabel
                objectName: "tracker-assignee-state"
                width: stateViewport.availableWidth
                textFormat: Text.PlainText
                text: root.error || (root.searching ? I18n.t("taskdoc.edit.searching")
                    : root.query && !root.rows.length ? I18n.t("taskdoc.edit.nobody")
                    : !root.rows.length ? I18n.t("taskdoc.edit.assigneeHint") : "")
                wrapMode: Text.Wrap
                color: root.error ? Theme.warning : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
        }
        ListView {
            id: list
            objectName: "tracker-assignee-results"
            visible: root.rows.length > 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: Math.min(Math.max(Theme.px(32), contentHeight), Theme.px(342))
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: root.rows
            currentIndex: root.currentIndex
            keyNavigationEnabled: false
            highlightMoveDuration: 0
            ScrollBar.vertical: ThinScrollBar {}
            delegate: Rectangle {
                id: who
                required property var modelData
                required property int index
                readonly property string name: String(who.modelData.name || who.modelData.id || "")
                readonly property string identity: {
                    if (who.modelData.unassign) return "";
                    const email = String(who.modelData.email || "");
                    const id = String(who.modelData.id || "");
                    return [email, !email || root.duplicates.has(who.name) ? id : ""]
                        .filter((part, i, all) => !!part && part !== who.name && all.indexOf(part) === i).join(" · ");
                }
                objectName: "tracker-assignee-row-" + who.index
                width: list.width - Theme.spSm
                implicitHeight: whoRow.implicitHeight + 2 * Theme.spSm
                radius: Theme.radiusSm
                color: who.index === root.currentIndex ? Theme.rowHighlight : whoCA.hovered ? Theme.panel2 : "transparent"
                border.width: who.index === root.currentIndex ? 1 : 0
                border.color: Theme.focusRing
                ColumnLayout {
                    id: whoRow
                    anchors.fill: parent
                    anchors.leftMargin: Theme.spSm
                    anchors.rightMargin: Theme.spSm
                    spacing: Theme.sp2xs
                    Text {
                        Layout.fillWidth: true
                        text: who.name
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: who.modelData.unassign ? Theme.textMuted : Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                    }
                    Text {
                        Layout.fillWidth: true
                        visible: !!who.identity
                        text: who.identity
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                }
                ClickArea {
                    id: whoCA
                    label: [who.name, who.identity].filter(Boolean).join(" · ")
                    showTip: false
                    activeFocusOnTab: false
                    onActivated: { root.currentIndex = who.index; root._accept(); }
                }
            }
        }
    }
}
