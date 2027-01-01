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
    property string taskQuery: ""
    property bool unscheduled: false
    property string sprintKey: ""
    property var day
    property var slot: null
    signal slotPicked(var choice)
    function slotLabel(row) {
        if (!row.estimate || row.logged >= row.estimate) return I18n.fmtMinutes(row.minutes);
        return row.minutes < row.total
            ? I18n.t("today.free.part").arg(I18n.fmtMinutes(row.minutes)).arg(I18n.fmtMinutes(row.total))
            : I18n.fmtMinutes(row.minutes);
    }
    function reason(row) {
        if (!picker.slot) return "";
        const parts = [];
        if (row.waiting) {
            const count = (row.blockers || []).length;
            parts.push(row.firstBlocker ? I18n.t("plan.waits").arg(row.firstBlocker) + (count > 1 ? " +" + (count - 1) : "")
                                        : I18n.t("editor.state.blocked"));
        } else if (row.releases > 0) parts.push(I18n.count(row.releases, "plan.enables"));
        if (!row.estimate) parts.push(I18n.t("plan.free"));
        else if (row.logged >= row.estimate) parts.push(I18n.t("plan.over"));
        else if (row.logged) parts.push(I18n.t("plan.left").arg(I18n.fmtMinutes(row.total)));
        return parts.join(" · ");
    }
    property string selectedId: ""
    property string excludeId: ""
    property string title: I18n.t(notes ? "ws.widget.chooseNote" : "ws.widget.chooseTask")
    property string _profileId: ""
    property var _notes: []
    property string _filter: ""
    readonly property int pageSize: 50
    property int _limit: pageSize
    property int _rev: 0
    signal picked(string id)
    property Item origin
    parent: Overlay.overlay
    margins: Theme.spSm
    width: Theme.popupWidth(Theme.px(slot ? 494 : 416), Overlay.overlay)
    height: Theme.popupHeight(Theme.px(400), Overlay.overlay)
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
        _limit = pageSize;
        _notes = notes ? AppController.recentNotes(0) : [];
        reposition();
        open();
    }
    Connections {
        target: picker.parent
        enabled: picker.visible
        function onWidthChanged() { Qt.callLater(picker.reposition); }
        function onHeightChanged() { Qt.callLater(picker.reposition); }
    }
    onWidthChanged: if (visible) Qt.callLater(picker.reposition)
    onHeightChanged: if (visible) Qt.callLater(picker.reposition)
    function reposition() {
        const anchor = origin;
        if (!anchor || !parent || anchor.Window.window !== parent.Window.window) return;
        const p = anchor.mapToItem(parent, 0, 0);
        const below = p.y + anchor.height + Theme.spXs;
        x = Math.max(margins, Math.min(p.x, parent.width - width - margins));
        y = Math.max(margins, Math.min(parent.height - height - margins,
                 below + height <= parent.height - margins || p.y < height ? below : p.y - height - Theme.spXs));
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
            _limit = pageSize;
            _filter = q;
            restoreCursor();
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
        _limit += pageSize;
        list.currentIndex = previous;
        list.contentY = top;
    }
    function selectAt(index) {
        if (!visible || index < 0 || !result.rows || index >= result.rows.length) return;
        const id = String(result.rows[index].id || "");
        if (!id || _profileId !== AppController.activeProfileId) { close(); return; }
        // A mouse click can beat the debounce. Recheck that exact row
        // against the new filter before delivering the selection.
        if (search.text.trim() !== _filter) {
            filterNow();
            index = result.rows.findIndex(row => row.id === id);
            if (index < 0) return;
        }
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
        restoreCursor();
    }
    function restoreCursor() {
        const index = selectedId && !_filter ? result.rows.findIndex(row => row.id === selectedId) : -1;
        list.currentIndex = list.count ? Math.max(0, index) : -1;
        if (list.currentIndex > 0) list.positionViewAtIndex(list.currentIndex, ListView.Contain);
        else list.positionViewAtBeginning();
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
        query: taskQuery || (openOnly || unscheduled ? "is:open" : ""),
        sprintKey: sprintKey,
        contains: _filter,
        sortBy: unscheduled ? "priority" : "manual"
    })
    // Make an existing selection reachable even when it falls beyond
    // the first page. Keep it in the same place when the page grows.
    function withSelection(page) {
        if (!selectedId || _filter || !page.rows) return page;
        const i = page.rows.findIndex(r => r.id === selectedId);
        if (i >= 0 && i < pageSize || i < 0 && !page.more) return page;
        const row = i >= 0 ? page.rows[i] : notes ? _notes.find(n => n.id === selectedId)
            : AppController.widgetTaskPage(Object.assign({}, request, { taskId: selectedId }), 0, 1).rows[0];
        if (!row) return page;
        const rows = [row].concat(page.rows.filter(r => r.id !== selectedId)).slice(0, _limit);
        return Object.assign({}, page, { rows: rows });
    }
    readonly property var result: {
        if (!visible || _rev < 0) return {rows: [], total: 0};
        if (slot) return AppController.todaySlotChoices(slot.day, slot.start, slot.end, slot.all, _limit, _filter);
        if (!notes) {
            const page = AppController.widgetTaskPage(request, 0, _limit + (excludeId ? 1 : 0));
            if (!excludeId) return withSelection(page);
            const rows = page.rows.filter(row => row.id !== excludeId);
            return { rows: rows.slice(0, _limit), total: page.total - (page.rows.length - rows.length),
                more: page.more || rows.length > _limit };
        }
        const needle = _filter.toLocaleLowerCase();
        const matches = needle ? _notes.filter(n => [n.title,n.folder,n.id].join(" ").toLocaleLowerCase().includes(needle)) : _notes;
        return withSelection({ rows: matches.slice(0, _limit), total: matches.length, more: matches.length > _limit });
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
            Keys.onEscapePressed: e => {
                e.accepted = !inputMethodComposing;
                if (!e.accepted || e.isAutoRepeat) return;
                if (!text.length) picker.close();
                else { clear(); picker.filterNow(); }
            }
            Keys.onDownPressed: e => { e.accepted = !inputMethodComposing; if (e.accepted) picker.move(1); }
            Keys.onUpPressed: e => { e.accepted = !inputMethodComposing; if (e.accepted) picker.move(-1); }
            Keys.onPressed: (event) => {
                if (inputMethodComposing) return;
                if (event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp) {
                    picker.move((event.key === Qt.Key_PageDown ? 1 : -1) * list.pageStep());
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
        ChoiceList {
            id: list
            objectName: "work-item-choices"
            Layout.fillHeight: true
            Layout.fillWidth: true
            model: picker.result.rows
            delegate: Rectangle {
                id: row
                required property int index
                required property var modelData
                width: list.width
            readonly property string reason: picker.reason(row.modelData)
            height: Theme.px(40) + (row.reason ? detail.implicitHeight + Theme.spXs : 0)
                radius: Theme.radiusSm
                color: ListView.isCurrentItem ? Theme.accentSoft : hit.hovered ? Theme.surfaceCardHover : "transparent"
                Rectangle {
                    visible: row.ListView.isCurrentItem
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.px(3)
                    height: parent.height - 2 * Theme.spXs
                    radius: Theme.radiusXs
                    color: Theme.focusRing
                }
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
                ColumnLayout {
                        Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: Theme.spXs
                    Text {
                        id: name
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: (picker.slot ? row.modelData.id + " · " : "") + String(row.modelData.title || row.modelData.id)
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: Theme.text
                        font.pixelSize: Theme.fsSm
                    }
                    Text {
                        id: detail
                        objectName: "slot-reason-" + row.modelData.id
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        visible: !!row.reason
                        text: row.reason
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: row.modelData.waiting ? Theme.warning : Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    }
                }
                ClickArea {
                    id: hit
                    activeFocusOnTab: false
                    role: Accessible.ListItem
                    Accessible.selected: row.ListView.isCurrentItem
                label: [key.text, name.text, row.reason].filter(Boolean).join(" · ")
                showTip: name.truncated || key.truncated || detail.truncated
                    onActivated: picker.selectAt(row.index)
                }
            }
            Text {
                anchors.centerIn: parent
                width: parent.width - 2 * Theme.spMd
                text: picker.result.error || I18n.t(picker.unscheduled && !picker._filter ? "today.free.empty" : "settings.search.empty")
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
