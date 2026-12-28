pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import TodoCpp

// Shared by the plan, timer and pin actions. Keep the candidate list local
// to this opening, and resolve the selected identity again on activation.
Popup {
    id: picker
    objectName: "work-item-picker"
    property bool notes: false
    property bool openOnly: false
    property bool unscheduled: false
    property string sprintKey: ""
    property var day
    property var slot: null
    signal slotPicked(var choice)
    function slotLabel(row) {
        return row.minutes < row.total
            ? I18n.t("today.free.part").arg(I18n.fmtMinutes(row.minutes)).arg(I18n.fmtMinutes(row.total))
            : I18n.fmtMinutes(row.minutes);
    }
    property string selectedId: ""
    property string title: I18n.t(notes ? "ws.widget.chooseNote" : "ws.widget.chooseTask")
    property string _profileId: ""
    property var _notes: []
    property string _filter: ""
    property int _limit: 50
    property int _rev: 0
    signal picked(string id)
    property Item origin
    parent: Overlay.overlay
    margins: Theme.spSm
    width: Theme.popupWidth(416, Overlay.overlay)
    height: Math.max(100, Math.min(Theme.px(400), (Overlay.overlay ? Overlay.overlay.height : Theme.px(400)) - 2 * Theme.spMd))
    padding: Theme.spSm
    focus: true
    modal: true
    background: PopupSurface {}
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    PopupArrival { popup: picker }
    Overlay.modal: ModalScrim {}
    function showAt(anchor) {
        if (opened) return;
        origin = anchor;
        _profileId = AppController.activeProfileId;
        search.clear();
        debounce.stop();
        _filter = "";
        _limit = 50;
        _notes = notes ? AppController.recentNotes(0) : [];
        const p = anchor.mapToItem(parent, 0, 0);
        const below = p.y + anchor.height + Theme.spXs;
        x = Math.max(margins, Math.min(p.x, parent.width - width - margins));
        y = Math.max(margins, Math.min(parent.height - height - margins,
                 below + height <= parent.height - margins || p.y < height ? below : p.y - height - Theme.spXs));
        open();
    }
    function refresh() {
        if (!visible) return;
        if (_profileId !== AppController.activeProfileId) { close(); return; }
        if (notes) _notes = AppController.recentNotes(0);
        ++_rev;
    }
    function filterNow() {
        debounce.stop();
        const q = search.text.trim();
        if (q !== _filter) {
            _limit = 50;
            _filter = q;
            list.currentIndex = list.count ? 0 : -1;
            list.positionViewAtBeginning();
        }
    }
    function move(step) {
        filterNow();
        if (step > 0 && list.currentIndex + step >= list.count && result.more)
            expand();
        if (!list.count) return;
        list.currentIndex = Math.max(0, Math.min(list.count - 1, list.currentIndex + step));
        list.positionViewAtIndex(list.currentIndex, ListView.Contain);
    }
    function expand() {
        const previous = list.currentIndex;
        const top = list.contentY;
        _limit += 50;
        list.currentIndex = previous;
        list.contentY = top;
    }
    function selectAt(index) {
        if (!visible || index < 0 || !result.rows || index >= result.rows.length) return;
        const id = String(result.rows[index].id || "");
        if (!id || _profileId !== AppController.activeProfileId) { close(); return; }
        if (slot) {
            const pickedSlot = result.rows[index];
            close();
            slotPicked(pickedSlot);
            return;
        }
        if (notes ? AppController.notes.indexOfId(id) < 0 :
            !AppController.widgetTaskPage(Object.assign({}, request, { taskId: id }), 0, 1).total) {
            refresh();
            return;
        }
        close();
        picked(id);
    }
    onOpened: {
        search.forceActiveFocus(Qt.TabFocusReason);
        let index = 0;
        if (selectedId) index = Math.max(0, Array.prototype.findIndex.call(result.rows, row => row.id === selectedId));
        list.currentIndex = list.count ? index : -1;
        if (list.currentIndex >= 0) list.positionViewAtIndex(list.currentIndex, ListView.Contain);
    }
    onClosed: {
        debounce.stop();
        _notes = [];
        if (origin && origin.visible && origin.enabled && origin.Window.window && !origin.Window.window.activeFocusItem)
            origin.forceActiveFocus(Qt.OtherFocusReason);
        origin = null;
    }
    Connections {
        target: AppController
        enabled: picker.visible
        function onActiveProfileChanged() { picker.close(); }
    }
    readonly property var request: ({
        type: unscheduled ? "unscheduled" : "taskPicker",
        day: day || AppController.today,
        query: openOnly || unscheduled ? "is:open" : "",
        sprintKey: sprintKey,
        contains: _filter,
        sortBy: unscheduled ? "priority" : "manual"
    })
    readonly property var result: {
        void(_rev);
        if (!visible) return {rows: [], total: 0};
        if (slot) return AppController.todaySlotChoices(slot.day, slot.start, slot.end, slot.all, _limit, _filter);
        if (!notes) return AppController.widgetTaskPage(request, 0, _limit);
        const needle = _filter.toLocaleLowerCase();
        const matches = needle ? _notes.filter(n => [n.title,n.folder,n.id].join(" ").toLocaleLowerCase().includes(needle)) : _notes;
        return { rows: matches.slice(0, _limit), total: matches.length, more: matches.length > _limit };
    }
    Timer { id: debounce; interval: 90; onTriggered: picker.filterNow() }
    contentItem: ColumnLayout {
        spacing: Theme.spSm
        Text {
            Layout.fillWidth: true
            visible: !!picker.slot && !!picker.result.total
            text: {
                const row = visible && picker.result.rows ? picker.result.rows[0] : null;
                if (!row) return "";
                const hm = n => String(Math.floor(n / 60)).padStart(2, "0") + ":" + String(n % 60).padStart(2, "0");
                return AppController.profileById(row.profile).name + " · " + hm(row.first) + "–" + hm(row.last);
            }
            font.pixelSize: Theme.fsSm
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Theme.textMuted
        }
        DesktopField {
            id: search
            objectName: "work-item-filter"
            Layout.fillWidth: true
            placeholderText: picker.title
            Accessible.name: placeholderText
            color: Theme.text
            placeholderTextColor: Theme.textDim
            font.pixelSize: Theme.fsMd
            background: FieldFrame {}
            onTextChanged: debounce.restart()
            Keys.onEscapePressed: if (text.length) clear(); else picker.close()
            Keys.onDownPressed: picker.move(1)
            Keys.onUpPressed: picker.move(-1)
            Keys.onPressed: (event) => {
                if (inputMethodComposing) return;
                if (event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp) {
                    picker.move((event.key === Qt.Key_PageDown ? 1 : -1) * Math.max(1, Math.floor(list.height / Theme.px(40))));
                    event.accepted = true;
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    event.accepted = true;
                    if (!event.isAutoRepeat) {
                        picker.filterNow();
                        picker.selectAt(list.currentIndex);
                    }
                }
            }
        }
        ListView {
            id: list
            objectName: "work-item-choices"
            Layout.fillHeight: true
            Layout.fillWidth: true
            clip: true
            model: picker.result.rows
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {}
            delegate: Rectangle {
                id: row
                required property int index
                required property var modelData
                width: list.width
                height: Theme.px(40)
                radius: Theme.radiusSm
                color: ListView.isCurrentItem ? Theme.accentSoft : hit.hovered ? Theme.surfaceCardHover : "transparent"
                RowLayout {
                    anchors.fill: parent
                    anchors.margins: Theme.spSm
                    Text {
                        id: key
                        Layout.maximumWidth: row.width * 0.39
                        visible: text.length > 0
                        text: picker.slot ? picker.slotLabel(row.modelData) : String(row.modelData.folder || row.modelData.key || "")
                        textFormat: Text.PlainText
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.fsXs
                        color: Theme.textMuted
                        elide: Text.ElideMiddle
                    }
                    Text {
                        id: name
                        Layout.fillWidth: true
                        text: (picker.slot ? row.modelData.id + " · " : "") + String(row.modelData.title || row.modelData.id)
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: Theme.text
                        font.pixelSize: Theme.fsSm
                    }
                }
                ClickArea {
                    id: hit
                    activeFocusOnTab: false
                    role: Accessible.ListItem
                    label: (key.text + " " + name.text).trim()
                    showTip: name.truncated || key.truncated
                    onActivated: picker.selectAt(row.index)
                }
            }
            Text {
                anchors.centerIn: parent
                width: parent.width - 2 * Theme.spMd
                text: I18n.t(picker.unscheduled && !picker._filter ? "today.free.empty" : "settings.search.empty")
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
                color: Theme.textDim
                visible: list.count === 0
            }
        }
        PillButton {
            objectName: "work-item-more"
            visible: !!picker.result.more
            Layout.fillWidth: true
            text: I18n.t("ws.widget.moreMatches").arg(list.count).arg(picker.result.total || 0)
            onClicked: {
                const first = list.count;
                picker.expand();
                list.currentIndex = first;
                list.positionViewAtIndex(first, ListView.Beginning);
                search.forceActiveFocus(Qt.TabFocusReason);
            }
        }
    }
}
