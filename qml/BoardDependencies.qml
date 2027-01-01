pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp

// Inspect the cards where they are. Alt never scrolls or steals focus. A
// click pins the same view so the pointer can leave the card to follow a link.
FocusScope {
    id: layer
    objectName: "board-dependencies"
    required property var board
    required property Flickable viewport
    readonly property var hostWindow: layer.Window.window
    property var pinned: null
    property bool held: false
    property string picking: ""
    readonly property string underPointer: board.hoveredTaskId || ""
    readonly property string cursor: board.cursorVisible ? board.cursorTaskId : ""
    // Alt is a key press itself. The application's focus-ring mode does
    // not tell us whether the pointer moved after that press.
    property bool movedPointer: false
    onUnderPointerChanged: if (underPointer) movedPointer = true
    onCursorChanged: movedPointer = false
    readonly property bool fromKeyboard: !!cursor && AppController.keyboardNavigation && !movedPointer
    readonly property string candidate: held ? (fromKeyboard ? cursor : underPointer) : ""
    // Keep the map under the pointer when crossing the gap between a
    // card and one of its nodes. Keyboard navigation is always immediate.
    property string peekTarget: ""
    readonly property string target: pinned ? pinned.id : held ? peekTarget : ""
    onCandidateChanged: {
        switchCard.stop();
        if (!held || !candidate || candidate === peekTarget) return;
        if (fromKeyboard || !layer.reviewing) peekTarget = candidate;
        else switchCard.restart();
    }
    onHeldChanged: if (!held) { switchCard.stop(); peekTarget = ""; }
    Timer {
        id: switchCard
        interval: 170
        onTriggered: {
            if (layer.held && !trayHover.hovered && layer.candidate) layer.peekTarget = layer.candidate;
        }
    }
    readonly property var info: layer.target ? Planning.inspect(layer.target) : ({})
    readonly property var before: info.before || []
    readonly property var after: info.after || []
    readonly property var first: info.first || []
    readonly property bool reviewing: !!info.id && (!!pinned || before.length > 0 || after.length > 0)
    readonly property bool released: !reviewing && !held && Planning.available.length > 0
    readonly property bool engaged: reviewing || released || held
    readonly property bool shown: layer.visible && !board.dragActive && (released || reviewing)
    readonly property bool cycle: reviewing && !!before.length && !info.step
    readonly property bool immediate: !info.diagram?.length || layer.width < Theme.px(184) * info.diagram.length
    readonly property var lanes: {
        if (!reviewing || picking || cycle || (!before.length && !after.length)) return [];
        if (!immediate) return info.diagram;
        const parts = [];
        if (before.length) parts.push(before.map(row => Object.assign({group:"before"}, row)));
        parts.push([Object.assign({group:"focus"}, info)]);
        if (after.length) parts.push(after.map(row => Object.assign({group:"after"}, row)));
        return parts;
    }
    readonly property var numbers: {
        const steps = new Map();
        for (const lane of layer.lanes)
            for (const row of lane) steps.set(row.id, row.step);
        return steps;
    }
    readonly property bool selecting: !!picking && !!pinned && shown
    readonly property real bottomSpace: tray.visible && tray.y + tray.height > layer.height - Theme.px(100)
        ? layer.height - tray.y : 0
    // Direction is a property of the card, independent of which column it
    // occupies. Lowering the contrast of unrelated work never changes layout.
    readonly property var roles: {
        const map = new Map();
        if (layer.reviewing) {
            for (const lane of layer.lanes)
                for (const row of lane)
                    if (row.id !== layer.target) map.set(row.id, row.group);
            for (const row of layer.first) map.set(row.id, "first");
            for (const row of layer.after) map.set(row.id, "after");
            for (const row of layer.before) map.set(row.id, "before");
        }
        return map;
    }
    function captionFor(role, summary) {
        if (role === "related") return "";
        if (summary.someday) return I18n.t("editor.someday");
        if (summary.held) return I18n.t("editor.state.blocked");
        if (role === "after") {
            const rest = summary.waits - 1;
            return rest > 0 ? I18n.t("plan.others").arg(rest) : I18n.t("plan.lastWait").arg(layer.info.key || "");
        }
        return summary.waits ? Planning.needs(summary) : I18n.t("plan.first");
    }

    Timer {
        id: peek
        interval: 155
        onTriggered: if (layer.visible && !layer.board.dragActive && !layer.board.cardMenuOpen) layer.held = true
    }
    function preview(enabled) {
        if (enabled && !layer.pinned) peek.restart();
        else {
            peek.stop();
            layer.held = false;
        }
    }
    // A peek is passive. Once the map is pinned it owns its navigation
    // keys, even when today's board cursor is still on a different card.
    property Item opener
    function focusPin() {
        if (!pinned || !tray.visible || picking || finder.visible) return;
        if (!map.visible || !map.focusTask(pinned.id)) tray.forceActiveFocus(Qt.OtherFocusReason);
    }
    onPinnedChanged: {
        if (pinned) {
            Qt.callLater(layer.focusPin);
        } else {
            if (layer.visible && layer.activeFocus) {
                const item = opener?.visible && opener.enabled ? opener : board;
                item.forceActiveFocus(Qt.OtherFocusReason);
            }
            opener = null;
        }
    }
    function pin(id) {
        if (layer.selecting) { layer.choose(id); return; }
        const ref = WorkContext.history.identify("task", id);
        if (!ref.address || ref.done || ref.archived) return;
        if (!layer.pinned) {
            const active = layer.hostWindow?.activeFocusItem;
            layer.opener = active?.objectName === "tc-dependencies" ? active : null;
        }
        Planning.dismiss();
        layer.pinned = ref;
        layer.preview(false);
    }
    function dismiss() {
        const had = layer.engaged || peek.running;
        layer.preview(false);
        if (layer.picking) { layer.picking = ""; return true; }
        if (layer.released) Planning.dismiss();
        layer.pinned = null;
        return had;
    }
    function reset() {
        layer.preview(false);
        layer.pinned = null;
        layer.picking = "";
        if (finder.visible) finder.close();
    }
    onVisibleChanged: if (!visible) reset()
    Connections {
        target: AppController
        function onActiveProfileChanged() { layer.reset(); }
    }
    Connections {
        target: Planning
        function onRevisionChanged() {
            if (!layer.pinned) return;
            const ref = WorkContext.history.identify("task", layer.pinned.id);
            if (ref.address !== layer.pinned.address || ref.archived || ref.done) layer.reset();
        }
    }
    function begin(kind) {
        if (!layer.info.id) return;
        if (!layer.pinned) layer.pin(layer.info.id);
        layer.picking = kind;
    }
    function choose(id) {
        if (!layer.selecting || !WorkContext.history.valid(layer.pinned)) return;
        const ref = WorkContext.history.identify("task", id);
        if (!ref.address || ref.archived || ref.done || ref.id === layer.target) {
            AppController.showToast(I18n.t("plan.chooseOther"));
            return;
        }
        if (AppController.addBlockLink(layer.target, ref.id, layer.picking === "blocks")) {
            layer.picking = "";
        }
    }
    function follow(id) {
        if (!id) return;
        if (id === layer.target && layer.pinned) {
            layer.reset();
            layer.board.taskClicked(id);
            return;
        }
        if (layer.released) {
            Planning.dismiss();
            layer.board.taskClicked(id);
            return;
        }
        layer.pin(id);
        if (layer.pinned?.id === id) layer.board.locateDependency(id);
    }
    function remove(row) {
        if (!layer.pinned || !WorkContext.history.valid(layer.pinned) || row.imported) return;
        const from = row.group === "before" ? row.id : layer.target;
        const to = row.group === "before" ? layer.target : row.id;
        AppController.removeBlockLink(from, to);
    }

    readonly property var rows: {
        const out = [];
        function append(items, group) {
            for (const row of items) {
                out.push(Object.assign({group:group}, row));
            }
        }
        if (layer.released) append(Planning.available, "released");
        else if (layer.cycle && !layer.picking) {
            append(layer.before, "before");
            append(layer.after, "after");
        }
        return out;
    }
    onRowsChanged: list.positionViewAtBeginning()

    // The map owns these connections. A column's final resize can run
    // during teardown, after the enclosing board has been destroyed.
    Connections {
        target: layer.reviewing ? layer.viewport : null
        function onContentXChanged() { layer.moved(); }
    }
    Instantiator {
        model: layer.reviewing && layer.board ? layer.board.dependencyColumnCount : 0
        delegate: Connections {
            required property int index
            target: layer.board?.columnAt(index)?.taskList || null
            function onContentYChanged() { layer.moved(); }
            function onContentHeightChanged() { layer.moved(); }
            function onWidthChanged() { layer.moved(); }
        }
    }
    // Only the delegates on screen matter here. _cardItem() scrolls into
    // view, which would be surprising for a momentary peek.
    property var frame: null
    function moved() { if (layer.reviewing) Qt.callLater(layer.measure); }
    onTargetChanged: { layer.frame = null; layer.moved(); }
    onRolesChanged: layer.moved()
    onHeightChanged: layer.moved()
    onWidthChanged: layer.moved()
    function measure() {
        if (!layer.visible || !layer.reviewing || !layer.board) return;
        const frame = { anchor: null, peers: [] };
        for (let i = 0; i < board.dependencyColumnCount; ++i) {
            const col = board.columnAt(i);
            if (!col || col.folded || !col.taskList || !col.taskList.visible) continue;
            const list = col.taskList;
            const base = list.mapToItem(layer, 0, 0);
            if (base.x < -1 || base.x + list.width > layer.width + 1) continue;
            for (const card of list.contentItem.children) {
                if (!card || !card.visible || card.objectName !== "tc-card" || !card.taskId) continue;
                if (card.taskId !== layer.target && !layer.roles.has(card.taskId)) continue;
                const pos = card.mapToItem(layer, 0, 0);
                const box = Qt.rect(pos.x, pos.y, card.width, card.height);
                if (pos.y + card.height <= base.y || pos.y >= base.y + list.height) continue;
                if (card.taskId === layer.target) frame.anchor = box;
                else frame.peers.push(box);
            }
        }
        layer.frame = frame;
    }
    // Attach details to their card. Prefer the first opening below or
    // above it where the other tasks in the chain stay readable.
    function place(w, h) {
        const gap = Theme.spSm;
        const last = Math.max(gap, layer.height - h - Theme.spLg);
        const center = (layer.width - w) / 2;
        const a = layer.frame?.anchor;
        if (!a || layer.released) return Qt.point(center, last);
        if (layer.picking)
            return Qt.point(center, a.y + a.height < last ? last : gap);
        const x = Math.max(gap, Math.min(layer.width - gap - w, a.x + (a.width - w) / 2));
        const below = a.y + a.height + gap;
        const above = a.y - h - gap;
        const ys = [below, above];
        for (const box of layer.frame.peers) {
            if (box.x + box.width > x && box.x < x + w && box.y + box.height >= below)
                ys.push(box.y + box.height + gap);
        }
        for (const y of ys) {
            if (y < gap || y > last) continue;
            if (!layer.frame.peers.some(box => box.x + box.width > x && box.x < x + w
                && box.y + box.height > y && box.y < y + h))
                return Qt.point(x, y);
        }
        return Qt.point(x, below <= last ? below : above >= gap ? above : a.y < layer.height / 2 ? last : gap);
    }

    Rectangle {
        id: tray
        objectName: "dependencies-tray"
        visible: layer.shown && !layer.board.planningChain
        HoverHandler { id: trayHover }
        width: Math.min(Theme.px(Math.max(512, layer.lanes.length * 264)), Math.max(0, layer.width - 2 * Theme.spLg))
        height: content.implicitHeight + 2 * padding
        readonly property int padding: Theme.spMd
        readonly property bool narrow: width < Theme.px(390)
        readonly property point pos: layer.place(width, height)
        x: pos.x
        y: pos.y
        color: Theme.panel
        radius: Theme.radiusLg
        border.width: 1
        border.color: Theme.borderStrong
        MouseArea { anchors.fill: parent; hoverEnabled: true; onWheel: wheel => wheel.accepted = true }
        ColumnLayout {
            id: content
            x: tray.padding; y: tray.padding
            width: tray.width - 2 * tray.padding
            spacing: Theme.spSm
            RowLayout {
                Layout.fillWidth: true
                visible: !layer.held || layer.cycle
                spacing: Theme.spSm
                Icon { name: "link"; color: Theme.accentStrong; size: Theme.fsLg }
                Text {
                    id: caption
                    objectName: "dependencies-title"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: layer.released ? I18n.t("plan.released") : layer.cycle ? I18n.t("plan.cycle")
                        : layer.frame?.anchor ? I18n.t("plan.title").arg(layer.info.key || "") : Planning.title(layer.info)
                    textFormat: Text.PlainText
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    font.weight: Theme.fwHeading
                    color: Theme.text
                    elide: Text.ElideRight
                    Accessible.role: Accessible.Heading
                    Accessible.name: text
                    ClickArea {
                        enabled: !!layer.pinned
                        label: caption.text
                        showTip: caption.truncated
                        onActivated: layer.board.taskClicked(layer.target)
                    }
                }
                IconButton {
                    objectName: "dependencies-close"
                    visible: !!layer.pinned || layer.released
                    glyph: "×"
                    label: I18n.t(layer.picking ? "common.cancel" : "common.close")
                    restColor: tray.color
                    onActivated: layer.dismiss()
                }
            }
            Text {
                objectName: "dependencies-effort"
                Layout.fillWidth: true
                visible: !!text
                text: layer.picking ? I18n.t(layer.picking === "blocks" ? "plan.pickAfter" : "plan.pickBefore").arg(layer.info.key || "")
                    : layer.reviewing && !layer.held ? Planning.chain(layer.info) : ""
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                color: layer.picking ? Theme.text : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
            DependencyMap {
                id: map
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: layer.lanes.length > 0
                lanes: layer.lanes
                immediate: layer.immediate
                pinned: !!layer.pinned
                availableHeight: layer.height - Theme.px(layer.pinned ? 170 : 32)
                onFollowed: id => layer.follow(id)
                onUnlinked: entry => layer.remove(entry)
            }
            ListView {
                id: list
                objectName: "dependency-list"
                Layout.fillWidth: true
                readonly property int rowH: Math.max(Theme.chipH, Theme.fsSm + Theme.spLg)
                Layout.preferredHeight: Math.min(count * rowH, Math.max(rowH, layer.height * 0.30))
                visible: count > 0
                model: layer.rows
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                QQC.ScrollBar.vertical: QQC.ScrollBar {}
                delegate: Rectangle {
                    id: line
                    required property var modelData
                    required property int index
                    objectName: "dependency-" + entry.group + "-" + entry.id
                    readonly property var entry: modelData
                    readonly property string relation: entry.group === "released" ? ""
                        : entry.group === "after" && !entry.held && entry.waits === 1 ? I18n.t("plan.then")
                        : I18n.t("plan." + entry.group)
                    readonly property string status: entry.someday ? I18n.t("editor.someday")
                        : entry.held ? I18n.t("editor.state.blocked")
                        : entry.group === "after" && entry.waits > 1 ? I18n.t("plan.others").arg(entry.waits - 1)
                        : ""
                    width: list.width - Theme.spSm
                    height: list.rowH
                    color: go.hovered || go.keyboardFocused ? Theme.panel3 : "transparent"
                    radius: Theme.radiusMd
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.spXs
                        spacing: Theme.spSm
                        Text {
                            visible: !!text
                            Layout.preferredWidth: Math.max(implicitWidth, Theme.px(72))
                            text: line.relation
                            textFormat: Text.PlainText
                            color: line.entry.group === "after" && !line.status ? Theme.success : Theme.warning
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                        }
                        Text {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: Planning.title(line.entry)
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            font.underline: go.hovered
                        }
                        Text {
                            visible: !!text && !tray.narrow
                            text: [line.entry.imported ? "Jira" : "", line.status, line.entry.minutes ? I18n.fmtMinutes(line.entry.minutes) : ""]
                                .filter(Boolean).join(" · ")
                            color: Theme.textMuted
                            textFormat: Text.PlainText
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                        IconButton {
                            id: unlink
                            visible: !!layer.pinned && !line.entry.imported && (line.entry.group === "before" || line.entry.group === "after")
                            objectName: "unlink-" + line.entry.id
                            glyph: "−"
                            revealed: rowHover.hovered || go.keyboardFocused
                            label: I18n.t("local.link.remove") + " · " + Planning.title(line.entry)
                            restColor: line.color
                            onActivated: layer.remove(line.entry)
                        }
                    }
                    HoverHandler { id: rowHover }
                    ClickArea {
                        id: go
                        objectName: "follow-" + line.entry.id
                        anchors.rightMargin: unlink.visible ? unlink.width + Theme.spXs : 0
                        label: [line.relation, Planning.title(line.entry), line.status].filter(Boolean).join(" · ")
                        tip: label
                        activeFocusOnTab: !layer.held
                        onKeyboardFocusedChanged: if (keyboardFocused) list.positionViewAtIndex(line.index, ListView.Contain)
                        onActivated: layer.follow(line.entry.id)
                    }
                }
            }
            Flow {
                Layout.fillWidth: true
                Layout.preferredHeight: childrenRect.height
                visible: !!layer.pinned
                spacing: Theme.spSm
                PillButton {
                    id: scheduleChain
                    objectName: "dependencies-schedule"
                    visible: !layer.picking && (layer.info.order || []).length > 1
                        && typeof layer.hostWindow?.openScheduleFor === "function"
                    small: true
                    text: I18n.t("plan.scheduleChain")
                    onClicked: {
                        if (!layer.pinned || !WorkContext.history.valid(layer.pinned)) return;
                        const order = layer.info.order || [];
                        if (order.length > 1) layer.hostWindow.openScheduleFor(order, "chain", tray);
                    }
                }
                PillButton {
                    objectName: "dependency-waits-for"
                    visible: !layer.picking
                    small: true
                    text: I18n.t("plan.addBefore")
                    onClicked: layer.begin("blockedBy")
                }
                PillButton {
                    objectName: "dependency-holds"
                    visible: !layer.picking
                    small: true
                    text: I18n.t("plan.addAfter")
                    onClicked: layer.begin("blocks")
                }
                PillButton {
                    id: find
                    objectName: "dependency-find"
                    visible: !!layer.picking
                    small: true
                    text: I18n.t("plan.find")
                    onClicked: finder.showAt(find)
                }
                PillButton {
                    visible: !!layer.picking
                    small: true
                    text: I18n.t("common.cancel")
                    onClicked: layer.dismiss()
                }
            }
        }
    }
    WorkItemPicker {
        id: finder
        openOnly: true
        excludeId: layer.target
        onPicked: id => layer.choose(id)
    }
}
