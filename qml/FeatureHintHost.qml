pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import TodoCpp

// Feature hints (dogfood 2026-10-20 #6, mockup 6A): a one-time card on the
// real thing — something new, or something never used after a while. The
// rules for when one is due are in src/hints/CoachMarks.h
// (featureHintRules, noteHintVisit); this is where each one stands and what
// "Try it" does. One host for all of them, in Main.qml:
//
// The card waits for a quiet window like every coach mark (CoachMarkHost):
// nobody typing, no modal, no focus mode. Its anchor is looked up by
// objectName among what is on screen; when none shows up it goes back
// unread and comes again on a later visit. "Try it" does the thing once —
// what its key would do — and never turns a setting on. "Later" puts it off
// to another day, once.
Item {
    id: fh
    // Main.qml's window: where the anchors are looked for, and its actions
    // (runCommand, navStep).
    property var win: null
    readonly property Item overlay: QQC.Overlay.overlay

    function _key(id) {
        return I18n.shortcut(id);
    }
    // A user binding takes precedence over the path through the command line.
    function _viaPalette(id, cmdKey) {
        return _key(id) ? { keysId: id }
                        : { keysId: "palette.open", caption: I18n.t("coach.f.viaPalette").arg(I18n.t(cmdKey)) };
    }

    // id → where it stands, its key, and what "Try it" does.
    readonly property var catalogue: ({
        ciPanel: { anchors: ["tc-ci"], side: "right", isNew: true, unique: true, keysId: "board.ciPopover",
                   caption: I18n.t("coach.f.ciPanel.caption"),
                   tryIt: function (w, a) {
                       for (let p = a; p; p = p.parent)
                           if (typeof p.openCi === "function") { p.openCi(); return; }
                   } },
        standupDraft: Object.assign({ anchors: ["today-header", "view-header-title"], side: "below" },
                                      fh._viaPalette("standup.draft", "palette.cmd.standupDraft")),
        endOfDay: Object.assign({ anchors: ["today-header", "view-header-title"], side: "below" },
                                      fh._viaPalette("endOfDay.open", "palette.cmd.endOfDay")),
        weekRecap: { anchors: ["recap-button", "today-header", "view-header-title"], side: "below", keysId: "recap.open" },
        timeMachineOpen: Object.assign({ anchors: ["today-header", "view-header-title"], side: "below" },
                                      fh._viaPalette("timeMachine.open", "palette.cmd.timeMachine")),
        savedViews: { anchors: ["save-view", "query-save-view", "view-header-title"], side: "below", keysId: "savedView.1",
                      caption: I18n.t("coach.f.savedViews.caption"), tryIt: function (w) { if (w && w.runCommand) w.runCommand("savedview.save"); } },
        quickCapture: { anchors: ["view-header-title"], side: "below", keysId: "quick-capture",
                        caption: I18n.t("coach.f.quickCapture.caption") },
        commandLine: { anchors: ["topbar-search", "view-header-title"], side: "below", keysId: "palette.open" },
        navBack: { anchors: ["view-header-title"], side: "below", keysId: "nav.back",
                   caption: fh._key("nav.forward") ? I18n.t("coach.f.navBack.caption").arg(fh._key("nav.forward")) : "",
                   canTry: function (w) { return !!w && !!w._navBack && w._navBack.length > 0; },
                   tryIt: function (w) { if (w && w.navStep) w.navStep(-1); } },
        eventLog: { anchors: ["view-header-title"], side: "below", keysId: "log.open" },
        // F6 walks the panes. Ctrl+Tab switches between recent notes.
        notesRegions: { anchors: ["notes-list-pane"], side: "right", keys: "F6",
                        caption: I18n.t("coach.f.notesRegions.caption") },
        cheatSheet: { anchors: ["view-header-title"], side: "below", keysId: fh._key("hotkeys.open") ? "hotkeys.open" : "hotkeys.open.alt" },
        yearRetro: { anchors: ["recap-button", "today-header", "view-header-title"], side: "below", isNew: true,
                     keysId: "retro.open" },
        devUtils: { anchors: ["topbar-search", "view-header-title"], side: "below", isNew: true,
                    keysId: "devtools.open", caption: I18n.t("coach.f.devUtils.caption") },
        errorMemory: { anchors: ["topbar-search", "view-header-title"], side: "below", isNew: true,
                       keysId: "palette.open", caption: I18n.t("coach.f.errorMemory.caption") },
        debugLog: { anchors: ["notes-list-pane", "view-header-title"], side: "right", isNew: true,
                    keys: "/hyp", caption: I18n.t("coach.f.debugLog.caption") },
        toolsHub: { anchors: ["sidebar-tools-btn", "view-header-title"], side: "right", isNew: true,
                    keysId: "palette.open", caption: I18n.t("coach.f.toolsHub.caption") },
        // Middle-click autoscroll: a gesture, not a key - text only, no "Try it".
        autoscroll: { anchors: ["view-header-title"], side: "below", isNew: true }
    })

    // Spinning the wheel through screen after screen (ScrollFeel), and the
    // middle button that would have done it: the card's trigger and the use
    // that makes it moot (CoachMarks.h, noteLongWheel).
    Connections {
        target: ScrollFeel
        function onLongWheelScroll() { AppController.noteLongWheel(AppController.currentView); }
        function onAutoscrollingChanged() {
            if (ScrollFeel.autoscrolling) AppController.noteFeatureUsed("autoscroll");
        }
    }

    readonly property string markId: String(AppController.coachMark.id || "")
    readonly property var entry: fh.catalogue[fh.markId] || null
    property Item anchorItem: null
    property int _tries: 0

    onEntryChanged: {
        fh.anchorItem = null;
        fh._tries = 0;
        if (fh.entry && !AppController.coachMark.shown) finder.restart();
        else finder.stop();
    }

    function onScreen(item) {
        const w = fh.win;
        if (!w || !item || !item.visible || !item.enabled || item.width <= 0 || item.height <= 0) return false;
        const corner = item.mapToItem(w.contentItem, 0, 0);
        if (corner.x < 0 || corner.y < 0 || corner.x + item.width > w.width + 1
            || corner.y + item.height > w.height + 1) return false;
        for (let p = item; p && p !== w.contentItem; p = p.parent) {
            if (!p.visible || p.opacity < 0.05 || p === fh.overlay) return false;
            if (p.clip && p !== item) {
                const point = item.mapToItem(p, 0, 0);
                if (point.x < -1 || point.y < -1 || point.x + item.width > p.width + 1
                    || point.y + item.height > p.height + 1) return false;
            }
        }
        return true;
    }
    // A delegate may be reused for a different task before the user clicks.
    function address(anchor) {
        for (let p = anchor; p; p = p.parent) {
            if (typeof p.openCi === "function" && p.task) {
                const t = p.task;
                const issue = t.ticket || {};
                return JSON.stringify([t.id, issue.provider, issue.project, issue.key, issue.url]);
            }
        }
        return "";
    }
    // Preserve anchor priority with one pass over visible content.
    function findAnchor(names) {
        const w = fh.win;
        if (!w || !w.contentItem) return null;
        let best = names.length;
        let selected = null;
        function walk(item) {
            if (!item || !item.visible || !item.enabled || item.opacity < 0.05 || item === fh.overlay) return;
            const priority = names.indexOf(item.objectName);
            if (priority >= 0 && priority < best && fh.onScreen(item)) {
                selected = item;
                best = priority;
            }
            const kids = item.children || [];
            for (let i = 0; i < kids.length && best > 0; i++) walk(kids[i]);
        }
        walk(w.contentItem);
        return selected;
    }

    // A view just switched builds its items a moment later: look a few times,
    // then hand the card back unread.
    Timer {
        id: finder
        interval: 250
        repeat: true
        onTriggered: {
            if (!fh.entry) { finder.stop(); return; }
            const a = fh.findAnchor(fh.entry.anchors);
            if (a) {
                fh.anchorItem = a;
                finder.stop();
            } else if (++fh._tries >= 8) {
                finder.stop();
                AppController.dropCoachMark(fh.markId);
            }
        }
    }

    CoachMarkHost {
        id: host
        markId: fh.entry ? fh.markId : "-"
        when: fh.onScreen(fh.anchorItem)
        closesWithAnchor: true
        anchorItem: fh.anchorItem
        sourceComponent: cardComp
    }

    Component {
        id: cardComp
        CoachMark {
            id: card
            // Kept as made: the offer clears while the card closes.
            property var e: fh.entry || ({})
            property string command: String(AppController.coachMark.hintCommand || "")
            property string owner: ""
            property string view: ""
            property string origin: ""
            property bool handled: false
            readonly property bool tryable: (card.command.length > 0 || !!card.e.tryIt)
                                           && (!card.e.canTry || card.e.canTry(fh.win))
            // Made only once its anchor was found (the host's `when`): stand
            // by it from the start, and keep it while the offer clears.
            Component.onCompleted: {
                card.markId = String(card.markId);
                card.e = card.e;
                card.command = card.command;
                card.anchor = fh.anchorItem;
                card.owner = AppController.activeProfileId;
                card.view = AppController.currentView;
                card.origin = fh.address(fh.anchorItem);
            }

            markId: fh.markId
            side: card.e.side || "right"
            spotlight: true
            badgeText: card.e.isNew ? (card.e.unique ? I18n.t("coach.f.newUnique") : I18n.t("coach.new"))
                                    : I18n.t("coach.f.untried")
            title: I18n.t("coach.f." + card.markId + ".title")
            body: I18n.t("coach.f." + card.markId + ".body")
            keys: card.e.keys || (card.e.keysId ? fh._key(card.e.keysId) : "")
            keysCaption: card.e.caption || ""
            secondaryText: I18n.t("coach.later")
            primaryText: card.tryable ? I18n.t("coach.f.try") : I18n.t("coach.gotIt")

            onSecondaryClicked: {
                if (card.handled || !card.visible) return;
                card.handled = true;
                AppController.snoozeCoachMark(card.markId);
                card.close();
            }
            // Closed first, so the keyboard is free for what the action opens;
            // then the action, once.
            onPrimaryClicked: {
                if (card.handled || !card.visible) return;
                card.handled = true;
                if (!card.tryable) { card.close(); return; }
                const act = card.e.tryIt;
                const canTry = card.e.canTry;
                const owner = card.owner, view = card.view, origin = card.origin;
                const command = card.command;
                const id = card.markId;
                const a = card.anchor;
                const w = fh.win;
                card.close();
                Qt.callLater(function () {
                    if (!w || owner !== AppController.activeProfileId || view !== AppController.currentView
                        || !fh.onScreen(a) || fh.address(a) !== origin || (canTry && !canTry(w))) return;
                    const now = AppController.coachMarkList().find(m => m.id === id);
                    if (!now || !now.available) return;
                    if (act) act(w, a);
                    else if (command && w.runCommand && now.hintCommand === command) w.runCommand(command);
                });
            }
        }
    }
}
