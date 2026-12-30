pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC
import TodoCpp
import "ToastTiming.js" as Timing

// The notices at the bottom of the window (sheet X/N-Ntf-Toasts, DG-140).
//
// One at a time, bottom centre: a ring for the kind, the text, an underlined
// action and its key ("Готово: APP-112  Отменить  Ctrl Z"). The rest wait,
// counted as "+N" on the one on screen (and every notice is in the log). A
// toast with an action (Undo, Retry) is never pushed off: a plain notice
// gives way to a newcomer, an action toast makes the newcomer wait.
// A burst (a-27, N/X-Ntf-Toasts) is one toast with a count: the newcomer
// says how many it pushed off ("Готово: 3 задачи  +2 события") and, with no
// action of its own, offers the log they are in ("Журнал  Ctrl Shift L").
//
// show(message, kind) / showWithAction(message, label, seconds, fn, kind) as
// before; `kind` is "info" | "success" | "warning" | "error" and picks the
// ring. show(message, kind, tag): a
// plain notice with the same tag as one on screen takes its place instead of
// stacking ("Scale 110%" then "Scale 125%" while Ctrl+= is pressed).
//
// The toast sits on a popup's elevation. Its time (ToastTiming.js) stands
// still while the pointer or the keyboard is on it and while the window is in
// the background or minimized. An error is told by its shape and words, not
// by red (the sheet); the bold style tints the ring.
//
// The item spans the area the toasts may use (`areaWidth`, the work area in
// Main); the stack places itself inside it.
Item {
    id: root
    // The width the toast lives in: the work area beside the side rail.
    property real areaWidth: parent ? parent.width : 600
    // Always the bottom centre now (the sheet); kept for callers.
    readonly property bool wide: false
    // Never wider than this, whatever the message: a 1000px bar at 1100px
    // covered the board it was talking about. Long text wraps (three lines).
    readonly property real maxToastWidth: Math.max(0, Math.min(Theme.toastMaxWidth, areaWidth - 2 * Theme.sp3xl))
    readonly property int maxVisible: 1
    // Waiting behind the one on screen: "+N".
    readonly property int waiting: _queue.length

    // Whether someone can see the toasts: the window is in front and not
    // minimized. Bound to the window; a test sets it.
    property bool appVisible: Window.active && Window.visibility !== Window.Minimized
                              && Window.visibility !== Window.Hidden
    // The pointer is over the stack. Bound to the hover handler; a test
    // (offscreen, where nothing hovers) sets it.
    property bool hoverHeld: stackHover.hovered
    // The keyboard is on a toast's action.
    readonly property bool focusInside: {
        let it = Window.activeFocusItem;
        while (it) {
            if (it === root) return true;
            it = it.parent;
        }
        return false;
    }
    // Time stands still while the toasts cannot be read, or are being read.
    readonly property bool held: hoverHeld || focusInside || !appVisible

    // What is on screen (oldest first) and what is waiting.
    property var _items: []
    property var _queue: []
    property int _seq: 0
    // Toast ids that have played their entrance. The Repeater rebuilds every
    // card when the list changes; only a new one slides in. Mutated in place:
    // nothing binds to it.
    property var _entered: ({})
    // True the first time a card for this toast id is built.
    function _firstShow(id) {
        if (_entered[id]) return false;
        _entered[id] = true;
        return true;
    }

    // The newest visible toast, for callers and tests that read one.
    readonly property string message: _items.length ? _items[_items.length - 1].message : ""
    readonly property string kind: _items.length ? _items[_items.length - 1].kind : "info"
    readonly property string actionLabel: _items.length ? _items[_items.length - 1].actionLabel : ""
    readonly property int count: _items.length
    readonly property bool passive: kind === "info" && _items.length > 0 && !!_items[_items.length - 1].yields
    // The cards as drawn: what a coach mark about a toast stands beside.
    readonly property Item cardsItem: stack
    // "Журнал" on a burst: Main opens the event log.
    signal logRequested()
    signal focusReturnRequested()

    implicitWidth: stack.width
    implicitHeight: stack.height

    onHeldChanged: {
        const now = Date.now();
        for (let i = 0; i < _items.length; i++) {
            if (held) Timing.hold(_items[i], now);
            else Timing.resume(_items[i], now);
        }
        _tick();
    }

    function _duration(kind, seconds, hasAction) {
        return Timing.duration(kind, seconds, hasAction);
    }

    function _push(entry) {
        const now = Date.now();
        // An Undo toast names what Ctrl+Z takes back — the newest action. One
        // waiting behind an older Undo named the older action while Ctrl+Z
        // undid the newest (PERSONA-7): the newest replaces it.
        if (entry.undo || entry.redo) {
            entry.owner = AppController.activeProfileId;
            _queue = _queue.filter(q => !q.undo && !q.redo);
            const kept = _items.filter(it => !it.undo && !it.redo);
            if (kept.length !== _items.length) _items = kept;
        }
        // The same plain notice twice in a row (a sync that keeps saying it is
        // running) refreshes the one on screen instead of stacking a copy.
        for (let i = 0; i < _items.length; i++) {
            const it = _items[i];
            const sameTag = !!entry.tag && it.tag === entry.tag;
            if (!it.actionLabel && !entry.actionLabel
                    && (sameTag || (it.message === entry.message && it.kind === entry.kind))) {
                it.message = entry.message;
                it.kind = entry.kind;
                Timing.start(it, entry.ms, now, held);
                _items = _items.slice();
                _tick();
                return;
            }
        }
        if (_items.length >= maxVisible) {
            // Make room by retiring the oldest plain notice, or an action
            // toast that only offers more to read ("Updated · What's new"):
            // it held an Undo back for its ten seconds (A5-19).
            let drop = -1;
            for (let i = 0; i < _items.length; i++) if (!_items[i].actionLabel || _items[i].yields) { drop = i; break; }
            if (drop < 0) { _queue = _queue.concat([entry]); return; }
            const next = _items.slice();
            // Pushed off unread: the newcomer counts it, and the ones it
            // had pushed off (a-27).
            entry.burst = (Number(next[drop].burst) || 0) + 1;
            next.splice(drop, 1);
            _items = next;
        }
        Timing.start(entry, entry.ms, now, held);
        _items = _items.concat([entry]);
        _tick();
    }

    function show(s, k, tag) {
        _push({ id: ++_seq, message: String(s), kind: k || "info", actionLabel: "", actionFn: null,
                ms: _duration(k || "info", 0, false), tag: tag || "" });
    }
    // `key`: the shortcut that does the action too, shown after it ("Ctrl Z").
    // `yields`: a newcomer pushes it off as it would a plain notice — for an
    // action nobody loses anything by missing.
    // `relabel`: () => ({ message, actionLabel }), the same words in the
    // language the app speaks now (see relanguage()).
    function showWithAction(s, label, seconds, fn, k, key, yields, relabel) {
        _push({ id: ++_seq, message: String(s), kind: k || "info", actionLabel: label || "",
                actionFn: fn, action2Label: "", action2Fn: null, key: key || "", yields: !!yields,
                relabel: typeof relabel === "function" ? relabel : null,
                ms: _duration(k || "info", seconds, !!label) });
    }
    // The language changed under the toasts: "Обновлено: 0.8.2 → 0.8.9" stayed
    // up in an English UI (F3-EYES-19). A toast that can say it again does;
    // the rest go. An Undo stays with its button in the new language: its
    // words say what was done, and the button was the way back to it.
    function relanguage() {
        const can = function (e) { return typeof e.relabel === "function" || (e.undo && e.actionLabel !== ""); };
        const again = function (e) {
            if (typeof e.relabel !== "function") {
                // A capture can offer Open first. Never relabel that button
                // as Undo while its handler still opens the document.
                const slot = e.undoSlot;
                if (slot === 1) e.action2Label = I18n.t("undo.action");
                else if (slot === 2) e.action3Label = I18n.t("undo.action");
                else e.actionLabel = I18n.t("undo.action");
                if (e.openFirst && slot > 0) e.actionLabel = I18n.t("capture.open");
                return;
            }
            const r = e.relabel();
            e.message = String(r.message);
            if (r.actionLabel !== undefined) e.actionLabel = String(r.actionLabel);
        };
        const keep = _items.filter(can);
        keep.forEach(again);
        const wait = _queue.filter(can);
        wait.forEach(again);
        _queue = wait;
        _items = keep;
        _promote();
    }
    Connections {
        target: I18n
        function onLangChanged() { root.relanguage(); }
    }
    // An Undo for the action just done (Main.onUndoableToast): replaces an
    // older Undo on screen, and loses its action when the history goes.
    // `serial`: the history entry it names (by default the newest).
    function showUndo(s, label, seconds, fn, k, key, serial) {
        _push({ id: ++_seq, message: String(s), kind: k || "info", actionLabel: label || "",
                actionFn: fn, action2Label: "", action2Fn: null, key: key || "", undo: true,
                serial: serial !== undefined ? Number(serial) : Number(AppController.undoSerialForToast()),
                ms: _duration(k || "info", seconds, !!label) });
    }
    function showRedo(s, serial) {
        if (!(serial > 0)) return;
        _push({ id: ++_seq, message: String(s), kind: "success", actionLabel: I18n.t("undo.redoAction"),
                actionFn: () => AppController.redoEntry(serial), action2Label: "", action2Fn: null,
                key: I18n.shortcut("redo"), redo: true, serial: serial, ms: _duration("success", 0, true) });
    }
    // Ctrl+Z took back what an Undo toast names (A1-21): it went on showing
    // the change just undone, with an Undo link, while the "undone" notice
    // waited behind it. History serials only grow, so a toast whose entry
    // is newer than the top of the history names an undone action: it goes.
    function retireUndone(top) {
        const redo = AppController.pendingRedoSerial;
        removeIf(e => (e.undo && e.serial > 0 && e.serial > top) || (e.redo && e.serial !== redo));
    }

    // A previous view's receipt should not sit on the new editor. Errors,
    // undo and other decisions must survive, as must new clipboard feedback.
    function retireReceipts() {
        removeIf(e => (e.kind === "info" || e.kind === "success") && !e.actionLabel && !e.undo);
    }
    function removeIf(done) {
        const keep = _items.filter(function (e) { return !done(e); });
        const wait = _queue.filter(function (e) { return !done(e); });
        if (wait.length !== _queue.length) _queue = wait;
        if (keep.length !== _items.length) {
            _items = keep;
            _promote();
        }
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            root.removeIf(e => (e.undo || e.redo) && e.owner !== AppController.activeProfileId);
        }
        function onPendingUndoChanged() {
            // The very last Ctrl+Z has no previous serial. An Open button
            // on a just-undone capture would otherwise point to nothing.
            root.retireUndone(Number(AppController.undoSerialForToast()));
            if (!AppController.hasPendingUndo) root.dropUndo();
        }
    }
    // The undo history is gone (a profile switch, the action undone with
    // Ctrl+Z): an Undo toast that stays up offered a button that did nothing
    // (IDIOT-SHELL-4). It keeps its words and drops the action.
    function dropUndo() {
        let changed = false;
        const strip = function (e) {
            if (!e.undo) return;
            e.undo = false;
            if (e.undoSlot === 1 && e.action2Label) {
                e.action2Label = "";
                e.action2Fn = null;
                changed = true;
                return;
            }
            if (e.undoSlot === 2 && e.action3Label) {
                e.action3Label = "";
                e.action3Fn = null;
                changed = true;
                return;
            }
            if (!e.actionLabel) return;
            e.actionLabel = "";
            e.actionFn = null;
            e.key = "";
            changed = true;
        };
        _items.forEach(strip);
        _queue.forEach(strip);
        if (changed) _items = _items.slice();
    }
    // Up to three actions side by side ([{label, fn}, …]): "Open in
    // tracker" / "Archive" for a refused move (APP-204); open / in 15 min /
    // next free window on a task block's start (APP-256). Same look, same
    // clock: an action keeps it up at least ToastTiming.ACTION_MS.
    // `undoSlot`: the index of the action that is an Undo of the newest
    // action, if any: a newer Undo replaces the toast rather than waiting
    // behind it (A2-28), and a lost history drops that action only.
    function showWithActions(s, actions, seconds, k, undoSlot) {
        const a = actions || [];
        const label = a.length > 0 ? String(a[0].label) : "";
        const slot = typeof undoSlot === "number" && undoSlot >= 0 && undoSlot < a.length ? undoSlot : -1;
        _push({ id: ++_seq, message: String(s), kind: k || "info", undo: slot >= 0, undoSlot: slot,
                serial: slot >= 0 ? Number(AppController.undoSerialForToast()) : 0,
                openFirst: slot > 0 && label === I18n.t("capture.open"),
                actionLabel: label, actionFn: a.length > 0 ? a[0].fn : null,
                action2Label: a.length > 1 ? String(a[1].label) : "", action2Fn: a.length > 1 ? a[1].fn : null,
                action3Label: a.length > 2 ? String(a[2].label) : "", action3Fn: a.length > 2 ? a[2].fn : null,
                ms: _duration(k || "info", seconds, a.length > 0) });
    }

    function dismiss(id) {
        if (root.focusInside && _items.some(entry => entry.id === id)) root.focusReturnRequested();
        const next = [];
        for (let i = 0; i < _items.length; i++) if (_items[i].id !== id) next.push(_items[i]);
        _items = next;
        _promote();
    }
    function clear() { _items = []; _queue = []; expiry.stop(); }

    function _promote() {
        const now = Date.now();
        while (_queue.length && _items.length < maxVisible) {
            const e = _queue[0];
            _queue = _queue.slice(1);
            Timing.start(e, e.ms, now, held);
            _items = _items.concat([e]);
        }
        _tick();
    }

    // One timer for the stack: wakes for the next toast to run out. While
    // the stack is held nothing counts down, and the timer sleeps.
    function _tick() {
        const s = Timing.sweep(_items, Date.now());
        if (s.expired > 0) {
            _items = s.keep;
            if (_queue.length) { _promote(); return; }
        }
        if (s.next < Infinity) {
            expiry.interval = Math.max(16, s.next);
            expiry.restart();
        } else {
            expiry.stop();
        }
    }
    Timer { id: expiry; repeat: false; onTriggered: root._tick() }

    Column {
        id: stack
        objectName: "toast-stack"
        // Bottom-right of a wide work area, bottom centre of a narrow one.
        x: root.wide ? root.width - width - Theme.sp3xl : Math.round((root.width - width) / 2)
        anchors.bottom: parent.bottom
        spacing: Theme.spMd

        HoverHandler { id: stackHover }

        Repeater {
            model: root._items
            delegate: cardComp
        }
    }

    // A toast that leaves (dismissed, run out, pushed off) is gone from the
    // list at once, so counts and tests see it go; a copy of its card stays
    // a moment longer and sinks out (APP-175). Not with "Reduce motion".
    property var _ghosts: []
    property var _shown: []
    on_ItemsChanged: {
        const now = {};
        for (let i = 0; i < _items.length; i++) now[_items[i].id] = true;
        const gone = [];
        for (let i = 0; i < _shown.length; i++) {
            if (now[_shown[i].id]) continue;
            delete _entered[_shown[i].id];
            if (Theme.motion > 0) gone.push(Object.assign({}, _shown[i], { ghost: true }));
        }
        _shown = _items;
        // A burst can replace this slot dozens of times in one frame.
        // Only the last visible card has a departure to animate.
        if (gone.length) _ghosts = gone;
    }
    function _dropGhost(id) {
        _ghosts = _ghosts.filter(g => g.id !== id);
    }
    Item {
        id: ghostLayer
        x: stack.x
        width: stack.width
        anchors.bottom: parent.bottom
        enabled: false
        Accessible.ignored: true
        Repeater {
            model: root._ghosts
            delegate: cardComp
        }
    }

    // The full label is the hit target even after wrapping in a short window.
    component ToastAction: Item {
        id: action
        required property string targetName
        required property string label
        required property real limit
        property string explanation: ""
        signal activated()

        visible: label.length > 0
        implicitWidth: Math.ceil(caption.implicitWidth)
        implicitHeight: Math.max(Theme.chipHSmall, caption.height + Theme.spXs)
        width: Math.min(implicitWidth, limit)
        Text {
            id: caption
            width: parent.width
            anchors.verticalCenter: parent.verticalCenter
            horizontalAlignment: Text.AlignHCenter
            textFormat: Text.PlainText
            text: action.label
            wrapMode: Text.Wrap
            color: Theme.toastText
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            font.underline: true
        }
        ClickArea {
            objectName: action.targetName
            label: action.label
            showTip: action.explanation.length > 0
            tip: action.explanation
            Accessible.description: action.explanation
            onActivated: action.activated()
        }
    }

    Component {
        id: cardComp
            Item {
                id: card
                required property var modelData
                readonly property bool ghost: !!modelData.ghost
                objectName: card.ghost ? "toast-ghost" : "toast-card"
                // A ghost sits on the stack's bottom edge, where it was.
                y: card.ghost ? -card.height : 0
                readonly property color kindColor: Theme.toastKindColor(modelData.kind)
                readonly property bool alert: modelData.kind === "warning" || modelData.kind === "error"
                readonly property int leftPad: Theme.spXl
                readonly property int rightPad: Theme.spSm
                // Whether this card plays its entrance (a new toast, not a
                // rebuilt one) — read by tests.
                property bool entering: false
                // What the card reads from the stack.
                readonly property bool wide: root.wide
                readonly property real cap: root.maxToastWidth
                readonly property real lane: stack.width

                width: Math.min(card.cap, card.usable + card.leftPad + card.rightPad + card.closeRoom)
                height: Math.max(Theme.px(40), rowL.implicitHeight + 2 * Theme.spMd)
                x: card.wide ? card.lane - card.width : Math.round((card.lane - card.width) / 2)
                Accessible.role: Accessible.AlertMessage
                Accessible.name: modelData.message
                transform: Translate { id: slide; objectName: "toast-slide"; y: 0 }

                // Either action closes the toast, then runs.
                function runAction(fn) {
                    root.dismiss(card.modelData.id);
                    if (typeof fn === "function") fn();
                }

                Component.onCompleted: {
                    if (card.ghost) { leave.start(); return; }
                    const id = card.modelData.id;
                    if (!root._firstShow(id)) return;
                    card.entering = true;
                    if (Theme.reducedMotion) return;   // appear, no movement
                    slide.y = Theme.toastSlide;
                    card.opacity = 0;
                    enter.start();
                }

                SequentialAnimation {
                    id: leave
                    ParallelAnimation {
                        NumberAnimation { target: slide; property: "y"; to: Theme.toastSlide; duration: Theme.durMoveOut; easing.type: Theme.easeExit }
                        NumberAnimation { target: card; property: "opacity"; to: 0; duration: Theme.durMoveOut; easing.type: Theme.easeExit }
                    }
                    ScriptAction { script: root._dropGhost(card.modelData.id) }
                }

                ParallelAnimation {
                    id: enter
                    NumberAnimation { target: slide; property: "y"; to: 0; duration: Theme.durMove; easing.type: Theme.easeEnter }
                    NumberAnimation { target: card; property: "opacity"; to: 1; duration: Theme.durMove; easing.type: Theme.easeEnter }
                }

                ElevationShadow {
                    color: Theme.popupShadow
                    offset: Theme.popupShadowOffset
                    depth: Theme.popupShadowDepth
                    radius: Theme.popupRadius
                }

                Rectangle {
                    id: face
                    anchors.fill: parent
                    radius: Theme.popupRadius
                    color: Theme.toastBg
                    border.color: Theme.toastBorder
                    border.width: 1
                    // Block clicks through the notice to tasks underneath.
                    MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton }
                }

                // Measure labels before assigning widths. Never truncate an action or
                // leave a shortcut fragment beside the wrong button.
                readonly property real closeRoom: Theme.chipHSmall + Theme.spSm
                readonly property real limit: Math.max(0, card.cap - leftPad - rightPad - closeRoom)
                readonly property real iconRoom: Theme.px(12) + Theme.spLg
                readonly property real messageWidth: iconRoom + Math.ceil(msgT.implicitWidth)
                readonly property real commandsWidth: Array.from(commands.visibleChildren)
                    .reduce((n, it) => n + (n > 0 ? commands.spacing : 0) + Math.ceil(it.implicitWidth), 0)
                readonly property real commandsRoom: commandsWidth > 0 ? commandsWidth + Theme.spLg : 0
                readonly property bool stacked: commandsWidth > 0
                    && Math.min(messageWidth, Theme.px(225)) + commandsRoom > limit
                readonly property real usable: Math.min(limit, stacked ? Math.max(messageWidth, commandsWidth)
                                                                        : messageWidth + commandsRoom)
                Keys.onShortcutOverride: event => {
                    if (event.key === Qt.Key_Escape && !card.ghost && root.focusInside) event.accepted = true;
                }
                Keys.onEscapePressed: event => {
                    event.accepted = !card.ghost && root.focusInside;
                    if (event.accepted) root.dismiss(card.modelData.id);
                }
                Item {
                    id: rowL
                    x: card.leftPad
                    anchors.verticalCenter: parent.verticalCenter
                    width: card.usable
                    implicitHeight: card.stacked ? messageRow.implicitHeight + Theme.spXs + commands.implicitHeight
                                                 : Math.max(messageRow.implicitHeight, commands.implicitHeight)

                    Row {
                        id: messageRow
                        y: card.stacked ? 0 : Math.round((rowL.height - height) / 2)
                        spacing: Theme.spLg
                        StatusRing {
                            objectName: "toast-kind-icon"
                            anchors.verticalCenter: parent.verticalCenter
                            size: Theme.px(12)
                            category: card.modelData.kind === "success" ? "done"
                                    : card.modelData.kind === "warning" ? "half"
                                    : card.modelData.kind === "error" ? "blocked" : "todo"
                            ink: Style.chipFill ? card.kindColor
                               : card.modelData.kind === "error" ? Theme.text
                               : card.modelData.kind === "info" ? Theme.textDim : Theme.textMuted
                        }
                        Text {
                            id: msgT
                            objectName: "toast-message"
                            width: Math.max(0, card.usable - card.iconRoom - (card.stacked ? 0 : card.commandsRoom))
                            text: card.modelData.message
                            textFormat: Text.PlainText
                            color: Theme.toastText
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            wrapMode: Text.Wrap
                            maximumLineCount: 3
                            elide: Text.ElideRight
                            HoverHandler { id: msgHover }
                            QQC.ToolTip.visible: msgT.truncated && msgHover.hovered && !card.ghost
                            QQC.ToolTip.delay: 500
                            QQC.ToolTip.text: msgT.text
                        }
                    }
                    Flow {
                        id: commands
                        x: card.stacked ? 0 : rowL.width - width
                        y: card.stacked ? messageRow.height + Theme.spXs : Math.round((rowL.height - height) / 2)
                        width: Math.min(card.usable, card.commandsWidth)
                        spacing: Theme.spMd
                        Text {
                            id: moreT
                            objectName: "toast-more"
                            readonly property int n: root.waiting + (Number(card.modelData.burst) || 0)
                            visible: n > 0
                            height: Theme.chipHSmall
                            verticalAlignment: Text.AlignVCenter
                            textFormat: Text.PlainText
                            text: I18n.count(n, "toast.more")
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                        }
                        ToastAction {
                            targetName: "toast-action"
                            limit: card.limit
                            label: card.modelData.actionLabel
                            explanation: card.modelData.key ? (card.modelData.undo
                                ? I18n.t("undo.afterNotice").arg(card.modelData.key) : card.modelData.key) : ""
                            onActivated: card.runAction(card.modelData.actionFn)
                        }
                        ToastAction {
                            targetName: "toast-action-2"
                            limit: card.limit
                            label: card.modelData.action2Label || ""
                            onActivated: card.runAction(card.modelData.action2Fn)
                        }
                        ToastAction {
                            targetName: "toast-action-3"
                            limit: card.limit
                            label: card.modelData.action3Label || ""
                            onActivated: card.runAction(card.modelData.action3Fn)
                        }
                        ToastAction {
                            id: logBox
                            targetName: "toast-log"
                            limit: card.limit
                            label: (Number(card.modelData.burst) || 0) > 0 && !card.modelData.actionLabel
                                   ? I18n.t("eventLog.title") : ""
                            explanation: I18n.shortcut("log.open")
                            onActivated: card.runAction(function () { root.logRequested(); })
                        }
                        Text {
                            objectName: "toast-log-key"
                            visible: logBox.visible && text.length > 0 && implicitWidth + logBox.implicitWidth
                                     + commands.spacing <= card.limit
                            height: Theme.chipHSmall
                            verticalAlignment: Text.AlignVCenter
                            textFormat: Text.PlainText
                            text: I18n.shortcut("log.open")
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                        Text {
                            objectName: "toast-key"
                            visible: text.length > 0 && implicitWidth + Theme.px(90) < card.limit
                            height: Theme.chipHSmall
                            verticalAlignment: Text.AlignVCenter
                            textFormat: Text.PlainText
                            text: card.modelData.key || ""
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                    }
                }
                Rectangle {
                    anchors.right: parent.right
                    anchors.rightMargin: card.rightPad
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.chipHSmall
                    height: width
                    radius: Theme.radiusSm
                    color: dismissArea.hovered ? Theme.panel3 : "transparent"
                    Icon {
                        anchors.centerIn: parent
                        name: "close"
                        size: Theme.fsMd
                        color: dismissArea.hovered ? Theme.text : Theme.textDim
                    }
                    ClickArea {
                        id: dismissArea
                        objectName: "toast-dismiss"
                        label: I18n.t("toast.dismiss")
                        onActivated: root.dismiss(card.modelData.id)
                    }
                }
            }
    }
}
