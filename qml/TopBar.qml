pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import QtQuick.Controls as QQC
import TodoCpp
import "QueryWords.js" as QueryWords

// The header of the content column (heap 2, APP-258): the section's title,
// its lenses (Tasks: Board / List / Calendar; Knowledge: Notes / Links), the
// git focus banner and focus mode, and the task search. The profile, "+ Task"
// and the right panel's toggle that the old top bar carried moved to the
// sidebar, the "New task" field and the Today screen.
Rectangle {
    id: root
    objectName: "view-header"
    color: Theme.bg

    // The current section and view, handed in by Main.
    property string section: "tasks"
    property string view: "board"
    property real viewportHeight: Window.window ? Window.window.height : 0
    readonly property bool roomy: Theme.roomyAt(root.width, root.viewportHeight)
    // The Calendar is a place of its own (dogfood 2026-10-22): its title is
    // the localised range on screen, e.g. "19–23 октября".
    readonly property bool calendar: section === "calendar"
    // Tasks and the Calendar list tasks: the query, the page's margins.
    readonly property bool _taskish: section === "tasks" || section === "calendar"
    readonly property string title: section === "today" ? I18n.t("sidebar.today")
                                  : section === "knowledge" ? I18n.t("sidebar.knowledge")
                                  : section === "settings" ? I18n.t("sidebar.settings")
                                  : section === "calendar" ? calendarNav.title
                                  : I18n.t("sidebar.tasks")
    readonly property var lenses: section === "tasks"
        ? [{ id: "board", label: I18n.t("lens.board"), keys: I18n.shortcut("view.board") },
           { id: "list", label: I18n.t("lens.list"), keys: I18n.shortcut("view.timeline") }]
        : []
    readonly property string lens: view === "timeline" ? "list"
                                 : (view === "day" || view === "week" || view === "month") ? "calendar"
                                 : view
    signal lensSelected(string id)
    // The lens's own setting, shown beside the tabs (see optionBtn).
    property var option: null
    signal optionPicked(string id)
    // The calendar's zoom (APP-264): day / week / month, keys z d / z w / z m
    // as bound now.
    signal zoomSelected(string id)
    readonly property var zooms: [
        { id: "day", label: I18n.t("calzoom.day"), keys: I18n.shortcut("cal.zoomDay") },
        { id: "week", label: I18n.t("calzoom.week"), keys: I18n.shortcut("view.week") },
        { id: "month", label: I18n.t("calzoom.month"), keys: I18n.shortcut("view.month") }
    ]
    // The task search belongs to the views that list tasks.
    // The calendar sheets draw no query row (H2/Q-Calendar): there it shows
    // only while a query holds something or is being typed (Ctrl F, type
    // to search), so a filter on the grid is never invisible.
    property bool _queryOpened: false
    onLensChanged: _queryOpened = false
    property bool searchShown: root._taskish
    // The calendar sheets have no query line and no count (DG-046). A query
    // beyond the default "не готово" still shows there: a filter is never
    // at work out of sight.
    readonly property bool _beyondDefault: root.searchText.replace(/(^|\s)is:open(?=\s|$)/gi, " ").trim().length > 0
    readonly property bool queryShown: searchShown && (lens !== "calendar" || root._beyondDefault || root._queryOpened)
    // A collapsed sidebar no longer names the active profile. Keep the
    // switcher within reach there, without repeating a visible name.
    property string profileName: ""
    property bool profileInSidebar: false
    readonly property bool profileChipShown: lens === "board" && profileName.length > 0 && !profileInSidebar
    signal profileChipClicked()
    // Quiet (Q-Board / Q-List, DG-021): the conditions are a row of plain
    // outline chips and "изменить фильтр"; the field opens on that link or
    // on "/", and folds back when the keyboard leaves it.
    property bool editing: false
    readonly property bool _boxed: Style.fills || root.editing

    // The whole query: the conditions shown as chips, then what is still
    // being typed (APP-261). Set from outside (a saved view, a link) it is
    // split again into chips and the rest.
    property string searchText: ""
    // Clauses ("status:blocked", "due:week"), space-separated; drawn as chips.
    property string _committed: ""
    property bool _sync: false
    onSearchTextChanged: if (!root._sync) root._split(root.searchText)
    // The count under the query ("14 tasks"), from Main.
    property int resultCount: -1
    property int completedCount: 0
    // A board query and a global search have different result sets. Keep
    // the local filter intact while a global search temporarily takes focus.
    readonly property bool scoped: section === "tasks" && queryShown && _boxed && Style.fills
    // The default scope is selectable without inserting a chip under the
    // pointer at focus time. Explicit clauses and OR groups remain editable.
    readonly property bool openScope: root.conditions.length === 1
        && root.conditions[0].raw.toLowerCase() === "is:open"
    readonly property bool plainScope: root.scoped && root.lens === "board"
        && (root.openScope || !root.conditions.length)
        && !QueryWords.hasLogic(searchField.text) && !root._tokens(searchField.text).some(root._isClause)
    function setOpenScope(openOnly) {
        if (!root.plainScope) return;
        root._committed = openOnly ? "is:open" : "";
        root._compose();
        Qt.callLater(root.focusEnd);
    }
    readonly property bool canDock: scoped && lens === "board" && headCol.width >= Theme.px(headCol.joined ? 1000 : 580)
                                   && !root._beyondDefault
    property int foldedTaskWidth: 0
    readonly property alias doneHost: doneSlot
    property Component savedViewBadge: null
    readonly property bool savedViewActive: root.queryShown && root._boxed && !!root.savedViewBadge
    readonly property alias countSummary: headerCount.text
    signal globalSearchRequested(string term)
    signal saveViewRequested()
    signal presetSelected(string query)
    readonly property var presets: [
        { id: "overdue", label: I18n.t("query.preset.overdue"), clause: "due:overdue" },
        { id: "priority", label: I18n.t("query.preset.priority"), clause: "priority:p0,p1" },
        { id: "branch", label: I18n.t("query.preset.branch"), clause: "has:branch" },
        { id: "blocked", label: I18n.t("query.preset.blocked"), clause: "is:blocked" }
    ]
    // Apply each quick filter to every branch of an OR expression. Keep
    // quoted strings, the user's other clauses and their text intact.
    readonly property var branches: QueryWords.branches(root.searchText)
    readonly property var selectedPresets: root.presets.filter(p =>
        root.branches.every(b => b.some(t => t.toLowerCase() === p.clause))).map(p => p.id)

    // Only the two single-valued fields offer OR within one group.
    // Always derive the checkmarks from the active query, including on a
    // saved view. Do not copy filter state into the menu.
    readonly property var columnSelection: QueryWords.statusSelection(root.searchText, "status")
    readonly property var trackerSelection: QueryWords.statusSelection(root.searchText, "remote")
    readonly property var checkedGroups: [
        root.columnSelection && root.columnSelection.values.length ? "status" : "",
        root.trackerSelection && root.trackerSelection.values.length ? "remote" : ""
    ].filter(Boolean)
    readonly property int filterCount: root.selectedPresets.length + root.checkedGroups.length

    function editStatus(field, value) {
        const updated = QueryWords.toggleStatus(root.searchText, field, value);
        if (updated === root.searchText) return;
        root.searchText = updated;
        root.presetSelected(updated);
    }
    function openStatus(field) {
        if (choice.visible) choice.close();
        choice.group = field;
        choice.open();
    }

    function changePreset(id, clearGroups = false) {
        const match = root.presets.find(p => p.id === id);
        const add = match && !root.selectedPresets.includes(id);
        const remove = root.presets.filter(p => id ? id === p.id : root.selectedPresets.includes(p.id)).map(p => p.clause);
        let query = root.branches.map(b => {
            const kept = b.filter(t => !remove.includes(t.toLowerCase()));
            if (add) kept.push(match.clause);
            return kept.join(" ");
        }).filter(Boolean).join(" OR ");
        if (clearGroups) {
            for (const field of root.checkedGroups) query = QueryWords.toggleStatus(query, field, "");
        }
        root.searchText = query;
        root.presetSelected(query);
    }
    // Parse-only, so this costs nothing per keystroke — it never touches the
    // task list, unlike the filtering itself.
    readonly property bool searchIsQuery: AppController.searchIsQuery(root.searchText)
    // Clauses that mean nothing ("stauts:x", an unknown column, "due:banana"):
    // shown on the badge, so a typo does not read as an empty board.
    readonly property var searchProblems: AppController.searchProblems(root.searchText)

    function _tokens(t) { return QueryWords.tokens(t); }
    function _isClause(tok) {
        return /^-?[a-zа-яё]+:(?!\/\/)(?:"[^"]+"|[^\s"]+)$/i.test(tok);
    }
    property var catalog: ({})
    property bool proposing: false
    property int chosen: -1
    readonly property var caret: QueryWords.context(searchField.text, searchField.selectionStart, root.catalog)
    readonly property var proposals: {
        if (!proposing || !searchField.activeFocus || searchField.inputMethodComposing) return [];
        const left = [root._committed, searchField.text.slice(0, root.caret.start)].join(" ").trim();
        const parts = root._tokens(left);
        const join = !!parts.length && !QueryWords.isOr(parts[parts.length - 1]) && !/(?:^|\s)(?:AND|И)$|\($/.test(left) && !/^is:open$/i.test(left);
        return QueryWords.offers(root.caret, root.catalog, join);
    }
    onProposalsChanged: chosen = -1
    readonly property bool offerOpen: visible && searchField.activeFocus && proposing && !searchField.inputMethodComposing
        && (proposals.length > 0 || /^-?(status|remote|статус|трекер|tag|source|priority|is|has|due):/i.test(caret.word))
    onOfferOpenChanged: {
        if (root.offerOpen) Qt.callLater(root.openOffers);
        else hints.close();
    }
    function openOffers() {
        if (root.offerOpen && !hints.visible && searchField.Window.window) hints.open();
    }
    function useOffer(index) {
        const item = root.proposals[index];
        if (!item) return;
        const t = searchField.text, c = root.caret;
        let before = t.slice(0, c.start);
        const after = t.slice(c.end).replace(/^\s+/, "");
        if (item.insert === "OR " && root._committed)
            before = root._takeExpressionPrefix() + before;
        const inserted = String(before + String(item.insert));
        root._sync = true;
        searchField.text = inserted + (after && !/\s$/.test(inserted) ? " " : "") + after;
        searchField.cursorPosition = inserted.length;
        root._sync = false;
        root._onTyped();
        root.proposing = item.more || searchField.text.length === 0;
        searchField.forceActiveFocus();
    }
    function editCondition(index) {
        const tokens = root._tokens(root._committed);
        const raw = tokens.splice(index, 1)[0];
        if (!raw) return;
        const group = /^(status|remote):[^,]+,/i.exec(raw);
        if (group && root.checkedGroups.includes(group[1].toLowerCase())) {
            root.openStatus(group[1].toLowerCase());
            return;
        }
        root.focusEnd();
        root._sync = true;
        root._committed = tokens.join(" ");
        searchField.text = (searchField.text ? searchField.text + " " : "") + raw;
        const start = searchField.text.length - raw.length + raw.indexOf(":") + 1;
        searchField.select(start, searchField.text.length);
        root._sync = false;
        root.proposing = true;
        root._compose();
    }
    function finishSearch() {
        if (hints.visible && root.chosen >= 0) { root.useOffer(root.chosen); return; }
        root.proposing = false;
        root.commitTyped();
        root.leaveRequested();
    }
    // The placeholder's shorthands as the clauses they mean, so "p1 " becomes
    // a chip like "priority:p1 " does (PERSONA-14). Search reads them too.
    readonly property var _whenWords: ({ "week": "week", "неделя": "week", "неделе": "week", "today": "today",
                                         "сегодня": "today", "tomorrow": "1d", "завтра": "1d" })
    function _canon(tok) {
        const neg = tok.charAt(0) === "-" && tok.length > 1 ? "-" : "";
        const t = neg ? tok.substring(1) : tok;
        if (/^p[0-3]$/i.test(t)) return neg + "priority:" + t.toLowerCase();
        if (t.charAt(0) === "@" && root._whenWords[t.substring(1).toLowerCase()] !== undefined)
            return neg + "scheduled:" + root._whenWords[t.substring(1).toLowerCase()];
        if (/^#(?!\d+$)\S+$/.test(t)) return neg + "tag:" + t.substring(1);
        return tok;
    }
    function _split(t) {
        const toks = root._tokens(t).map(root._canon);
        // An OR query stays as typed: its parts belong together.
        // The same condition once (A6-26): a second "p0" made a second chip.
        const alternative = QueryWords.hasLogic(t);
        const chips = alternative ? [] : toks.filter(root._isClause)
            .filter((x, i, all) => all.findIndex(y => y.toLowerCase() === x.toLowerCase()) === i);
        const rest = alternative ? root._tokens(t) : toks.filter(x => !root._isClause(x));
        root._sync = true;
        root._committed = chips.join(" ");
        searchField.text = rest.join(" ");
        root._sync = false;
    }
    // A visible Open chip scopes the entire expression. Moving it to
    // the left of an ungrouped OR silently included closed cards on the
    // right. Explicit expressions entered as text retain their precedence.
    function _takeExpressionPrefix() {
        const clauses = root._tokens(root._committed);
        const keepOpen = /^is:open$/i.test(clauses[0] || "");
        root._committed = keepOpen ? clauses.shift() : "";
        return clauses.length ? clauses.join(" ") + " " : "";
    }
    function _compose() {
        root._sync = true;
        const typed = QueryWords.completeStatuses(searchField.text, root.catalog);
        const group = /^is:open$/i.test(root._committed) && QueryWords.branches(typed).length > 1;
        root.searchText = [root._committed, group ? "(" + typed.trim() + ")" : typed].filter(x => x.length > 0).join(" ");
        root._sync = false;
    }
    // A finished "key:value " moves out of the field into a chip.
    function _onTyped() {
        if (root._sync) return;
        if (root._committed && QueryWords.hasLogic(searchField.text)) {
            const prefix = root._takeExpressionPrefix();
            if (prefix) {
                const caret = searchField.cursorPosition;
                root._sync = true;
                searchField.text = prefix + searchField.text;
                searchField.cursorPosition = caret + prefix.length;
                root._sync = false;
            }
        }
        const tokens = root._tokens(QueryWords.completeStatuses(searchField.text, root.catalog));
        const clause = tokens.length ? root._canon(tokens[tokens.length - 1]) : "";
        if (/\s$/.test(searchField.text) && root._isClause(clause) && !QueryWords.hasLogic(searchField.text)
            && !QueryWords.hasLogic(root._committed)
            && !QueryWords.awaitingStatusWord(searchField.text, root.catalog)
            && !AppController.searchProblems(clause).length) {
            root._sync = true;
            const have = root._tokens(root._committed).some(x => x.toLowerCase() === clause.toLowerCase());
            if (!have) root._committed = [root._committed, clause].filter(x => x.length > 0).join(" ");
            searchField.text = tokens.length > 1 ? tokens.slice(0, -1).join(" ") + " " : "";
            root._sync = false;
        }
        root._compose();
    }
    // What is still in the field becomes chips once the keyboard leaves it:
    // "priority:p1" without its trailing space stayed raw beside its own chip
    // after a saved view took it (PERSONA-17).
    function commitTyped() {
        if (QueryWords.hasLogic(searchField.text)) return;
        if (searchField.text.length > 0 && root._tokens(root.searchText).some(t => root._isClause(root._canon(t)))) {
            root._split(root.searchText);
            root._compose();
        }
    }
    function removeCondition(i) {
        const list = root._tokens(root._committed);
        list.splice(i, 1);
        root._committed = list.join(" ");
        root._compose();
    }
    function clearQuery() {
        root._committed = "";
        searchField.text = "";
        root._compose();
    }
    readonly property var conditions: root._tokens(root._committed).map(root._chip)
    // A clause as a chip: a word for the field, a word for the value.
    function _chip(raw) {
        const c = QueryWords.clause(raw) || { key: I18n.t("query.key.other"), value: raw };
        const bad = root.searchProblems.includes(raw.replace(/"/g, ""));
        return { key: c.key, value: c.value + (bad ? " · " + I18n.t("query.unknown") : ""), raw: raw, bad: bad };
    }
    // The "seen this before" hint under the search was clicked (APP-159).
    signal seenBeforeActivated(var hit)
    // Esc on an empty search box, or Return in it: give the keyboard back.
    signal leaveRequested()
    // Quiet folds the field back into its chips when the keyboard is handed
    // back (Esc on an empty field, Return) or the lens changes; not on a
    // plain focus loss, which its own right-click menu causes too.
    onLeaveRequested: if (searchField.text.length === 0) root.editing = false
    onViewChanged: {
        root.proposing = false;
        if (searchField.text.length === 0) root.editing = false;
    }

    function focusSearch() {
        root._queryOpened = true;
        root.editing = true;
        searchField.forceActiveFocus();
        searchField.selectAll();
    }
    function focusEnd() {
        root._queryOpened = true;
        root.editing = true;
        searchField.forceActiveFocus();
        searchField.cursorPosition = searchField.text.length;
    }
    // Type to search (APP-117): the first letter typed on the board starts a
    // fresh search with it, and the rest follow into the field. The old words
    // go through the field's own editing, so Ctrl+Z there brings them back
    // (IDIOT-TASKS-19).
    function typeAhead(text) {
        root._queryOpened = true;
        root.editing = true;
        searchField.remove(0, searchField.text.length);
        searchField.insert(0, text);
        searchField.forceActiveFocus();
        searchField.cursorPosition = searchField.text.length;
    }
    // Keep focus and IME ownership in the input. The popup is a completion
    // list, so no row steals Tab or triggers a query on hover.
    Popup {
        id: hints
        objectName: "task-query-offers"
        parent: searchField
        y: searchField.height + Theme.spSm
        margins: Theme.spSm
        padding: Theme.spXs
        focus: false
        modal: false
        closePolicy: Popup.CloseOnPressOutsideParent
        onClosed: if (root.offerOpen) root.proposing = false
        width: Theme.popupWidth(Theme.px(400), Overlay.overlay)
        height: Theme.popupHeight(Math.min(offerList.contentHeight, Theme.px(284)) + hintLine.implicitHeight
                                  + 2 * padding + Theme.spMd, Overlay.overlay)
        background: Rectangle {
            color: Theme.panel
            border.color: Theme.borderStrong
            radius: Theme.radiusMd
        }
        contentItem: ColumnLayout {
            spacing: Theme.spXs
            ListView {
                id: offerList
                objectName: "query-options"
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                currentIndex: root.chosen
                model: root.proposals
                onModelChanged: positionViewAtBeginning()
                ScrollBar.vertical: ThinScrollBar {}
                delegate: Rectangle {
                    id: offer
                    required property var modelData
                    required property int index
                    objectName: "query-offer-" + index
                    width: offerList.width
                    height: Theme.px(35)
                    radius: Theme.radiusSm
                    color: index === root.chosen ? Theme.accentSoft : pick.hovered ? Theme.surfaceCardHover : "transparent"
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.spMd
                        anchors.rightMargin: Theme.spLg
                        spacing: Theme.spMd
                        Text {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: offer.modelData.label
                            color: offer.index === root.chosen ? Theme.accentStrong : Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            elide: Text.ElideRight
                        }
                        Text {
                            Layout.maximumWidth: offer.width * 0.62
                            textFormat: Text.PlainText
                            text: offer.modelData.hint
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                            elide: Text.ElideRight
                        }
                    }
                    ClickArea {
                        id: pick
                        label: offer.modelData.label + " · " + offer.modelData.hint
                        activeFocusOnTab: false
                        showTip: false
                        onActivated: root.useOffer(offer.index)
                    }
                }
            }
            Text {
                id: hintLine
                Layout.fillWidth: true
                Layout.leftMargin: Theme.spMd
                Layout.rightMargin: Theme.spMd
                textFormat: Text.PlainText
                text: !root.proposals.length ? I18n.t("query.noMatch")
                      : root.proposals[0].correction ? I18n.t("query.correct")
                      : I18n.t("query.combine")
                wrapMode: Text.Wrap
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
        }
    }

    implicitHeight: headCol.implicitHeight + headCol.anchors.topMargin + headCol.anchors.bottomMargin

    GridLayout {
        id: headCol
        // The toolbar is sized from the available pane. Don’t move the
        // search field when the user types or opens a saved filter.
        readonly property bool joined: root.section === "tasks" && Style.fills && root.queryShown
                && !root.roomy && !immersionPill.visible && width >= Theme.px(root.profileChipShown ? 990 : 820)
        columns: joined ? 2 : 1
        columnSpacing: Theme.sp2xl
        rowSpacing: root.roomy ? Theme.spXl : Theme.spMd
        anchors.fill: parent
        anchors.leftMargin: root._taskish ? Theme.pagePadX : Theme.sp2xl
        anchors.rightMargin: root._taskish ? Theme.pagePadX : Theme.sp2xl
        anchors.topMargin: root._taskish ? (root.roomy ? Theme.pagePadTop : Theme.sp2xl) : Theme.spLg
        anchors.bottomMargin: root.roomy || root.calendar ? Theme.spLg : root.scoped && root.viewportHeight >= Theme.px(770) ? Theme.sp2xl : Theme.spSm
    // The git "working on" line (a-11, N/X-Oth-Knowledge): over the view,
    // full width, a hairline under it. Any watched checkout can be selected,
    // even without a task or on a detached HEAD; dismiss holds until the
    // next branchChanged.
    GitWorkingLine {
        id: gitBanner
        Layout.columnSpan: headCol.columns
        Layout.fillWidth: true
        visible: AppController.focusedRepo.length > 0
              && !AppController.focusedBannerDismissed
              && Theme.gitWorkingLine
        repo: AppController.focusedRepo
        sha: AppController.focusedRepoState.headSha || ""
        stale: !!AppController.focusedRepoState.error
        taskId: AppController.focusedTaskId
        branch: AppController.focusedBranch
        pr: AppController.focusedRepoState ? (AppController.focusedRepoState.pr || null) : null
        onOpenTask: AppController.openFocusedTask()
        onDismiss: AppController.dismissGitBanner()
        // The first branch switch that found its task (coach mark), under
        // the line that shows it.
        CoachMarkHost {
            markId: "branchLink"
            when: gitBanner.visible && String(AppController.coachMark.taskId || "") === AppController.focusedTaskId
            sourceComponent: BranchLinkCoachmark {
                anchor: gitBanner
                hint: AppController.coachMark
            }
        }
    }
    GridLayout {
        id: headRow
        // Keep navigation and the lens controls usable side by side
        // with another app. Base the breakpoint on the actual pane.
        readonly property bool compact: headCol.width < Theme.px(root.calendar ? 820 : 590)
        readonly property bool tight: headCol.width < Theme.px(440)
        Layout.fillWidth: true
        Layout.minimumWidth: headCol.joined ? implicitWidth : 0
        columns: 7
        columnSpacing: compact ? Theme.spSm : (Style.fills ? Theme.spXl : Theme.px(28))
        rowSpacing: Theme.spSm

        Text {
            objectName: "view-header-title"
            Layout.row: 0
            Layout.column: 0
            Layout.fillWidth: headRow.compact
            Layout.minimumWidth: headRow.compact ? 0 : (root.calendar ? Theme.px(124) : implicitWidth)
            fontSizeMode: root.calendar && !headRow.tight ? Text.HorizontalFit : Text.FixedSize
            wrapMode: root.calendar && headRow.tight ? Text.Wrap : Text.NoWrap
            minimumPixelSize: Theme.fsSm
            elide: root.calendar ? Text.ElideMiddle : Text.ElideRight
            Layout.alignment: Style.fills ? Qt.AlignVCenter : Qt.AlignBaseline
            textFormat: Text.PlainText
            text: root.calendar && headRow.tight ? root.title.replace(" – ", "\n– ") : root.title
            color: Theme.text
            font.family: Theme.fontDisplay
            font.pixelSize: root.calendar && headRow.tight ? Theme.fsSm : Theme.fsScreenTitle
            font.weight: Theme.fwScreenTitle
            Accessible.role: Accessible.Heading
            Accessible.name: root.title
        }
        // The Calendar's ‹ Сегодня › right after its range (sheet "Календарь").
        CalendarNav {
            id: calendarNav
            Layout.row: 0
            Layout.column: 1
            visible: root.calendar
            Layout.alignment: Qt.AlignVCenter
            zoom: root.view
            compact: headRow.compact
        }
        LensTabs {
            id: lensTabs
            Layout.row: 0
            Layout.column: 1
            objectName: "view-header-lenses"
            Layout.alignment: Style.fills ? Qt.AlignVCenter : Qt.AlignBaseline
            visible: root.lenses.length > 0
            showSymbols: headCol.width >= Theme.px(1000) && Style.fills
            model: root.lenses
            current: root.lens
            onSelected: (id) => root.lensSelected(id)
        }
        // The lens's own setting beside the tabs (H2-List): "Group: by date"
        // on the list, the sort on the board. { label, value, current,
        // items: [{ id, label }] } from Main; a pick comes back as optionPicked.
        Rectangle {
            id: optionBtn
            Layout.row: headRow.compact ? 1 : 0
            Layout.columnSpan: headRow.compact && !immersionPill.visible && !headerCount.visible ? 2 : 1
            Layout.column: headRow.compact ? 0 : 2
            objectName: "view-header-option"
            // Quiet draws it as a chip in the conditions row (DG-021).
            visible: !!root.option && root.section === "tasks" && Style.fills
            Layout.alignment: Qt.AlignVCenter
            implicitHeight: Theme.chipH
            readonly property bool iconOnly: !!root.option && root.scoped && !headRow.compact
                && (headCol.joined || headCol.width < Theme.px(880)) && (root.option.current === "manual"
                    || root.option.current === "tickets" || headCol.width < Theme.px(1000))
            implicitWidth: iconOnly ? Theme.chipH : optionRow.implicitWidth + 2 * Theme.spLg
            radius: Theme.radiusMd
            color: optionArea.hovered || optionMenu.visible ? Theme.surfaceCardHover : iconOnly ? "transparent" : Theme.chipBg
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            border.width: 1
            border.color: iconOnly && !Theme.highContrast ? "transparent" : Theme.chipBorder
            Icon {
                anchors.centerIn: parent
                visible: optionBtn.iconOnly
                name: "order"
                color: optionArea.hovered || optionMenu.visible ? Theme.text : Theme.textMuted
                size: Theme.fsLg
            }
            Row {
                id: optionRow
                visible: !optionBtn.iconOnly
                anchors.centerIn: parent
                spacing: Theme.spXs
                Text {
                    textFormat: Text.PlainText
                    visible: !headRow.tight && !headCol.joined
                    text: root.option ? root.option.label + ":" : ""
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                Text {
                    objectName: "view-header-option-value"
                    textFormat: Text.PlainText
                    text: root.option ? root.option.value : ""
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: headCol.joined
                    name: "chevron-down"
                    size: Theme.fsSm
                    color: Theme.textMuted
                }
            }
            ClickArea {
                id: optionArea
                label: root.option ? root.option.label + " " + root.option.value : ""
                showTip: headRow.tight || headCol.joined || optionBtn.iconOnly
                onActivated: optionMenu.popup(optionBtn, 0, optionBtn.height + Theme.spXs)
            }
            AppMenu {
                id: optionMenu
                objectName: "view-header-option-menu"
                Instantiator {
                    model: root.option ? root.option.items : []
                    delegate: AppMenuItem {
                        required property var modelData
                        objectName: "view-header-option-" + modelData.id
                        text: modelData.label
                        checkable: true
                        checked: modelData.ticked !== undefined ? modelData.ticked : !!root.option && root.option.current === modelData.id
                        onTriggered: root.optionPicked(modelData.id)
                    }
                    onObjectAdded: (index, object) => optionMenu.insertItem(index, object)
                    onObjectRemoved: (index, object) => optionMenu.removeItem(object)
                }
            }
        }
        Item {
            visible: !headRow.compact
            Layout.row: 0
            Layout.column: 3
            Layout.fillWidth: true
        }

        // The Calendar's zoom (sheet "Календарь"): День / Неделя / Месяц as
        // tabs at the right; the selected one filled. Each tab's key (z d /
        // z w / z m as bound now) shows only under the pointer or with the
        // keyboard on the tab (owner's call, dogfood 2026-10-22).
        Row {
            objectName: "view-header-zoom"
            Layout.row: headRow.compact ? 1 : 0
            Layout.columnSpan: headRow.compact && !immersionPill.visible && !headerCount.visible ? 2 : 1
            Layout.column: headRow.compact ? 0 : 4
            visible: root.calendar
            Layout.alignment: Qt.AlignVCenter
            spacing: Theme.spXs
            Accessible.role: Accessible.PageTabList
            Repeater {
                model: root.zooms
                delegate: Rectangle {
                    id: seg
                    required property var modelData
                    readonly property bool on: root.view === seg.modelData.id
                    readonly property bool inlineKey: !headRow.compact && modelData.keys.length > 0 && zoomKey.implicitWidth <= Theme.px(36)
                    readonly property bool keyShown: inlineKey && (segCA.hovered || segCA.keyboardFocused)
                    objectName: "zoom-" + seg.modelData.id
                    width: zoomCaption.implicitWidth + 2 * Theme.spMd
                           + (inlineKey ? zoomKey.implicitWidth + segRow.spacing : 0)
                    height: Theme.px(28)
                    radius: Theme.radiusMd
                    color: seg.on ? Theme.segmentSelected : (segCA.hovered ? Theme.panel2 : "transparent")
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    Row {
                        id: segRow
                        anchors.centerIn: parent
                        spacing: Theme.spXs
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            textFormat: Text.PlainText
                            id: zoomCaption
                            text: seg.modelData.label
                            color: seg.on ? Theme.segmentSelectedText : Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            font.weight: seg.on ? Theme.fwHeading : Theme.fwBody
                        }
                        KeyHint {
                            id: zoomKey
                            objectName: "zoom-" + seg.modelData.id + "-key"
                            anchors.verticalCenter: parent.verticalCenter
                            always: true
                            visible: seg.keyShown
                            keys: seg.modelData.keys
                        }
                    }
                    ClickArea {
                        id: segCA
                        label: seg.modelData.label + (seg.modelData.keys.length > 0 ? ", " + seg.modelData.keys : "")
                        showTip: !seg.inlineKey
                        role: Accessible.PageTab
                        checkable: true
                        checked: seg.on
                        onActivated: root.zoomSelected(seg.modelData.id)
                    }
                }
            }
        }

        // Keep the held notifications reachable after the end toast expires.
        Rectangle {
            id: immersionPill
            Layout.row: headRow.compact ? 1 : 0
            Layout.column: headRow.compact ? 1 : 5
            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
            objectName: "topbar-immersion"
            readonly property bool waiting: !AppController.immersion && AppController.immersionHeldCount > 0
            visible: AppController.immersion || waiting
            Layout.preferredHeight: 24
            Layout.preferredWidth: immersionRow.implicitWidth + 2 * Theme.spLg
            radius: Theme.radiusMd
            color: immersionMA.hovered ? Theme.panel3 : Theme.accentSoft
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            border.color: Theme.accent
            border.width: 1
            property double _nowMs: Date.now()
            Timer {
                interval: 1000
                repeat: true
                running: immersionPill.visible && AppController.immersion && AppController.appActive
                         && (!root.Window.window || (root.Window.window.visible && root.Window.window.visibility !== Window.Minimized))
                triggeredOnStart: true
                onTriggered: immersionPill._nowMs = Date.now()
            }
            function _elapsed() {
                const start = AppController.immersionStartedAt;
                if (!start || !start.getTime) return "0:00";
                return I18n.fmtElapsed((immersionPill._nowMs - start.getTime()) / 1000);
            }
            RowLayout {
                id: immersionRow
                anchors.centerIn: parent
                spacing: Theme.spSm
                Rectangle { visible: !immersionPill.waiting; implicitWidth: 6; implicitHeight: 6; radius: 3; color: Theme.accentStrong }
                Icon { visible: immersionPill.waiting; name: "bell"; color: Theme.accentStrong }
                Text {
                    textFormat: Text.PlainText
                    visible: !headRow.tight
                    text: immersionPill.waiting ? I18n.t("immersion.heldHeader") : I18n.t("immersion.on")
                    color: Theme.accentStrong
                    font.pixelSize: Theme.fsXs
                    font.weight: Theme.fwTitle
                }
                Text {
                    objectName: "topbar-immersion-time"
                    textFormat: Text.PlainText
                    text: immersionPill.waiting ? String(AppController.immersionHeldCount) : immersionPill._elapsed()
                    color: Theme.accentStrong
                    font.family: Theme.fontUi
                    font.features: Theme.tabularNums
                    font.pixelSize: Theme.fsXs
                }
            }
            ClickArea {
                id: immersionMA
                objectName: "topbar-immersion-exit"
                label: immersionPill.waiting ? I18n.t("immersion.openHeld").arg(AppController.immersionHeldCount)
                                            : I18n.t("immersion.exit")
                onActivated: {
                    if (immersionPill.waiting) AppController.releaseImmersionHeld();
                    else AppController.stopImmersion();
                }
            }
        }

        // "14 tasks" under the query.
        Text {
            id: headerCount
            objectName: "view-header-count"
            Layout.row: headRow.compact ? 1 : 0
            Layout.column: headRow.compact ? 1 : 6
            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
            visible: root.queryShown && Style.counters && root.resultCount >= 0 && !headRow.tight
                && !doneSlot.visible
                && (!headCol.joined || headCol.width >= Theme.px(1020))
                && (!headRow.compact || (!immersionPill.visible && (optionBtn.visible || root.calendar)))
            textFormat: Text.PlainText
            text: root.completedCount > 0 && root.completedCount <= root.resultCount
                ? I18n.t("query.n.openDone").arg(root.resultCount - root.completedCount).arg(root.completedCount)
                : I18n.count(Math.max(0, root.resultCount), "query.n.tasks")
            color: Theme.textDim
            font.family: Theme.fontUi
            font.features: Theme.tabularNums
            font.pixelSize: Theme.fsSm
        }
    }

        // The query (APP-261): conditions as chips (× drops one), then the
        // field in the same language as quick capture; "Save as view".
        Rectangle {
            id: queryRow
            objectName: "view-header-query"
            readonly property bool tight: width < Theme.px(430)
            readonly property bool fullSave: width >= Theme.px(830) && root.roomy && !headCol.joined
            visible: root.queryShown && root._boxed
            Layout.fillWidth: !headCol.joined
            Layout.preferredWidth: headCol.joined ? Math.min(Theme.px(700), Math.floor(headCol.width * 0.58)) : -1
            // Explicit preferences must fit beside the actual header,
            // not a guessed percentage of the total width.
            Layout.maximumWidth: headCol.joined ? Math.max(0, headCol.width - headRow.implicitWidth - headCol.columnSpacing) : Number.POSITIVE_INFINITY
            implicitHeight: Math.max(Theme.chipH + 2 * Theme.spXs, queryFlow.implicitHeight + 2 * Theme.spSm)
            Layout.minimumWidth: 0
            radius: Theme.radiusMd
            color: "transparent"
            Rectangle {
                height: parent.height
                width: queryRow.tight || !root.scoped ? parent.width
                     : Math.max(0, queryTools.leftPadding + queryFlow.x + queryFlow.width)
                radius: Theme.radiusMd
                color: Style.chipFill ? Theme.surfaceCard : "transparent"
                border.color: searchField.activeFocus ? Theme.focusRing : Theme.borderStrong
                border.width: searchField.activeFocus || !Style.fills || Theme.highContrast ? 1 : 0
            }
            RowLayout {
                id: queryTools
                readonly property int leftPadding: Theme.spLg * 2
                anchors.fill: parent
                anchors.leftMargin: Theme.spLg; anchors.rightMargin: root.scoped ? 0 : Theme.spLg
                spacing: root.scoped ? Theme.spXl : Theme.spMd
                // The sheets' funnel (DG-003); lights up while the text
                // holds a clause.
                Icon {
                    objectName: "view-header-query-icon"
                    visible: !queryRow.tight && !root.scoped
                    name: "search"
                    color: Theme.textDim
                    size: Theme.px(14)
                    Layout.alignment: Qt.AlignVCenter
                }
                Rectangle {
                    id: scopeTarget
                    objectName: "task-search-scope"
                    visible: root.scoped
                    implicitHeight: Theme.chipH
                    implicitWidth: scopeRow.implicitWidth + Theme.spXs * 2
                    color: scopeCA.hovered || scopeMenu.visible ? Theme.surfaceCardHover : "transparent"
                    radius: Theme.radiusSm
                    Row {
                        id: scopeRow
                        anchors.centerIn: parent
                        spacing: Theme.spSm
                        Icon {
                            name: "search"
                            anchors.verticalCenter: parent.verticalCenter
                            size: Theme.fsLg
                            color: Theme.textMuted
                        }
                        Text {
                            id: scopeLabel
                            visible: queryRow.width >= Theme.px(600)
                            anchors.verticalCenter: parent.verticalCenter
                            readonly property string sectionName: I18n.t(root.lens === "board" ? "query.scope.board" : "query.scope.list")
                            text: root.plainScope && root.openScope && (searchField.activeFocus || searchField.text.trim())
                                  ? I18n.t("query.openTasks") : sectionName
                            width: Math.max(sectionWidth.advanceWidth, openWidth.advanceWidth)
                            TextMetrics { id: sectionWidth; font: scopeLabel.font; text: scopeLabel.sectionName }
                            TextMetrics { id: openWidth; font: scopeLabel.font; text: I18n.t("query.openTasks") }
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            color: Theme.textMuted
                        }
                        Icon {
                            name: "chevron-down"
                            anchors.verticalCenter: parent.verticalCenter
                            size: Theme.fsXs
                            color: Theme.textDim
                        }
                    }
                    ClickArea {
                        id: scopeCA
                        label: I18n.t("query.scope.change").arg(scopeLabel.text)
                        onActivated: scopeMenu.popup(scopeTarget, 0, scopeTarget.height + Theme.spSm)
                    }
                    AppMenu {
                        id: scopeMenu
                        objectName: "task-search-scope-menu"
                        AppMenuItem {
                            objectName: "task-search-local"
                            text: root.plainScope ? I18n.t("query.scope.allBoard") : scopeLabel.sectionName
                            marked: root.plainScope && !root.openScope
                            glyph: root.plainScope ? "" : root.lens === "board" ? "columns" : "list"
                            onTriggered: root.plainScope ? root.setOpenScope(false) : Qt.callLater(root.focusSearch)
                        }
                        AppMenuItem {
                            objectName: "task-search-open"
                            visible: root.plainScope
                            text: I18n.t("query.scope.openBoard")
                            marked: root.openScope
                            onTriggered: root.setOpenScope(true)
                        }
                        AppMenuItem {
                            objectName: "task-search-everywhere"
                            text: I18n.t("sidebar.findEverywhere")
                            glyph: "search"
                            shortcutId: "palette.open"
                            onTriggered: {
                                const term = searchField.text.trim();
                                Qt.callLater(() => root.globalSearchRequested(term));
                            }
                        }
                    }
                }
                Flow {
                    id: queryFlow
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignVCenter
                    spacing: Theme.spSm
                    // The chips as one group, so the field's width follows
                    // their width and not its own place in the flow (which
                    // fed back into itself and wrapped the field).
                    Flow {
                    id: chipsRow
                    spacing: Theme.spSm
                    width: Math.min(queryFlow.width, Array.from(visibleChildren)
                        .reduce((n, chip) => n + (n > 0 ? spacing : 0) + chip.implicitWidth, 0))
                    Repeater {
                        model: root.conditions
                        delegate: PropertyChip {
                            id: qc
                            required property var modelData
                            required property int index
                            objectName: "query-chip-" + qc.index
                            width: Math.min(implicitWidth, chipsRow.width)
                            small: true
                            removable: true
                            readonly property bool openFilter: qc.modelData.raw.toLowerCase() === "is:open"
                            visible: !openFilter || !root.plainScope
                            key: openFilter ? "" : qc.modelData.key
                            value: openFilter ? I18n.t("query.openTasks") : qc.modelData.value
                            valueColor: qc.modelData.bad ? Theme.warning : Theme.text
                            onClicked: root.editCondition(qc.index)
                            onRemoved: root.removeCondition(qc.index)
                        }
                    }
                    // The board's profile (H2-Board): the scope, not a clause
                    // of the query; a click opens the profile switcher.
                    PropertyChip {
                        objectName: "query-chip-profile"
                        width: Math.min(implicitWidth, chipsRow.width)
                        visible: root.profileChipShown
                        small: true
                        key: ""
                        hint: I18n.t("query.key.profile") + " · " + root.profileName
                        value: root.profileName
                        onClicked: root.profileChipClicked()
                    }
                    }
                    Item {
                        readonly property real remaining: queryFlow.width - (chipsRow.width > 0 ? chipsRow.width + queryFlow.spacing : 0)
                        width: remaining < Theme.px(144) ? queryFlow.width : remaining
                        height: Theme.chipHSmall
                        // A plain holder: the row draws the box. As a
                        // transparent Rectangle it filled black on Windows.
                        Item {
                            id: searchBox
                            anchors.fill: parent
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.spLg; anchors.rightMargin: Theme.spSm
                spacing: Theme.spXs
                // The row's funnel says the field is a query (one icon, not
                // a second one here: DG-003).
                TextField {
                    id: searchField
                    ContextMenu.menu: TextEditMenu { editor: searchField }
                    objectName: "topbar-search"
                    onActiveFocusChanged: {
                        if (activeFocus) {
                            root.catalog = AppController.taskFilterValues();
                            root.proposing = true;
                            return;
                        }
                        root.proposing = false;
                        if (root.searchText.length === 0) root._queryOpened = false;
                        else root.commitTyped();
                    }
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    clip: true
                    placeholderText: I18n.t(root.scoped && width > Theme.px(164) ? "query.titleOrKey" : "query.placeholder")
                    // Keep the start of inactive expressions visible. Let
                    // the native caret scroll freely while the user types.
                    autoScroll: activeFocus
                    readonly property bool summarize: !activeFocus && text.length > 0
                            && (contentWidth > width - leftPadding - rightPadding + 1 || QueryWords.hasLogic(text))
                    color: summarize ? "transparent" : Theme.text
                    Text {
                        objectName: "query-preview"
                        anchors.fill: parent
                        leftPadding: searchField.leftPadding
                        rightPadding: searchField.rightPadding
                        visible: searchField.summarize
                        font: searchField.font
                        color: Theme.text
                        verticalAlignment: Text.AlignVCenter
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        text: searchField.summarize ? QueryWords.label(searchField.text, []) : ""
                        Accessible.ignored: true
                    }
                    QQC.ToolTip.visible: searchField.summarize && searchField.hovered
                    QQC.ToolTip.delay: 500
                    QQC.ToolTip.text: searchField.text
                    placeholderTextColor: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    background: Item {}
                    selectByMouse: true
                    // Esc clears what was typed, and a second Esc (or Return)
                    // hands the keyboard back to the view, so the board cursor
                    // can walk what the search left. It used to do neither.
                    onTextChanged: root._onTyped()
                    onTextEdited: root.proposing = true
                    TapHandler {
                        onTapped: {
                            root.proposing = true;
                            root.openOffers();
                        }
                    }
                    Keys.onPressed: (event) => {
                        // Enter, Escape, Tab, arrows and Backspace belong to
                        // the input method until its text is committed.
                        if (searchField.inputMethodComposing) {
                            event.accepted = false;
                            return;
                        }
                        if (event.key === Qt.Key_Down && seenPopup.visible && !hints.visible && !root.offerOpen) {
                            seenHint.focusHit();
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Escape) {
                            if (hints.visible || seenPopup.visible) root.proposing = false;
                            else if (searchField.text.length > 0) {
                                searchField.clear();
                                root.proposing = false;
                            } else root.leaveRequested();
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            if (!event.isAutoRepeat) root.finishSearch();
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Space && (event.modifiers & Qt.ControlModifier)) {
                            root.proposing = true;
                            root.openOffers();
                            event.accepted = true;
                            return;
                        }
                        if (hints.visible && root.proposals.length > 0) {
                            const n = root.proposals.length;
                            if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                                root.chosen = event.key === Qt.Key_Down ? (root.chosen + 1) % n : root.chosen <= 0 ? n - 1 : root.chosen - 1;
                                event.accepted = true;
                                return;
                            }
                            if (event.key === Qt.Key_Tab && !event.modifiers
                                    && (root.chosen >= 0 || root.caret.word.length > 0)) {
                                root.useOffer(Math.max(0, root.chosen));
                                event.accepted = true;
                                return;
                            }
                        }
                        // Ctrl S saves what the field filters as a view, the key
                        // the command line shows for it (A6-25).
                        if (event.key === Qt.Key_S && (event.modifiers & Qt.ControlModifier)) {
                            root.commitTyped();
                            root.saveViewRequested();
                            event.accepted = true;
                            return;
                        }
                        // An empty Backspace takes the last clause back.
                        // Preserve the default open filter until clicked.
                        if (event.key === Qt.Key_Backspace && searchField.text.length === 0 && root.conditions.length > 0) {
                            for (let i = root.conditions.length - 1; i >= 0; i--) {
                                if (root.conditions[i].raw.toLowerCase() === "is:open") continue;
                                root.removeCondition(i);
                                break;
                            }
                            event.accepted = true;
                        }
                    }
                }
                Item {
                    objectName: "task-search-clear"
                    visible: searchField.text.length > 0
                    implicitWidth: Theme.chipHSmall
                    implicitHeight: Theme.chipHSmall
                    Icon {
                        anchors.centerIn: parent
                        name: "close"
                        size: Theme.fsSm
                        color: clearText.hovered ? Theme.text : Theme.textMuted
                    }
                    ClickArea {
                        id: clearText
                        label: I18n.t("query.clearText")
                        onActivated: {
                            searchField.clear();
                            searchField.forceActiveFocus();
                            root.proposing = false;
                        }
                    }
                }
                // Signal only problems that the user can fix.
                Rectangle {
                    objectName: "search-query-badge"
                    readonly property bool bad: root.searchProblems.length > 0
                    visible: bad
                    radius: Theme.radiusSm
                    color: bad ? Theme.withAlpha(Theme.warning, 0.14) : Theme.accentSoft
                    border.color: bad ? Theme.warning : Theme.accent
                    border.width: 1
                    implicitWidth: qLbl.implicitWidth + 2 * Theme.spSm
                    implicitHeight: Math.max(Theme.chipHSmall, qLbl.implicitHeight + 2 * Theme.sp2xs)
                    Text {
                        id: qLbl
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: "?" + root.searchProblems.length
                        color: parent.bad ? Theme.warning : Theme.accentStrong
                        font.family: Theme.fontMono; font.pixelSize: Theme.fsXs
                    }
                    QQC.ToolTip.visible: bad && (qBadgeHover.hovered || (searchField.activeFocus && !hints.visible))
                    QQC.ToolTip.text: I18n.t("topbar.searchUnknown").arg(root.searchProblems.join("  "))
                    HoverHandler { id: qBadgeHover }
                }
            }
            // An error pasted into search that this workspace has met
            // before (APP-159): a line under the box, over the view.
            QQC.Popup {
                PopupArrival { popup: seenPopup; dialog: false }
                id: seenPopup
                y: searchBox.height + Theme.spXs
                x: 0
                margins: Theme.spSm
                width: Theme.popupWidth(Math.max(searchBox.width, 320), QQC.Overlay.overlay)
                padding: Theme.spSm
                focus: false
                closePolicy: QQC.Popup.CloseOnPressOutsideParent
                readonly property bool wanted: seenHint.shown && searchField.text.length > 0 && root.visible && root.queryShown
                    && !root.offerOpen && !hints.visible
                    && (seenHint.interacting || (searchField.activeFocus && root.proposing))
                // Focus leaves the field before it arrives on the hit. Wait
                // until both notifications have run before hiding its popup.
                onWantedChanged: Qt.callLater(seenPopup.sync)
                function sync() {
                    if (seenPopup.wanted && !seenPopup.visible) seenPopup.open();
                    else if (!seenPopup.wanted && seenPopup.visible) seenPopup.close();
                }
                background: PopupSurface {}
                contentItem: SeenBeforeHint {
                    id: seenHint
                    text: searchField.text
                    Keys.onEscapePressed: {
                        searchField.forceActiveFocus(Qt.BacktabFocusReason);
                        root.proposing = false;
                    }
                    Keys.onUpPressed: searchField.forceActiveFocus(Qt.BacktabFocusReason)
                    onActivated: (hit) => {
                        searchField.clear();
                        root.seenBeforeActivated(hit);
                    }
                }
            }
        }
                    }
                }
                PillButton {
                    id: filters
                    objectName: "view-header-presets"
                    visible: root.lens !== "calendar" && Workspace.tasksShowPresets
                    Layout.leftMargin: root.scoped && !queryRow.tight ? Theme.spLg : 0
                    small: true
                    selected: root.filterCount > 0 || choice.visible
                    readonly property string fullLabel: I18n.t("query.filters") + (root.filterCount ? " · " + root.filterCount : "")
                    text: queryRow.tight ? "" : fullLabel
                    actionHint: queryRow.tight ? fullLabel : ""
                    Layout.preferredWidth: queryRow.tight ? Theme.chipHSmall : implicitWidth
                    Layout.preferredHeight: queryRow.tight ? Theme.chipHSmall : implicitHeight
                    Icon {
                        anchors.centerIn: parent
                        visible: queryRow.tight
                        name: "filter"
                        color: filters.selected ? Theme.accentStrong : Theme.textMuted
                    }
                    onClicked: choice.visible ? choice.close() : choice.open()
                    ChoicePopup {
                        id: choice
                        objectName: "query-preset"
                        property string group: ""
                        property var baseChoices: []
                        property var columns: []
                        property var remote: []
                        readonly property bool server: choice.group === "remote"
                        readonly property var selection: choice.server ? root.trackerSelection : root.columnSelection
                        choices: !choice.group ? choice.baseChoices : choice.server ? choice.remote : choice.columns
                        selectedIds: !choice.group ? root.selectedPresets.concat(root.checkedGroups)
                            : choice.selection ? choice.selection.values.map(v => v.toLowerCase()) : []
                        pageTitle: choice.group ? I18n.t("query.oneOf").arg(I18n.t(choice.server
                                                      ? "query.trackerTitle" : "query.columnTitle")) : ""
                        resultText: root.resultCount >= 0 ? I18n.count(root.resultCount, "query.n.tasks") : ""
                        resetLabel: I18n.t("query.resetFilters")
                        x: filters.width - width
                        onAboutToShow: {
                            // Refresh once per opening, never on a keystroke.
                            root.catalog = AppController.taskFilterValues();
                            const nested = [];
                            choice.columns = AppController.statuses.map(c => ({
                                id: String(c.id).toLowerCase(), value: String(c.id), label: c.name || c.id
                            }));
                            const seen = new Set();
                            choice.remote = (root.catalog.remote || []).filter(name => {
                                const id = name.toLowerCase();
                                if (seen.has(id)) return false;
                                seen.add(id);
                                return true;
                            }).map(name => ({ id: name.toLowerCase(), label: name, value: name }));
                            if (root.columnSelection)
                                nested.push({id: "status", label: I18n.t("query.columnTitle"), nested: true});
                            if (root.trackerSelection && choice.remote.length)
                                nested.push({id: "remote", label: I18n.t("query.trackerTitle"), nested: true});
                            if (!root.columnSelection || !root.trackerSelection)
                                nested.push({id: "edit", label: I18n.t("query.editExpression"), nested: true});
                            choice.baseChoices = root.presets.concat(nested);
                        }
                        onClosed: choice.group = ""
                        onBackRequested: choice.group = ""
                        onPicked: id => {
                            if (choice.group) {
                                const row = choice.choices.find(c => c.id === id);
                                if (row) root.editStatus(choice.group, row.value);
                            } else if (id === "status" || id === "remote") {
                                choice.group = id;
                            } else if (id === "edit") {
                                choice.close();
                                root.focusEnd();
                            } else root.changePreset(id);
                        }
                        onResetRequested: {
                            if (choice.group) root.editStatus(choice.group, "");
                            else root.changePreset("", true);
                        }
                    }
                }
                Item {
                    // Host the real folded column, including its keyboard
                    // action and drop area, so status changes take one path.
                    id: doneSlot
                    readonly property string summary: root.countSummary
                    objectName: "task-completed-slot"
                    visible: root.canDock && root.foldedTaskWidth > 0
                    implicitWidth: Math.max(root.foldedTaskWidth, Theme.px(140))
                    implicitHeight: Theme.chipH + Theme.spSm
                }
                Loader {
                    objectName: "saved-view-dock"
                    active: root.savedViewActive && root.visible
                    visible: active
                    sourceComponent: root.savedViewBadge
                    Layout.maximumWidth: Math.max(Theme.px(72), Math.min(Theme.px(172), queryRow.width * 0.23))
                    Layout.minimumWidth: 0
                }
                Item {
                    objectName: "query-save-view"
                    visible: !root.savedViewActive
                    implicitWidth: queryRow.fullSave ? saveLabel.implicitWidth : Theme.chipHSmall
                    implicitHeight: Theme.chipHSmall
                    Icon {
                        anchors.centerIn: parent
                        visible: !queryRow.fullSave
                        name: "bookmark"
                        color: saveCA.hovered ? Theme.text : Theme.textMuted
                    }
                    Text {
                        id: saveLabel
                        anchors.centerIn: parent
                        visible: queryRow.fullSave
                        textFormat: Text.PlainText
                        text: I18n.t("query.saveView")
                        color: saveCA.hovered ? Theme.text : Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                    }
                    ClickArea {
                        id: saveCA
                        label: saveLabel.text
                        shortcutId: "savedview.save"
                        onActivated: root.saveViewRequested()
                    }
                }
            }
        }
        // Quiet (Q-Board / Q-List, DG-021): no box — the conditions as
        // outline chips with their values only, the lens's own option as one
        // more chip, and "изменить фильтр" to open the field.
        Flow {
            id: quietRow
            objectName: "view-header-query-quiet"
            visible: root.queryShown && !root._boxed
            Layout.fillWidth: true
            Layout.topMargin: Theme.spXs
            spacing: Theme.spMd
            Repeater {
                model: root.conditions
                delegate: PropertyChip {
                    id: qq
                    required property var modelData
                    required property int index
                    objectName: "query-quiet-chip-" + qq.index
                width: Math.min(implicitWidth, quietRow.width)
                    value: qq.modelData.value
                    valueColor: qq.modelData.bad ? Theme.warning : Theme.textMuted
                    onClicked: root.editCondition(qq.index)
                    removable: false
                }
            }
            PropertyChip {
                objectName: "query-quiet-profile"
                width: Math.min(implicitWidth, quietRow.width)
                visible: root.profileChipShown
                value: root.profileName
                valueColor: Theme.textMuted
                onClicked: root.profileChipClicked()
            }
            PropertyChip {
                id: quietOption
                objectName: "query-quiet-option"
                width: Math.min(implicitWidth, quietRow.width)
                visible: !!root.option
                value: root.option ? String(root.option.value).toLowerCase() : ""
                valueColor: Theme.textMuted
                onClicked: optionMenu.popup(quietOption, 0, quietOption.height + Theme.spXs)
            }
            Text {
                objectName: "query-quiet-edit"
                height: Theme.chipH
                verticalAlignment: Text.AlignVCenter
                leftPadding: Theme.spXs
                textFormat: Text.PlainText
                text: I18n.t("query.editFilter")
                color: editCA.hovered ? Theme.textMuted : Theme.textDim
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                ClickArea { id: editCA; label: parent.text; shortcutId: "search.focus"; onActivated: root.focusEnd() }
            }
        }
    }
}
