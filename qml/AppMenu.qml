import QtQuick
import QtQuick.Controls.Basic
import TodoCpp
import "KeyRules.js" as KeyRules

// Every context and drop-down menu in the app. Basic's own Menu is a square
// box in the window colour with 40px rows, drawn black whatever the theme
// said; this is a themed panel with compact rows. Items are AppMenuItem and
// AppMenuSeparator.
Menu {
    id: menu
    margins: Theme.spSm
    width: Theme.popupWidth(implicitWidth, Overlay.overlay)
    // The Basic menu's ListView scrolls automatically when constrained.
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    topPadding: Theme.spXs
    bottomPadding: Theme.spXs
    leftPadding: Theme.spXs
    rightPadding: Theme.spXs
    // Actions and dynamic insertItem() calls get the themed row too.
    delegate: AppMenuItem {}
    contentItem: ChoiceList {
        id: rows
        implicitHeight: contentHeight
        model: menu.contentModel
        currentIndex: menu.currentIndex
        interactive: contentHeight > height
        keyNavigationEnabled: false
        // A freshly opened pointer menu has no focused MenuItem yet.
        Keys.onPressed: event => { event.accepted = menu.typeKey(event); }
    }

    // A single dwell timer per menu, including menus created on demand.
    // Keep the parent in place while crossing the shared edge of two lists.
    property MenuItem _candidate: null
    property Item _owner: null
    property var _branch: null
    property var _cascadeParent: null
    property Item _previousParent: null
    readonly property Timer _dwell: Timer {
        interval: 220
        onTriggered: {
            const row = menu._candidate as AppMenuItem;
            if (!menu.visible || !row || !row.visible || !row.hovered || !row.enabled) return;
            if (menu._owner === row) return;
            menu.dismissBranch();
            const provide = row.listProvider;
            if (!row.opensList || typeof provide !== "function") return;
            const child = provide();
            const win = row.Window.window;
            if (!child || !win || !child.parent) return;
            menu._owner = row;
            menu._branch = child;
            if (child instanceof Menu) {
                // Qt dismisses unrelated menus when a second one opens.
                // Register the relationship for this hover only. Keep the
                // original row with its shortcuts and touch/keyboard path.
                menu._previousParent = child.parent;
                menu.addMenu(child);
                const proxy = menu.itemAt(menu.count - 1);
                proxy.visible = false;
                proxy.height = 0;
                child.parent = row;
                if (child instanceof AppMenu) child._cascadeParent = menu;
                child.open();
                return;
            }
            const p = row.mapToItem(win.contentItem, 0, 0);
            const right = p.x + row.width;
            const left = p.x - child.width;
            const room = win.width - right - Theme.spXs;
            const x = room >= child.width || room >= p.x ? right : left;
            const y = Math.max(Theme.spXs, Math.min(p.y - child.topPadding, win.height - child.height - Theme.spXs));
            const where = win.contentItem.mapToItem(child.parent,
                Math.max(Theme.spXs, Math.min(x, win.width - child.width - Theme.spXs)), y);
            child.x = where.x;
            child.y = where.y;
            child.open();
        }
    }
    function hoverRow(row) {
        menu._dwell.stop();
        menu._candidate = row;
        if (menu.visible && (menu._branch || row.opensList)) menu._dwell.start();
    }
    function dismissBranch() {
        const child = menu._branch;
        menu._branch = null;
        menu._owner = null;
        if (!child) return;
        if (child instanceof AppMenu) child._cascadeParent = null;
        if (child.visible) child.close();
        if (child instanceof Menu && menu.menuAt(menu.count - 1) === child) {
            menu.takeMenu(menu.count - 1);
            child.parent = menu._previousParent;
            menu._previousParent = null;
        }
    }
    readonly property Connections _childWatch: Connections {
        target: menu._branch
        function onClosed() {
            if (!menu._branch) return;
            const switching = menu._candidate && menu._candidate !== menu._owner && menu._candidate.hovered;
            menu.dismissBranch();
            if (!switching) menu.close();
        }
    }
    onAboutToHide: {
        menu._dwell.stop();
        menu._candidate = null;
        menu.dismissBranch();
    }

    // A list opened from a row of another menu (the card's Status ›,
    // Priority ›) goes back to that menu on Left, as a cascading submenu
    // does (PERA-2). The owner reopens the parent on back(), once this list
    // has finished closing, so focus is handed over in one direction only.
    // Enter, Right and a quick click replace the parent menu. Stay at its
    // opening point even if the pointer is on a different monitor.
    function showChoices(owner: Menu) {
        if (!owner || !owner.parent || !menu.parent) return;
        const p = owner.parent.mapToItem(menu.parent, owner.x, owner.y);
        menu.popup(p.x, p.y);
        for (let i = 0; i < menu.count; ++i) {
            const row = menu.itemAt(i) as MenuItem;
            if (row && row.enabled && row.visible && row.checked) {
                menu.currentIndex = i;
                return;
            }
        }
        menu.moveCursor(0, 1, false);
    }
    function resumeChoice(origin: MenuItem) {
        if (!origin || !origin.enabled) return;
        for (let i = 0; i < menu.count; ++i) {
            if (menu.itemAt(i) !== origin) continue;
            menu.popup(menu.x, menu.y);
            if (origin.visible) menu.currentIndex = i;
            else menu.moveCursor(0, 1, false);
            return;
        }
    }

    property bool backOnLeft: false
    readonly property bool canGoBack: backOnLeft || !!_cascadeParent
    // A list reached by dwelling on a row may open without a current
    // item. Give the Back row the key handler until a choice is hovered.
    onOpened: {
        if (menu.backOnLeft && menu.currentIndex < 0 && menu.count > 0) {
            const backRow = menu.itemAt(0) as AppMenuItem;
            if (backRow && backRow.isBack && backRow.enabled) menu.currentIndex = 0;
        }
        if (menu.currentIndex < 0 && menu.activeFocus) rows.forceActiveFocus(Qt.PopupFocusReason);
    }
    // Whether the rows keep a check / glyph column (R3-041): only when one
    // of them has a glyph, a ring or a check to show.
    readonly property bool glyphColumn: {
        for (let i = 0; i < menu.count; i++) {
            const it = menu.itemAt(i) as AppMenuItem;
            if (it && it.visible && it._ownCol) return true;
        }
        return false;
    }
    // A list opened from a row goes back on Esc too, and only a second Esc
    // (in the menu it came from) closes everything (APP-279).
    closePolicy: menu.canGoBack ? (Popup.CloseOnPressOutside | Popup.CloseOnPressOutsideParent)
                                 : (Popup.CloseOnEscape | Popup.CloseOnPressOutside)
    signal back()
    property bool _backPending: false
    function goBack() {
        // A hover cascade still has its original menu behind it. Return
        // to that exact row without closing and recreating the parent.
        const outer = menu._cascadeParent;
        if (outer && outer._branch === menu) {
            const row = outer._owner;
            outer._dwell.stop();
            outer._candidate = null;
            outer.dismissBranch();
            if (outer.visible && row && row.enabled && row.visible) {
                for (let i = 0; i < outer.count; ++i) {
                    if (outer.itemAt(i) !== row) continue;
                    outer.currentIndex = i;
                    row.forceActiveFocus(Qt.BacktabFocusReason);
                    break;
                }
            }
            return;
        }
        menu._backPending = true;
        menu.close();
    }
    onClosed: {
        menu._typed = "";
        menu._typedAt = 0;
        if (!menu._backPending) return;
        menu._backPending = false;
        menu.back();
    }

    // Typing in a menu (APP-279): a digit runs the row that has it as its
    // number (1–4 in Priority, the columns in Status); letters find a row
    // by the start of its name, "гот" → "Готово", and a pause of a second
    // starts the search over.
    property string _typed: ""
    property real _typedAt: 0
    function moveCursor(start, step, wrap) {
        for (let n = 0; n < menu.count; ++n) {
            const raw = start + step * n;
            if (!wrap && (raw < 0 || raw >= menu.count)) break;
            const i = (raw + menu.count) % menu.count;
            const row = menu.itemAt(i) as MenuItem;
            if (!row || !row.enabled || !row.visible) continue;
            menu.currentIndex = i;
            rows.positionViewAtIndex(i, ListView.Contain);
            return true;
        }
        return false;
    }
    // Editors can interpret typed input as a command or return it to the
    // document. Ordinary menus keep the shared, timed type-ahead below.
    property var textKeyHandler: null
    function typeKey(event) {
        if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return false;
        const handler = menu.textKeyHandler;
        if (typeof handler === "function" && handler(event)) return true;
        const key = event.key;
        if (menu.canGoBack && (key === Qt.Key_Left || key === Qt.Key_Escape)) {
            if (!event.isAutoRepeat) menu.goBack();
            return true;
        }
        if (key === Qt.Key_Up || key === Qt.Key_Down || key === Qt.Key_Home || key === Qt.Key_End
                || key === Qt.Key_PageUp || key === Qt.Key_PageDown) {
            menu._dwell.stop();
            menu._typed = "";
            menu._typedAt = 0;
            if (key === Qt.Key_Up || key === Qt.Key_Down) {
                const delta = key === Qt.Key_Up ? -1 : 1;
                const from = menu.currentIndex < 0 && delta < 0 ? 0 : menu.currentIndex;
                menu.moveCursor(from + delta, delta, true);
                return true;
            }
            const target = rows.destination(key);
            const step = key === Qt.Key_Home || key === Qt.Key_PageDown ? 1 : -1;
            // At either end a disabled footer or a heading may be the target.
            // Try the requested direction first, then the nearest real action.
            if (!menu.moveCursor(target, step, false)) menu.moveCursor(target, -step, false);
            return true;
        }
        const t = event.text;
        if (!t || !t.trim() || /[\x00-\x1f\x7f]/.test(t)) return false;
        menu._dwell.stop();
        if (t.length === 1 && t >= "1" && t <= "9") {
            for (let i = 0; i < menu.count; i++) {
                const it = menu.itemAt(i) as AppMenuItem;
                if (it && it.number === Number(t) && it.enabled && it.visible) {
                    if (event.isAutoRepeat) return true;
                    menu.currentIndex = i;
                    it.triggered();
                    return true;
                }
            }
        }
        const now = Date.now();
        const labels = [];
        for (let i = 0; i < menu.count; i++) {
            const it = menu.itemAt(i) as AppMenuItem;
            labels.push(it && it.enabled && it.visible && !it.isBack ? it.text : "");
        }
        const match = KeyRules.typeAheadStep(labels, t, menu.currentIndex, menu._typed, menu._typedAt, now);
        menu._typed = match.typed;
        menu._typedAt = now;
        if (match.index >= 0) menu.currentIndex = match.index;
        return true;
    }

    // As wide as the longest row, between the old fixed 200px and a cap
    // past which a row elides. A fixed 200px cut Russian rows mid-letter
    // ("Запланировать в календар") with no ellipsis (VISP-5). Measured from
    // each row's naturalWidth, which does not depend on the row's own width,
    // so the menu's width and its rows' widths do not chase each other.
    property int minWidth: Theme.px(200)
    readonly property int maxWidth: Theme.px(360)
    contentWidth: {
        let w = menu.minWidth - menu.leftPadding - menu.rightPadding;
        // The header line counts too, so "APP-109 · Рефакторинг обработчика
        // вебхуков" fits up to the cap (R3-047).
        for (let i = 0; i < menu.count; i++) {
            const it = menu.itemAt(i) as AppMenuItem;
            const head = menu.itemAt(i) as AppMenuHeader;
            if (it && it.visible) w = Math.max(w, it.naturalWidth);
            else if (head && head.visible) w = Math.max(w, head.naturalWidth);
        }
        return Math.min(w, menu.maxWidth - menu.leftPadding - menu.rightPadding);
    }

    // A menu the keyboard has left is closed. Left open behind the board or
    // a dialog, it got focus back when that dialog closed, invisible to the
    // user, and the next Enter triggered whichever row it was on (PERA-1).
    // An open cascading submenu of this one does not count as leaving.
    // Qt drops focus before aboutToHide. Defer the focus check so a
    // normal close does not call close() twice and emit closed() twice.
    onActiveFocusChanged: if (!activeFocus && visible) Qt.callLater(menu.closeIfAbandoned)
    function closeIfAbandoned() {
        if (menu.activeFocus || !menu.visible || menu._branch) return;
        const cur = menu.currentIndex >= 0 ? menu.itemAt(menu.currentIndex) as MenuItem : null;
        if (cur && cur.subMenu && cur.subMenu.visible) return;
        menu.close();
    }

    // A raised surface (VISP-8): panel was the colour of the board's columns
    // and the hairline borderStrong 1.2:1 against them, so a card menu ran
    // into the cards under it. The popup level of elevation (APP-182) lifts
    // it off the page, like every drop-down, suggestion list and tooltip.
    background: PopupSurface {
        implicitWidth: menu.minWidth
        implicitHeight: Theme.px(32)
    }

    enter: PopEnter {}
    // Closing must release the popup immediately. A second right click
    // or Shift+F10 during the fade otherwise targets a disappearing menu.
    exit: null
}
