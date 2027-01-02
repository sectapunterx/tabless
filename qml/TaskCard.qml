pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import QtQuick.Layouts
import QtQuick.Controls.Basic
import QtQuick.Controls as QQC
import TodoCpp
import "PlainText.js" as MdPlain
import "Motion.js" as Motion
import "TaskDates.js" as TaskDates
import "Effort.js" as Effort

Rectangle {
    id: card
    objectName: "tc-card"
    property var task         // QVariantMap-like with id,title,desc,priority,status,deadline,branch,archived,blockedStuck
    property string taskId: task ? task.id : ""
    readonly property string returnKey: "task:" + card.taskId
    readonly property bool _isStuck: !!(card.task && card.task.blockedStuck === true)
    readonly property bool _isArchived: !!(card.task && card.task.archived === true)
    readonly property string _reminderText: card.task?.reminder ? TaskDates.reminderText(card.task.remindAt, AppController.today) : ""
    // Selection state — re-evaluates via AppController.selectedTaskIdsChanged
    // (selectionCount is read in the binding so QML tracks the dependency).
    // The keyboard cursor is on this card. Distinct from selection: the cursor
    // is where the next key acts, a selection is what a bulk action acts on,
    // and a card can be either, both or neither.
    property bool cursored: false
    property bool parentHighlighted: false
    property bool dependencySelected: false
    property string dependencyRole: ""
    property int dependencyStep: 0
    property string dependencyCaption: ""
    property bool dependencyPicking: false
    property bool dependencyPreview: false
    property bool dependencyMuted: false
    // Keep priority and urgency colours out of the map. A closed lock is
    // never painted green just because it has a single remaining input.
    readonly property color _relationInk: dependencyRole === "related" ? Theme.textMuted
        : dependencyRole || dependencySelected ? Theme.accentStrong : _dependency.waits ? Theme.warning : Theme.accentStrong
    signal dependencyRequested()
    readonly property var _dependency: card.boardKeys && !card._done && !card._isArchived
        && (!card.task?.profileId || card.task.profileId === AppController.activeProfileId)
        ? Planning.summary(card.taskId) : ({})
    readonly property string _waitLabel: Planning.label(card._dependency)
    readonly property var _effort: Effort.ofCard(card.task)
    readonly property bool _showEffort: card._effort.shown && Workspace.cardField("timer")
    // Keep an ordinary estimate on the key line. Long values, narrow cards
    // and dependencies share the wrap row instead of squeezing the title.
    readonly property bool _inlineEffort: card.boardKeys && card._showEffort
        && contentCol.width > foot.baseSourceWidth + effortSize.advanceWidth + Theme.spLg
    // Incremented by KanbanBoard.revealTask to briefly spotlight this card.
    property int spotlightSeq: 0
    SpotlightPulse {
        objectName: "task-card-spotlight"
        radius: Theme.radiusMd
        pulseSeq: card.spotlightSeq
    }
    // On the board, where Return / E act on the card under the cursor: its
    // menu shows those keys (APP-166).
    property bool boardKeys: false
    readonly property bool _selected: AppController.selectionCount >= 0
        && AppController.isTaskSelected(card.taskId)
    // Ticket identity (HEAP-117). `ticket` is empty for a locally-created task,
    // which is what every ticket-only chip below keys off.
    readonly property var _ticket: (card.task && card.task.ticket) ? card.task.ticket : ({})
    readonly property bool _isTicket: !!(card._ticket.provider)
    readonly property var _badge: card._isTicket
        ? (AppController.providerBadges[card._ticket.provider] || ({}))
        : ({})
    readonly property bool _writeOn: IntegrationActivity.canPublishStatus(card._ticket)
    readonly property bool _statusLocked: IntegrationActivity.columnLock(card._ticket).length > 0
    // Read by the views so a bare "O" can open whichever card is under the
    // cursor when nothing is selected.
    readonly property bool hovered: hoverArea.containsMouse || cardHoverHandler.hovered
    HoverHandler { id: cardHoverHandler }
    // Any of the card's menus is up. The board holds its arrow/letter keys
    // back while one is, or Down moved the board cursor under the menu.
    // `visible`, not `opened`: opened only turns true once the fade-in ends,
    // and a key pressed during it would still reach the board.
    readonly property bool menuOpen: menuHost.menuOpen || ciPopLoader.showing
    readonly property bool _done: !!(card.task && AppController.statusCategory(card.task.status) === "done")
    signal clicked()
    signal parentRequested(bool open)
    property bool showNextStep: false
    readonly property bool _showStep: showNextStep && !!card._cl.next && Workspace.cardField("nextStep")
    readonly property var _relations: card._ticket.details || ({})
    readonly property var _subs: card._relations.subtasks || []
    readonly property var _parentIssue: card._relations.parent || ({})
    readonly property string _parentKey: String(card._parentIssue.key || "")
    readonly property string _parentTitle: String(card._parentIssue.summary || "")

    // Open the card's menu from the keyboard (board key M, or the Menu key),
    // anchored on the card rather than on a pointer that may be elsewhere.
    function openMenu() { menuHost.openMenu(); }
    Keys.onMenuPressed: card.openMenu()

    // The CI popover under the card (dogfood 2026-10-22): a click on the
    // chip or the board's key. Made on first use, as the menus are.
    CiPopoverHost { id: ciPopLoader }
    // Whether a point of the card (its own coordinates) is on the CI chip.
    function _onCiChip(x, y) {
        if (mrDots.visible && mrDots.showCi && mrDots.ci) {
            const m = mrDots.mapFromItem(card, x, y);
            const pad = Theme.spXs;
            if (m.x >= -pad && m.y >= -pad && m.x <= mrDots.width + pad && m.y <= mrDots.height + pad) return true;
        }
        const chip = card._ciChip;
        if (!chip || !chip.visible) return false;
        const p = chip.mapFromItem(card, x, y);
        return p.x >= 0 && p.y >= 0 && p.x <= chip.width && p.y <= chip.height;
    }
    function openCi() {
        if (card._ciDot.length === 0 || card.taskId.length === 0) return false;
        return ciPopLoader.openAt(card, card.taskId);
    }

    // Here vs tracker, field by field (APP-163). Made on first use: a board of
    // cards must not each carry a dialog.
    Loader {
        id: conflictLoader
        active: false
        sourceComponent: SyncConflictDialog {
            // Not from inside its own signal: that would destroy the sender.
            onClosed: Qt.callLater(() => { conflictLoader.active = false; })
        }
    }
    readonly property var conflictDialog: conflictLoader.item
    function openConflictDialog() {
        if (!card.task) return;
        conflictLoader.active = true;
        const fresh = AppController.taskById(card.task.id);
        const dlg = conflictLoader.item as SyncConflictDialog;
        if (dlg) dlg.showFor(fresh && fresh.id ? fresh : card.task);
    }

    // The card follows the task's plan, including when another profile
    // has a block for an identically named task on the selected calendar day.
    readonly property bool _sameDates: {
        const t = card.task;
        if (!t || !t.scheduledAt || !t.deadline) return false;
        const timed = t.dueHasTime !== undefined ? t.dueHasTime : t.hasTime;
        return TaskDates.sameSlot(timed ? t.dueAt : t.deadline, timed, t.scheduledAt, t.scheduledHasTime);
    }
    function _schedLabel(noClock) {
        const t = card.task;
        if (!t || !t.scheduledAt || !t.scheduledAt.getTime || isNaN(t.scheduledAt.getTime())) return "";
        if ((card._done || card._isArchived) && TaskDates.daysFrom(t.scheduledAt, AppController.today) < 0) return "";
        return TaskDates.cardText(t.scheduledAt, !!t.scheduledHasTime && !noClock, AppController.today, true);
    }

    signal rangeSelectRequested(string anchorId)
    // A status picked from the card's own menu, just before the task moves:
    // the board lays a card that goes to Done on its stack (APP-176) and has
    // to see where the card was while it is still there.
    signal statusPicked(string statusId)

    // Time tracking (HEAP-78): tick once a second while this task's timer runs
    // so the elapsed chip stays live; _timerTick is read in the chip binding.
    property int _timerTick: 0
    Timer {
        interval: 1000; repeat: true
        running: card.visible && card._timing && Workspace.cardField("timer")
                 && AppController.appActive
                 && (!card.Window.window || (card.Window.window.visible && card.Window.window.visibility !== Window.Minimized))
        triggeredOnStart: true
        onTriggered: card._timerTick++
    }
    function _recurLabel(r) {
        return TaskDates.repeatText(r);
    }

    // Selection and the keyboard cursor look different in shape, not only
    // in colour (VISU-4, APP-174): on a monochrome theme accent and
    // accentStrong are both near-white, and the two were the same 2px white
    // border. Cursor (and Tab focus): the FocusRing on the card's edge, in
    // the cursor colour, with its halo inside. Selected: a filled card and a
    // check in a circle, no ring and no border of its own.
    radius: Theme.cardRadius
    // Accent is reserved for work the developer is actually doing:
    // an active step, a running timer or the current branch.
    readonly property bool _inHand: Style.fills && !card._done && !card._isArchived && card.taskId.length > 0
        && (card._timing || (card._showStep && AppController.statusCategory(card.task.status) === "prog")
            || (AppController.focusedTaskId === card.taskId
            && (!card.task.profileId || card.task.profileId === AppController.activeProfileId)))
    // Animate the resting surface only. Selection must appear in the same frame
    // as its checkmark, even when the pointer is mid-hover.
    property color _restingSurface: parentHighlighted || dependencySelected
        ? Qt.tint(Theme.surfaceCard, Theme.accentSoft)
        : dependencyRole ? Qt.tint(Theme.surfaceCard, Theme.withAlpha(_relationInk, Theme.dark ? 0.095 : 0.065))
        : _isArchived ? Theme.withAlpha(Theme.surfaceCard, 0.55)
        : markT.outOfScope ? "transparent"
        : _inHand && Workspace.surfaceStyle !== "minimal" ? (card.hovered ? Qt.tint(Theme.workFill, Theme.withAlpha(Theme.text, 0.035)) : Theme.workFill)
        : card.hovered ? Theme.surfaceCardHover
        : (Workspace.surfaceStyle === "minimal" ? "transparent" : Theme.surfaceCard)
    Behavior on _restingSurface { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
    readonly property color _baseSurfaceColor: _selected ? Qt.tint(Theme.surfaceCard, Theme.withAlpha(Theme.text, 0.09)) : _restingSurface
    color: Workspace.hasBackground && _baseSurfaceColor.a > 0
         ? Theme.withAlpha(_baseSurfaceColor, _baseSurfaceColor.a * 0.88) : _baseSurfaceColor
    border.color: card._dragging ? "transparent"
                : _isStuck ? Theme.danger
                : markT.conflict ? (Style.urgency ? Theme.danger : Theme.borderStrong)
                : markT.pending ? (Style.urgency ? Theme.warning : Theme.borderStrong)
                : dependencySelected ? Theme.accentStrong
                : dependencyRole ? Theme.withAlpha(_relationInk, Theme.highContrast ? 1 : 0.42)
                : Workspace.surfaceStyle === "outlined" ? Theme.borderStrong
                : Workspace.surfaceStyle === "minimal" ? "transparent"
                : _inHand && !Theme.highContrast ? Theme.workEdge : Theme.cardBorder
    border.width: _isStuck && !card._dragging ? 2 : 1
    // A list's add/remove transitions fade this, not `opacity`, so the
    // archived dim below keeps its binding through them (APP-175).
    property real enterFade: 1
    opacity: enterFade * (card._dragging ? 1.0 : _isArchived ? 0.7
        : card.dependencyMuted && !Theme.highContrast && !card.activeFocus && !card._selected ? 0.55 : 1.0)
    scale: card._dragging ? 1.03 : 1.0
    transformOrigin: Item.Center
    z: card._dragging ? 1000 : 0
    // A lifted card grows a little and settles back without overshoot
    // (APP-175); with reduced motion it simply is where it was put.
    Behavior on scale { NumberAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
    Behavior on border.color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }

    // Outside the tracker's filter: a dashed edge, "only yours" (R2-034).
    Loader {
        anchors.fill: parent
        active: markT.outOfScope
        visible: !card._dragging
        sourceComponent: Shape {
            objectName: "tc-dashed"
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: Theme.borderStrong
                strokeWidth: 1
                strokeStyle: ShapePath.DashLine
                dashPattern: [3, 3]
                fillColor: "transparent"
                startX: card.radius; startY: 0.5
                PathLine { x: card.width - card.radius; y: 0.5 }
                PathArc { x: card.width - 0.5; y: card.radius; radiusX: card.radius - 0.5; radiusY: card.radius - 0.5 }
                PathLine { x: card.width - 0.5; y: card.height - card.radius }
                PathArc { x: card.width - card.radius; y: card.height - 0.5; radiusX: card.radius - 0.5; radiusY: card.radius - 0.5 }
                PathLine { x: card.radius; y: card.height - 0.5 }
                PathArc { x: 0.5; y: card.height - card.radius; radiusX: card.radius - 0.5; radiusY: card.radius - 0.5 }
                PathLine { x: 0.5; y: card.radius }
                PathArc { x: card.radius; y: 0.5; radiusX: card.radius - 0.5; radiusY: card.radius - 0.5 }
            }
        }
    }

    // In the hand: a soft shadow under the lifted card, no tilt (BoardDrag
    // sheet). Made only while it is lifted, so a board of cards carries no
    // shadow rings at rest.
    Loader {
        objectName: "tc-lift-shadow"
        anchors.fill: parent
        z: -1
        active: card._dragging
        sourceComponent: ElevationShadow {
            offset: Theme.liftShadowOffset
            depth: Theme.liftShadowDepth
            color: Theme.liftShadow
            radius: card.radius
        }
    }

    Rectangle {
        objectName: "tc-priority-bar"
        visible: !card._isTicket && Style.urgency && !card._dragging && !!card.task
                 && (card.task.priority === "P0" || card.task.priority === "P1")
        anchors.left: parent.left; anchors.leftMargin: Theme.sp2xs
        anchors.top: parent.top; anchors.bottom: parent.bottom
        anchors.topMargin: Theme.spMd; anchors.bottomMargin: Theme.spMd
        width: 3; radius: 2
        color: card.task && card.task.priority === "P0" ? Theme.p0 : Theme.p1
        z: 1
    }

    FocusRing {
        objectName: "tc-cursor-ring"
        anchors.margins: 0
        radius: card.radius
        haloInside: true
        visible: (card.parentHighlighted || card.cursored || card.activeFocus) && !card._dragging
    }

    // A card the last sync brought in that has not been opened or reached
    // by the cursor yet (APP-180): a quiet dot in the cursor's colour, in
    // the corner, clear of everything the card says.
    readonly property bool isNew: AppController.unseenRevision >= 0 && AppController.isTaskUnseen(card.taskId)
    Rectangle {
        objectName: "tc-new-dot"
        visible: card.isNew
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.margins: Theme.spXs
        width: 6
        height: 6
        radius: 3
        color: Theme.focusRing
        z: 2
    }

    implicitWidth: parent ? parent.width : 260
    readonly property bool slim: card.width < Theme.px(184)
    readonly property int cardPadding: card.slim ? Theme.spMd : Theme.spXl
    // The edge is reserved even before hover. A click on a date, timer,
    // parent or next step must never turn into a completion by surprise.
    readonly property int actionInset: quickActionsPill.available
        ? Math.max(cardPadding, Theme.px(24) + Theme.spXs) : cardPadding
    implicitHeight: Math.max(contentCol.implicitHeight + 2 * cardPadding,
                             quickActionsPill.available ? quickActionsPill.implicitHeight + 2 * Theme.spXs : 0)

    // A card is a button to assistive tech and to the Tab key.
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: card.task ? (keyT.fullKey + " " + card.task.title) : ""
    Accessible.onPressAction: card.clicked()
    Keys.onReturnPressed: card.clicked()
    Keys.onEnterPressed: card.clicked()

    // What the card's small chips say only under the pointer (APP-184): the
    // tracker, why it is out of step, whose move it is, the labels past two.
    // Read to a screen reader, and shown when Tab lands on the card.
    readonly property string hoverDetails: {
        if (!card.task) return "";
        const parts = [];
        if (titleT.truncated) parts.push(titleT.text);
        if (card._reminderText) parts.push(I18n.t("eventLog.src.reminder") + " · " + card._reminderText);
        if (card._isTicket) {
            const tracker = (card._badge.name || card._ticket.provider || "")
                + (card._ticket.project ? " · " + card._ticket.project : "");
            if (tracker.length > 0) parts.push(tracker);
            if (markT.visible) parts.push(markT.tip);
            // The tracker's own status, when the card sits somewhere else:
            // with writes off that is the normal case, and the card itself
            // stays uncluttered (APP-243).
            if (card._ticket.remoteStatus && card._ticket.remoteColumn !== card.task.status)
                parts.push(I18n.t("taskcard.trackerStatus").arg(card._ticket.remoteStatus));
        }
        if (mrDots.ciText || mrDots.mergeText)
            parts.push([mrDots.ciText, mrDots.mergeText].filter(s => s.length > 0).join(" · "));
        if (card._facts && card._facts.moveHint) parts.push(card._facts.moveHint);
        const labels = card.task.labels || [];
        if (labels.length > 2) parts.push(labels.slice(2).map(l => l.id).join(", "));
        if (localMarks.tip.length > 0) parts.push(localMarks.tip);
        if (card._waitLabel) parts.push(Planning.description(card._dependency));
        return parts.join("\n");
    }
    Accessible.description: card.hoverDetails
    QQC.ToolTip.visible: card.activeFocus && !card.menuOpen && card.hoverDetails.length > 0
    QQC.ToolTip.delay: 600
    QQC.ToolTip.text: card.hoverDetails

    // In the hand: the MouseArea's drag, until Esc lets go of it. Disabling
    // the MouseArea did not take its grab away (Qt 6.11), so the drag ran
    // on and dropped on release; a cancelled drag is now a state of its own
    // that the release only clears.
    property bool _dragCancelled: false
    readonly property bool _dragging: dragArea.drag.active && !card._dragCancelled
    Drag.active: card._dragging
    Drag.dragType: Drag.Internal
    Drag.hotSpot.x: width / 2
    Drag.hotSpot.y: 20

    property real homeX: 0
    property real homeY: 0
    // Where the card goes while it is dragged: an item above everything it
    // can be dropped on. Without one it drags inside its own parent, which
    // clips it and draws it under later siblings.
    property Item dragLayer: null
    // Reparented by hand rather than with a State + ParentChange: undoing a
    // ParentChange also restores the card's stacking order against the
    // sibling it was lifted from, and in a list that recycles its delegates
    // that sibling may since have gone back to the pool — Qt warned on every
    // drop into another column.
    readonly property bool _lifted: card._dragging && card.dragLayer !== null
    property Item _homeParent: null
    // Where the lifted card came from is the board's to draw: a dim slot
    // while the card is over its own column, closing once it leaves
    // (BoardDrag sheet). The card only says where it was (homeX / homeY).
    // Where the card was let go, in window coordinates: a card dropped back
    // where it came from glides home from there instead of jumping (APP-167).
    property var _dropAt: null
    // How far the board moves this card aside for a dragged one: the slot
    // opened above it, the place a card left behind (BoardDrag sheet). It
    // slides in durSlot; when a drop lays the column out anew the board
    // sets slotInstant, so the card does not slide twice.
    property real slotShift: 0
    property bool slotInstant: false
    transform: [
        Translate { id: settle },
        Translate {
            y: card.slotShift
            Behavior on y {
                enabled: !card.slotInstant
                NumberAnimation { duration: Theme.durSlot; easing.type: Theme.easeEnter }
            }
        }
    ]
    ParallelAnimation {
        id: settleAnim
        NumberAnimation { target: settle; property: "x"; to: 0; duration: Theme.durMove; easing.type: Theme.easeEnter }
        NumberAnimation { target: settle; property: "y"; to: 0; duration: Theme.durMove; easing.type: Theme.easeEnter }
    }
    function _settleHome() {
        settleAnim.stop();
        settle.x = 0;
        settle.y = 0;
        if (!card._dropAt || Theme.motion === 0) return;
        const home = card.mapToItem(null, 0, 0);
        const off = Motion.settleFrom(card._dropAt.x, card._dropAt.y, home.x, home.y, Theme.motion);
        card._dropAt = null;
        if (off.x === 0 && off.y === 0) return;
        settle.x = off.x;
        settle.y = off.y;
        settleAnim.start();
    }
    on_LiftedChanged: {
        if (card._lifted) {
            const p = card.mapToItem(card.dragLayer, 0, 0);
            card._homeParent = card.parent;
            card.parent = card.dragLayer;
            card.x = p.x;
            card.y = p.y;
        } else if (card._homeParent) {
            card.parent = card._homeParent;
            card._homeParent = null;
            // Back in the list: the list owns x/y, so put the card where it
            // was pressed rather than where the drag left it.
            card.x = card.homeX;
            card.y = card.homeY;
            card._settleHome();
            card._relayoutList();
        }
    }
    // The list lays its cards out from the first one's place. Lifted, a
    // card closes its details (shorter), and when it was the first the list
    // laid the others out from where it hung in the drag layer; after a
    // drop the model change lays them out again, after Esc nothing did: the
    // card back home overlapped the one under it until a resize (dogfood
    // 2026-10-22). Any change of a display margin makes the list lay itself
    // out anew; forceLayout() then does it now, not on the next frame.
    function _relayoutList() {
        const v = card.ListView.view;
        if (!v) return;
        const m = v.displayMarginEnd;
        v.displayMarginEnd = m + 1;
        v.displayMarginEnd = m;
        v.forceLayout();
    }

    // What sits on a card (APP-179): the title, up to two lines, and one line
    // under it: the key, the date, and the priority when it is P0 or P1.
    // At keyboard focus or on explicit expansion, show the description, how
    // far along its checklist is, and the quieter facts. An alert that needs
    // the user (out of step with the tracker, stuck, archived) gets its own
    // row above the title, and only while there is one. No people and no
    // branch: heap shows the tasks that are mine, so the assignee is always
    // me, and the branch is the editor's business.
    // A hover must never change this delegate's height. Otherwise the next
    // card slides up under the pointer just before the click. Keep the
    // keyboard preview and let a deliberate chevron click pin details.
    property int _expansion: 0
    readonly property bool detailsOpen: !card._dragging &&
        (card._expansion ? card._expansion > 0 : card.cursored || card.activeFocus)
    onTaskIdChanged: card._expansion = 0
    onCursoredChanged: if (!card.cursored && card._expansion < 0) card._expansion = 0
    // The description's first line with words in it: as prose (_excerpt)
    // and with its bold, italic, code and links drawn (_excerptHtml, APP-313).
    // A Jira Server card reads its wiki markup as markdown when that is on.
    readonly property string _excerptLine: {
        const desc = card._ticket.provider === "jira" && card.task && card.task.id
            ? AppController.trackerDescription(card.task.id) : String((card.task && card.task.desc) || "");
        // Code blocks out first: their fences would be a line of their own.
        const lines = desc.replace(/```[\s\S]*?```/g, " ").split("\n");
        for (let i = 0; i < lines.length; i++) {
            // A heading ("## Description", Jira's "h2. Description") names a
            // section, it says nothing; a Jira image ("!image-….png|thumbnail!")
            // is markup, not prose (EYE-7).
            const raw = lines[i].trim();
            if (/^(#{1,6}\s|h[1-6]\.\s)/i.test(raw)) continue;
            const line = raw.replace(/![^\s!|]+\.(?:png|jpe?g|gif|webp|svg|bmp)(?:\|[^!]*)?!/gi, " ");
            if (MdPlain.plain(line, 160).trim().length > 0) return line;
        }
        return "";
    }
    readonly property string _excerpt: MdPlain.plain(card._excerptLine, 160).trim()
    readonly property string _excerptHtml: card._excerpt.length > 0 && (card.detailsOpen || card._restLine === "excerpt")
        ? MdPlain.inlineHtml(card._excerptLine, 160, { code: Theme.accent, link: Theme.accent, mono: Theme.fontMono }) : ""
    readonly property var _cl: (card.task && card.task.checklist) ? card.task.checklist : ({})
    readonly property bool _timing: !!(card.task && card.task.isTiming)
    readonly property int _tracked: card.task ? (card.task.trackedSeconds || 0) : 0
    readonly property var _waiting: card.task && card.task.profileId && card.task.profileId !== AppController.activeProfileId
        ? undefined : AppController.waitingOn[card.taskId]
    // From each fact's own condition, not from the children's `visible`:
    // that reads false while the row is hidden, so a card given its task
    // after creation never showed its facts.
    // CI of a merge / pull request (APP-318): its own pipeline, or for a
    // Jira card the folded MR's checks. "" = none.
    readonly property string _ci: {
        const p = card._isTicket && card._ticket.details ? String(card._ticket.details.pipeline || "") : "";
        if (p.length > 0) return p;
        const c = card.task ? String(card.task.prChecks || "") : "";
        return c === "passing" ? "success" : c === "failing" ? "failed" : c === "pending" ? "running" : "";
    }
    // The chip's word: the dot's (mrOf) on a request, else the card's own
    // pipeline. "failed" | "running" | "passed" | "unknown" | "canceled" | "".
    readonly property string _ciDot: mrDots.ci.length > 0 ? mrDots.ci
        : card._mrCandidate ? ""
        : card._ci === "success" ? "passed" : card._ci
    // A card that is, or carries, a merge / pull request: only these look
    // their dots up.
    readonly property string _prState: card.task ? String(card.task.prState || "") : ""
    readonly property bool _mrCandidate: card._prState.length > 0
        || (card._isTicket && !!card._ticket.details
            && (card._ticket.details.kind === "mr" || card._ticket.details.kind === "pr"))
    readonly property var _mr: mrDots.mr
    readonly property string _scheduleMore: foot.metadata ? foot.metadata.more : ""
    readonly property CardFacts _facts: factsLoader.item as CardFacts
    readonly property Item _ciChip: card._facts ? card._facts.ciAction : null
    readonly property bool _hasFacts: card._scheduleMore.length > 0 || card._prState.length > 0 || card._ci.length > 0
        || (!card._timing && card._tracked > 0)
        || !!(card.task && card.task.recurrence && String(card.task.recurrence).length > 0)
        || (card._isTicket && (card._ticket.commentCount || 0) > 0)
        || (Workspace.cardField("labels") && card.task && card.task.labels && card.task.labels.length > 0)
        || card._attachmentCount > 0 || card._waiting !== undefined || card._isTicket
    readonly property bool _hasDetails: card._excerpt.length > 0 || (card._cl.total || 0) > 0 || card._hasFacts
        || localMarks.hasContent
    // A failed pipeline needs an action even on a compact board. Other
    // preview text is opt-in. The checklist preview never repeats a step.
    readonly property string _restLine: Workspace.cardField("branchPr") && card._ciDot === "failed" ? "failed"
        : !Style.detailedCards || card._showStep ? ""
        : Workspace.cardField("checklist") && !card._isTicket && (card._cl.total || 0) > 0 ? "checklist"
        : Workspace.cardField("desc") && card._excerpt.length > 0 ? "excerpt" : ""
    readonly property bool _hasRestDetails: card._restLine.length > 0
    readonly property bool _alerting: card._isStuck || card._isArchived

    ColumnLayout {
        id: contentCol
        z: 3 // Interactive rows take their own left clicks above the card drag surface.
        anchors.fill: parent
        anchors.margins: card.cardPadding
        anchors.rightMargin: card.actionInset
        spacing: card.slim ? Theme.spSm : Theme.spMd

        // Alerts: shown only when the card is out of step with something.
        RowLayout {
            objectName: "tc-alerts"
            Layout.fillWidth: true
            visible: card._alerting
            spacing: Theme.spSm
            Rectangle {
                objectName: "tc-stuck"
                visible: card._isStuck
                radius: Theme.radiusSm
                color: Theme.withAlpha(Theme.danger, 0.14)
                implicitWidth: stuckT.implicitWidth + 10
                implicitHeight: stuckT.implicitHeight + 2
                Text {
                    id: stuckT
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: I18n.t("task.chip.stuck")
                    color: Theme.danger
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    font.weight: Theme.fwTitle
                }
            }
            Text {
                visible: card._isArchived
                textFormat: Text.PlainText
                text: I18n.t("task.chip.arch")
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            Item { Layout.fillWidth: true }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spSm
        // Selected (DG-026, N-Oth-Select-Drag): a check in a filled ring
        // before the title — form, not colour; the card's fill says it too.
        // While a selection exists the other cards carry the empty ring, so
        // the choice is offered on them as well (R4-037).
        Rectangle {
            objectName: "tc-selected-mark"
            visible: card._selected || AppController.selectionCount > 0
            Layout.alignment: Qt.AlignTop
            Layout.topMargin: Math.max(0, (titleT.lineHeight - height) / 2)
            implicitWidth: Theme.statusRingSize
            implicitHeight: implicitWidth
            radius: width / 2
            color: card._selected ? Theme.textMuted : "transparent"
            border.width: card._selected ? 0 : 1.5
            border.color: Theme.textMuted
            Icon {
                visible: card._selected
                anchors.centerIn: parent
                name: "check"
                size: Math.round(parent.width * 0.75)
                color: Theme.bg
            }
        }
        Text {
            id: titleT
            objectName: "tc-title"
            Layout.fillWidth: true
            text: card.task ? card.task.title : ""
            // A mirrored title is written by whoever filed the issue. Text
            // defaults to AutoText, which would render HTML — and an <img> in
            // it fetches from the network on their say-so.
            textFormat: Text.PlainText
            color: markT.gone ? Theme.textMuted : Theme.text
            font.strikeout: markT.gone
            font.family: Theme.fontUi
            font.pixelSize: card.slim || Theme.compact ? Theme.fsMd : Theme.fsMd + Theme.px(1)
            font.weight: Theme.fwTaskTitle
            // H2-Board 1.35, Q-Board 1.4 (R3-031) of the em. A proportional
            // lineHeight multiplies the font's own leading (R4-021).
            lineHeightMode: Text.FixedHeight
            lineHeight: Math.round(font.pixelSize * (Style.fills ? 1.35 : 1.4))
            // Wrap, not WordWrap: a URL or a long identifier has no space to
            // break at and ran off the card (TASKS-27).
            wrapMode: Text.Wrap
            maximumLineCount: card.slim ? 4 : 3
            elide: Text.ElideRight
            HoverHandler { id: titleHover; enabled: titleT.truncated }
            QQC.ToolTip.visible: titleHover.hovered && titleT.truncated && !card._dragging && !card.menuOpen && !card.activeFocus
            QQC.ToolTip.delay: 500
            QQC.ToolTip.text: titleT.text
        }
        // A merge / pull request's two dots, CI and "can it be merged"
        // (dogfood 2026-10-20 item 9): all a request shows at rest.
        MrDots {
            id: mrDots
            Layout.alignment: Qt.AlignTop
            Layout.topMargin: Math.max(0, (titleT.lineHeight - height) / 2)
            task: card.task
            active: card._mrCandidate
            showCi: card._restLine !== "failed"
        }
        }

        Loader {
            Layout.fillWidth: true
            active: card._showStep
            visible: active
            sourceComponent: Text {
                id: step
                objectName: "tc-plan-step"
                textFormat: Text.PlainText
                text: (card._cl.nextId ? "" : "→  ") + String(card._cl.next || "")
                leftPadding: stepMark.visible ? stepMark.width + Theme.spSm : 0
                ChecklistMark {
                    id: stepMark
                    visible: !!card._cl.nextId && step.visible
                    size: Theme.fsSm
                    anchors.left: parent.left
                    y: (step.font.pixelSize - height) / 2 + Theme.sp2xs
                }
                wrapMode: Text.Wrap
                maximumLineCount: card.width < Theme.px(220) ? 3 : 2
                elide: Text.ElideRight
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                color: stepClick.hovered ? Theme.text : Theme.textMuted
                lineHeightMode: Text.FixedHeight
                lineHeight: Math.round(font.pixelSize * 1.35)
                ClickArea {
                    id: stepClick
                    enabled: step.visible && !!card._cl.nextId
                    visible: enabled
                    label: I18n.t("local.card.completeStep").arg(String(card._cl.next || ""))
                    tip: label
                    onActivated: AppController.toggleChecklistItem(card.taskId, card._cl.nextId)
                }
            }
        }

        // Pair the key and the date only when both fit. Measure the
        // actual strings before layout, including the clock and priority.
        // Never elide a time just to keep the metadata on a single row.
        GridLayout {
            id: foot
            objectName: "tc-foot"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.topMargin: card._showStep && Style.fills ? Theme.spXs : 0
            visible: hasSource || hasMeta
            readonly property bool hasKey: Workspace.cardField("key") && !!keyT.fullKey
            readonly property bool hasPriority: Workspace.cardField("priority") && Theme.priorityShown(priT.pri)
            readonly property bool hasSource: hasKey || hasPriority || card._inlineEffort
            readonly property CardMeta metadata: dates.item as CardMeta
            readonly property bool hasMeta: !!metadata && metadata.hasMeta
            readonly property int baseSourceWidth: Math.ceil((hasKey ? keyT.implicitWidth : 0)
                + (providerIcon.visible ? providerIcon.implicitWidth + sourceRow.spacing : 0)
                + (issueIcon.visible ? issueIcon.implicitWidth + sourceRow.spacing : 0)
                + (hasPriority ? priT.implicitWidth + sourceRow.spacing : 0)) + 2
            readonly property int sourceWidth: baseSourceWidth + (card._inlineEffort ? Math.ceil(effortSize.advanceWidth) + sourceRow.spacing : 0)
            // A paired row includes a leading spacer, then the date icon and
            // the caption. Count both gaps so the clock never disappears.
            readonly property int dateWidth: metadata ? metadata.dateWidth : 0
            readonly property bool paired: hasSource && !!metadata && metadata.hasMeta && !metadata.hasOther && !card._sameDates
                && contentCol.width >= sourceWidth + columnSpacing + dateWidth
            // The separator belongs to the step, not to ordinary metadata.
            Rectangle {
                visible: card._showStep && Style.fills
                Layout.columnSpan: foot.columns
                Layout.fillWidth: true
                Layout.bottomMargin: Theme.spXs
                implicitHeight: 1
                color: Theme.withAlpha(Theme.text, Theme.highContrast ? 0.38 : 0.14)
            }
            columns: paired ? 2 : 1
            columnSpacing: Theme.spMd
            rowSpacing: Theme.spXs
            RowLayout {
                id: sourceRow
                objectName: "tc-header"
                Layout.fillWidth: !foot.paired
                Layout.maximumWidth: foot.paired ? foot.sourceWidth : Number.POSITIVE_INFINITY
                Layout.minimumWidth: 0
                spacing: card.slim ? Theme.spXs : Theme.spSm
                visible: foot.hasSource
                TicketSource {
                    id: providerIcon
                    objectName: "tc-source"
                    visible: card._isTicket && keyT.visible && provider.length > 0
                    provider: String(card._ticket.provider || "")
                }
                IssueTypeIcon {
                    id: issueIcon
                    objectName: "tc-issue-type"
                    visible: keyT.visible && card._isTicket && !sourceShown && typeName.length > 0
                    readonly property bool sourceShown: ["jira", "github", "gitlab"].includes(card._ticket.provider)
                    size: Theme.fsXs
                    typeName: card._isTicket ? String(card._ticket.issueType || "") : ""
                    Accessible.name: typeName
                }
                TaskKeyText {
                    id: keyT
                    objectName: "tc-key"
                    visible: foot.hasKey
                    fullKey: card._isTicket ? (card._ticket.displayKey || card._ticket.key || "") : String(card.task?.id || "")
                    // Metadata, so muted: accentStrong is white on a monochrome
                    // theme and the key was as loud as the title (VISU-3).
                    color: Theme.textMuted
                    font.pixelSize: Theme.fsXs
                    // Reserve only what the visible source and priority use.
                    Layout.minimumWidth: 0
                    availableWidth: Math.max(0, contentCol.width
                        - (providerIcon.visible ? providerIcon.implicitWidth + sourceRow.spacing : 0)
                        - (issueIcon.visible ? issueIcon.implicitWidth + sourceRow.spacing : 0)
                        - (foot.hasPriority ? priT.implicitWidth + sourceRow.spacing : 0)
                        - sourceRow.spacing)
                    Layout.maximumWidth: Math.min(implicitWidth, availableWidth)
                    // A click copies the key (dogfood 2026-10-16: there was no
                    // way to copy it at all).
                    ClickArea {
                        objectName: "tc-key-copy"
                        label: I18n.t("taskcard.copyId")
                        tip: (keyT.truncated || keyT.abbreviated ? keyT.fullKey + " · " : "") + I18n.t("taskcard.copyId.tip")
                        cursorShape: Qt.PointingHandCursor
                        activeFocusOnTab: false
                        onActivated: AppController.copyTaskKey(keyT.fullKey)
                    }
                }
                EffortCaption { objectName: "tc-inline-effort"; visible: card._inlineEffort }
                Item { Layout.fillWidth: true; visible: !foot.paired }
                // P0 and P1 in bold, P0 only in quiet (R3-030); P2 and P3 are
                // blank on every card, as H2-Board / Q-Board draw them.
                Text {
                    id: priT
                    objectName: "tc-priority"
                    readonly property string pri: card.task ? String(card.task.priority || "") : ""
                    readonly property bool loud: pri === "P0" || pri === "P1"
                    visible: foot.hasPriority
                    textFormat: Text.PlainText
                    text: pri
                    color: loud ? Theme.priorityInk(pri) : Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    font.weight: loud ? Theme.fwTitle : Theme.fwBody
                }
            }
            Loader {
                id: dates
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: foot.hasMeta
                active: card._timing || !!card.task?.recurrence || card._subs.length > 0
                    || (card._isTicket && card._cl.total > 0)
                    || !!(card.task?.deadline?.getTime && !isNaN(card.task.deadline.getTime()))
                    || !!(card.task?.scheduledAt?.getTime && !isNaN(card.task.scheduledAt.getTime()))
                sourceComponent: CardMeta {}
            }
            component CardMeta: RowLayout {
                id: dateRow
                objectName: "tc-meta"
                spacing: Theme.spSm
                readonly property bool hasDue: Workspace.cardField("due") && dueT.dlText.length > 0
                readonly property bool hasOther: (Workspace.cardField("timer") && card._timing)
                    || (!!card.task && !!card.task.recurrence && !card.detailsOpen) || progressRow.shown
                readonly property bool hasMeta: hasDue || schedT.label.length > 0 || hasOther
                readonly property int dateWidth: Math.ceil(hasDue ? dueShort.advanceWidth : schedShort.advanceWidth)
                    + Theme.fsSm + 2 * Theme.spSm + 3
                readonly property string more: dueT.visible && !card._sameDates ? schedT.caption : ""
                Item { Layout.fillWidth: true; visible: foot.paired }
                Icon {
                    visible: dueBox.visible || schedBox.visible
                    objectName: "tc-date-icon"
                    name: dueBox.visible ? "flag" : "calendar"
                    size: Theme.fsSm
                    color: dueBox.visible ? dueT.color : Theme.textDim
                }
                // The due line's box: its width comes from the row alone, so the
                // text can pick the short form by it without feeding its own
                // width back into the layout (a binding loop on "text").
                Item {
                    id: dueBox
                    visible: Workspace.cardField("due") && dueT.dlText.length > 0
                    clip: true
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: dueFull.advanceWidth + 1
                    implicitHeight: dueT.implicitHeight
                Text {
                    id: dueT
                    objectName: "tc-due"
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    readonly property int days: {
                        if (!card.task || !card.task.deadline) return 99999;
                        const dl = card.task.deadline;
                        // An unset date arrives as an Invalid Date — truthy, but its
                        // time is NaN, which used to render as "NaNd".
                        if (!dl.getTime || isNaN(dl.getTime())) return 99999;
                        return TaskDates.daysFrom(dl, AppController.today);
                    }
                    // Red is for a date already past, and only that (APP-179):
                    // today and the next few days used to be red and amber too,
                    // and a board of them read as a board of alarms.
                    readonly property bool overdue: dlText.length > 0 && days < 0
                    readonly property string dlText: {
                        if (days === 99999) return "";
                        const dl = card.task.deadline;
                        // Finished or archived work is not overdue (PLAT-24).
                        if ((card._done || card._isArchived) && days < 0) return "";
                        // A task due at a clock time shows it; a bare date does not.
                        let clock = "";
                        // dueHasTime since schema v10; views that still hand over the
                        // old single flag keep working.
                        const timed = card.task.dueHasTime !== undefined ? card.task.dueHasTime : card.task.hasTime;
                        if (timed && card.task.dueAt && card.task.dueAt.getHours) {
                            clock = " " + I18n.fmtTime(card.task.dueAt);
                        }
                        return TaskDates.cardText(dl, false, AppController.today) + clock;
                    }
                    // Today and tomorrow are amber in the bold style (APP-262);
                    // past, red; the quiet style says it in words only.
                    readonly property bool near: dlText.length > 0 && (days === 0 || days === 1)
                    // Where "19 д просрочки" does not fit beside the key and the
                    // priority, the short form "−19 д": it was cut to
                    // "19 д прос…" on most cards (A3-21, A6-15).
                    readonly property string shortText: {
                        if (!overdue) return dlText;
                        const timed = card.task.dueHasTime !== undefined ? card.task.dueHasTime : card.task.hasTime;
                        const clock = timed && card.task.dueAt && card.task.dueAt.getHours ? " " + I18n.fmtTime(card.task.dueAt) : "";
                        return I18n.t("task.due.overdueShort").arg(-days) + clock;
                    }
                    // Still too long, the clock goes before the date is cut:
                    // "сегодня 1…" said neither the day nor the time (b-20).
                    readonly property string bareText: {
                        if (days === 99999) return "";
                        if (overdue) return I18n.t("task.due.overdueShort").arg(-days);
                        return TaskDates.cardText(card.task.deadline, false, AppController.today);
                    }
                    readonly property string caption: !dlText.length || overdue ? dlText
                        : I18n.t(card._sameDates ? "list.sameDate" : "list.due").arg(dlText)
                    TextMetrics { id: dueFull; font: dueT.font; text: dueT.caption }
                    TextMetrics { id: dueShort; font: dueT.font; text: dueT.shortText }
                    // While a column resizes the layout can still report the
                    // previous width. Never keep a clock wider than the card.
                    readonly property real available: Math.min(dueBox.width, card.width - 2 * Theme.spLg - Theme.fsSm - Theme.spSm)
                    textFormat: Text.PlainText
                    text: available >= dueFull.advanceWidth ? caption
                        : available >= dueShort.advanceWidth ? shortText
                        : bareText
                    Accessible.name: caption
                    QQC.ToolTip.visible: dueHover.hovered && (truncated || text !== caption)
                    QQC.ToolTip.text: caption
                    HoverHandler { id: dueHover }
                    // Never under the card edge: the Russian overdue text ran past
                    // it with the number cut off (EYES-2).
                    elide: Text.ElideRight
                    color: overdue ? Theme.signalUrgent : near ? Theme.signalNow : Theme.textDim
                    font.family: Theme.fontUi
                    font.features: Theme.tabularNums
                    font.pixelSize: Theme.fsXs
                }
                }
                // A task with only a plan, no deadline, says when it is planned
                // here, or it looked undated (TASKS-12). With a deadline too, the
                // plan is one of the details. Wrapped in its own box like dueT so
                // switching between label and bare never loops on width.
                Item {
                    id: schedBox
                    visible: schedT.label.length > 0 && !dueT.visible
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: schedFull.advanceWidth + 1
                    implicitHeight: schedT.implicitHeight
                    Text {
                        id: schedT
                        objectName: "tc-scheduled"
                        width: schedBox.width
                        readonly property string label: card._schedLabel()
                        // Without the clock when the line is short of room (b-20).
                        readonly property string bare: card._schedLabel(true)
                        readonly property string caption: label.length ? I18n.t("list.plan").arg(label) : ""
                        TextMetrics { id: schedFull; font: schedT.font; text: schedT.caption }
                        TextMetrics { id: schedShort; font: schedT.font; text: schedT.label }
                        textFormat: Text.PlainText
                        text: schedBox.width <= 0 || schedBox.width >= schedFull.advanceWidth ? caption
                            : schedBox.width >= schedShort.advanceWidth ? label : bare
                        Accessible.name: caption
                        QQC.ToolTip.visible: planHover.hovered && (truncated || text !== caption)
                        QQC.ToolTip.text: caption
                        HoverHandler { id: planHover }
                        elide: Text.ElideRight
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsXs
                    }
                }
                // A running timer is the one live fact, so it stays on the line;
                // time already tracked is a detail. Click to stop.
                Text {
                    id: timerT
                    objectName: "tc-timer"
                    visible: Workspace.cardField("timer") && card._timing
                    textFormat: Text.PlainText
                    text: {
                        return card._timerTick >= 0 && card.task && card._timing ? "● " + I18n.fmtElapsed(AppController.elapsedSecondsFor(card.task.id)) : "";
                    }
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.features: Theme.tabularNums
                    font.pixelSize: Theme.fsXs
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -4
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (card.task) AppController.stopTaskTimer(card.task.id)
                    }
                }
                // A repeating task says so at rest, not only with the details
                // open: it read as a one-off (A2-25).
                Text {
                    id: repeatMark
                    objectName: "tc-repeat-mark"
                    visible: !card.detailsOpen && !!(card.task && card.task.recurrence && String(card.task.recurrence).length > 0)
                    textFormat: Text.PlainText
                    text: "↻"
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    Accessible.name: card._recurLabel(card.task ? card.task.recurrence : "")
                }
                Item { Layout.fillWidth: true; visible: !foot.paired }
                RowLayout {
                    id: progressRow
                    objectName: "tc-progress"
                    readonly property int total: card._subs.length || (card._cl.total || 0)
                    readonly property int done: card._subs.length ? card._subs.filter(s => s.statusCategory === "done").length : (card._cl.done || 0)
                    readonly property bool shown: total > 0 && (card._subs.length > 0 || (card._isTicket && (!card._showStep || card.detailsOpen) && Workspace.cardField("checklist")))
                    visible: shown
                    spacing: Theme.spXs
                    Icon {
                        name: "branch"
                        visible: card._subs.length > 0
                        size: Theme.fsXs
                        color: Theme.textMuted
                    }
                    Rectangle {
                        visible: !card._subs.length && card.width >= Theme.px(210)
                        implicitWidth: Theme.px(42)
                        implicitHeight: Theme.px(4)
                        radius: height / 2
                        color: Theme.panel3
                        Rectangle {
                            width: parent.width * progressRow.done / Math.max(1, progressRow.total)
                            height: parent.height
                            radius: parent.radius
                            color: progressRow.done === progressRow.total ? Theme.success : Theme.accent
                        }
                    }
                    Text {
                        objectName: "tc-progress-count"
                        textFormat: Text.PlainText
                        text: progressRow.done + "/" + progressRow.total
                        Accessible.name: card._subs.length ? I18n.t("relations.card.subtasks").arg(progressRow.done).arg(progressRow.total) : text
                        font.family: Theme.fontUi
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsXs
                        color: Theme.textMuted
                    }
                }
            }
        }

        // Keep the child title in the same position as every other title.
        Loader {
            id: parentLink
            active: card._parentKey.length > 0
            visible: active
            Layout.fillWidth: true
            sourceComponent: Rectangle {
                objectName: "tc-parent"
                implicitHeight: relationText.implicitHeight + 2 * Theme.sp2xs
                radius: Theme.radiusSm
                color: parentClick.hovered ? Theme.accentSoft : "transparent"
                Icon {
                    name: "parent-task"
                    size: Theme.fsSm
                    color: Theme.accentStrong
                    y: Theme.sp2xs
                }
                Text {
                    id: relationText
                    objectName: "tc-relation"
                    anchors.left: parent.left
                    anchors.leftMargin: Theme.fsSm + Theme.spXs
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: card._parentKey + (card._parentTitle ? " · " + card._parentTitle : "")
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    maximumLineCount: card.slim ? 3 : 2
                    elide: Text.ElideRight
                    color: parentClick.hovered ? Theme.accentStrong : Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                }
                ClickArea {
                    id: parentClick
                    objectName: "tc-parent-link"
                    enabled: parentLink.visible
                    label: I18n.t("relations.partOf.inline") + " " + relationText.text
                    tip: relationText.text + "\n" + I18n.t("board.parentHint")
                    onActivated: card.parentRequested(false)
                    onDoubleActivated: card.parentRequested(true)
                    returnActivates: false
                    Keys.onReturnPressed: (event) => {
                        event.accepted = true;
                        if (!event.isAutoRepeat) card.parentRequested(true);
                    }
                    Keys.onEnterPressed: (event) => {
                        event.accepted = true;
                        if (!event.isAutoRepeat) card.parentRequested(true);
                    }
                }
            }
        }

        // Keep the bell separate from an explicitly set plan or deadline.
        // Ordinary cards do not allocate another action or text metrics.
        Loader {
            active: !!card._reminderText
            visible: active
            Layout.maximumWidth: contentCol.width
            Layout.minimumWidth: 0
            sourceComponent: Item {
                implicitWidth: bell.width + Theme.spXs + alarmTime.implicitWidth
                implicitHeight: Math.max(bell.height, alarmTime.implicitHeight)
                Icon { id: bell; anchors.verticalCenter: parent.verticalCenter; name: "bell"; size: Theme.fsSm; color: alarmTime.color }
                Text {
                    id: alarmTime
                    objectName: "tc-reminder-time"
                    anchors.left: bell.right
                    anchors.leftMargin: Theme.spXs
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: card._reminderText
                    color: changeTime.hovered ? Theme.text : Theme.textMuted
                    font.family: Theme.fontUi
                    font.features: Theme.tabularNums
                    font.pixelSize: Theme.fsSm
                    elide: Text.ElideLeft
                }
                ClickArea {
                    id: changeTime
                    objectName: "tc-reminder-edit"
                    readonly property var host: card.Window.window
                    enabled: !card._done && !card._isArchived && typeof changeTime.host?.openScheduleFor === "function"
                        && (!card.task?.profileId || card.task.profileId === AppController.activeProfileId)
                    shortcutId: "task.schedule"
                    label: TaskDates.reminderAction(card.task?.remindAt, AppController.today, card.task?.title)
                    onActivated: changeTime.host.openScheduleFor([card.taskId], "scheduled", card)
                }
            }
        }
        // Out of step with the tracker (X/N-Err-Tracker, R2-034); its own
        // line under the key: beside the date and priority it had no room.
        TrackerMark {
            id: markT
            objectName: "tc-mark"
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            taskId: card.task ? card.task.id : ""
            ticket: card._ticket
            trackerName: card._badge.name || ""
            writeOn: card._writeOn
            onResolveRequested: card.openConflictDialog()
        }
        // Under the cursor: the description's first line, the checklist, and
        // the quieter facts. Opens and closes in a pop; `visible` holds while
        // it closes so the height can run down to nothing.
        Item {
            id: details
            objectName: "tc-details"
            Layout.fillWidth: true
            readonly property bool open: (card.detailsOpen && card._hasDetails) || card._hasRestDetails
            Layout.preferredHeight: details.open ? detailsCol.implicitHeight : 0
            visible: details.open || details.height > 0
            opacity: details.open ? 1 : 0
            clip: true
            Behavior on Layout.preferredHeight { NumberAnimation { duration: Theme.durPop; easing.type: Theme.easeEnter } }
            Behavior on opacity { NumberAnimation { duration: Theme.durPop; easing.type: Theme.easeEnter } }

            ColumnLayout {
                id: detailsCol
                width: parent.width
                spacing: Theme.spSm

                Text {
                    objectName: "tc-excerpt"
                    Layout.fillWidth: true
                    visible: Workspace.cardField("desc") && card._excerpt.length > 0 && (card.detailsOpen || card._restLine === "excerpt")
                    text: card._excerptHtml
                    textFormat: Text.StyledText
                    color: Theme.textMuted
                    font.pixelSize: Theme.fsSm
                    // Two lines at 1.45 (APP-314): cut to one, the line read
                    // as a fragment and the eye went back to finish it.
                    wrapMode: Text.Wrap
                    lineHeightMode: Text.FixedHeight
                    lineHeight: Math.round(font.pixelSize * 1.45)
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }

                // Checklist progress. A template ships its steps as markdown
                // task items; the bar says how far along it is without opening
                // the card.
                RowLayout {
                    id: checklistRow
                    readonly property int _total: card._cl.total || 0
                    readonly property int _done: card._cl.done || 0
                    visible: (!card._isTicket || card._subs.length > 0) && Workspace.cardField("checklist") && _total > 0 && (card.detailsOpen || card._restLine === "checklist")
                    Layout.fillWidth: true
                    spacing: Theme.spSm

                    Text {
                        objectName: "tc-checklist"
                        textFormat: Text.PlainText
                        text: checklistRow._done + "/" + checklistRow._total
                        color: checklistRow._done === checklistRow._total ? Theme.success : Theme.textMuted
                        font.family: Theme.fontUi
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsXs
                    }
                    // A bar rather than only a number: the ratio is the thing
                    // being read.
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 3
                        radius: Theme.radiusXs
                        color: Theme.panel3
                        Rectangle {
                            width: parent.width * (checklistRow._total > 0 ? checklistRow._done / checklistRow._total : 0)
                            height: parent.height
                            radius: parent.radius
                            // textDim, not accent: a white bar was as loud as
                            // the title on a monochrome theme (VISU-3).
                            color: checklistRow._done === checklistRow._total ? Theme.success : Theme.textDim
                        }
                    }
                }

                // My own layer: the next step, notes / draft / my tags marks
                // (APP-236…241). Its own component; the card only places it.
                TaskCardLocal {
                    id: localMarks
                    showStep: !card._showStep
                    Layout.fillWidth: true
                    task: card.task
                }

                // The detail rows are expensive even when hidden. Create them
                // on the first keyboard preview, explicit expansion or failed CI.
                // Keep a visited row warm while moving the cursor up and down.
                Loader {
                    id: factsLoader
                    Layout.fillWidth: true
                    active: false
                    readonly property bool requested: card.detailsOpen || card._restLine === "failed"
                    onRequestedChanged: if (factsLoader.requested) factsLoader.active = true
                    visible: card.detailsOpen ? card._hasFacts : card._restLine === "failed"
                    sourceComponent: CardFacts {}
                }
                component CardFacts: Flow {
                    id: metaFlow
                    readonly property alias ciAction: ciChip
                    readonly property string moveHint: moveChip.visible ? moveChip.tip : ""
                    spacing: Theme.spLg

                    // ciOf: the failed job's name, n/m, an old push's word. Only under the
                    // cursor or with the popover open.
                    readonly property var _ciMore: card._ciDot.length > 0 && card.taskId.length > 0
                        && (card.detailsOpen || ciPopLoader.showing) && AppController.mrRevision >= 0
                        ? AppController.ciOf(card.taskId) : ({})
                    readonly property string _ciChipText: {
                        const d = card._ciDot, c = metaFlow._ciMore;
                        const word = (s) => s === "failed" ? "CI" + (String(c.firstFailed || "").length > 0 ? " · " + c.firstFailed : "")
                            : s === "passed" || s === "success" ? I18n.t("ci.chip.passed")
                            : s === "running" ? I18n.t("ci.state.running") + ((c.total || 0) > 0 ? " " + (c.done || 0) + "/" + c.total : "")
                            : s === "canceled" ? I18n.t("ci.state.canceled")
                            : "";
                        if (d === "unknown") {
                            // What the run of the push before said: "CI идёт 4/7 · старый пуш".
                            const was = String(c.staleState || "");
                            const old = was === "failed" ? I18n.t("ci.state.failed") : word(was);
                            return old.length > 0 ? I18n.t("ci.chip.stale").arg(old) : I18n.t("mr.ci.unknown");
                        }
                        return word(d);
                    }
                    readonly property var _mrWaiting: card._mr.waiting || []
                    readonly property var _mrApproved: card._mr.approved || []
                    // How long the request has been open, for "ждём: … · 2 дня".
                    readonly property int _mrDays: {
                        const s = card._mr.since;
                        if (!s || !s.getTime || isNaN(s.getTime())) return 0;
                        return Math.max(0, -TaskDates.daysFrom(s, AppController.today));
                    }

                    // Provider badge: which tracker this card mirrors
                    // (HEAP-117), muted like the rest.
                    Text {
                        objectName: "tc-badge"
                        visible: card._isTicket && card.detailsOpen
                        // The tracker by name, in words: GitLab's glyph "▲"
                        // read as the P0 mark or a whose-move arrow before
                        // the request's line (acceptance 2026-10-20).
                        text: card._badge.name || card._ticket.provider || ""
                        textFormat: Text.PlainText
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                        QQC.ToolTip.visible: badgeHover.hovered
                        QQC.ToolTip.text: (card._badge.name || card._ticket.provider || "")
                            + (card._ticket.project ? " · " + card._ticket.project : "")
                            + (card._ticket.remoteStatus
                               ? "\n" + I18n.t("taskcard.trackerStatus").arg(card._ticket.remoteStatus) : "")
                        HoverHandler { id: badgeHover }
                    }
                    Text {
                        id: schedMore
                        objectName: "tc-scheduled-more"
                        readonly property string label: card._scheduleMore
                        visible: label.length > 0 && card.detailsOpen
                        textFormat: Text.PlainText
                        text: label
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsXs
                    }
                    // Waiting on a reply (APP-158): that it waits and for how
                    // long. Who it waits on is in the editor; the card shows
                    // no people.
                    Text {
                        objectName: "tc-waiting"
                        visible: card._waiting !== undefined && card.detailsOpen
                        ClickArea {
                            label: !card._waiting ? "" : card._waiting.days > 0
                                   ? I18n.t("waiting.since").arg(card._waiting.name).arg(card._waiting.days)
                                   : I18n.t("waiting.label") + " · " + card._waiting.name
                            tip: label
                            onActivated: if (card._waiting) AppController.openPersonCard(card._waiting.personId)
                        }
                        text: !card._waiting ? "" : card._waiting.days > 0
                              ? I18n.t("waiting.chip.card").arg(card._waiting.days) : I18n.t("waiting.label")
                        textFormat: Text.PlainText
                        color: Theme.warning
                        font.family: Theme.fontUi
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsXs
                    }
                    // How many files are attached. Opening them is the editor's job.
                    Text {
                        objectName: "tc-attachments"
                        visible: card._attachmentCount > 0 && card.detailsOpen
                        textFormat: Text.PlainText
                        text: "📎 " + card._attachmentCount
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsXs
                        Accessible.name: I18n.t("att.card.count").arg(card._attachmentCount)
                    }
                    // The request under the cursor, in quiet words (dogfood
                    // 2026-10-20 item 9): "!481", how CI is doing, whether it
                    // can be merged, who it waits on. No colour: the dots
                    // at rest carry that.
                    Text {
                        id: prT
                        objectName: "tc-pr"
                        readonly property string prState: card._prState
                        readonly property string ref: {
                            const r = String(card._mr.ref || "");
                            if (r.length > 0) return r;
                            const n = card.task ? (card.task.prNumber || 0) : 0;
                            return n > 0 ? "#" + n : "";
                        }
                        readonly property string reviewState: String(card._mr.state || prT.prState)
                        // "!481" once: the key line already says it on an
                        // MR card; then only merged / closed is left to say.
                        readonly property bool refShown: prT.ref.length > 0 && keyT.fullKey === prT.ref
                        readonly property string stateText: prT.reviewState === "merged" || prT.reviewState === "closed"
                                                            ? I18n.t("mr.state." + prT.reviewState) : ""
                        visible: Workspace.cardField("branchPr") && card.detailsOpen && text.length > 0
                        text: prT.ref.length === 0 ? ""
                            : prT.refShown ? prT.stateText
                            : prT.ref + (prT.stateText.length > 0 ? " · " + prT.stateText : "")
                        textFormat: Text.PlainText
                        color: Theme.textDim
                        font.family: Theme.fontMono
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsXs
                        // The host name need not identify a self-hosted forge.
                        // Use the request's own reference in the hint.
                        readonly property bool folded: card._ticket.provider === "jira"
                        HoverHandler { id: prHover; enabled: prT.folded }
                        ToolTip.visible: prT.folded && prHover.hovered
                        ToolTip.delay: 500
                        ToolTip.text: I18n.t("foldhint.tip").arg(prT.ref)
                    }
                    // CI as a chip (dogfood 2026-10-22): "✕ CI · test-linux",
                    // "CI ✓", "CI идёт 4/7 · старый пуш". Grey words; the only
                    // colour is the red ✕ of a failure. A click (or the
                    // board's key) opens what failed and the log's end.
                    Rectangle {
                        id: ciChip
                        objectName: "tc-ci-chip"
                        visible: Workspace.cardField("branchPr") && (card.detailsOpen || card._restLine === "failed") && ciT.text.length > 0
                        width: Math.min(metaFlow.width, ciRow.implicitWidth + 2 * Theme.spXs)
                        height: ciRow.implicitHeight + Theme.sp2xs
                        radius: Theme.radiusSm
                        color: "transparent"
                        border.width: 1
                        border.color: ciCA.hovered || ciCA.keyboardFocused ? Theme.borderStrong : Theme.border
                        Row {
                            id: ciRow
                            anchors.centerIn: parent
                            spacing: Theme.sp2xs
                            Text {
                                id: failedMark
                                objectName: "tc-ci-mark"
                                visible: card._ciDot === "failed"
                                textFormat: Text.PlainText
                                text: "✕"
                                color: Theme.danger
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                                Accessible.ignored: true
                            }
                            Text {
                                id: ciT
                                objectName: "tc-ci"
                                text: card._ciDot === "failed" && !card.detailsOpen ? I18n.t("ci.state.failed") : metaFlow._ciChipText
                                width: Math.max(0, Math.min(implicitWidth, metaFlow.width - 2 * Theme.spXs
                                    - (failedMark.visible ? failedMark.width + ciRow.spacing : 0)))
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                color: card._ciDot === "failed" && !card.detailsOpen ? Theme.signalUrgent : Theme.textMuted
                                font.family: Theme.fontUi
                                font.features: Theme.tabularNums
                                font.pixelSize: Theme.fsXs
                            }
                        }
                        ClickArea {
                            objectName: "tc-ci-open"
                            id: ciCA
                            label: card._ciDot.length > 0 ? I18n.t(card._ciDot === "canceled" ? "ci.state.canceled" : "mr.ci." + card._ciDot) : ""
                            readonly property string shortcut: card._ciDot.length > 0 ? I18n.shortcut("board.ciPopover") : ""
                            tip: ciCA.shortcut ? I18n.t("ci.chip.tip").arg(ciCA.shortcut) : I18n.t("ci.chip.open")
                            activeFocusOnTab: false
                            onActivated: card.openCi()
                        }
                    }
                    // Can it be merged, in words. "Waits for review" goes
                    // without saying once the names below say whom.
                    Text {
                        objectName: "tc-mr-merge"
                        visible: Workspace.cardField("branchPr") && card.detailsOpen && text.length > 0
                        text: mrDots.merge === "waiting" && !card._mr.draft && mrWho.visible && metaFlow._mrWaiting.length > 0
                              ? "" : mrDots.mergeText
                        textFormat: Text.PlainText
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    // Who the request waits on, and for how long; else who
                    // approved it. A fact read off the request, under the
                    // "show whose move" setting like the move itself.
                    Text {
                        id: mrWho
                        objectName: "tc-mr-who"
                        visible: card.detailsOpen && AppController.showWhoseMove && text.length > 0
                        text: metaFlow._mrWaiting.length > 0
                              ? I18n.t("mr.waiting").arg(metaFlow._mrWaiting.join(", "))
                                + (metaFlow._mrDays > 0 ? " · " + I18n.count(metaFlow._mrDays, "mr.days") : "")
                              : metaFlow._mrApproved.length > 0 ? I18n.t("mr.approved").arg(metaFlow._mrApproved.join(", ")) : ""
                        textFormat: Text.PlainText
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsXs
                    }
                    // Threads on the request that wait for me (dogfood
                    // 2026-10-21): "1 тред ждёт тебя · 2 ч". Looked up only
                    // under the cursor, from what was already read.
                    Text {
                        objectName: "tc-mr-threads"
                        readonly property var brief: card.detailsOpen && card._mrCandidate && AppController.mrThreadsRevision >= 0
                            ? AppController.mrThreadsBrief(card.taskId) : ({})
                        visible: (brief.count || 0) > 0
                        text: visible ? I18n.count(brief.count, "waits.card")
                                        + (String(brief.ago || "").length > 0 ? " · " + brief.ago : "") : ""
                        textFormat: Text.PlainText
                        // Grey, as the rest of the card's lines (dogfood
                        // 2026-10-22): the only colours are a failed CI's ✕
                        // and an overdue date. A thread set aside is not
                        // counted (AppController.mrThreadsBrief).
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsXs
                    }
                    // "P — в «Кому написать»": the key that puts them on the
                    // list (task.pingReviewers), whichever it is bound to.
                    Text {
                        objectName: "tc-mr-ping-hint"
                        readonly property string key: metaFlow._mrWaiting.length > 0 ? I18n.shortcut("task.pingReviewers") : ""
                        visible: mrWho.visible && metaFlow._mrWaiting.length > 0 && key.length > 0
                        text: I18n.t("mr.pingHint").arg(key)
                        textFormat: Text.PlainText
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    // Whose move it is on that PR (APP-156): read off the PR — a
                    // review asked of me, red CI, an approval — and only ever
                    // shown, never acted on. "Mine" is the accent; "waiting"
                    // stays dim.
                    Item {
                        id: moveChip
                        objectName: "tc-move"
                        readonly property string move: card.task ? String(card.task.prMove || "") : ""
                        readonly property string reason: card.task ? String(card.task.prMoveReason || "") : ""
                        readonly property bool mine: move === "mine"
                        // "Waiting" says nothing the names do not (item 9).
                        visible: AppController.showWhoseMove && move.length > 0 && prT.prState.length > 0 && card.detailsOpen
                                 && !(moveChip.move === "theirs" && mrWho.visible)
                        implicitWidth: moveT.implicitWidth
                        implicitHeight: moveT.implicitHeight
                        Text {
                            id: moveT
                            objectName: "tc-move-text"
                            text: moveChip.mine ? I18n.t("taskcard.move.mine") : I18n.t("taskcard.move.theirs")
                            textFormat: Text.PlainText
                            color: moveChip.mine ? Theme.accentStrong : Theme.textDim
                            font.family: Theme.fontUi
                            font.features: Theme.tabularNums
                            font.pixelSize: Theme.fsXs
                            font.weight: moveChip.mine ? Theme.fwTitle : Theme.fwBody
                        }
                        readonly property string tip: moveChip.reason.length > 0 ? I18n.t("taskcard.move." + moveChip.reason) : ""
                        QQC.ToolTip.visible: moveHover.hovered && moveChip.tip.length > 0
                        QQC.ToolTip.text: moveChip.tip
                        HoverHandler { id: moveHover }
                        Accessible.role: Accessible.StaticText
                        Accessible.name: moveT.text + (moveChip.tip.length > 0 ? " — " + moveChip.tip : "")
                    }
                    // Time already tracked — click to start again.
                    Text {
                        objectName: "tc-tracked"
                        visible: !card._timing && card._tracked > 0 && card.detailsOpen
                        textFormat: Text.PlainText
                        text: "⧗ " + I18n.fmtElapsed(card._tracked)
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsXs
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -4
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: if (card.task) TaskTimer.request(card.Window.window, card.task.id, false)
                        }
                    }
                    // Recurrence (HEAP-77).
                    Text {
                        visible: !!(card.task && card.task.recurrence && String(card.task.recurrence).length > 0) && card.detailsOpen
                        textFormat: Text.PlainText
                        text: "↻ " + card._recurLabel(card.task ? card.task.recurrence : "")
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsXs
                    }
                    // Comment count. -1 means the provider never said, which is
                    // not the same as "no comments" — the count stays away for
                    // both.
                    Text {
                        objectName: "tc-comments"
                        visible: card._isTicket && (card._ticket.commentCount || 0) > 0 && card.detailsOpen
                        text: "❝ " + (card._ticket.commentCount || 0)
                        textFormat: Text.PlainText
                        color: Theme.textDim
                        font.pixelSize: Theme.fsXs
                    }
                    // Labels (HEAP-124): a dot in the colour the tracker gave it
                    // and the name in muted text. Two fit; the rest are counted.
                    Repeater {
                        id: labelRep
                        model: Workspace.cardField("labels") && card.detailsOpen && card.task && card.task.labels ? card.task.labels.slice(0, 2) : []
                        delegate: Row {
                            id: labelRow
                            required property var modelData
                            spacing: Theme.spXs
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 6; height: 6; radius: 3
                                color: labelRow.modelData.color || Theme.textDim
                            }
                            Text {
                                text: labelRow.modelData.id
                                textFormat: Text.PlainText
                                color: Theme.textMuted
                                font.pixelSize: Theme.fsXs
                                // Half the facts row at most.
                                width: Math.min(implicitWidth, labelRow.parent ? labelRow.parent.width * 0.5 : implicitWidth)
                                elide: Text.ElideRight
                            }
                        }
                    }
                    Text {
                        readonly property int more: Workspace.cardField("labels") && card.detailsOpen && card.task && card.task.labels ? card.task.labels.length - 2 : 0
                        visible: more > 0
                        textFormat: Text.PlainText
                        text: "+" + more
                        color: Theme.textDim
                        font.pixelSize: Theme.fsXs
                        QQC.ToolTip.visible: moreHover.hovered
                        QQC.ToolTip.text: card.task && card.task.labels
                            ? card.task.labels.slice(2).map(l => l.id).join(", ") : ""
                        HoverHandler { id: moreHover }
                    }
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: Theme.spSm
            visible: !!card._waitLabel || (card._showEffort && !card._inlineEffort)
            // A linked card has its hit target before the first Alt preview.
            // Cards without links need no text metrics, icon or focus stop.
            Loader {
                id: dependencyTag
                active: !!card._waitLabel
                visible: active
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                sourceComponent: DependencyCaption {
                    summary: card._dependency
                    step: card.dependencyStep
                    contextLabel: card.dependencyCaption
                    preview: card.dependencyPreview
                    ink: card._relationInk
                    onActivated: card.dependencyRequested()
                }
            }
            EffortCaption {
                objectName: "tc-effort"
                visible: card._showEffort && !card._inlineEffort
                Layout.maximumWidth: dependencyTag.visible ? contentCol.width * 0.44 : contentCol.width
            }
        }
    }

    TextMetrics {
        id: effortSize
        text: card._effort.text
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
        font.features: Theme.tabularNums
    }
    component EffortCaption: Text {
        Layout.minimumWidth: 0
        text: card._effort.text
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: card._effort.over ? Theme.warning : Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
        font.features: Theme.tabularNums
        font.underline: editTime.hovered
        ClickArea {
            id: editTime
            readonly property var hostWindow: card.Window.window
            enabled: parent.visible && !card._isArchived && !card._done && typeof hostWindow?.openCardEstimate === "function"
            activeFocusOnTab: false
            label: I18n.t("plan.estimate") + " " + card._effort.text
            tip: localMarks.tip || label
            onActivated: hostWindow.openCardEstimate(card.taskId)
        }
    }

    // "+N" badge shown while dragging a selected card with siblings.
    Rectangle {
        visible: card._dragging && card._selected && AppController.selectionCount > 1
        anchors.top: parent.top; anchors.right: parent.right
        anchors.margins: -6
        z: 5
        width: bulkT.implicitWidth + 10
        height: 18
        radius: 9
        color: Theme.accent
        border.color: Theme.accentStrong
        border.width: 1
        Text {
            id: bulkT
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: "+" + (AppController.selectionCount - 1)
            color: Theme.textOnAccent
            font.family: Theme.fontUi
            font.features: Theme.tabularNums
            font.pixelSize: Theme.fsXs
            font.weight: Theme.fwTitle
        }
    }

    MouseArea {
        id: hoverArea
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.NoButton
    }

    // Files dragged in from a file manager attach to this task — one undo
    // step for the whole drop. Only external drags carry text/uri-list, so a
    // card being moved around the board passes straight through.
    readonly property int _attachmentCount: card.task ? (card.task.attachmentCount || 0) : 0
    property bool _fileOver: false
    function attachDroppedFiles(urls) {
        if (!card.taskId || !urls || urls.length === 0) return 0;
        const list = [];
        for (let i = 0; i < urls.length; ++i) list.push(urls[i]);
        return AppController.attachFilesToTask(card.taskId, list, true);
    }
    DropArea {
        objectName: "tc-file-drop"
        anchors.fill: parent
        keys: ["text/uri-list"]
        onEntered: (drag) => { drag.accepted = drag.hasUrls; card._fileOver = drag.accepted; }
        onExited: card._fileOver = false
        onDropped: (drop) => {
            card._fileOver = false;
            if (drop.hasUrls && card.attachDroppedFiles(drop.urls) > 0) drop.accept(Qt.CopyAction);
        }
    }
    Rectangle {
        visible: card._fileOver
        anchors.fill: parent
        radius: Theme.radiusMd
        color: "transparent"
        border.color: Theme.accent
        border.width: 2
        z: 6
    }
    MouseArea {
        id: dragArea
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        // A cancelled drag no longer moves the card with the pointer.
        drag.target: card._dragCancelled || card.dependencyPicking ? null : card
        drag.threshold: 5
        // A card the tracker is read-only for does not offer the hand: its
        // status cannot move while heap writes to that tracker (APP-204).
        cursorShape: card.dependencyPicking ? Qt.PointingHandCursor : card._statusLocked ? Qt.ArrowCursor
                   : card._dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
        property bool didDrag: false
        onPressed: (mouse) => {
            card.homeX = card.x; card.homeY = card.y; didDrag = false;
            card._dragCancelled = false;
            if (mouse.button === Qt.RightButton) card.contextMenu().popup(card, mouse.x, mouse.y);
        }
        onPositionChanged: {
            if (!card._dragging) return;
            didDrag = true;
            card._dropAt = card.mapToItem(null, 0, 0);
        }
        // The grab taken away: no drop, the card goes home.
        onCanceled: {
            card._dragCancelled = false;
            card.x = card.homeX; card.y = card.homeY;
            didDrag = false;
        }
        onReleased: (mouse) => {
            // Esc let go of this drag already: the release is not a drop,
            // and not a click either.
            if (card._dragCancelled) {
                card._dragCancelled = false;
                card.x = card.homeX; card.y = card.homeY;
                didDrag = false;
                return;
            }
            const wasDrag = didDrag;
            card.Drag.drop();
            card.x = card.homeX; card.y = card.homeY;
            didDrag = false;
            if (wasDrag || mouse.button !== Qt.LeftButton) return;

            const ctrl = (mouse.modifiers & Qt.ControlModifier) !== 0;
            const shift = (mouse.modifiers & Qt.ShiftModifier) !== 0;
            if (ctrl) {
                AppController.toggleTaskSelection(card.taskId);
            } else if (shift) {
                card.rangeSelectRequested(card.taskId);
            } else if (card._onCiChip(mouse.x, mouse.y)) {
                // The chip sits under this area: its click is read here.
                card.openCi();
            } else {
                if (AppController.selectionCount > 0) AppController.clearSelection();
                card.clicked();
            }
        }
    }

    // Esc mid-drag, or a popup taking the keyboard, lets go of the card
    // without dropping it, as the calendar's drag does: it landed in the
    // column under the pointer on release, behind the palette too
    // (IDIOT-TASKS-8). True when there was a drag to cancel.
    function cancelDrag() {
        if (!card._dragging) return false;
        card._dropAt = null;
        // Let go now (the card goes home, the targets see it leave); the
        // button coming up later only clears this.
        card._dragCancelled = true;
        card.x = card.homeX;
        card.y = card.homeY;
        dragArea.enabled = false;
        Qt.callLater(function () { dragArea.enabled = true; });
        return true;
    }

    // Choosing a card means the whole card, including a key, timer or
    // checklist. No incidental edit or start/stop while making a link.
    MouseArea {
        anchors.fill: parent
        z: 12
        visible: card.dependencyPicking
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => { if (mouse.button === Qt.LeftButton) card.dependencyRequested(); }
    }

    // Floating hover quick actions (timer toggle & mark done) above dragArea
    Rectangle {
        id: quickActionsPill
        objectName: "tc-quick-actions"
        z: 10
        readonly property bool editable: !card._isArchived && !card._statusLocked
        readonly property QuickButtons buttons: actionButtons.item as QuickButtons
        readonly property bool shown: (card.hovered || (!!buttons && buttons.inUse)) && !card.menuOpen
        readonly property int actionSize: Theme.px(20)
        readonly property int actionCount: (editable ? 2 : 0) + (card._hasDetails ? 1 : 0)
        readonly property bool available: card.taskId.length > 0 && actionCount > 0
        visible: !card._dragging && !card.dependencyPicking && !card.dependencyPreview && available
        opacity: quickActionsPill.shown ? 1 : 0
        enabled: quickActionsPill.shown
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: Math.max(Theme.spXs, Math.min(card.cardPadding - Theme.spXs, (card.height - implicitHeight) / 2))
        anchors.rightMargin: Theme.spXs
        implicitWidth: Theme.px(24)
        // Reserve the space before hover so that neither the card nor its hit targets jump.
        implicitHeight: actionCount * (actionSize + Theme.sp2xs) + Theme.sp2xs
        radius: Theme.radiusPill
        color: Theme.panel2
        border.width: 1
        border.color: Theme.borderStrong

        Loader {
            id: actionButtons
            anchors.centerIn: parent
            active: false
            // Create on the first interaction, synchronously, and keep the buttons for subsequent clicks.
            readonly property bool requested: quickActionsPill.visible && (card.hovered || card.activeFocus || card.cursored)
            onRequestedChanged: if (requested) active = true
            sourceComponent: QuickButtons {}
        }

        component QuickButtons: ColumnLayout {
            readonly property bool inUse: qaDetailsCA.keyboardFocused || qaTimerCA.keyboardFocused || qaDoneCA.keyboardFocused
            spacing: Theme.sp2xs
            Rectangle {
                objectName: "tc-quick-details"
                visible: card._hasDetails
                Layout.preferredWidth: quickActionsPill.actionSize
                Layout.preferredHeight: quickActionsPill.actionSize
                radius: Theme.px(10)
                color: qaDetailsCA.hovered ? Theme.panel3 : "transparent"
                Icon {
                    anchors.centerIn: parent
                    name: card.detailsOpen ? "chevron-up" : "chevron-down"
                    size: Theme.px(14)
                    color: qaDetailsCA.hovered ? Theme.text : Theme.textMuted
                }
                ClickArea {
                    id: qaDetailsCA
                    enabled: quickActionsPill.shown && quickActionsPill.visible && !card.menuOpen
                    label: I18n.t(card.detailsOpen ? "task.quickCollapse" : "task.quickExpand")
                    onActivated: card._expansion = card.detailsOpen ? -1 : 1
                }
            }
            Rectangle {
                objectName: "tc-quick-timer"
                visible: quickActionsPill.editable
                Layout.preferredWidth: quickActionsPill.actionSize; Layout.preferredHeight: quickActionsPill.actionSize
                radius: Theme.px(10)
                color: card._timing ? Theme.accentSoft : (qaTimerCA.hovered ? Theme.panel3 : "transparent")
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                Icon {
                    anchors.centerIn: parent
                    name: card._timing ? "pause" : "timer"
                    size: Theme.px(12)
                    color: card._timing ? Theme.accentStrong : (qaTimerCA.hovered ? Theme.text : Theme.textMuted)
                }
                ClickArea {
                    id: qaTimerCA
                    enabled: quickActionsPill.shown && quickActionsPill.visible
                    label: card._timing ? I18n.t("today.pauseFocus") : I18n.t("task.quickTimer")
                    onActivated: {
                        TaskTimer.request(card.Window.window, card.taskId, true);
                    }
                }
            }
            Rectangle {
                objectName: "tc-quick-done"
                visible: quickActionsPill.editable
                Layout.preferredWidth: quickActionsPill.actionSize; Layout.preferredHeight: quickActionsPill.actionSize
                radius: Theme.px(10)
                color: qaDoneCA.hovered ? Theme.withAlpha(Theme.success, 0.2) : "transparent"
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                Icon {
                    anchors.centerIn: parent
                    name: card._done ? "undo" : "check"
                    size: Theme.px(12)
                    color: qaDoneCA.hovered ? Theme.success : Theme.textMuted
                }
                ClickArea {
                    id: qaDoneCA
                    enabled: quickActionsPill.shown && quickActionsPill.visible
                    label: I18n.t(IntegrationActivity.taskCompletionKey(card.task, card._done, false))
                    onActivated: AppController.toggleDone([card.taskId])
                }
            }
        }
    }

    // One-time coach marks about this card (CoachMark.qml): the first card a
    // review was folded into, the first tracker card moved only here, and the
    // first one changed on both sides. Made only for that one card.
    readonly property bool _coachMine: card.visible && !!card.task
                                       && String(AppController.coachMark.taskId || "") === String(card.task.id || "")
    CoachMarkHost {
        markId: "reviewFold"
        when: card._coachMine
        sourceComponent: ReviewFoldCoachmark {
            anchor: card
            hint: AppController.coachMark
        }
    }
    CoachMarkHost {
        markId: "trackerMove"
        when: card._coachMine
        sourceComponent: TrackerMoveCoachmark {
            anchor: card
            hint: AppController.coachMark
        }
    }
    // The first red CI on a card (coach mark "ciRed", dogfood 2026-10-22):
    // the chip, its key and the popover with what failed.
    readonly property bool _ciRed: card.visible && card.detailsOpen && !!card._ciChip
                                   && card._ciChip.visible && card._ciDot === "failed"
    function _offerCiRed() {
        if (card._ciRed && card.task && !AppController.coachMarkSeen("ciRed"))
            AppController.offerCoachMark("ciRed", { taskId: String(card.task.id || "") });
    }
    on_CiRedChanged: if (card._ciRed) Qt.callLater(card._offerCiRed)
    CoachMarkHost {
        markId: "ciRed"
        when: card._coachMine && card._ciRed
        anchorItem: card._ciChip
        sourceComponent: CoachMark {
            id: ciMark
            markId: "ciRed"
            side: "below"
            spotlight: true
            title: I18n.t("coach.ciRed.title")
            body: I18n.t("coach.ciRed.body")
            keys: I18n.shortcut("board.ciPopover")
            keysCaption: I18n.t("coach.ciRed.caption")
            secondaryText: I18n.t("coach.later")
            onSecondaryClicked: {
                AppController.snoozeCoachMark("ciRed");
                ciMark.close();
            }
            onPrimaryClicked: ciMark.finish()
        }
    }
    CoachMarkHost {
        markId: "conflict"
        when: card._coachMine && markT.visible
        sourceComponent: ConflictCoachmark {
            anchor: markT
            hint: AppController.coachMark
            onCompare: card.openConflictDialog()
        }
    }

    // The task menu, shared by every view (APP-268): TaskMenuHost builds
    // it, its status and priority lists on first use, parented to the card.
    TaskMenuHost {
        id: menuHost
        taskId: card.taskId
        task: card.task
        anchorItem: card
        boardKeys: card.boardKeys
        onOpenRequested: card.clicked()
        onStatusPicked: (sid) => card.statusPicked(sid)
    }
    readonly property var _menu: menuHost.menu
    readonly property var _statusMenu: menuHost.statusList
    readonly property var _priorityMenu: menuHost.priorityList
    function contextMenu() { return menuHost.contextMenu(); }
    function releaseMenu() {
        menuHost.releaseMenu();
        ciPopLoader.close();
    }
    function openSubMenu(which) { menuHost.openSubMenu(which); }
    function backToMenu(which) { menuHost.backToMenu(which); }
    function statusMenu() { return menuHost.statusMenu(); }
    function priorityMenu() { return menuHost.priorityMenu(); }
}
