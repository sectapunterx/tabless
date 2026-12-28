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
    // The Calendar is a place of its own (dogfood 2026-10-22): its title is
    // the range on screen, "Октябрь, 19–23", as the sheet writes it.
    readonly property bool calendar: section === "calendar"
    // Tasks and the Calendar list tasks: the query, the page's margins.
    readonly property bool _taskish: section === "tasks" || section === "calendar"
    readonly property string title: section === "today" ? I18n.t("sidebar.today")
                                  : section === "knowledge" ? I18n.t("sidebar.knowledge")
                                  : section === "settings" ? I18n.t("sidebar.settings")
                                  : section === "calendar" ? calendarNav.title
                                  : I18n.t("sidebar.tasks")
    readonly property var lenses: section === "tasks"
        ? [{ id: "board", label: I18n.t("lens.board"), keys: "g b" },
           { id: "list", label: I18n.t("lens.list"), keys: "g l" }]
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
    readonly property var zooms: AppController.shortcuts.length >= 0
        ? [{ id: "day", label: I18n.t("calzoom.day"), keys: AppController.shortcutText("cal.zoomDay") },
           { id: "week", label: I18n.t("calzoom.week"), keys: AppController.shortcutText("view.week") },
           { id: "month", label: I18n.t("calzoom.month"), keys: AppController.shortcutText("view.month") }]
        : []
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
    // The board is one profile's: the sheet names it as a chip (DG-020).
    property string profileName: ""
    readonly property bool profileChipShown: lens === "board" && profileName.length > 0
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
    signal saveViewRequested()
    signal presetSelected(string query)
    // Folded from deleted FilterBar.qml: the 3 active saved-view controls.
    property string savedViewName: ""
    property bool savedViewModified: false
    signal updateViewRequested()
    signal saveAsNewRequested()
    signal leaveViewRequested()
    readonly property var presets: [
        { id: "overdue", label: I18n.t("query.preset.overdue"), clause: "due:overdue" },
        { id: "priority", label: I18n.t("query.preset.priority"), clause: "priority:p0,p1" },
        { id: "branch", label: I18n.t("query.preset.branch"), clause: "has:branch" },
        { id: "blocked", label: I18n.t("query.preset.blocked"), clause: "is:blocked" }
    ]
    // Apply each quick filter to every branch of an OR expression. Keep
    // quoted strings, the user's other clauses and their text intact.
    readonly property var branches: {
        const parts = [[]];
        const words = root.searchText.match(/(?:[^\s"]+|"[^"]*"?)+/g) || [];
        for (const word of words) {
            if (word === "OR") parts.push([]);
            else parts[parts.length - 1].push(word);
        }
        return parts;
    }
    readonly property var selectedPresets: root.presets.filter(p =>
        root.branches.every(b => b.some(t => t.toLowerCase() === p.clause))).map(p => p.id)

    function changePreset(id) {
        const match = root.presets.find(p => p.id === id);
        const add = match && !root.selectedPresets.includes(id);
        const remove = root.presets.filter(p => id ? id === p.id : root.selectedPresets.includes(p.id)).map(p => p.clause);
        const query = root.branches.map(b => {
            const kept = b.filter(t => !remove.includes(t.toLowerCase()));
            if (add) kept.push(match.clause);
            return kept.join(" ");
        }).filter(Boolean).join(" OR ");
        root.searchText = query;
        root.presetSelected(query);
    }
    // Parse-only, so this costs nothing per keystroke — it never touches the
    // task list, unlike the filtering itself.
    readonly property bool searchIsQuery: AppController.searchIsQuery(root.searchText)
    // Clauses that mean nothing ("stauts:x", an unknown column, "due:banana"):
    // shown on the badge, so a typo does not read as an empty board.
    readonly property var searchProblems: AppController.searchProblems(root.searchText)

    function _tokens(t) { return String(t || "").match(/(?:[^\s"]+:)?\"[^\"]*\"|\S+/g) || []; }
    function _isClause(tok) {
        if (!tok || tok.indexOf("//") >= 0) return false;
        return /^-?[A-Za-z\u0400-\u04FF]+:(?:"[^"]+"|\S+)$/.test(tok);
    }
    // Autocomplete candidates for the current word at the end of searchField.
    readonly property var _acItems: {
        if (!searchField.activeFocus || root._sync) return [];
        const txt = searchField.text;
        const m = /(?:^|\s)(-?)([A-Za-z\u0400-\u04FF]*):?([^\s"]*)$/.exec(txt);
        if (!m) return [];
        const raw = txt.split(/\s+/).pop() || "";
        if (raw.length === 0 || raw.indexOf("//") >= 0) return [];
        const neg = raw.charAt(0) === "-" ? "-" : "";
        const body = neg ? raw.substring(1) : raw;
        const colon = body.indexOf(":");
        if (colon < 0) {
            const bl = body.toLowerCase();
            if (bl.length === 0) return [];
            return AppController.searchFields()
                .filter(f => f.toLowerCase().indexOf(bl) === 0)
                .slice(0, 8)
                .map(f => ({ insert: neg + f + ":", label: neg + f + ":", keepOpen: true }));
        }
        const fld = body.substring(0, colon).toLowerCase();
        const val = body.substring(colon + 1).toLowerCase();
        let cands = [];
        if (fld === "status" || fld === "статус") {
            const sts = AppController.statuses || [];
            cands = sts.map(s => {
                const nm = String(s.name || s.id);
                return nm.indexOf(" ") >= 0 ? "\"" + nm + "\"" : String(s.id);
            });
        } else if (fld === "priority" || fld === "приоритет") {
            cands = ["P0", "P1", "P2", "P3", "none", "<=P1", "<=P2", ">=P2"];
        } else if (fld === "is") {
            cands = ["open", "done", "blocked", "overdue", "archived", "recurring", "undated", "unscheduled", "someday", "new", "tracker", "local", "pr", "conflict"];
        } else if (fld === "has") {
            cands = ["notes", "draft", "checklist", "links", "tags", "priority", "estimate", "due", "branch", "attachments", "pr"];
        } else if (fld === "due" || fld === "deadline" || fld === "scheduled" || fld === "created" || fld === "updated" || fld === "срок") {
            cands = ["today", "tomorrow", "week", "overdue", "none", "<7d", ">-7d", "<1m"];
        } else if (fld === "sprint") {
            cands = ["current", "none"];
        } else if (fld === "source") {
            cands = ["local", "jira", "gitlab", "github", "linear", "gitea", "forgejo", "sentry"];
        } else if (fld === "assignee" || fld === "author" || fld === "исполнитель" || fld === "автор") {
            cands = ["me", "none"];
            const peopleModel = AppController.people;
            if (peopleModel && typeof peopleModel.rowCount === "function") {
                const n = peopleModel.rowCount();
                for (let pi = 0; pi < n && pi < 12; pi++) {
                    const idx = peopleModel.index(pi, 0);
                    const nm = String(peopleModel.data(idx, Qt.DisplayRole) || "").trim();
                    if (nm.length > 0 && cands.indexOf(nm) < 0) cands.push(nm.indexOf(" ") >= 0 ? "\"" + nm + "\"" : nm);
                }
            }
        } else if (fld === "tag" || fld === "тег") {
            const labels = AppController.localTagCatalog();
            cands = labels.map(l => typeof l === "string" ? l : String(l.id || "")).filter(x => x.length > 0);
        }
        return cands
            .filter(c => c.toLowerCase().indexOf(val) >= 0)
            .slice(0, 10)
            .map(c => ({ insert: neg + fld + ":" + c, label: c, keepOpen: false }));
    }
    function _applyAc(item) {
        if (!item) return;
        const txt = searchField.text;
        const idx = Math.max(txt.lastIndexOf(" "), -1);
        const prefix = idx >= 0 ? txt.substring(0, idx + 1) : "";
        searchField.text = prefix + item.insert + (item.keepOpen ? "" : " ");
        searchField.cursorPosition = searchField.text.length;
        searchField.forceActiveFocus();
        if (!item.keepOpen) root._onTyped();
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
        // An OR / paren query stays as typed: its parts belong together.
        const complex = toks.some(x => x === "OR" || x === "|" || x.indexOf("(") >= 0 || x.indexOf(")") >= 0);
        const chips = complex ? [] : toks.filter(root._isClause)
            .filter((x, i, all) => all.findIndex(y => y.toLowerCase() === x.toLowerCase()) === i);
        const rest = complex ? toks : toks.filter(x => !root._isClause(x));
        root._sync = true;
        root._committed = chips.join(" ");
        searchField.text = rest.join(" ");
        root._sync = false;
    }
    function _compose() {
        root._sync = true;
        root.searchText = [root._committed, searchField.text].filter(x => x.length > 0).join(" ");
        root._sync = false;
    }
    // A finished "key:value " (including quoted values like status:"code review" )
    // moves out of the field into a chip.
    function _onTyped() {
        if (root._sync) return;
        const m = /^(.*?)(-?[A-Za-z\u0400-\u04FF]+:"[^"]+"|\S+)\s$/.exec(searchField.text);
        const clause = m ? root._canon(m[2]) : "";
        if (m && root._isClause(clause) && searchField.text.indexOf(" OR ") < 0
                && searchField.text.indexOf("(") < 0) {
            root._sync = true;
            const have = root._tokens(root._committed).some(x => x.toLowerCase() === clause.toLowerCase());
            if (!have) root._committed = [root._committed, clause].filter(x => x.length > 0).join(" ");
            searchField.text = m[1].trim();
            root._sync = false;
        }
        root._compose();
    }
    function replaceCondition(i, newClause) {
        const list = root._tokens(root._committed);
        if (i < 0 || i >= list.length) return;
        const cleaned = String(newClause || "").trim();
        if (cleaned.length === 0) list.splice(i, 1);
        else list[i] = cleaned;
        root._committed = list.join(" ");
        root._compose();
    }
    function addCondition(clause) {
        const c = root._canon(String(clause || "").trim());
        if (!c.length) return;
        const list = root._tokens(root._committed);
        if (!list.some(x => x.toLowerCase() === c.toLowerCase())) {
            list.push(c);
            root._committed = list.join(" ");
            root._compose();
        }
    }
    // What is still in the field becomes chips once the keyboard leaves it:
    // "priority:p1" without its trailing space stayed raw beside its own chip
    // after a saved view took it (PERSONA-17).
    function commitTyped() {
        if (searchField.text.length > 0 && root._tokens(searchField.text).some(t => root._isClause(root._canon(t)))) {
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
        const bad = root.searchProblems.indexOf(raw) >= 0;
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
    onViewChanged: if (searchField.text.length === 0) root.editing = false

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
    implicitHeight: headCol.implicitHeight + headCol.anchors.topMargin + headCol.anchors.bottomMargin

    ColumnLayout {
        id: headCol
        anchors.fill: parent
        anchors.leftMargin: root._taskish ? Theme.pagePadX : Theme.sp2xl
        anchors.rightMargin: root._taskish ? Theme.pagePadX : Theme.sp2xl
        anchors.topMargin: root._taskish ? Theme.pagePadTop : Theme.spLg
        anchors.bottomMargin: root._taskish ? Theme.px(14) : Theme.spLg
        spacing: Style.fills ? Theme.px(14) : Theme.spMd
    // The git "working on" line (a-11, N/X-Oth-Knowledge): over the view,
    // full width, a hairline under it. Appears when GitWatcher finds a
    // checkout matching a registered task prefix; dismiss holds until the
    // next branchChanged.
    GitWorkingLine {
        id: gitBanner
        Layout.fillWidth: true
        visible: AppController.focusedTaskId.length > 0
              && !AppController.focusedBannerDismissed
              && Theme.gitWorkingLine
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
    RowLayout {
        id: headRow
        Layout.fillWidth: true
        // Q-Board: 28px from the title to the tabs (R3-032).
        spacing: Style.fills ? Theme.spXl : Theme.px(28)

        Text {
            objectName: "view-header-title"
            Layout.alignment: Style.fills ? Qt.AlignVCenter : Qt.AlignBaseline
            textFormat: Text.PlainText
            text: root.title
            color: Theme.text
            font.family: Theme.fontDisplay
            font.pixelSize: Theme.fsScreenTitle
            font.weight: Theme.fwScreenTitle
            Accessible.role: Accessible.Heading
            Accessible.name: root.title
        }
        // The Calendar's ‹ Сегодня › right after its range (sheet "Календарь").
        CalendarNav {
            id: calendarNav
            visible: root.calendar
            Layout.alignment: Qt.AlignVCenter
            zoom: root.view
        }
        LensTabs {
            id: lensTabs
            objectName: "view-header-lenses"
            Layout.alignment: Style.fills ? Qt.AlignVCenter : Qt.AlignBaseline
            visible: root.lenses.length > 0
            model: root.lenses
            current: root.lens
            onSelected: (id) => root.lensSelected(id)
        }
        // The lens's own setting beside the tabs (H2-List): "Group: by date"
        // on the list, the sort on the board. { label, value, current,
        // items: [{ id, label }] } from Main; a pick comes back as optionPicked.
        Rectangle {
            id: optionBtn
            objectName: "view-header-option"
            // Quiet draws it as a chip in the conditions row (DG-021).
            visible: !!root.option && root.section === "tasks" && Style.fills
            Layout.alignment: Qt.AlignVCenter
            implicitHeight: Theme.chipH
            implicitWidth: optionRow.implicitWidth + 2 * Theme.spLg
            radius: Theme.radiusMd
            color: optionArea.hovered || optionMenu.visible ? Theme.surfaceCardHover : Theme.chipBg
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            border.width: 1
            border.color: Theme.chipBorder
            Row {
                id: optionRow
                anchors.centerIn: parent
                spacing: Theme.spXs
                Text {
                    textFormat: Text.PlainText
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
            }
            ClickArea {
                id: optionArea
                label: root.option ? root.option.label + " " + root.option.value : ""
                showTip: false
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
                        checked: !!root.option && root.option.current === modelData.id
                        onTriggered: root.optionPicked(modelData.id)
                    }
                    onObjectAdded: (index, object) => optionMenu.insertItem(index, object)
                    onObjectRemoved: (index, object) => optionMenu.removeItem(object)
                }
            }
        }
        Item { Layout.fillWidth: true }

        // The Calendar's zoom (sheet "Календарь"): День / Неделя / Месяц as
        // tabs at the right; the selected one filled. Each tab's key (z d /
        // z w / z m as bound now) shows only under the pointer or with the
        // keyboard on the tab (owner's call, dogfood 2026-10-22).
        Row {
            objectName: "view-header-zoom"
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
                    readonly property bool keyShown: seg.modelData.keys.length > 0 && (segCA.hovered || segCA.keyboardFocused)
                    objectName: "zoom-" + seg.modelData.id
                    width: segRow.implicitWidth + 2 * Theme.spMd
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
                            text: seg.modelData.label
                            color: seg.on ? Theme.segmentSelectedText : Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            font.weight: seg.on ? Theme.fwHeading : Theme.fwBody
                        }
                        KeyHint {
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
                        // The key is on the tab itself under the pointer.
                        showTip: false
                        role: Accessible.PageTab
                        checkable: true
                        checked: seg.on
                        onActivated: root.zoomSelected(seg.modelData.id)
                    }
                }
            }
        }

        // Focus mode is on (APP-160): how long, quietly; a click leaves it.
        Rectangle {
            id: immersionPill
            objectName: "topbar-immersion"
            visible: AppController.immersion
            Layout.preferredHeight: 24
            Layout.preferredWidth: immersionRow.implicitWidth + 2 * Theme.spLg
            radius: Theme.radiusMd
            color: immersionMA.hovered ? Theme.panel3 : Theme.accentSoft
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            border.color: Theme.accent
            border.width: 1
            property int _tick: 0
            Timer {
                interval: 1000
                repeat: true
                running: AppController.immersion && AppController.appActive
                onTriggered: immersionPill._tick++
            }
            function _elapsed() {
                immersionPill._tick;
                const start = AppController.immersionStartedAt;
                if (!start || !start.getTime) return "0:00";
                const s = Math.max(0, Math.floor((Date.now() - start.getTime()) / 1000));
                const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60;
                const p2 = (n) => (n < 10 ? "0" : "") + n;
                return h > 0 ? h + ":" + p2(m) + ":" + p2(sec) : m + ":" + p2(sec);
            }
            RowLayout {
                id: immersionRow
                anchors.centerIn: parent
                spacing: Theme.spSm
                Rectangle { implicitWidth: 6; implicitHeight: 6; radius: 3; color: Theme.accentStrong }
                Text {
                    textFormat: Text.PlainText
                    text: I18n.t("immersion.on")
                    color: Theme.accentStrong
                    font.pixelSize: Theme.fsXs
                    font.weight: Theme.fwTitle
                }
                Text {
                    objectName: "topbar-immersion-time"
                    textFormat: Text.PlainText
                    text: immersionPill._elapsed()
                    color: Theme.accentStrong
                    font.family: Theme.fontUi
                    font.features: Theme.tabularNums
                    font.pixelSize: Theme.fsXs
                }
            }
            ClickArea {
                id: immersionMA
                objectName: "topbar-immersion-exit"
                label: I18n.t("immersion.exit")
                onActivated: AppController.stopImmersion()
            }
        }

        // "14 tasks" under the query.
        Text {
            objectName: "view-header-count"
            visible: root.queryShown && Style.counters && root.resultCount >= 0
            textFormat: Text.PlainText
            text: I18n.count(Math.max(0, root.resultCount), "query.n.tasks")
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
            visible: root.queryShown && root._boxed
            Layout.fillWidth: true
            implicitHeight: Math.max(Theme.chipH + 2 * Theme.spSm, queryFlow.implicitHeight + 2 * Theme.spSm)
            radius: Theme.radiusLg
            color: Style.chipFill ? Theme.panel : "transparent"
            border.color: searchField.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.border
            border.width: 1
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.spLg; anchors.rightMargin: Theme.spLg
                spacing: Theme.spMd
                // The sheets' funnel (DG-003); lights up while the text
                // holds a clause.
                Icon {
                    objectName: "view-header-query-icon"
                    name: "search"
                    color: Theme.textDim
                    size: Theme.px(14)
                    Layout.alignment: Qt.AlignVCenter
                }
                Flow {
                    id: queryFlow
                    Layout.fillWidth: true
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
                            key: qc.modelData.key
                            value: qc.modelData.value
                            valueColor: qc.modelData.bad ? Theme.warning : Theme.text
                            onRemoved: root.removeCondition(qc.index)
                            onClicked: chipEditor.openFor(qc.index, qc.modelData.raw, qc)
                        }
                    }
                    // The board's profile (H2-Board): the scope, not a clause
                    // of the query; a click opens the profile switcher.
                    PropertyChip {
                        objectName: "query-chip-profile"
                        width: Math.min(implicitWidth, chipsRow.width)
                        visible: root.profileChipShown
                        small: true
                        key: I18n.t("query.key.profile")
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
                        if (activeFocus) return;
                        if (root.searchText.length === 0) root._queryOpened = false;
                        else root.commitTyped();
                    }
                    Layout.fillWidth: true
                    placeholderText: I18n.t("query.placeholder")
                    color: Theme.text
                    placeholderTextColor: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    background: Item {}
                    selectByMouse: true
                    // Esc clears what was typed, and a second Esc (or Return)
                    // hands the keyboard back to the view, so the board cursor
                    // can walk what the search left. It used to do neither.
                    onTextChanged: root._onTyped()
                    Keys.onEscapePressed: (event) => {
                        if (searchField.text.length > 0) searchField.clear();
                        else root.leaveRequested();
                        event.accepted = true;
                    }
                    // Backspace on an empty field takes the last condition back,
                    // but not the default "status not done": mashed, it took
                    // every chip and done tasks flooded in (IDIOT-TASKS-10).
                    // Its × still removes it.
                    Keys.onPressed: (event) => {
                        // Ctrl S saves what the field filters as a view, the key
                        // the command line shows for it (A6-25).
                        if (event.key === Qt.Key_S && (event.modifiers & Qt.ControlModifier)) {
                            root.commitTyped();
                            root.saveViewRequested();
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Backspace && searchField.text.length === 0 && root.conditions.length > 0) {
                            for (let i = root.conditions.length - 1; i >= 0; i--) {
                                if (root.conditions[i].raw.toLowerCase() === "is:open") continue;
                                root.removeCondition(i);
                                break;
                            }
                            event.accepted = true;
                        }
                    }
                    Keys.onReturnPressed: { root.commitTyped(); root.leaveRequested(); }
                    Keys.onEnterPressed: { root.commitTyped(); root.leaveRequested(); }
                    // The syntax is only discoverable if something says it out
                    // loud; the field itself is the only place the user looks.
                    QQC.ToolTip.visible: searchField.activeFocus && searchField.text.length === 0
                    QQC.ToolTip.delay: 600
                    QQC.ToolTip.text: I18n.t("topbar.searchQueryHint").arg(AppController.searchFields().join(": · ") + ":")
                                                        .arg(AppController.shortcutText("palette.open"))
                }
                // Clause count is not worth showing; that it *is* a query is.
                Rectangle {
                    objectName: "search-query-badge"
                    readonly property bool bad: root.searchProblems.length > 0
                    visible: bad
                    radius: Theme.radiusSm
                    color: bad ? Theme.withAlpha(Theme.warning, 0.14) : Theme.accentSoft
                    border.color: bad ? Theme.warning : Theme.accent
                    border.width: 1
                    implicitWidth: qLbl.implicitWidth + 10; implicitHeight: 16
                    Text {
                        id: qLbl
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: parent.bad ? "?" + root.searchProblems.length : I18n.t("topbar.searchQueryBadge")
                        color: parent.bad ? Theme.warning : Theme.accentStrong
                        font.family: Theme.fontMono; font.pixelSize: Theme.fsXs
                    }
                    QQC.ToolTip.visible: bad && (qBadgeHover.hovered || searchField.activeFocus)
                    QQC.ToolTip.text: I18n.t("topbar.searchUnknown").arg(root.searchProblems.join("  "))
                    HoverHandler { id: qBadgeHover }
                }
            }
            // Inline autocomplete dropdown for field names & values.
            QQC.Popup {
                id: acPopup
                objectName: "query-autocomplete"
                y: searchBox.height + Theme.spXs
                x: 0
                width: Math.min(Theme.px(320), Math.max(searchBox.width, Theme.px(200)))
                padding: Theme.spXs
                focus: false
                closePolicy: QQC.Popup.NoAutoClose
                visible: searchField.activeFocus && root._acItems.length > 0 && !seenHint.shown
                background: PopupSurface {}
                contentItem: Column {
                    spacing: Theme.inset
                    Repeater {
                        model: root._acItems
                        delegate: Rectangle {
                            id: acRow
                            required property var modelData
                            width: acPopup.availableWidth
                            height: Theme.px(24)
                            radius: Theme.radiusSm
                            color: acMa.containsMouse ? Theme.panel3 : "transparent"
                            Text {
                                anchors.left: parent.left; anchors.leftMargin: Theme.spSm
                                anchors.right: parent.right; anchors.rightMargin: Theme.spSm
                                anchors.verticalCenter: parent.verticalCenter
                                textFormat: Text.PlainText
                                text: acRow.modelData.label
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: Theme.fsXs
                                elide: Text.ElideRight
                            }
                            MouseArea {
                                id: acMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root._applyAc(acRow.modelData)
                            }
                        }
                    }
                }
            }
            // Click a chip to edit value or toggle negation.
            QQC.Popup {
                id: chipEditor
                objectName: "query-chip-editor"
                property int targetIdx: -1
                property bool neg: false
                property string field: ""
                padding: Theme.spMd
                width: Theme.px(260)
                closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutside
                background: PopupSurface {}
                function openFor(idx, raw, anchorItem) {
                    if (!anchorItem) return;
                    const s = String(raw || "");
                    chipEditor.targetIdx = idx;
                    chipEditor.neg = s.length > 1 && s.charAt(0) === "-";
                    const body = chipEditor.neg ? s.substring(1) : s;
                    const at = body.indexOf(":");
                    chipEditor.field = at > 0 ? body.substring(0, at) : "";
                    chipValField.text = at > 0 ? body.substring(at + 1).replace(/^"|"$/g, "") : body;
                    const pt = anchorItem.mapToItem(searchBox, 0, anchorItem.height + 4);
                    chipEditor.x = Math.max(0, pt.x);
                    chipEditor.y = pt.y;
                    chipEditor.open();
                    chipValField.forceActiveFocus();
                    chipValField.selectAll();
                }
                function apply() {
                    const v = chipValField.text.trim();
                    const fv = v.indexOf(" ") >= 0 && v.charAt(0) !== "\"" ? "\"" + v + "\"" : v;
                    const out = v.length === 0 ? "" : ((chipEditor.neg ? "-" : "") + (chipEditor.field ? chipEditor.field + ":" : "") + fv);
                    root.replaceCondition(chipEditor.targetIdx, out);
                    chipEditor.close();
                }
                contentItem: ColumnLayout {
                    spacing: Theme.spSm
                    Text {
                        textFormat: Text.PlainText
                        text: chipEditor.field ? chipEditor.field + ":" : I18n.t("query.key.other")
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.fsXs
                    }
                    TextField {
                        id: chipValField
                        Layout.fillWidth: true
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.fsSm
                        color: Theme.text
                        Keys.onReturnPressed: chipEditor.apply()
                        Keys.onEnterPressed: chipEditor.apply()
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        PillButton {
                            small: true
                            selected: chipEditor.neg
                            text: I18n.t("query.builder.negate")
                            onClicked: chipEditor.neg = !chipEditor.neg
                        }
                        Item { Layout.fillWidth: true }
                        PillButton {
                            small: true
                            primary: true
                            text: I18n.t("query.builder.apply")
                            onClicked: chipEditor.apply()
                        }
                    }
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
                closePolicy: QQC.Popup.NoAutoClose
                visible: seenHint.shown && searchField.text.length > 0
                background: PopupSurface {}
                contentItem: SeenBeforeHint {
                    id: seenHint
                    text: searchField.text
                    onActivated: (hit) => {
                        searchField.clear();
                        root.seenBeforeActivated(hit);
                    }
                }
            }
        }
                    }
                }
                // Clear All button when any condition or search text is present.
                PillButton {
                    objectName: "query-clear-all"
                    visible: root.conditions.length > 0 || searchField.text.length > 0
                    small: true
                    text: "×"
                    QQC.ToolTip.visible: hovered
                    QQC.ToolTip.text: I18n.t("query.clearAll")
                    onClicked: root.clearQuery()
                }
                // Interactive Filter Builder (+ Filter).
                PillButton {
                    id: builderBtn
                    objectName: "query-builder-btn"
                    visible: root.lens !== "calendar"
                    small: true
                    selected: builderPopup.visible
                    text: I18n.t("query.addFilter")
                    onClicked: builderPopup.visible ? builderPopup.close() : builderPopup.openAt(builderBtn)
                    QQC.Popup {
                        id: builderPopup
                        objectName: "query-builder-popup"
                        property string selField: "status"
                        property bool neg: false
                        width: Theme.px(280)
                        padding: Theme.spMd
                        closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutside
                        background: PopupSurface {}
                        function openAt(btn) {
                            x = btn.width - width;
                            y = btn.height + 4;
                            bVal.text = "";
                            neg = false;
                            open();
                            bVal.forceActiveFocus();
                        }
                        function apply() {
                            const v = bVal.text.trim();
                            if (!v.length) return;
                            const fv = v.indexOf(" ") >= 0 && v.charAt(0) !== "\"" ? "\"" + v + "\"" : v;
                            root.addCondition((builderPopup.neg ? "-" : "") + builderPopup.selField + ":" + fv);
                            builderPopup.close();
                        }
                        contentItem: ColumnLayout {
                            spacing: Theme.spSm
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("query.builder.title")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                font.weight: Theme.fwHeading
                            }
                            Flow {
                                Layout.fillWidth: true
                                spacing: Theme.spXs
                                Repeater {
                                    model: ["status", "priority", "due", "is", "has", "tag", "assignee", "branch", "source"]
                                    delegate: PillButton {
                                        id: bf
                                        required property string modelData
                                        small: true
                                        selected: builderPopup.selField === bf.modelData
                                        text: bf.modelData
                                        onClicked: builderPopup.selField = bf.modelData
                                    }
                                }
                            }
                            TextField {
                                id: bVal
                                objectName: "query-builder-value"
                                Layout.fillWidth: true
                                placeholderText: builderPopup.selField + ":…"
                                font.family: Theme.fontMono
                                font.pixelSize: Theme.fsSm
                                color: Theme.text
                                Keys.onReturnPressed: builderPopup.apply()
                                Keys.onEnterPressed: builderPopup.apply()
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                PillButton {
                                    small: true
                                    selected: builderPopup.neg
                                    text: I18n.t("query.builder.negate")
                                    onClicked: builderPopup.neg = !builderPopup.neg
                                }
                                Item { Layout.fillWidth: true }
                                PillButton {
                                    small: true
                                    primary: true
                                    text: I18n.t("query.builder.apply")
                                    onClicked: builderPopup.apply()
                                }
                            }
                        }
                    }
                }
                PillButton {
                    id: filters
                    objectName: "view-header-presets"
                    visible: root.lens !== "calendar" && Workspace.tasksShowPresets
                    small: true
                    selected: root.selectedPresets.length > 0 || choice.visible
                    text: I18n.t("query.filters") + (root.selectedPresets.length ? " · " + root.selectedPresets.length : "")
                    onClicked: choice.visible ? choice.close() : choice.open()
                    ChoicePopup {
                        id: choice
                        objectName: "query-preset"
                        choices: root.presets
                        selectedIds: root.selectedPresets
                        resetLabel: I18n.t("query.resetFilters")
                        x: filters.width - width
                        onPicked: (id) => root.changePreset(id)
                        onResetRequested: root.changePreset("")
                    }
                }
                // Folded saved-view controls (from deleted FilterBar.qml).
                PropertyChip {
                    objectName: "saved-view-chip"
                    visible: root.savedViewName.length > 0
                    small: true
                    removable: true
                    key: "★"
                    value: root.savedViewModified ? I18n.t("filter.viewModified").arg(root.savedViewName) : root.savedViewName
                    valueColor: root.savedViewModified ? Theme.warning : Theme.accentStrong
                    onRemoved: root.leaveViewRequested()
                    onClicked: root.leaveViewRequested()
                }
                PillButton {
                    objectName: "update-view"
                    visible: root.savedViewName.length > 0 && root.savedViewModified
                    small: true
                    text: I18n.t("filter.updateView")
                    onClicked: root.updateViewRequested()
                }
                PillButton {
                    objectName: "save-as-new-view"
                    visible: root.savedViewName.length > 0 && root.savedViewModified
                    small: true
                    text: I18n.t("filter.saveAsNew")
                    onClicked: root.saveAsNewRequested()
                }
                Text {
                    objectName: "query-save-view"
                    visible: queryRow.width >= Theme.px(610)
                    textFormat: Text.PlainText
                    text: I18n.t("query.saveView")
                    color: saveCA.hovered ? Theme.text : Theme.textMuted
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    Layout.alignment: Qt.AlignVCenter
                    ClickArea { id: saveCA; label: parent.text; onActivated: root.saveViewRequested() }
                }
                Item {
                    visible: queryRow.width < Theme.px(610)
                    implicitWidth: Theme.chipHSmall
                    implicitHeight: Theme.chipHSmall
                    Icon { anchors.centerIn: parent; name: "bookmark"; color: saveCompact.hovered ? Theme.text : Theme.textMuted }
                    ClickArea { id: saveCompact; label: I18n.t("query.saveView"); onActivated: root.saveViewRequested() }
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
                    value: qq.modelData.value
                    valueColor: qq.modelData.bad ? Theme.warning : Theme.textMuted
                    onClicked: root.focusEnd()
                    removable: false
                }
            }
            PropertyChip {
                objectName: "query-quiet-profile"
                visible: root.profileChipShown
                value: root.profileName
                valueColor: Theme.textMuted
                onClicked: root.profileChipClicked()
            }
            PropertyChip {
                id: quietOption
                objectName: "query-quiet-option"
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
