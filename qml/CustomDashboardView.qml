pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "WorkspacePresets.js" as WP

// User-defined screen with a completely free Dota-profile-style normalized canvas:
// drag elements anywhere, snap with 8px magnetic smart-alignment guides (or hold Alt
// for pure pixel placement), resize with 8-direction handles, right-click for
// full context menus, or click any element to open the universal slide-in inspector.
FocusScope {
    id: root
    objectName: "custom-dashboard-view"

    property string pageId: ""
    property int _rev: 0

    property bool _dragActive: false
    property real _previewPxX: 0
    property real _previewPxY: 0
    property real _previewPxW: 200
    property real _previewPxH: 180
    property real _guideX: -1
    property real _guideY: -1
    property real _menuDropX: -1
    property real _menuDropY: -1
    property string _menuWidgetId: ""
    property string _menuPageId: ""

    signal openTaskRequested(string taskId)
    signal openEventRequested(string eventId, var occurrence)
    signal openNoteRequested(string noteId)
    signal switchProfileRequested(string profileId)
    signal reviewCaptureRequested(var request)
    signal taskCaptured(string title, string taskId)
    signal personEditRequested(string id)
    signal personAddRequested()
    signal openCustomizerRequested()
    signal originalRequested()
    readonly property string scrollKey: JSON.stringify([AppController.activeProfileId, root.pageId])
    function restoreScroll() : void {
        const view = gridScroll.viewport;
        if (!view || !root.visible || !root.pageId || Workspace.editMode) return;
        const maxY = Math.max(0, gridCanvas.height - view.height);
        view.contentY = Math.min(maxY, Number(Workspace.screenOffsets[root.scrollKey] || 0));
    }
    function rememberScroll() : void {
        if (Workspace.editMode || !root.visible || !root.pageId || !gridScroll.viewport) return;
        Workspace.screenOffsets[root.scrollKey] = Math.max(0, gridScroll.viewport.contentY);
    }
    Timer { id: scrollRestore; interval: 0; onTriggered: root.restoreScroll() }
    onScrollKeyChanged: scrollRestore.restart()
    onVisibleChanged: if (visible) { root.refreshSoon(); scrollRestore.restart(); }
    Component.onCompleted: scrollRestore.restart()
    Connections {
        target: gridScroll.viewport
        function onMovementEnded() { root.rememberScroll(); }
    }
    Connections {
        target: gridScroll.QQC.ScrollBar.vertical
        function onPressedChanged() {
            if (!gridScroll.QQC.ScrollBar.vertical.pressed) root.rememberScroll();
        }
    }
    signal openSettingsRequested()
    signal newTaskInStatusRequested(string statusId)
    signal runCommandRequested(string cmd)
    signal openCustomPageRequested(string pageId)
    signal addElementAtRequested(real dropX, real dropY)

    // Coalesce model notifications from bulk updates. Static pages do
    // no background work, even when the editor leaves them instantiated.
    readonly property bool needsSummary: visible && Array.prototype.some.call(widgets, w => ["pulse","progressRing","gitStatus"].includes(w.type))
    readonly property bool timeDependent: needsSummary || (visible && Array.prototype.some.call(widgets, w => ["dayPlan","waits"].includes(w.type)))
    // qmlcachegen can discard an unused read of _rev and leave saved pages
    // showing the counts from when they were opened.
    readonly property var summary: root.needsSummary && root._rev >= 0
                                   ? AppController.widgetTaskPage({type:"summary"},0,0) : ({})
    function refreshSoon() {
        if (visible && !refresh.running) refresh.start();
    }
    Timer {
        id: refresh
        interval: 32
        onTriggered: if (root.visible) root._rev++
    }
    Timer {
        interval: 60000
        repeat: true
        running: root.timeDependent && AppController.appActive
        onTriggered: root.refreshSoon()
    }
    component ModelWatcher: Connections {
        enabled: root.visible
        function onDataChanged() { root.refreshSoon(); }
        function onModelReset() { root.refreshSoon(); }
        function onRowsInserted() { root.refreshSoon(); }
        function onRowsRemoved() { root.refreshSoon(); }
        function onRowsMoved() { root.refreshSoon(); }
    }
    ModelWatcher { target: AppController.tasks }
    ModelWatcher { target: AppController.events }
    ModelWatcher { target: AppController.notes }
    ModelWatcher { target: AppController.people }
    Connections {
        target: AppController
        function onMrThreadsChanged() { root.refreshSoon(); }
        function onStatusesChanged() { root.refreshSoon(); }
        function onGitSyncChanged() { root.refreshSoon(); }
        function onTimerStateChanged() { root.refreshSoon(); }
        function onActiveProfileChanged() { root.refreshSoon(); }
        function onTodayChanged() { root.refreshSoon(); }
        function onAppActiveChanged() { if (AppController.appActive) root.refreshSoon(); }
    }

    readonly property var page: Workspace.customPageById(root.pageId)
    readonly property var widgets: root.page && root.page.widgets ? root.page.widgets : []
    readonly property var selectedWidget: Workspace.selectedWidget(root.pageId)
    readonly property bool singleCol: !Workspace.editMode && root.width < Theme.px(640)
    readonly property var stackOffsets: {
        const offsets = [0];
        if (root.singleCol) {
            for (const w of root.sortedWidgets)
                offsets.push(offsets[offsets.length - 1] + Math.max(Theme.px(120), w.h) + root.gap);
        }
        return offsets;
    }

    Timer {
        id: revealSelection
        interval: 0
        onTriggered: if (root.visible) root.revealItem(root.selectedWidget)
    }
    function revealItem(w) : void {
        if (!w || !Workspace.editMode || !gridScroll.viewport) return;
        const top = gridScroll.viewport.contentY;
        if (w.y < top || w.y + w.h > top + gridScroll.height)
            gridScroll.viewport.contentY = Math.max(0, Math.min(w.y - Theme.spSm, gridCanvas.height - gridScroll.height));
    }
    Connections {
        target: Workspace
        function onSelectedWidgetIdChanged() {
            if (Workspace.selectedWidgetId.length && root.visible) revealSelection.restart();
        }
    }
    readonly property int pad: Theme.sp2xl
    readonly property real gridW: Math.max(Theme.px(260), root.width - 2 * root.pad)
    readonly property int gap: Theme.spMd

    readonly property real maxCanvasH: {
        let m = Workspace.editMode ? Theme.px(640) : Theme.px(320);
        for (let i = 0; i < root.widgets.length; i++) {
            const w = root.widgets[i];
            m = Math.max(m, Number(w.y || 0) + Number(w.h || 200));
        }
        return Workspace.editMode ? m + Theme.px(160) : m + Theme.sp2xl;
    }

    readonly property var sortedWidgets: {
        const arr = root.widgets.slice();
        arr.sort((a, b) => {
            const dy = Number(a.y || 0) - Number(b.y || 0);
            return Math.abs(dy) > 20 ? dy : (Number(a.x || 0) - Number(b.x || 0));
        });
        return arr;
    }

    function _statusName(id: string) : string {
        const st = AppController.statuses || [];
        for (let i = 0; i < st.length; i++) {
            if (String(st[i].id) === id) return String(st[i].name || id);
        }
        return id;
    }

    function _widgetSurfaceColor(st) : color {
        const surf = String(st && st.surface ? st.surface : "theme");
        if (surf === "transparent") return "transparent";
        const alpha = (st && st.opacity !== undefined) ? Number(st.opacity) : 1.0;
        let base;
        if (surf === "glass") {
            base = Theme.surfaceCard;
            return Theme.withAlpha(base, Math.min(alpha, Workspace.hasBackground ? 0.68 : 0.78));
        }
        if (surf === "outlined") {
            return Workspace.hasBackground ? Theme.withAlpha(Theme.bg, 0.35 * alpha) : "transparent";
        }
        if (surf === "filled") {
            base = Theme.surfaceCard;
            return alpha < 0.99 || Workspace.hasBackground ? Theme.withAlpha(base, alpha * (Workspace.hasBackground ? 0.9 : 1.0)) : base;
        }
        if (Workspace.surfaceStyle === "minimal") {
            return Workspace.hasBackground ? Theme.withAlpha(Theme.bg, 0.68 * alpha) : "transparent";
        }
        if (Workspace.surfaceStyle === "outlined") {
            return Workspace.hasBackground ? Theme.withAlpha(Theme.bg, 0.55 * alpha) : "transparent";
        }
        const tAlpha = alpha * (Workspace.hasBackground ? 0.88 : 1.0);
        return tAlpha < 0.99 ? Theme.withAlpha(Theme.surfaceCard, tAlpha) : Theme.surfaceCard;
    }

    function _widgetBorderWidth(st, isSelected: bool) : int {
        if (isSelected && Workspace.editMode) return 2;
        if (Workspace.editMode) return 1;
        const surf = String(st && st.surface ? st.surface : "theme");
        if (surf === "transparent") return 0;
        if (surf === "outlined" || surf === "glass") return 1;
        if (surf === "filled") return Style.fills ? 0 : 1;
        if (Workspace.surfaceStyle === "outlined") return 1;
        if (Workspace.surfaceStyle === "minimal") return 0;
        return Style.fills ? 0 : 1;
    }

    function _widgetRadius(st) : int {
        const rm = String(st && st.radiusMode ? st.radiusMode : "theme");
        if (rm === "sharp") return 3;
        if (rm === "normal") return 10;
        if (rm === "soft") return 18;
        if (rm === "pill") return 26;
        return Theme.radiusXl;
    }

    function _widgetMargin(st) : int {
        const pm = String(st && st.paddingMode ? st.paddingMode : "normal");
        if (pm === "compact") return Theme.spSm;
        if (pm === "spacious") return Theme.spXl;
        return Theme.spMd;
    }

    function _fontScaleVal(st) : real {
        const ts = String(st && st.textScale ? st.textScale : "md");
        if (ts === "sm") return 0.88;
        if (ts === "lg") return 1.18;
        if (ts === "xl") return 1.4;
        return 1.0;
    }

    // Magnetic alignment engine: snaps edges and centers to sibling widgets & canvas axes
    // within 8px when Snap is enabled and Alt is not held.
    function _snapGeometry(ignoreId: string, rx: real, ry: real, rw: real, rh: real,
                           resizeEdges: string, altHeld: bool) : var {
        const gw = root.gridW;
        let x = Math.max(0, rx);
        let y = Math.max(0, ry);
        let w = Math.max(Theme.px(72), Math.min(gw, rw));
        let h = Math.max(36, Math.min(1800, rh));
        if (x + w > gw) x = Math.max(0, gw - w);

        let gx = -1;
        let gy = -1;
        if (Workspace.snapEnabled && !altHeld) {
            const thresh = 8;
            const xt = [0, gw * 0.5, gw];
            const yt = [0];
            for (let i = 0; i < root.widgets.length; i++) {
                const sw = root.widgets[i];
                if (String(sw.id) === ignoreId) continue;
                const sx = Number(sw.x || 0) * gw;
                const sww = Number(sw.w || 0.333) * gw;
                const sy = Number(sw.y || 0);
                const sh = Number(sw.h || 200);
                xt.push(sx, sx + sww, sx + sww * 0.5);
                yt.push(sy, sy + sh, sy + sh * 0.5);
            }

            if (resizeEdges.length === 0) {
                // Move snap: check left edge, right edge, horizontal center
                let bestDx = thresh + 1;
                let snapX = x;
                for (let i = 0; i < xt.length; i++) {
                    const t = xt[i];
                    if (Math.abs(x - t) < bestDx) { bestDx = Math.abs(x - t); snapX = t; gx = t; }
                    if (Math.abs((x + w) - t) < bestDx) { bestDx = Math.abs((x + w) - t); snapX = t - w; gx = t; }
                    if (Math.abs((x + w * 0.5) - t) < bestDx) { bestDx = Math.abs((x + w * 0.5) - t); snapX = t - w * 0.5; gx = t; }
                }
                x = bestDx <= thresh ? snapX : Math.round(x / 8) * 8;

                let bestDy = thresh + 1;
                let snapY = y;
                for (let i = 0; i < yt.length; i++) {
                    const t = yt[i];
                    if (Math.abs(y - t) < bestDy) { bestDy = Math.abs(y - t); snapY = t; gy = t; }
                    if (Math.abs((y + h) - t) < bestDy) { bestDy = Math.abs((y + h) - t); snapY = t - h; gy = t; }
                    if (Math.abs((y + h * 0.5) - t) < bestDy) { bestDy = Math.abs((y + h * 0.5) - t); snapY = t - h * 0.5; gy = t; }
                }
                y = bestDy <= thresh ? snapY : Math.round(y / 8) * 8;
            } else {
                // Resize snap on active edges
                if (resizeEdges.indexOf("e") >= 0) {
                    const rightEdge = x + w;
                    let best = thresh + 1;
                    let target = rightEdge;
                    for (let i = 0; i < xt.length; i++) {
                        if (Math.abs(rightEdge - xt[i]) < best) { best = Math.abs(rightEdge - xt[i]); target = xt[i]; gx = xt[i]; }
                    }
                    const snRight = best <= thresh ? target : Math.round(rightEdge / 8) * 8;
                    w = Math.max(Theme.px(72), Math.min(gw - x, snRight - x));
                }
                if (resizeEdges.indexOf("w") >= 0) {
                    const rightEdge = x + w;
                    let best = thresh + 1;
                    let target = x;
                    for (let i = 0; i < xt.length; i++) {
                        if (Math.abs(x - xt[i]) < best) { best = Math.abs(x - xt[i]); target = xt[i]; gx = xt[i]; }
                    }
                    const snLeft = Math.max(0, Math.min(rightEdge - Theme.px(72), best <= thresh ? target : Math.round(x / 8) * 8));
                    x = snLeft;
                    w = rightEdge - snLeft;
                }
                if (resizeEdges.indexOf("s") >= 0) {
                    const botEdge = y + h;
                    let best = thresh + 1;
                    let target = botEdge;
                    for (let i = 0; i < yt.length; i++) {
                        if (Math.abs(botEdge - yt[i]) < best) { best = Math.abs(botEdge - yt[i]); target = yt[i]; gy = yt[i]; }
                    }
                    const snBot = best <= thresh ? target : Math.round(botEdge / 8) * 8;
                    h = Math.max(36, snBot - y);
                }
                if (resizeEdges.indexOf("n") >= 0) {
                    const botEdge = y + h;
                    let best = thresh + 1;
                    let target = y;
                    for (let i = 0; i < yt.length; i++) {
                        if (Math.abs(y - yt[i]) < best) { best = Math.abs(y - yt[i]); target = yt[i]; gy = yt[i]; }
                    }
                    const snTop = Math.max(0, Math.min(botEdge - 36, best <= thresh ? target : Math.round(y / 8) * 8));
                    y = snTop;
                    h = botEdge - snTop;
                }
            }
        }
        x = Math.max(0, Math.min(gw - w, x));
        y = Math.max(0, y);
        return { x: x, y: y, w: w, h: h, guideX: gx, guideY: gy };
    }

    function _commitPixelBox(widgetId: string, pxX: real, pxY: real, pxW: real, pxH: real) : void {
        const gw = root.gridW;
        const nw = WP._round4(Math.max(0.08, Math.min(1.0, pxW / gw)));
        const nx = WP._round4(Math.max(0, Math.min(1.0 - nw, pxX / gw)));
        Workspace.updateWidget(root.pageId, widgetId, {
            x: nx,
            y: Math.round(Math.max(0, pxY)),
            w: nw,
            h: Math.round(Math.max(36, pxH))
        });
    }

    function _nudgeSelected(dxPx: int, dyPx: int, resizeMode: bool) : void {
        const w = root.selectedWidget;
        if (!w || !Workspace.editMode) return;
        const st = w.style || WP.DEFAULT_WIDGET_STYLE;
        if (st.locked) return;
        const gw = root.gridW;
        const curX = Number(w.x || 0) * gw;
        const curW = Number(w.w || 0.333) * gw;
        const curY = Number(w.y || 0);
        const curH = Number(w.h || 200);
        if (resizeMode) {
            const minH = WP.minWidgetPxH(w.type);
            const nwPx = Math.max(Theme.px(72), Math.min(gw - curX, curW + dxPx));
            const nhPx = Math.max(minH, Math.min(1600, curH + dyPx));
            root._commitPixelBox(String(w.id), curX, curY, nwPx, nhPx);
        } else {
            const nxPx = Math.max(0, Math.min(gw - curW, curX + dxPx));
            const nyPx = Math.max(0, curY + dyPx);
            root._commitPixelBox(String(w.id), nxPx, nyPx, curW, curH);
        }
    }

    function showWidgetMenu(card, x, y) {
        if (!card || !Workspace.editMode) return;
        root._menuPageId = root.pageId;
        root._menuWidgetId = card.wId;
        Workspace.selectWidget(card.wId);
        widgetCtxMenu.popup(card, x, y);
    }
    function menuKey(e) {
        return e.key === Qt.Key_Menu || (e.key === Qt.Key_F10 && (e.modifiers & Qt.ShiftModifier));
    }
    Keys.onPressed: (e) => {
        if (!Workspace.editMode || !root.selectedWidget) return;
        const focused = root.Window.window ? root.Window.window.activeFocusItem : null;
        if (focused && focused !== root && focused.objectName.indexOf("ws-card-select-") !== 0) return;
        if (root.menuKey(e)) {
            const index = root.widgets.findIndex((w) => w.id === Workspace.selectedWidgetId);
            if (index >= 0) root.showWidgetMenu(widgetCards.itemAt(index), Theme.spSm, Theme.spSm);
            e.accepted = true;
            return;
        }
        const shift = (e.modifiers & Qt.ShiftModifier) !== 0;
        const ctrl = (e.modifiers & Qt.ControlModifier) !== 0;
        const step = shift ? 24 : 8;
        if (e.key === Qt.Key_Left) { root._nudgeSelected(-step, 0, shift); e.accepted = true; }
        else if (e.key === Qt.Key_Right) { root._nudgeSelected(step, 0, shift); e.accepted = true; }
        else if (e.key === Qt.Key_Up) { root._nudgeSelected(0, -step, shift); e.accepted = true; }
        else if (e.key === Qt.Key_Down) { root._nudgeSelected(0, step, shift); e.accepted = true; }
        else if (e.key === Qt.Key_Delete || e.key === Qt.Key_Backspace) {
            if (!e.isAutoRepeat) Workspace.removeWidget(root.pageId, String(root.selectedWidget.id));
            e.accepted = true;
        } else if (ctrl && e.key === Qt.Key_D) {
            if (!e.isAutoRepeat) Workspace.duplicateWidget(root.pageId, String(root.selectedWidget.id));
            e.accepted = true;
        }
    }

    // 8-direction resize handle reusable component
    component ResizeHandle: Rectangle {
        id: rhRoot
        property string edge: "se" // n, s, e, w, ne, nw, se, sw
        property string widgetId: ""
        property var widgetBox: ({ x: 0, y: 0, w: 200, h: 160 })
        property int minPxH: 88

        readonly property bool isCorner: rhRoot.edge.length === 2
        z: rhRoot.isCorner ? 38 : 35
        width: rhRoot.isCorner ? Theme.px(11) : ((rhRoot.edge === "e" || rhRoot.edge === "w") ? Theme.px(7) : Math.min(parent ? parent.width * 0.45 : Theme.px(32), Theme.px(32)))
        height: rhRoot.isCorner ? Theme.px(11) : ((rhRoot.edge === "n" || rhRoot.edge === "s") ? Theme.px(7) : Math.min(parent ? parent.height * 0.45 : Theme.px(32), Theme.px(32)))
        radius: rhRoot.isCorner ? 6 : 3
        color: rhMA.containsMouse || rhMA.pressed ? Theme.accent : Theme.panel
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        border.width: rhRoot.isCorner ? 2 : 1
        border.color: Theme.accent

        x: {
            const pw = parent ? parent.width : 0;
            if (rhRoot.edge.indexOf("w") >= 0) return -Math.round(rhRoot.width * 0.5);
            if (rhRoot.edge.indexOf("e") >= 0) return pw - Math.round(rhRoot.width * 0.5);
            return Math.round((pw - rhRoot.width) * 0.5);
        }
        y: {
            const ph = parent ? parent.height : 0;
            if (rhRoot.edge.indexOf("n") >= 0) return -Math.round(rhRoot.height * 0.5);
            if (rhRoot.edge.indexOf("s") >= 0) return ph - Math.round(rhRoot.height * 0.5);
            return Math.round((ph - rhRoot.height) * 0.5);
        }

        MouseArea {
            id: rhMA
            preventStealing: true
            anchors.fill: parent
            anchors.margins: -3
            hoverEnabled: true
            cursorShape: {
                if (rhRoot.edge === "n" || rhRoot.edge === "s") return Qt.SizeVerCursor;
                if (rhRoot.edge === "e" || rhRoot.edge === "w") return Qt.SizeHorCursor;
                if (rhRoot.edge === "ne" || rhRoot.edge === "sw") return Qt.SizeBDiagCursor;
                return Qt.SizeFDiagCursor;
            }
            property real startX: 0
            property real startY: 0
            property real ox: 0
            property real oy: 0
            property real ow: 200
            property real oh: 160

            onPressed: (m) => {
                const pt = rhMA.mapToItem(gridCanvas, m.x, m.y);
                startX = pt.x; startY = pt.y;
                ox = rhRoot.widgetBox.x; oy = rhRoot.widgetBox.y;
                ow = rhRoot.widgetBox.w; oh = rhRoot.widgetBox.h;
                root._previewPxX = ox; root._previewPxY = oy;
                root._previewPxW = ow; root._previewPxH = oh;
                root._guideX = -1; root._guideY = -1;
                root._dragActive = true;
            }
            onPositionChanged: (m) => {
                if (!pressed) return;
                const pt = rhMA.mapToItem(gridCanvas, m.x, m.y);
                const dx = pt.x - startX;
                const dy = pt.y - startY;
                let rx = ox; let ry = oy; let rw = ow; let rh = oh;
                const minW = Theme.px(72);
                const minH = rhRoot.minPxH;
                if (rhRoot.edge.indexOf("e") >= 0) rw = Math.max(minW, Math.min(root.gridW - ox, ow + dx));
                if (rhRoot.edge.indexOf("s") >= 0) rh = Math.max(minH, oh + dy);
                if (rhRoot.edge.indexOf("w") >= 0) {
                    const nextX = Math.max(0, Math.min(ox + ow - minW, ox + dx));
                    rw = ox + ow - nextX;
                    rx = nextX;
                }
                if (rhRoot.edge.indexOf("n") >= 0) {
                    const nextY = Math.max(0, Math.min(oy + oh - minH, oy + dy));
                    rh = oy + oh - nextY;
                    ry = nextY;
                }
                const sn = root._snapGeometry(rhRoot.widgetId, rx, ry, rw, rh, rhRoot.edge, (m.modifiers & Qt.AltModifier) !== 0);
                root._previewPxX = sn.x;
                root._previewPxY = sn.y;
                root._previewPxW = Math.max(minW, sn.w);
                root._previewPxH = Math.max(minH, sn.h);
                root._guideX = sn.guideX;
                root._guideY = sn.guideY;
            }
            onReleased: {
                root._dragActive = false;
                root._guideX = -1;
                root._guideY = -1;
                root._commitPixelBox(rhRoot.widgetId, root._previewPxX, root._previewPxY, root._previewPxW, root._previewPxH);
            }
            onCanceled: {
                root._dragActive = false;
                root._guideX = -1;
                root._guideY = -1;
            }
        }
    }

    // ── Context Menu: Widget ПКМ ──
    AppMenu {
        id: widgetCtxMenu
        objectName: "ws-widget-context-menu"
        readonly property var targetWidget: root._menuPageId === root.pageId && Workspace.editMode
                                            ? root.widgets.find((w) => w.id === root._menuWidgetId) : null
        onTargetWidgetChanged: if (!targetWidget && visible) close()
        AppMenuItem {
            objectName: "ws-menu-duplicate"
            text: I18n.t("ws.menu.duplicate")
            onTriggered: if (widgetCtxMenu.targetWidget) Workspace.duplicateWidget(root._menuPageId, root._menuWidgetId)
        }
        AppMenuItem {
            text: I18n.t("ws.menu.bringFront")
            onTriggered: if (widgetCtxMenu.targetWidget) Workspace.setWidgetLayer(root._menuPageId, root._menuWidgetId, "front")
        }
        AppMenuItem {
            text: I18n.t("ws.menu.sendBack")
            onTriggered: if (widgetCtxMenu.targetWidget) Workspace.setWidgetLayer(root._menuPageId, root._menuWidgetId, "back")
        }
        AppMenuItem {
            text: I18n.t("ws.menu.toggleLock")
            onTriggered: {
                const w = widgetCtxMenu.targetWidget;
                if (!w) return;
                const locked = !!(w && w.style && w.style.locked);
                Workspace.updateWidgetStyle(root.pageId, root._menuWidgetId, { locked: !locked });
            }
        }
        AppMenuItem {
            text: I18n.t("ws.menu.surfaceGlass")
            onTriggered: if (widgetCtxMenu.targetWidget) Workspace.updateWidgetStyle(root._menuPageId, root._menuWidgetId, { surface: "glass" })
        }
        AppMenuItem {
            text: I18n.t("ws.menu.surfaceTransparent")
            onTriggered: if (widgetCtxMenu.targetWidget) Workspace.updateWidgetStyle(root._menuPageId, root._menuWidgetId, { surface: "transparent" })
        }
        AppMenuItem {
            text: I18n.t("ws.menu.deleteWidget")
            danger: true
            onTriggered: if (widgetCtxMenu.targetWidget) Workspace.removeWidget(root._menuPageId, root._menuWidgetId)
        }
    }

    // ── Context Menu: Empty Canvas ПКМ ──
    AppMenu {
        id: canvasCtxMenu
        objectName: "ws-canvas-context-menu"
        AppMenuItem {
            text: I18n.t("ws.menu.addHere")
            onTriggered: root.addElementAtRequested(root._menuDropX, root._menuDropY)
        }
        AppMenuItem {
            text: Workspace.snapEnabled ? I18n.t("ws.menu.snapDisable") : I18n.t("ws.menu.snapEnable")
            onTriggered: Workspace.setSnapEnabled(!Workspace.snapEnabled)
        }
        AppMenuItem {
            text: I18n.t("ws.screen.clear")
            danger: true
            onTriggered: Workspace.clearPageWidgets(root.pageId)
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.pad
        spacing: Theme.spLg

        // Screen header
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spMd
            Icon {
                name: root.page ? (root.page.icon || "columns") : "columns"
                size: Theme.iconSize + 4
                color: Theme.textMuted
            }
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                visible: !Workspace.editMode || !root.page || !!root.page.builtin
                text: root.page ? (root.page.title || "") : ""
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsScreenTitle
                font.weight: Theme.fwScreenTitle
                elide: Text.ElideRight
            }
            DesktopField {
                id: titleField
                objectName: "ws-screen-title"
                Layout.fillWidth: true
                visible: Workspace.editMode && !!root.page && !root.page.builtin
                text: visible ? root.page.title : ""
                placeholderText: I18n.t("ws.screen.name")
                Accessible.name: placeholderText
                selectByMouse: true
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsLg
                font.weight: Theme.fwHeading
                background: FieldFrame {}
                onTextEdited: {
                    if (visible && root.pageId) Workspace.updateCustomPage(root.pageId, { title: text });
                }
            }
            PillButton {
                objectName: "ws-show-original"
                visible: !Workspace.editMode && !!root.page && !!root.page.builtin
                text: I18n.t("ws.openOriginal")
                onClicked: root.originalRequested()
            }
            PillButton {
                objectName: "custom-page-customize"
                visible: !Workspace.editMode
                text: I18n.t("ws.customizeBtn")
                onClicked: root.openCustomizerRequested()
            }
        }

        // Empty-screen safe recovery (never locks the user out)
        Item {
            visible: root.widgets.length === 0
            Layout.fillWidth: true
            Layout.fillHeight: true

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.RightButton
                onClicked: (m) => {
                    if (!Workspace.editMode) root.openCustomizerRequested();
                    root._menuDropX = 0.05;
                    root._menuDropY = 12;
                    canvasCtxMenu.popup(parent, m.x, m.y);
                }
            }

            // A saved empty screen really is empty. The header and the
            // sidebar remain usable without a permanent welcome card.
            Rectangle {
                id: emptyCanvas
                objectName: "custom-page-empty-recovery"
                anchors.fill: parent
                visible: Workspace.editMode
                color: Theme.withAlpha(Theme.accent, 0.025)
                border.color: Theme.border
                radius: Theme.radiusXl
                clip: true
                ColumnLayout {
                    anchors.centerIn: parent
                    width: Math.min(parent.width - Theme.sp2xl, Theme.px(380))
                    spacing: Theme.spMd
                    Icon {
                        Layout.alignment: Qt.AlignHCenter
                        visible: emptyCanvas.height > Theme.px(230)
                        name: "layout"
                        size: Theme.px(36)
                        color: Theme.accentStrong
                    }
                    Text {
                        visible: emptyCanvas.height > Theme.px(180)
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: I18n.t("ws.empty.title")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsLg
                        font.weight: Theme.fwHeading
                    }
                    Text {
                        visible: emptyCanvas.height > Theme.px(180)
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: I18n.t("ws.empty.desc")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                    }
                    PillButton {
                        objectName: "ws-recovery-add"
                        Layout.alignment: Qt.AlignHCenter
                        primary: true
                        solid: Style.fills
                        text: "+ " + I18n.t("ws.addWidget")
                        onClicked: root.addElementAtRequested(0, 0)
                    }
                }
            }
        }

        // Scrollable normalized free studio canvas
        QQC.ScrollView {
            id: gridScroll
            objectName: "ws-grid-scroll"
            contentWidth: gridCanvas.width
            contentHeight: root.singleCol
                ? root.stackOffsets[root.stackOffsets.length - 1] + Theme.sp2xl
                : root.maxCanvasH
            implicitHeight: 0
            readonly property Flickable viewport: contentItem as Flickable
            visible: root.widgets.length > 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff

            Item {
                id: gridCanvas
                width: root.gridW
                height: root.singleCol
                        ? Math.max(gridScroll.height, root.stackOffsets[root.stackOffsets.length - 1] + Theme.sp2xl)
                        : Math.max(gridScroll.height, root.maxCanvasH)

                // Canvas background: Left-click deselects, Right-click opens "+ Add Element Here" menu
                MouseArea {
                    id: canvasBgMA
                    anchors.fill: parent
                    z: 0
                    enabled: Workspace.editMode
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: (m) => {
                        if (m.button === Qt.RightButton) {
                            root._menuDropX = WP._round4(Math.max(0, Math.min(0.85, m.x / root.gridW)));
                            root._menuDropY = Math.round(Math.max(0, m.y));
                            canvasCtxMenu.popup(gridCanvas, m.x, m.y);
                        } else {
                            Workspace.clearSelection();
                            root.forceActiveFocus();
                        }
                    }
                }

                // Subtle studio grid overlay when editing on free canvas
                Canvas {
                    visible: Workspace.editMode
                    width: gridCanvas.width
                    height: gridScroll.height + 32
                    y: gridScroll.viewport ? Math.floor(gridScroll.viewport.contentY / 32) * 32 : 0
                    z: 1
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()
                    onVisibleChanged: if (visible) requestPaint()
                    onPaint: {
                        const ctx = getContext("2d");
                        ctx.clearRect(0, 0, width, height);
                        const step = 32;
                        ctx.fillStyle = Qt.rgba(Theme.textDim.r, Theme.textDim.g, Theme.textDim.b, 0.22);
                        for (let gx = 0; gx < width; gx += step) {
                            for (let gy = 0; gy < height; gy += step) {
                                ctx.fillRect(gx, gy, 1.5, 1.5);
                            }
                        }
                    }
                }

                // Magnetic Smart Alignment Hairlines
                Rectangle {
                    visible: root._dragActive && root._guideX >= 0 && !root.singleCol
                    x: Math.round(root._guideX)
                    y: 0
                    width: 1
                    height: gridCanvas.height
                    color: Theme.accent
                    z: 920
                }
                Rectangle {
                    visible: root._dragActive && root._guideY >= 0 && !root.singleCol
                    x: 0
                    y: Math.round(root._guideY)
                    width: gridCanvas.width
                    height: 1
                    color: Theme.accent
                    z: 920
                }

                // Live snap drop/resize highlight with percentage + pixel readout
                Rectangle {
                    id: dropPreview
                    visible: root._dragActive && !root.singleCol
                    z: 900
                    x: root._previewPxX
                    y: root._previewPxY
                    width: root._previewPxW
                    height: root._previewPxH
                    radius: Theme.radiusXl
                    color: Theme.withAlpha(Theme.accent, 0.14)
                    border.width: 2
                    border.color: Theme.accent
                    Rectangle {
                        anchors.top: parent.top; anchors.right: parent.right; anchors.margins: Theme.spXs
                        implicitWidth: prevT.implicitWidth + Theme.spSm; implicitHeight: prevT.implicitHeight + 4
                        radius: Theme.radiusSm; color: Theme.accent
                        Text {
                            id: prevT; anchors.centerIn: parent; textFormat: Text.PlainText
                            text: Math.round((root._previewPxX / root.gridW) * 100) + "% · "
                                  + Math.round(root._previewPxY) + "px  ("
                                  + Math.round((root._previewPxW / root.gridW) * 100) + "%×"
                                  + Math.round(root._previewPxH) + "px)"
                            color: Theme.textOnAccent; font.family: Theme.fontMono; font.pixelSize: Theme.fsXs
                        }
                    }
                }

                // Placed widgets (free normalized X/W + pixel Y/H + 8-handle resize + ПКМ)
                Repeater {
                    id: widgetCards
                    model: root.singleCol ? root.sortedWidgets : root.widgets
                    delegate: Rectangle {
                        id: card
                        required property var modelData
                        required property int index
                        readonly property var wData: card.modelData
                        readonly property var wCfg: card.wData.config || ({})
                        readonly property var wStyle: card.wData.style || WP.DEFAULT_WIDGET_STYLE
                        readonly property string wId: String(card.wData.id || "")
                        readonly property bool isSelected: Workspace.editMode && Workspace.selectedWidgetId === card.wId
                        readonly property int minH: WP.minWidgetPxH(String(card.wData.type || ""))
                        readonly property real pxX: Math.round(Number(card.wData.x || 0) * root.gridW)
                        readonly property real pxW: Math.max(Theme.px(72), Math.round(Number(card.wData.w || 0.333) * root.gridW))
                        readonly property real pxY: Math.round(Number(card.wData.y || 0))
                        readonly property real pxH: Math.max(card.minH, Math.round(Number(card.wData.h || 200)))
                        readonly property color effAccent: (card.wStyle.accentColor && String(card.wStyle.accentColor).length > 0)
                            ? String(card.wStyle.accentColor) : Theme.accentStrong

                        objectName: "ws-widget-" + card.wData.type
                        x: root.singleCol ? 0 : card.pxX
                        y: root.singleCol ? (root.stackOffsets[card.index] || 0) : card.pxY
                        width: root.singleCol ? gridCanvas.width : card.pxW
                        height: root.singleCol ? Math.max(Theme.px(120), card.pxH) : card.pxH
                        z: root.singleCol ? 1 : (Number(card.wData.z || (card.index + 1)) + (card.isSelected ? 500 : 0))
                        radius: root._widgetRadius(card.wStyle)
                        color: root._widgetSurfaceColor(card.wStyle)
                        border.width: root._widgetBorderWidth(card.wStyle, card.isSelected)
                        border.color: card.isSelected ? Theme.accent
                            : (Workspace.editMode ? Theme.borderStrong
                            : (card.wStyle.accentColor && String(card.wStyle.accentColor).length > 0 && String(card.wStyle.surface || "") === "outlined"
                                ? String(card.wStyle.accentColor) : Theme.border))
                        Behavior on border.color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                        clip: false

                        Rectangle {
                            anchors.fill: parent
                            radius: parent.radius
                            visible: !!(card.wStyle.accentColor && String(card.wStyle.accentColor).length > 0)
                                     && String(card.wStyle.surface || "") !== "transparent"
                            color: card.wStyle.accentColor || "transparent"
                            opacity: 0.08
                        }

                        Rectangle {
                            visible: !!card.wStyle.accentBar
                            anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                            anchors.margins: Theme.px(4)
                            width: Theme.px(3); radius: 2
                            color: card.effAccent
                        }

                        // Floating selection pill bar above selected widget
                        Rectangle {
                            visible: card.isSelected && card.y > height + Theme.spXs && card.x + width <= root.gridW
                            anchors.bottom: parent.top
                            anchors.bottomMargin: Theme.sp2xs
                            anchors.left: parent.left
                            z: 60
                            implicitWidth: selToolRow.implicitWidth + 2 * Theme.spXs
                            implicitHeight: selToolRow.implicitHeight + 4
                            radius: Theme.radiusMd
                            color: Theme.panel
                            border.width: 1
                            border.color: Theme.accent
                            RowLayout {
                                id: selToolRow
                                anchors.centerIn: parent
                                spacing: Theme.sp2xs
                                Text {
                                    textFormat: Text.PlainText
                                    text: I18n.t("ws.widget." + String(card.wData.type)) + (card.wStyle.locked ? " 🔒" : "")
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                    font.weight: Theme.fwTitle
                                }
                                PillButton { small: true; text: "↑"; actionHint: I18n.t("ws.insp.moveUp"); onClicked: Workspace.setWidgetLayer(root.pageId, card.wId, "up") }
                                PillButton { small: true; text: "↓"; actionHint: I18n.t("ws.insp.moveDown"); onClicked: Workspace.setWidgetLayer(root.pageId, card.wId, "down") }
                                PillButton { small: true; text: I18n.t("ws.insp.dupShort"); onClicked: Workspace.duplicateWidget(root.pageId, card.wId) }
                                PillButton { objectName: "ws-widget-remove"; small: true; text: "×"; actionHint: I18n.t("ws.menu.deleteWidget"); onClicked: Workspace.removeWidget(root.pageId, card.wId) }
                            }
                        }

                        // Clipped content container
                        Item {
                            anchors.fill: parent
                            clip: true

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: root._widgetMargin(card.wStyle)
                                anchors.leftMargin: root._widgetMargin(card.wStyle) + (card.wStyle.accentBar ? Theme.px(6) : 0)
                                spacing: Theme.spSm

                                RowLayout {
                                    visible: card.wStyle.showHeader !== false && card.wData.type !== "divider" && card.wData.type !== "actionButton"
                                    Layout.fillWidth: true
                                    spacing: Theme.spXs
                                    Icon {
                                        visible: !!(card.wStyle.icon && String(card.wStyle.icon).length > 0)
                                        name: String(card.wStyle.icon || "")
                                        size: Theme.fsMd
                                        color: card.effAccent
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        text: {
                                            if (card.wStyle.title && String(card.wStyle.title).length > 0) return String(card.wStyle.title);
                                            if (card.wCfg.title && String(card.wCfg.title).length > 0) return String(card.wCfg.title);
                                            if (card.wData.type === "statusColumn") return root._statusName(String(card.wCfg.statusId || "prog"));
                                            if (card.wData.type === "banner") return String(card.wCfg.heading || I18n.t("ws.widget.banner"));
                                            return I18n.t("ws.widget." + card.wData.type);
                                        }
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: Math.round(Theme.fsMd * root._fontScaleVal(card.wStyle))
                                        font.weight: Theme.fwHeading
                                    }
                                    PillButton {
                                        visible: !Workspace.editMode && card.wData.type === "statusColumn" && card.wCfg.showQuickAdd !== false
                                        small: true
                                        text: "+"
                                        actionHint: I18n.t("sidebar.newTask")
                                        enabled: Array.prototype.some.call(AppController.statuses, status => String(status.id) === String(card.wCfg.statusId || "prog"))
                                        onClicked: root.newTaskInStatusRequested(String(card.wCfg.statusId || "prog"))
                                    }
                                }

                                StudioWidgetBody {
                                    // The pointer is intercepted by the edit surface. Do the
                                    // same for keyboard and assistive actions underneath.
                                    enabled: !Workspace.editMode
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    pageId: root.pageId
                                    widget: card.wData
                                    rev: root._rev
                                    suppliedSummary: root.summary
                                    fontScale: root._fontScaleVal(card.wStyle)
                                    widgetAccent: card.effAccent
                                    onOpenTaskRequested: (tid) => root.openTaskRequested(tid)
                                    onOpenEventRequested: (eid, occ) => root.openEventRequested(eid, occ)
                                    onOpenNoteRequested: (nid) => root.openNoteRequested(nid)
                                    onSwitchProfileRequested: (profileId) => root.switchProfileRequested(profileId)
                                    onReviewCaptureRequested: (request) => root.reviewCaptureRequested(request)
                                    onTaskCaptured: (title, taskId) => root.taskCaptured(title, taskId)
                                    onPersonEditRequested: id => root.personEditRequested(id)
                                    onPersonAddRequested: root.personAddRequested()
                                    onNewTaskInStatusRequested: (sid) => root.newTaskInStatusRequested(sid)
                                    onRunCommandRequested: (cmd) => root.runCommandRequested(cmd)
                                    onOpenCustomPageRequested: (pid) => root.openCustomPageRequested(pid)
                                    onRevBump: root.refreshSoon()
                                }
                            }
                        }

                        // Whole-card Select + Free Drag + Right-Click Menu overlay in Edit Mode
                        MouseArea {
                            id: selectDragMA
                            objectName: "ws-card-select-" + card.wData.type
                            activeFocusOnTab: visible
                            Accessible.role: Accessible.Button
                            Accessible.name: card.wStyle.title || I18n.t("ws.widget." + card.wData.type)
                            Accessible.onPressAction: Workspace.selectWidget(card.wId)
                            onActiveFocusChanged: if (activeFocus) root.revealItem(card.wData)
                            FocusRing { target: selectDragMA }
                            Keys.onPressed: (e) => {
                                if (root.menuKey(e)) {
                                    root.showWidgetMenu(card, Theme.spSm, Theme.spSm);
                                    e.accepted = true;
                                } else if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                                    if (!e.isAutoRepeat) Workspace.selectWidget(card.wId);
                                    e.accepted = true;
                                } else if (!card.isSelected) {
                                    // Never move or delete the previously selected card.
                                    e.accepted = [Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down,
                                                  Qt.Key_Delete, Qt.Key_Backspace, Qt.Key_D].indexOf(e.key) >= 0;
                                }
                            }
                            anchors.fill: parent
                            z: 20
                            visible: Workspace.editMode
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            cursorShape: card.wStyle.locked ? Qt.PointingHandCursor : (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor)
                            preventStealing: true
                            property real startPxX: 0
                            property real startPxY: 0
                            property real origX: 0
                            property real origY: 0
                            property bool moved: false

                            onPressed: (m) => {
                                root.forceActiveFocus();
                                if (m.button === Qt.RightButton) {
                                    root.showWidgetMenu(card, m.x, m.y);
                                    return;
                                }
                                const pt = selectDragMA.mapToItem(gridCanvas, m.x, m.y);
                                selectDragMA.startPxX = pt.x;
                                selectDragMA.startPxY = pt.y;
                                selectDragMA.origX = card.pxX;
                                selectDragMA.origY = card.pxY;
                                selectDragMA.moved = false;
                                if (!card.wStyle.locked && !root.singleCol) {
                                    root._previewPxX = card.pxX;
                                    root._previewPxY = card.pxY;
                                    root._previewPxW = card.pxW;
                                    root._previewPxH = card.pxH;
                                    root._guideX = -1;
                                    root._guideY = -1;
                                }
                            }
                            onPositionChanged: (m) => {
                                if (!pressed || card.wStyle.locked || root.singleCol || (m.buttons & Qt.RightButton) !== 0) return;
                                const pt = selectDragMA.mapToItem(gridCanvas, m.x, m.y);
                                const dx = pt.x - selectDragMA.startPxX;
                                const dy = pt.y - selectDragMA.startPxY;
                                if (!selectDragMA.moved && Math.abs(dx) < Theme.px(5) && Math.abs(dy) < Theme.px(5)) return;
                                selectDragMA.moved = true;
                                root._dragActive = true;
                                const sn = root._snapGeometry(
                                    card.wId,
                                    selectDragMA.origX + dx,
                                    selectDragMA.origY + dy,
                                    card.pxW,
                                    card.pxH,
                                    "",
                                    (m.modifiers & Qt.AltModifier) !== 0
                                );
                                root._previewPxX = sn.x;
                                root._previewPxY = sn.y;
                                root._guideX = sn.guideX;
                                root._guideY = sn.guideY;
                            }
                            onReleased: (m) => {
                                // Opening the inspector on press would move the canvas under the pointer.
                                if (m.button !== Qt.LeftButton) return;
                                if (!selectDragMA.moved) Workspace.selectWidget(card.wId);
                                else {
                                    root._dragActive = false;
                                    root._guideX = -1;
                                    root._guideY = -1;
                                    root._commitPixelBox(card.wId, root._previewPxX, root._previewPxY, card.pxW, card.pxH);
                                }
                            }
                            onCanceled: {
                                root._dragActive = false;
                                root._guideX = -1;
                                root._guideY = -1;
                                selectDragMA.moved = false;
                            }
                        }

                        // 8-direction resize handles (N, S, E, W, NE, NW, SE, SW)
                        Repeater {
                            // Only the editable selection needs handles. A
                            // dashboard at rest has no resize hit targets.
                            model: card && card.isSelected && !root.singleCol && !card.wStyle.locked
                                   ? ["n", "s", "e", "w", "ne", "nw", "se", "sw"] : []
                            delegate: ResizeHandle {
                                id: rh
                                required property string modelData
                                edge: rh.modelData
                                widgetId: card ? card.wId : ""
                                minPxH: card ? card.minH : 0
                                widgetBox: card ? ({ x: card.pxX, y: card.pxY, w: card.pxW, h: card.pxH }) : ({})
                            }
                        }
                    }
                }
            }
        }
    }
}
