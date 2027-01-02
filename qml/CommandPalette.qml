// The command line (APP-267, sheets Q-Command / H2-Command): Ctrl+K, Ctrl+P,
// ":" — search, filter and act in one line. What is typed is read in the
// language quick capture speaks ("заблок p0 до пт оформ"): a finished
// condition becomes a chip, the rest searches. Results come in groups —
// the tasks found, what to do with them, what to do with this filter, the
// task the cursor was on, the commands, and notes, docs and people — each
// action with its key. ">" (or ":") leaves only the commands.
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "PaletteMatch.js" as Match
import "TaskDates.js" as TaskDates
import "QueryWords.js" as QueryWords
import "SettingsIndex.js" as SettingsIdx

Popup {
    PopupArrival { popup: root }
    id: root
    objectName: "command-line"
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    padding: 0
    // H2-Command: a 700 px line at y 100 with the syntax card 20 px beside
    // it; Q-Command: 620 px, centred, at y 130, no card (DG-082, DG-083).
    readonly property bool _quiet: !Style.fills
    readonly property bool _cardShown: root.syntaxShown && !root._quiet
    readonly property int _lineW: root._quiet ? Theme.px(620) : Theme.px(700)
    readonly property int _cardW: Theme.px(348)
    readonly property real _windowHeight: (Overlay.overlay && Overlay.overlay.height > 1)
        ? Overlay.overlay.height : (root.parent && root.parent.height) || 800
    readonly property real _gutter: Math.min(Theme.sp3xl, Math.round(root._windowHeight / 30))
    readonly property real _windowWidth: (Overlay.overlay && Overlay.overlay.width > 1)
        ? Overlay.overlay.width : (root.parent && root.parent.width) || 960
    readonly property real _avail: Math.max(1, root._windowWidth - 2 * root._gutter)
    readonly property bool _cardFits: root._cardShown && root._avail >= Theme.px(600) + root._cardW
    width: Math.min(root._avail, root._lineW + (root._cardFits ? root._cardW : 0))
    x: Math.max(0, Math.round((root._windowWidth - root.width) / 2))
    // Popup.y is the final position after Qt fits the popup into its window.
    // Compute the requested inset independently so a resize cannot feed back.
    readonly property real _topInset: Math.min(Theme.px(root._quiet ? 130 : 90),
        Math.max(root._gutter, (root._windowHeight - Theme.px(540)) / 3))
    y: root._topInset
    readonly property real _resultsHeight: Math.min(root._listMax, root._matches.length === 0 ? Theme.px(120)
        : Math.max(Theme.px(36), resultsView.contentHeight) + resultsView.topMargin + resultsView.bottomMargin)
    height: Math.min(root._heightLimit, Math.max(inputRow.implicitHeight + root._resultsHeight + footer.implicitHeight,
        root._cardFits ? Math.min(Theme.px(510), Math.max(Theme.px(306), side.contentHeight)) : 0))
    readonly property real _heightLimit: Math.max(1, root._windowHeight - root._topInset - root._gutter)
    readonly property real _listMax: Math.max(1, Math.min(Theme.px(464),
                root._heightLimit - inputRow.implicitHeight - footer.implicitHeight))

    Overlay.modal: ModalScrim {}

    signal openTask(string taskId)
    signal scheduleRequested(var ids, string field)
    signal openMemoryHit(var hit)
    // The host settles unsaved work before opening another profile.
    property var profileRoute: null
    signal openPerson(string personId)
    signal openMeeting(string eventId)
    // A note hit carries the line its section starts on, so opening it lands
    // the reader where the words were rather than at the top of the note.
    signal openDocument(string profileId, string kind, string id, int line, var hit)
    // Words met only in notes' bodies: the notes list, filtered by them (A4-8).
    signal searchNotes(string text)

    // A command the palette cannot run itself (it needs a popup Main owns):
    // Main.runCommand(id) handles it. Ids are the shortcut catalog's
    // ("view.board", "task.new", "theme.toggle"…) plus "settings:<section>"
    // and a palette-only one ("event.new").
    signal commandRequested(string id)
    signal settingRequested(var entry)
    // This filter in Tasks: on the board, as a list, or saved as a view
    // (mode "board" | "list" | "save").
    signal queryRequested(string query, string mode, bool includeArchived)
    // "Nothing found · create «…»": the task input with the words in it.
    signal createRequested(string text)
    signal resumeDraft(var draft)
    // "Перенести в профиль…" for the task(s) the line opened on (A5-14).
    signal moveToProfileRequested(var ids)

    // function () → the ids of the task(s) the cursor or selection was on
    // when the line opened (Main's _keyTaskIds): the "For the selected task"
    // group acts on them.
    property var contextProvider: null
    property var _context: []
    property bool _allDone: false
    property bool _hasArchived: false

    property var _settingIndex: null
    property var _entries: []           // cached full list
    property var _rows: []              // what the list shows: headers and entries
    property var _matches: []           // the entries of _rows, in order — what ↑↓ walk
    property int _selectedIdx: 0
    property int _previewRev: 0
    // Page through the index rather than through the ranked command list.
    // Preview rows stay short even for large diagnostic logs.
    property int textOffset: 0
    property int textTotal: 0
    readonly property int textPageSize: 5
    // Only the active profile's in-progress captures. Don't put draft
    // contents in the search index, recents, or another profile's results.
    property var _drafts: []
    function _snapshotDrafts() {
        const owner = AppController.activeProfileId;
        const task = AppController.captureDraftFor(owner);
        const drafts = [];
        function remember(d, note, index) {
            if (!d || !d.text || !d.text.trim()) return;
            drafts.push({owner, note, index, text: d.text, folded: Match.fold(d.text)});
        }
        remember(AppController.quickNoteDraft(), true, 0);
        remember(task, false, 0);
        (task.previous || []).forEach((draft, index) => remember(draft, false, index + 1));
        root._drafts = drafts;
    }
    function _continueRow(point) {
        return {kind:"action", action:"continueWork", point:point,
                label:point.text + " · " + point.title, keys:""};
    }
    function _addDrafts(rows, words, all) {
        if (!all && (words.length < 2 || !root._drafts.length)) return;
        const parts = Match.fold(words).trim().split(/\s+/).filter(Boolean);
        if (!all && !parts.length) return;
        let found = false;
        if (all) {
            for (const task of WorkContext.history.draftTasks(12)) {
                const point = WorkContext.draftFor(task.id);
                if (!point) continue;
                if (!found) rows.push({ header: true, label: I18n.t("cmd.draft.title") });
                found = true;
                rows.push(root._continueRow(point));
            }
        }
        for (const draft of root._drafts) {
            if (draft.owner !== AppController.activeProfileId || (!all && !parts.every(part => draft.folded.includes(part)))) continue;
            if (!found) rows.push({ header: true, label: I18n.t("cmd.draft.title") });
            found = true;
            const key = parts.find(part => part.length >= 2) || parts[0];
            rows.push({ kind: "action", action: "resumeDraft", draft,
                        label: I18n.t(draft.note ? "cmd.draft.note" : "cmd.draft.task"),
                        _snippet: (!all && root._snippetFor(draft.text, key)) || root._escapeHtml(draft.text.slice(0, 72)) });
        }
    }

    property var _withinDocument: null
    function _docKey(e) {
        const id = e.catalogKey || e.noteId || e.pageId;
        return id ? JSON.stringify([e.profileId, e.kind, id]) : "";
    }
    function _showSections(e) {
        if (!e || !e.sectionCount) return;
        root._withinDocument = { kind: e.kind, id: e.catalogKey || e.noteId || e.pageId,
                                 profileId: e.profileId, label: e.label, query: root._textQuery, page: root.textOffset,
                                 key: root._docKey(e) };
        root.textOffset = 0;
        root._rebuild();
        searchField.forceActiveFocus();
    }
    function _leaveSections() {
        const within = root._withinDocument;
        if (!within) return;
        root._withinDocument = null;
        root.textOffset = within.page;
        root._rebuild();
        const at = root._matches.findIndex(row => root._docKey(row) === within.key);
        if (at >= 0) root._selectedIdx = at;
        searchField.forceActiveFocus();
    }
    property string _textQuery: ""
    function _textMatches(words) {
        const query = String(words || "").trim();
        if (query.length < 2) return {total: 0, rows: []};
        root._textQuery = query;
        const page = AppController.paletteTextPage(query, root.textOffset, root.textPageSize, root._withinDocument || {});
        const first = query.split(/\s+/)[0];
        page.rows = page.rows.map(entry => {
            const row = Object.assign({}, entry);
            const line = row.matchLine === undefined ? row.line : row.matchLine;
            row._snippet = root._snippetFor(row.body, row.matchText || first) || root._escapeHtml(row.body.trim());
            row.keys = line >= 0 ? "L" + (line + 1) : "";
            return row;
        });
        return page;
    }
    function _addTextMatches(rows: var, page: var) : void {
        if (!page.total) return;
        const first = root.textOffset + 1;
        const last = root.textOffset + page.rows.length;
        const range = page.total > page.rows.length ? first + "–" + last + " / " + page.total : String(page.total);
        rows.push({ header: true, label: root._withinDocument
            ? I18n.t("cmd.text.within").arg(root._withinDocument.label).arg(range)
            : I18n.t("cmd.group.inText").arg(range) });
        for (const hit of page.rows) rows.push(hit);
        if (last < page.total)
            rows.push({ kind: "action", action: "pageText", offset: last, label: I18n.t("cmd.text.next"),
                        keys: AppController.keyText("Ctrl+PgDown"), sub: "" });
        if (root.textOffset)
            rows.push({ kind: "action", action: "pageText", offset: Math.max(0, root.textOffset - root.textPageSize),
                        label: I18n.t("cmd.text.prev"), keys: AppController.keyText("Ctrl+PgUp"), sub: "" });
    }
    function _pageText(offset) {
        if (offset < 0 || offset >= root.textTotal) return;
        root.textOffset = offset;
        root._rebuild();
        const i = root._matches.findIndex(row => row.matchLine !== undefined);
        if (i >= 0) root._selectedIdx = i;
        searchField.forceActiveFocus();
    }


    readonly property var _selectedEntry: root._selectedIdx >= 0 && root._selectedIdx < root._matches.length
                                           ? root._matches[root._selectedIdx] : null
    readonly property bool _showPreview: searchField.text.trim().length > 0 && root._selectedEntry !== null
                                         && ((root._selectedEntry.kind === "task" && (!root._selectedEntry.profileId ||
                                             root._selectedEntry.profileId === AppController.activeProfileId)) || root._selectedEntry.kind === "note")
    function _localTask(taskId) {
        const picked = root._selectedEntry;
        if (!taskId || !picked || picked.kind !== "task" || picked.taskId !== taskId) return false;
        if (picked.profileId && picked.profileId !== AppController.activeProfileId) {
            AppController.showToast(I18n.t("cmd.switchFirst"));
            return false;
        }
        return true;
    }
    function _toggleSelectedDone(taskId) {
        if (!root._localTask(taskId)) return;
        const oldIndex = root._selectedIdx;
        AppController.toggleDone([taskId]);
        root._loadEntries();
        root._rebuild();
        // A status change can reorder results or remove this task from the filter.
        // Never select the next bulk action after completing the only match.
        const same = root._matches.findIndex(e => e.taskId === taskId && e.kind === "task"
                && (!e.profileId || e.profileId === AppController.activeProfileId));
        root._selectedIdx = same >= 0 ? same : root._matches.findIndex((e, i) =>
                i >= oldIndex && e.kind === "task" && !e.off);
        root._previewRev++;
    }
    function _toggleSelectedTimer(taskId) {
        if (!root._localTask(taskId)) return;
        TaskTimer.request(root.contentItem.Window.window, taskId, true);
        root._previewRev++;
    }

    // Conditions already turned into chips: [{kind, clause, value, words}].
    property var chips: []
    // The parse of the field, for the "Tab →" hint and the results.
    property var _parse: ({ tokens: [], text: "", tasks: [], total: 0, query: "" })
    property bool _sync: false

    // The syntax card beside the results (hideable, remembered).
    readonly property bool syntaxShown: {
        const s = root._settingsObj();
        return !(s.commandLine && s.commandLine.syntax === false);
    }
    function toggleSyntax() {
        const s = root._settingsObj();
        s.commandLine = Object.assign({}, s.commandLine || {}, { syntax: !root.syntaxShown });
        AppController.appSettingsJson = JSON.stringify(s);
    }

    // Views a task editor can open over without losing the reader's place.
    readonly property var _taskViews: ["board", "list", "week", "month"]

    // Catalog actions that only mean something on a surface, with a cursor or
    // a selection — offered by the palette they would do nothing. A second
    // key of an action (".alt") is the same command.
    readonly property var _contextual: ["palette.open", "task.openExternal", "undo", "redo"]
    // How many undo steps the palette lists ("Отменить: …").
    readonly property int undoListed: 5
    function _isContextual(id) {
        // savedView.N is offered by name instead ("View: Urgent"), below.
        return _contextual.indexOf(id) >= 0 || id.indexOf("board.") === 0 || id.indexOf("savedView.") === 0
            || id.indexOf("cal.") === 0 || id.indexOf("selection.") === 0 || id.indexOf("cursor.") === 0
            || id.indexOf("nav.") === 0 || /\.alt\d*$/.test(id)
            || (id.indexOf("task.") === 0 && id !== "task.new")
            // Notes are reached by "Перейти в «Заметки»" (section.knowledge);
            // Docs, the other sidebar row, by "Перейти в «Доки»" (A6-27).
            || id === "view.notes"
            // The Calendar is its own place, "Перейти в «Календарь»"
            // (section.calendar); g c is the same command (dogfood 2026-10-22).
            || id === "view.calendar"
            // Deleting is the key's on the list or document that holds the
            // keyboard, not a command over whatever was open last.
            || id.indexOf("notes.delete") === 0 || id.indexOf("editor.") === 0;
    }

    // Catalog actions whose palette name says more than their hotkey label.
    // Words a command is looked for by that are not in its name (A5-5): a
    // panicked "восстановить" / "backup" found nothing but "create a task".
    readonly property var _paletteKeywords: ({
        "profile.open": "palette.kw.profiles",
        "app.report": "palette.kw.report",
        "app.quit": "palette.kw.quit",
        "workspace.customize": "palette.kw.workspace",
        "timeMachine.open": "palette.kw.timeMachine"
    })
    function _keywordsFor(id) {
        return _paletteKeywords[id] ? I18n.t(_paletteKeywords[id]) : (id === "settings:data" ? I18n.t("palette.kw.data") : "");
    }

    // The title describes the action. Search also understands what the
    // person calls it, in either keyboard language, without putting long
    // lists of synonyms in the title or matching across unrelated names.
    readonly property var _actionNames: ({
        "task.new": "задача|новая задача|создать задачу|добавить задачу|тикет|new task|create task|add task|new issue",
        "section.today": "сегодня|план дня|мой день|план на день|today|my day|daily plan",
        "section.tasks": "задачи|мои задачи|tasks|issues",
        "section.knowledge": "заметки|мои заметки|блокнот|notes|notebook",
        "section.calendar": "календарь|встречи|мои встречи|расписание|calendar|agenda|meetings",
        "view.timeline": "список|список задач|задачи списком|list|task list",
        "view.board": "канбан|доска|доска задач|канбан доска|kanban|kanban board|board",
        "view.week": "неделя|план недели|week",
        "view.month": "месяц|month",
        "view.docs": "доки|документы|ссылки|docs|documents|bookmarks",
        "view.archive": "архив|archive",
        "view.settings": "настройки|параметры|settings|preferences",
        "palette.commands": "команды|команда|командная строка|палитра команд|commands|command palette",
        "capture.daily": "заметка дня|заметка на сегодня|дневник|daily note|journal",
        "capture.reminder": "напоминание|напомни|напомнить|новое напоминание|reminder|remind me|new reminder",
        "quick-capture-notes": "быстрая заметка|записать|записать мысль|записать заметку|quick note|jot down",
        "quick-capture": "быстрый ввод|добавить быстро|quick capture",
        "event.new": "новая встреча|создать встречу|добавить встречу|новое событие|запланировать встречу|new meeting|new event|add event|create meeting",
        "standup.draft": "стендап|стендап отчет|дейли|что делал вчера|чем занимался|standup|daily standup|standup draft",
        "recap.open": "итоги недели|отчет за неделю|недельная сводка|weekly recap|weekly report|week in review",
        "endOfDay.open": "конец дня|завершить день|итоги дня|подвести итоги|end of day|finish day|daily recap",
        "retro.open": "ретро|ретроспектива|итоги года|годовой отчет|retro|year in review|annual recap|retrospective",
        "people.open": "люди|контакты|адресная книга|people|contacts",
        "pings.open": "кому написать|жду ответа|ответы|follow up|waiting for|follow ups",
        "waits.open": "ждут меня|нужен ответ|waiting on me|my turn",
        "reviews.open": "ревью|обзор кода|пулл реквесты|мр|пр|mr|pr|review|reviews|code review|pull requests|merge requests",
        "inbox.open": "к разбору|входящие|уведомления|inbox|notifications",
        "log.open": "журнал|история действий|журнал событий|история событий|event log|activity log|events log",
        "timeMachine.open": "машина времени|восстановить|восстановление|restore|time machine",
        "focus.immersion": "фокус|погружение|сосредоточиться|режим погружения|focus|focus mode|deep work|помидор|помодоро|pomodoro|таймер фокуса|focus timer",
        "companion.open": "компаньон|мини-панель|маленькое окно|мини окно|компактный режим|companion|mini window|mini panel",
        "devtools.open": "инструменты разработчика|конвертер|утилиты|dev tools|devtools|dev utils|converter",
        "workspace.customize": "изменить экран|настроить экран|редактор экрана|виджеты|конструктор|widgets|customize|edit screen|workspace studio",
        "hotkeys.open": "горячие клавиши|шорткаты|сочетания клавиш|keyboard shortcuts|shortcuts|hotkeys",
        "hotkeys.edit": "изменить клавиши|назначить клавиши|edit shortcuts|edit hotkeys",
        "settings:git": "синхронизация|синк|git sync|sync settings",
        "settings:integrations": "трекеры|подключения|интеграции|trackers|integrations|connections",
        "settings:data": "импорт|экспорт|сохранить мои данные|import|export|export data",
        "sync.all": "обновить задачи|синхронизировать|обновить трекеры|refresh|refresh tasks|sync now",
        "vault.import": "импорт заметок|импорт markdown|import markdown|import notes",
        "vault.export": "экспорт заметок|экспорт markdown|export notes|export markdown",
        "profile.open": "профиль|профили|сменить профиль|выбрать профиль|switch profile|profiles"
    })
    function _aliasRank(q, entry) {
        if (!entry._names || q.length < 2) return 0;
        if (entry._names.includes(q)) return 400;
        return q.length >= 3 && entry._names.some(name => name.startsWith(q)) ? 115 : 0;
    }

    readonly property var _paletteLabels: ({
        "palette.commands":  "palette.cmd.commands",
        "workspace.customize": "ws.cmd.customize",
        "timeMachine.open": "palette.cmd.timeMachine",
        "standup.draft":    "palette.cmd.standupDraft",
        "recap.open":       "palette.cmd.weeklyRecap",
        "retro.open":       "palette.cmd.retro",
        "devtools.open":    "palette.cmd.devtools",
        "endOfDay.open":    "palette.cmd.endOfDay",
        "welcome.replay":   "palette.cmd.replayTour"
    })

    // The sections Settings has, from its own catalogue: a hand-kept list
    // still offered "Profile · Name, role, team", gone since DG-101 (F3-EYES-2).
    readonly property var _settingsSections: SettingsIdx.SECTIONS.map(s => s.id)
    // The English name of a command beside the Russian one: engineers type
    // "sett", "backup" whatever the UI language (F3-EYES-7).
    function _withEnglish(words, enLabel) {
        if (I18n.lang === "en" || !enLabel) return words || "";
        return ((words || "") + " " + enLabel).trim();
    }
    function _enOf(key) {
        const v = I18n.tLang("en", key);
        return root._withEnglish("", v === key ? "" : v);
    }

    // Commands: every app-wide action in the shortcut catalog (so the palette
    // and the keys never disagree on what exists or what it is called), each
    // Settings section, and a few that have no key of their own.
    function _commands() {
        const out = [];
        const list = AppController.shortcuts;
        for (let i = 0; i < list.length; i++) {
            const c = list[i];
            if (_isContextual(c.id)) continue;
            // Focus mode (APP-160) is offered once Settings → Safety net
            // turns it on, and says which way it goes.
            if (c.id === "focus.immersion") {
                if (!(AppController.safety && AppController.safety.immersion)) continue;
                out.push({ kind: "command", commandId: c.id, sub: AppController.keyText(c.sequence || ""), body: c.description || "",
                           label: AppController.immersion ? I18n.t("palette.cmd.immersionOff") : c.label });
                continue;
            }
            if (c.id === "retro.open" && AppController.devTools.retrospective === false) continue;
            if (c.id === "devtools.open" && AppController.devTools.devUtils === false) continue;
            // The 0.6 tools read clearer in the palette with what they do.
            const label = _paletteLabels[c.id] ? I18n.t(_paletteLabels[c.id]) : c.label;
            out.push({ kind: "command", commandId: c.id, label: label, sub: AppController.keyText(c.sequence || ""),
                       body: c.description || "",
                       keywords: root._withEnglish(root._keywordsFor(c.id),
                                                   _paletteLabels[c.id] ? I18n.tLang("en", _paletteLabels[c.id]) : c.labelEn) });
        }
        // What Ctrl+Z can still take back, newest first, with when it was
        // done (dogfood 2026-10-30): the history has no time limit, and here
        // it shows what exactly would go. Picking one takes back that step.
        const hist = AppController.undoHistory(root.undoListed);
        for (let u = 0; u < hist.length; u++) {
            out.push({ kind: "command", commandId: "undo:" + hist[u].serial,
                       label: I18n.t("palette.cmd.undoEntry").arg(hist[u].label),
                       sub: I18n.fmtTime(new Date(hist[u].at)),
                       keywords: root._withEnglish(I18n.t("palette.cmd.undoWords"), I18n.tLang("en", "palette.cmd.undoWords")) });
        }
        // A new event at 9:00 of the selected day; the catalog's key for a
        // new event (at the next free slot) is the nearest thing to a hint.
        out.push({ kind: "command", commandId: "event.new", label: I18n.t("palette.cmd.newEvent"), keywords: root._enOf("palette.cmd.newEvent"),
                   sub: I18n.shortcut("cal.newEvent") });
        // Saved views: one command per view, by name, plus saving the current
        // filters as one.
        const views = AppController.savedViews;
        for (let v = 0; v < views.length; v++) {
            out.push({ kind: "command", commandId: "savedview:" + views[v].id,
                       label: I18n.t("palette.cmd.savedView").arg(views[v].name),
                       sub: v < 9 ? I18n.shortcut("savedView." + (v + 1)) : "",
                       body: views[v].query, viewName: views[v].name });
        }
        out.push({ kind: "command", commandId: "savedview.save", label: I18n.t("palette.cmd.saveView"), sub: "",
                   keywords: root._enOf("palette.cmd.saveView") });
        // What left the selection bar, the profile menu and the column menu
        // for the sheets (DG-025, DG-026, DG-151): still one command away.
        // "когда-нибудь" / "someday" / "отложить" find parking the task in
        // front of the user (A1-15); Main says when there is none.
        out.push({ kind: "command", commandId: "task.someday", label: I18n.t("palette.cmd.someday"), sub: "",
                   body: I18n.t("palette.cmd.someday.words"), aliases: I18n.t("palette.cmd.someday.words") });
        if (AppController.selectionCount > 0) {
            out.push({ kind: "command", commandId: "selection.label", label: I18n.t("palette.cmd.selLabel"), sub: "" });
            out.push({ kind: "command", commandId: "selection.carry", label: I18n.t("palette.cmd.selCarry"), sub: "" });
        }
        for (const pc of ["profile.duplicate", "ics.import", "ics.export", "vault.import", "vault.export"])
            out.push({ kind: "command", commandId: pc, label: I18n.t("palette.cmd." + pc), sub: "",
                       keywords: root._enOf("palette.cmd." + pc) });
        if (AppController.currentView === "board")
            for (const cc of ["color", "archive", "doing"])
                out.push({ kind: "command", commandId: "column:" + cc, label: I18n.t("palette.cmd.column." + cc), sub: "",
                           keywords: root._enOf("palette.cmd.column." + cc) });
        // The same destinations are available from the sidebar and Today.
        for (const [commandId, key] of [["inbox.open", "eventLog.tab.inbox"], ["reviews.open", "palette.cmd.reviews"],
                ["waits.open", "waits.title"], ["pings.open", "today.people"], ["capture.daily", "notes.daily"],
                ["capture.reminder", "palette.cmd.newReminder"]])
            out.push({ kind: "command", commandId, label: I18n.t(key), sub: "", keywords: root._enOf(key) });
        for (let j = 0; j < _settingsSections.length; j++) {
            const id = _settingsSections[j];
            // "Стабильная 0.9.5" / "Feature-сборка · …": which build, as the
            // page's header has it (F3-EYES-3).
            const sub = I18n.t("settings.section." + id + ".sub");
            const enTitleRaw = I18n.tLang("en", "settings.section." + id + ".title");
            const enTitle = enTitleRaw === ("settings.section." + id + ".title") ? "" : enTitleRaw;
            out.push({ kind: "setting", commandId: "settings:" + id,
                       label: I18n.t("palette.cmd.settings").arg(I18n.t("settings.section." + id + ".title")),
                       sub: id === "about" ? sub.replace("%1", Brand.buildLine()) : sub,
                       keywords: root._withEnglish(root._keywordsFor("settings:" + id),
                                                   enTitle ? I18n.tLang("en", "palette.cmd.settings").arg(enTitle) : "") });
        }
        for (const entry of out) {
            const names = _actionNames[entry.commandId];
            if (names) entry._names = names.split("|");
            if (entry.commandId === "settings:integrations")
                entry.keywords += " " + I18n.t("palette.cmd.integrationsHealth") + " " + root._enOf("palette.cmd.integrationsHealth");
        }
        return out;
    }

    // ── Recents ──────────────────────────────────────────────────────
    // An empty query used to list whatever came first (the docs catalogue);
    // it shows what was opened last now, then the commands. Kept in the
    // settings blob (paletteRecents), newest first, eight at most.
    readonly property int _recentMax: 8
    function _key(e) {
        if (!e) return "";
        if (e.catalogKey) return e.kind + ":" + (e.profileId || "") + "#" + e.catalogKey;
        const local = e.taskId || e.personId || e.eventId;
        const id = e.commandId || (local && e.profileId ? e.profileId + "#" + local : local) || e.templateName
                // Which note and which heading in it: profile + line alone
                // made every note's title row the same key (KNOW-5).
                || (e.kind === "note" ? (e.profileId || "") + "#" + (e.noteId || "") + "#" + (e.line || 0) : "")
                || (e.kind === "docPage" ? (e.profileId || "") + "#" + (e.pageId || "") + "#" + (e.line || 0) : "")
                || (e.kind === "doc" ? (e.sectionId || "") + "#" + e.label : "")
                || (e.kind === "profile" ? e.profileId : "")
                || e.label;
        return e.kind + ":" + id;
    }
    function _settingsObj() {
        const raw = AppController.appSettingsJson || "";
        if (!raw.length) return ({});
        try { return JSON.parse(raw) || ({}); } catch (err) { return ({}); }
    }
    function _recentKeys() {
        const r = _settingsObj().paletteRecents;
        // Utility results and error snippets can contain private text.
        return Array.isArray(r) ? r.filter(k => typeof k === "string" && !/^(devutil|seen):/.test(k)) : [];
    }
    function _remember(entry) {
        if (entry.kind === "devutil" || entry.kind === "seen" || entry.settingsItem) return;
        const k = _key(entry);
        // An undo step is gone once taken back: not a recent.
        if (!k.length || String(entry.commandId || "").indexOf("undo:") === 0) return;
        const s = _settingsObj();
        const keys = _recentKeys().filter(function (x) { return x !== k; });
        keys.unshift(k);
        s.paletteRecents = keys.slice(0, _recentMax);
        AppController.appSettingsJson = JSON.stringify(s);
    }
    function _recents() {
        const keys = _recentKeys();
        if (!keys.length) return [];
        const byKey = {};
        for (let i = 0; i < _entries.length; i++) {
            const k = _key(_entries[i]);
            if (!byKey[k]) byKey[k] = _entries[i];
        }
        const out = [];
        for (let j = 0; j < keys.length; j++) {
            const e = byKey[keys[j]];
            if (e) out.push(Object.assign({}, e, { _recent: true }));
        }
        return out;
    }

    function _loadEntries() {
        // Typed queries search the active model in commandLine(). Only a
        // recent task needs an extra row for the empty palette.
        const prefix = "task:" + AppController.activeProfileId + "#";
        const recent = root._recentKeys().filter(k => k.startsWith(prefix)).map(k => k.slice(prefix.length));
        root._entries = AppController.commandPaletteEntries(recent).concat(root._commands());
    }

    function _refresh() {
        root._loadEntries();
        _matches = _filterAndScore("");
        _selectedIdx = 0;
    }

    // Word-order independent, typo tolerant (PaletteMatch.js). Returns -1 for
    // no match, otherwise >= 0.
    function _fuzzyScore(q, s) {
        return Match.score(q, s);
    }

    function _escapeHtml(s) {
        return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    }

    // Build a StyledText snippet: ~30 chars of context on each side of the first
    // occurrence of `q` in `body`, with the match emphasised. "" if not present.
    function _snippetFor(body: string, q: string): string {
        if (!body || q.length < 2) return "";
        const idx = Match.fold(body).indexOf(Match.fold(q));
        if (idx < 0) return "";
        const start = Math.max(0, idx - 30);
        const end = Math.min(body.length, idx + q.length + 40);
        const frag = body.substring(start, end).replace(/\s+/g, " ").trim();
        const mi = Match.fold(frag).indexOf(Match.fold(q));
        const lead = start > 0 ? "…" : "";
        const tail = end < body.length ? "…" : "";
        if (mi < 0) return lead + _escapeHtml(frag) + tail;
        return lead + _escapeHtml(frag.substring(0, mi))
             + "<b>" + _escapeHtml(frag.substring(mi, mi + q.length)) + "</b>"
             + _escapeHtml(frag.substring(mi + q.length)) + tail;
    }

    function _filterAndScore(q, opts) {
        const trimmed = (q || "").trim();
        if (trimmed.length === 0) {
            // Recents, then every command — something to act on, never an
            // arbitrary slice of the docs.
            const rec = _recents();
            const seen = {};
            for (let r = 0; r < rec.length; r++) seen[_key(rec[r])] = true;
            const out0 = rec.slice();
            for (let i = 0; i < _entries.length; i++) {
                const e = _entries[i];
                if ((e.kind === "command" || e.kind === "setting") && !seen[_key(e)]) out0.push(e);
            }
            return out0.slice(0, 80).map(function (e) { const c = Object.assign({}, e); c._snippet = ""; return c; });
        }
        const commandsOnly = !!(opts && opts.commandsOnly);
        const skipActiveTasks = !!(opts && opts.skipActiveTasks);
        const bodyNotesOnly = !!(opts && opts.bodyNotesOnly);
        const activeProf = AppController.activeProfileId;
        const out = [];
        const firstWord = trimmed.split(/\s+/)[0];
        const ql = trimmed.toLowerCase();
        const prepared = Match.prepareQuery(trimmed);
        const name = prepared.lower.replace(/\s+/g, " ");
        const foldedTerms = !commandsOnly && !bodyNotesOnly && trimmed.length >= 2
                ? prepared.lower.split(/\s+/).filter(w => w.length > 0) : [];
        const noteHits = new Map();
        if (!commandsOnly && !bodyNotesOnly && foldedTerms.length > 0) {
            for (const hit of AppController.searchFullText(trimmed, 0, true))
                noteHits.set(_key(hit), hit.body);
        }
        for (let i = 0; i < _entries.length; i++) {
            const e = _entries[i];
            if (commandsOnly && e.kind !== "command" && e.kind !== "setting") continue;
            if (skipActiveTasks && e.kind === "task" && e.profileId === activeProf) continue;
            if (e._headText === undefined) e._headText = Match.prepareLabel(e.label + " " + (e.sub || ""));
            let score = _fuzzyScore(prepared, e._headText);
            if (e._names) score = Math.max(score, root._aliasRank(name, e) || -1);
            if (e.viewName && Match.fold(e.viewName) === prepared.lower) score = 10000;
            // A command's other names: whole words only, no typo tolerance.
            if (e.keywords && Match.bodyHit(prepared, e.keywords)) score = Math.max(score, 60);
            // The words themselves in the label beat a scattered subsequence:
            // "windows" should rank "Release › Windows" above "Release".
            if (ql.length >= 2 && score >= 0) {
                if (e._lowerLabel === undefined) e._lowerLabel = e.label.toLowerCase();
                if (e._lowerLabel.indexOf(ql) >= 0) score += 20;
            }
            // A person is found as an @-mention finds them: by a login made of
            // the name ("r.losev" for Роман Лосев), by the name in the other
            // script ("roman losev"). Exact login ~ 180, a word prefix 100.
            if (e.kind === "person" || e.kind === "contact") {
                const pr = AppController.personMatchRank(trimmed, e.label, e.personId || "");
                if (pr > 0) score = Math.max(score, pr * 2);
            }
            let snippet = "";
            // Full-text (HEAP-80): every word in the body, with a context
            // snippet. A body hit floors the entry at tier 5, below head matches.
            const isNote = e.kind === "note" || e.kind === "docPage" || !!e.catalogKey;
            if (!commandsOnly && !bodyNotesOnly && foldedTerms.length > 0 && (isNote || e.body)) {
                let body = "";
                if (isNote) {
                    body = noteHits.get(_key(e)) || "";
                } else {
                    if (e._foldedBody === undefined) e._foldedBody = Match.fold(e.body);
                    if (foldedTerms.every(w => e._foldedBody.indexOf(w) >= 0)) body = e.body;
                }
                if (body) {
                    snippet = _snippetFor(body, ql.indexOf(" ") < 0 ? trimmed : firstWord);
                    score = Math.max(score, 5);
                }
            }
            if (score < 0) continue;
            // tiny boost so an entry in the active profile floats up
            const profBonus = (e.profileId === activeProf) ? 1 : 0;
            out.push({ entry: e, score: score + profBonus, snippet: snippet, bodyOnly: score <= 5 && snippet.length > 0 });
        }
        if (trimmed.length >= 3 && trimmed.length <= 100) {
            if (!root._settingIndex)
                root._settingIndex = SettingsIdx.destinationIndex(SettingsIdx.build(I18n, I18n.lang,
                    SettingsIdx.visibleProviders(AppController.integrationCatalog(), false), [],
                    SettingsIdx.statusProviders(AppController.appSettings.integrations), AppController.trayAvailable()));
            for (const hit of SettingsIdx.indexedDestinations(root._settingIndex, trimmed)) {
                const item = hit.item;
                out.push({entry: {kind: "setting", commandId: "setting:" + item.id, _exact: hit.exact,
                                settingsItem: item, label: item.addressedTitle || item.title,
                                sub: I18n.t("palette.cmd.settings").arg(I18n.t("settings.section." + item.section + ".title")),
                                keywords: (item.aliases || []).concat(item.titleEn || "").join(" ")},
                          score: hit.exact ? (item.provider ? 210 : 95) : 45, snippet: "", bodyOnly: false});
            }
        }
        out.sort(function (a, b) { return b.score - a.score; });
        return out.slice(0, 80).map(function (x) {
            const c = Object.assign({}, x.entry);
            c._snippet = x.snippet;
            c._bodyOnly = x.bodyOnly;
            return c;
        });
    }

    function _activate(entry) {
        if (!entry || entry.off) return;
        if (entry.kind === "seen") {
            root.close();
            root.openMemoryHit(entry.hit);
            return;
        }
        const kind = entry.kind;
        if (kind === "note" || kind === "docPage" || entry.catalogKey) {
            const id = entry.catalogKey || entry.hitId || entry.noteId || entry.pageId || "";
            const profile = entry.profileId || AppController.activeProfileId;
            const line = entry.matchLine === undefined ? entry.line || 0 : entry.matchLine;
            _remember(entry);
            root.close();
            root.openDocument(profile, kind, id, line, entry);
            return;
        }
        const other = entry.profileId && entry.profileId !== AppController.activeProfileId;
        const route = root.profileRoute;
        if (route && (other || kind === "task")) {
            root.close();
            route(entry.profileId || AppController.activeProfileId, () => root._runEntry(entry));
            return;
        }
        if (other) AppController.activeProfileId = entry.profileId;
        root._runEntry(entry);
    }
    function _runEntry(entry) {
        // Finish the command in this event. A queued shortcut or character
        // belongs to the destination, even before its first painted frame.
        if (entry.profileId && AppController.activeProfileId !== entry.profileId) return;
        root._remember(entry);
        if (entry.kind === "profile") {
            // already switched above
        } else if (entry.commandId === "goto-date") {
            // The calendar on that day; Today and the calendar views
            // just move to it.
            AppController.selectedDate = entry.date;
            if (["today", "week", "month"].indexOf(AppController.currentView) < 0)
                AppController.currentView = "week";
        } else if (entry.kind === "command" || entry.kind === "setting") {
            // Closed first: a command often opens a popup of its own.
            root.close();
            if (entry.settingsItem) root.settingRequested(entry.settingsItem);
            else root.commandRequested(entry.commandId);
            return;
        } else if (entry.kind === "task") {
            // The editor opens over any view that shows tasks; only a view
            // with no tasks on it (notes, docs, settings) gives way to the
            // board. It used to jump to the board from anywhere.
            if (root._taskViews.indexOf(AppController.currentView) < 0)
                AppController.currentView = "board";
            root.openTask(entry.taskId);
        } else if (entry.kind === "person") {
            root.openPerson(entry.personId);
        } else if (entry.kind === "event") {
            root.close();
            root.openMeeting(entry.eventId);
            return;
        } else if (entry.kind === "devutil") {
            AppController.copyToClipboard(String(entry.value || ""));
            AppController.showToast(I18n.t("settings.theme.copied"));
            root.close();
            return;
        } else if (entry.kind === "template") {
            if (root._taskViews.indexOf(AppController.currentView) < 0)
                AppController.currentView = "board";
            AppController.createTaskFromTemplate(entry.templateName);
        }
        root.close();
    }

    // Badge glyph and the localized kind name, for every kind the palette
    // lists; an unknown kind used to render "?".
    function _kindGlyph(kind) {
        switch (kind) {
            case "task":      return "T";
            case "doc":       return "D";
            case "snippet":   return "S";
            case "contact":   return "C";
            case "profile":   return "●";
            case "person":    return "P";
            case "note":      return "N";
            case "docPage":   return "¶";
            case "event":     return "E";
            case "template":  return "✚";
            case "command":   return "›";
            case "setting":   return "⚙";
            case "devutil":   return "ƒ";
            case "seen":      return "!";
        }
        return "·";
    }
    function _kindLabel(kind) {
        const k = "palette.kind." + kind;
        const t = I18n.t(k);
        return t === k ? "" : t;
    }

    function _dateLabel(task, plan) {
        const d = plan ? task.scheduledAt : task.dueAt;
        const timed = plan ? task.scheduledHasTime : task.dueHasTime;
        const label = TaskDates.cardText(d, !!timed, AppController.today, plan);
        return label ? I18n.t(plan ? "cmd.found.plan" : "cmd.found.due").arg(label) : "";
    }
    // A key as the sheets write it: Enter is ↵, one letter is lower case.
    function _k(keys) {
        const t = String(keys || "");
        if (t.length === 1) return t.toLowerCase();
        return t.replace(/\b(Enter|Return)\b/g, "↵");
    }
    // A chip's signal (bold only): blocked / P0 red, P1 amber.
    function chipTone(c) {
        if (!Style.urgency) return "transparent";
        const v = String(c.clause || "").toLowerCase();
        if (/status:blocked|priority:p0/.test(v)) return Theme.danger;
        if (/priority:p1/.test(v)) return Theme.warning;
        return "transparent";
    }

    // ── The command line ─────────────────────────────────────────────
    function openWith(text) {
        root.textOffset = 0;
        root._initial = text || "";
        if (!root.opened) { root.open(); return; }
        // Already open: the line takes the text as if it had opened with it.
        root._sync = true;
        root.chips = [];
        searchField.text = root._initial;
        root._initial = "";
        root._sync = false;
        if (!root.commitTokens(true)) root._rebuild();
        searchField.cursorPosition = searchField.text.length;
    }
    // Beside a query, a result is one whose name holds every word typed
    // (DG-081): the typo-tolerant match stays for "> commands" and for the
    // empty line, where it cannot bury the tasks found.
    function _nameHit(words: string, e: var): bool {
        const label = Match.fold(e.label || "");
        const ws = Match.fold(words).split(/\s+/).filter(w => w.length > 0);
        if (ws.length === 0) return false;
        if ((e.kind === "person" || e.kind === "contact")
            && AppController.personMatchRank(String(words), e.label, e.personId || "") > 0) return true;
        if (e._exact || root._aliasRank(ws.join(" "), e)) return true;
        if (e.keywords && Match.bodyHit(String(words), e.keywords)) return true;
        // A command may carry other names for itself ("потом", "park" for
        // → Someday): those count as its name, not as a body hit (A1-15).
        const aka = String(e.aliases || "").toLowerCase();
        return ws.every(w => label.indexOf(w) >= 0 || aka.indexOf(w) >= 0);
    }
    property string _initial: ""

    property var _statusCatalog: null
    function _catalogFor(text) {
        if (!/(?:^|[\s(])-?(?:status|remote|статус|трекер)(?::|=|\s)/i.test(text)) return {};
        if (!root._statusCatalog) root._statusCatalog = AppController.taskFilterValues();
        return root._statusCatalog;
    }
    // The chips' clauses, then the field: what the task search runs.
    function _fullText() {
        const raw = searchField.text;
        const typed = QueryWords.completeStatuses(raw, root._catalogFor(raw));
        return root.chips.map(c => c.clause).concat([typed]).join(" ").trim();
    }
    function _commandsOnly() {
        return root.chips.length === 0 && searchField.text.trim().indexOf(">") === 0;
    }
    // A finished condition ("заблок ", "p0 ") moves out of the field into a
    // chip; Tab does it for the word still being typed.
    readonly property bool memoryMode: chips.length === 0 && AppController.devTools.errorMemory !== false
                                       && /^\s*(?:seen(?:\s+|:)|было:)/i.test(searchField.text)
    function commitTokens(all) {
        if (root._commandsOnly() || root.memoryMode) return false;
        const raw = searchField.text;
        if (QueryWords.hasLogic(raw)) {
            // Once an operator appears, show the branches in one editable
            // field. No clause may cross that operator on the next space.
            if (root.chips.length) {
                const prefix = root.chips.map(c => c.clause).join(" ") + " ";
                const caret = searchField.cursorPosition;
                root._sync = true;
                root.chips = [];
                searchField.text = prefix + raw;
                searchField.cursorPosition = caret + prefix.length;
                root._sync = false;
                root._rebuild();
                return true;
            }
            return false;
        }
        if (!all && !/\s$/.test(raw)) return false;
        // A date inside a name or reminder is not a leading task chip.
        // Keep the words in input order for paste, typing and Tab alike.
        if (!root.chips.length && /^(?:напомни(?:ть|те)?|remind)(?:\s|$)/i.test(raw.trim())) return false;
        if (!root.chips.length && raw.length >= 2 && raw.length <= 100 && !/[:="]/.test(raw)) {
            const phrase = Match.fold(raw).trim().replace(/\s+/g, " ");
            if (Object.values(root._actionNames).some(aliases => aliases.split("|").includes(phrase))) return false;
            if (!root._statusCatalog) root._statusCatalog = AppController.taskFilterValues();
            if (QueryWords.matchingRemoteStatuses(root._statusCatalog, phrase).length) return false;
        }
        const catalog = root._catalogFor(raw);
        if (!all && QueryWords.awaitingStatusWord(raw, catalog)) return false;
        const p = AppController.commandLine(QueryWords.completeStatuses(raw, catalog), -1);
        if (!p.tokens || p.tokens.length === 0) return false;
        root._sync = true;
        root.chips = root.chips.concat(p.tokens);
        searchField.text = p.text.length > 0 ? p.text + (all ? "" : " ") : "";
        root._sync = false;
        root._rebuild();
        return true;
    }
    function removeChip(i) {
        root._withinDocument = null;
        root.textOffset = 0;
        const list = root.chips.slice();
        list.splice(i, 1);
        root.chips = list;
        root._rebuild();
    }
    // The words a chip shows: a key for the field and the value.
    function chipKey(c) {
        const keys = { status: "status", priority: "priority", tag: "label", due: "due", when: "when", ticket: "ticket" };
        if (keys[c.kind]) return I18n.t("query.key." + keys[c.kind]);
        const at = String(c.clause).indexOf(":");
        return at > 0 ? String(c.clause).slice(0, at) : I18n.t("query.key.other");
    }
    function chipValue(c) {
        if (c.kind === "clause") {
            const at = String(c.clause).indexOf(":");
            return at > 0 ? String(c.clause).slice(at + 1) : c.clause;
        }
        // Quiet writes values in lower case ("заблокировано"), P0 stays.
        return root._quiet && c.kind === "status" ? String(c.value).toLowerCase() : c.value;
    }

    // The task actions, for the task the line opened on or for what it found.
    function _taskAction(action, ids, labelKey, keyId, extra) {
        return Object.assign({ kind: "action", action: action, ids: ids, label: I18n.t(labelKey),
                               keys: keyId ? I18n.shortcut(keyId) : "", sub: "" }, extra || {});
    }
    function _contextActions(filter) {
        const ids = root._context || [];
        if (ids.length === 0) return [];
        const t = AppController.taskById(ids[0]);
        if (!t || !t.id) return [];
        const done = ids.length > 1 ? root._allDone : AppController.statusCategory(t.status) === "done";
        const archived = ids.length > 1 ? root._hasArchived : t.archived;
        const url = String((t.ticket && t.ticket.url) || t.externalUrl || "");
        const out = [
            root._taskAction("done", ids, IntegrationActivity.taskCompletionKey(ids.length === 1
                ? t : AppController.estimateSummary(ids), done, ids.length > 1), "task.done"),
            root._taskAction("schedule", ids, ids.length === 1 && t.reminder ? "taskmenu.reminderTime" : "taskmenu.schedule", "task.schedule"),
            root._taskAction("due", ids, "taskmenu.due", "task.due"),
            root._taskAction("copyId", ids, "taskcard.copyId", "task.copyId"),
            root._taskAction("archive", ids, archived ? "taskcard.unarchive" : "taskcard.archive", "board.archive")
        ];
        if (ids.length === 1) {
            out.splice(3, 0, root._taskAction("timer", ids, t.isTiming ? "taskcard.stopTimer" : "taskcard.startTimer", "task.timer"));
            out.splice(5, 0, root._taskAction("branch", ids, "taskcard.createBranch", "task.createBranch"));
            if (url.length > 0) out.splice(5, 0, root._taskAction("external", ids, "cmd.openInTracker", "task.openExternal"));
        }
        if ((AppController.profiles || []).length > 1)
            out.push(root._taskAction("moveProfile", ids, "taskmenu.moveProfile", "task.moveProfile"));
        const q = String(filter || "").trim();
        return q.length === 0 ? out : out.filter(a => Match.score(q, a.label) >= 0);
    }
    // A task command asked for by its exact name with no task to act on:
    // shown, off, with the reason (APP-267 corner case).
    function _unavailable(q) {
        const query = String(q || "").trim().toLowerCase();
        if (query.length < 3 || (root._context || []).length > 0) return [];
        const out = [];
        const list = AppController.shortcuts;
        for (let i = 0; i < list.length; i++) {
            const c = list[i];
            if (c.id.indexOf("task.") !== 0 || c.id === "task.new" || /\.alt\d*$/.test(c.id)) continue;
            if (String(c.label).toLowerCase() !== query) continue;
            out.push({ kind: "action", action: "none", ids: [], label: c.label, keys: I18n.shortcut(c.id),
                       sub: "", off: true, note: I18n.t("cmd.why.noTask") });
        }
        return out;
    }

    // A command's `sub` is its key; a setting's is a description. Both went
    // to the key column, where a setting's sentence pushed its title out to
    // nothing (PERSONA-19).
    function _cmdRow(e) {
        return Object.assign({}, e, { keys: e.kind === "command" ? (e.sub || "") : "",
                                      sub: e.kind === "command" ? "" : (e.sub || "") });
    }

    property int memoryOffset: 0
    property int memoryTotal: 0
    readonly property int memoryPageSize: 20
    property string _memoryToken: ""
    property string _memoryQuery: ""
    property int _memorySlot: 0
    readonly property bool memoryBusy: memoryDelay.running || root._memoryToken.length > 0
    Timer {
        id: memoryDelay
        interval: 100
        onTriggered: root._loadMemory(0)
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            root._cancelMemory();
            root._statusCatalog = null;
            if (root.visible) root.close();
        }
        function onTimerStateChanged() {
            if (root.visible && root._showPreview && root._selectedEntry.kind === "task")
                root._previewRev++;
        }
        function onErrorMemoryReady(token: string, page: var) { root._receiveMemory(token, page); }
    }
    function _cancelMemory() {
        memoryDelay.stop();
        if (root._memoryToken) AppController.cancelErrorMemory(root._memoryToken);
        root._memoryToken = "";
        root._memoryQuery = "";
        root.memoryOffset = 0;
        root.memoryTotal = 0;
    }
    function _queueMemory(rows, query) {
        if (!query) return;
        root._memorySlot = rows.length;
        root._memoryQuery = query;
        memoryDelay.restart();
    }
    function _loadMemory(offset) {
        if (!root._memoryQuery || !root.visible || root._memoryToken) return;
        root._memoryToken = AppController.requestErrorMemory(root._memoryQuery, "", offset,
            root.memoryMode ? root.memoryPageSize : 3, root.memoryMode, false);
    }
    function _pageMemory(offset) {
        if (!root.memoryMode || offset < 0 || offset >= root.memoryTotal || root.memoryBusy) return;
        root._setRows([], root._memoryQuery);
        root._loadMemory(offset);
        searchField.forceActiveFocus();
    }
    function _receiveMemory(token: string, page: var) : void {
        if (!root._memoryToken || token !== root._memoryToken) return;
        root._memoryToken = "";
        if (!root.visible || !page.total) return;
        root.memoryOffset = page.offset;
        root.memoryTotal = page.total;
        const end = page.offset + page.rows.length;
        const range = page.rows.length < page.total ? (page.offset + 1) + "–" + end + " / " + page.total : String(page.total);
        const rows = [{ header: true, label: I18n.t("cmd.group.errorMemory") + " · " + range }];
        for (const s of page.rows) {
            rows.push({ kind: "seen", hit: s, hitKind: s.kind, hitId: s.id, profileId: s.profileId,
                        line: s.line, label: s.title,
                        sub: [s.profileName, s.location, s.basis, s.line >= 0 ? "L" + (s.line + 1) : "",
                              s.excerpt, s.date].filter(Boolean).join(" · "), keys: "" });
        }
        if (end < page.total) {
            if (root.memoryMode)
                rows.push({ kind: "action", action: "pageMemory", offset: end, label: I18n.t("cmd.text.next"),
                            keys: AppController.keyText("Ctrl+PgDown"), sub: "" });
            else
                rows.push({ kind: "action", action: "allMemory", label: I18n.t("cmd.memory.all").arg(page.total), sub: "" });
        }
        if (page.offset > 0)
            rows.push({ kind: "action", action: "pageMemory", offset: Math.max(0, page.offset - root.memoryPageSize),
                        label: I18n.t("cmd.text.prev"), keys: AppController.keyText("Ctrl+PgUp"), sub: "" });
        if (root.memoryMode) {
            root._setRows(rows, root._memoryQuery);
            return;
        }
        // Never move the keyboard selection to a different action when
        // suggestions arrive after the ordinary search results.
        const selected = root._selectedEntry;
        const at = root._memorySlot;
        root._setRows(root._rows.slice(0, at).concat(rows, root._rows.slice(at)), root._memoryQuery);
        const previous = root._matches.indexOf(selected);
        if (previous >= 0) root._selectedIdx = previous;
    }
    function _rebuild() {
        root._cancelMemory();
        const raw = searchField.text;
        root.textTotal = 0;
        const rows = [];
        const header = function (label) { rows.push({ header: true, label: label }); };
        const free = raw.trim();
        if (root._withinDocument) {
            const matches = root._textMatches(root._withinDocument.query);
            if (matches.total) {
                root.textTotal = matches.total;
                root._addTextMatches(rows, matches);
                root._setRows(rows, free);
                return;
            }
            root.textOffset = 0;
            root._withinDocument = null;
        }
        if (root.memoryMode) {
            root._parse = { tokens: [], text: "", tasks: [], total: 0, query: "" };
            root._queueMemory(rows, raw.replace(/^\s*(?:seen(?:\s+|:)|было:)/i, "").trim());
            root._setRows(rows, free);
            return;
        }
        if (root._commandsOnly()) {
            const q = free.slice(1).trim();
            root._parse = { tokens: [], text: q, tasks: [], total: 0, query: "" };
            const cmds = (q.length > 0 ? root._filterAndScore(q, { commandsOnly: true }) : root._entries)
                .filter(e => e.kind === "command" || e.kind === "setting");
            const extra = root._unavailable(q);
            // ":" and a date goes to that date (HOTKEYS.md): ":fri",
            // ":20.10", ":завтра" found a setting or nothing (SHELL-1).
            const when = q.length > 0 ? AppController.parseDateTime(q, new Date()) : null;
            const named = cmds.some(c => Match.fold(c.viewName || c.label) === Match.fold(q) || root._aliasRank(Match.fold(q), c) === 400);
            if (!named && when && when.ok && when.start && !isNaN(when.start.getTime())
                && (String(when.consumed || "").trim().toLowerCase() === q.toLowerCase() ||
                    (when.startOffset === 0 && when.endOffset === q.length)))
                extra.unshift({ kind: "command", commandId: "goto-date", date: when.start, keys: "", sub: "",
                                label: I18n.t("palette.cmd.goToDate").arg(I18n.fmtDate(when.start, "weekdayDay")) });
            if (cmds.length + extra.length > 0) header(I18n.t("cmd.group.commands"));
            for (const e of extra) rows.push(e);
            for (const e of cmds) rows.push(root._cmdRow(e));
        } else if (free.length === 0 && root.chips.length === 0) {
            root._parse = { tokens: [], text: "", tasks: [], total: 0, query: "" };
            const ctx = root._contextActions("");
            if (ctx.length > 0) {
                header(I18n.t("cmd.group.selected").arg(root._context.length === 1 ? root._context[0] : root._context.length));
                for (const a of ctx) rows.push(a);
            }
            const work = WorkContext.destinations(3, true);
            if (work.length) {
                header(I18n.t("work.continue"));
                for (const point of work) rows.push(root._continueRow(point));
            }
            const rest = root._filterAndScore("").filter(e => !work.some(point =>
                (e.profileId || AppController.activeProfileId) === point.ref.owner &&
                ((e.kind === "task" && (point.ref.kind === "task" || point.ref.kind === "review") && e.taskId === point.ref.id)
                 || (e.kind === "note" && point.ref.kind === "note" && e.noteId === point.ref.id))));
            if (rest.length > 0) header(I18n.t("cmd.group.recent"));
            for (const e of rest) rows.push(root._cmdRow(e));
        } else {
            // Instant offline developer utilities at the very top of Ctrl+K.
            if (AppController.devTools.devUtils !== false && free.length > 0 && root.chips.length === 0) {
                const utils = AppController.evaluateDevUtils(raw);
                if (utils && utils.length > 0) {
                    header(I18n.t("cmd.group.devutils"));
                    for (let ui = 0; ui < utils.length; ui++) {
                        const u = utils[ui];
                        rows.push({ kind: "devutil", label: u.title + " · " + u.value, value: u.value,
                                    sub: u.subtitle || "", keys: "Enter" });
                    }
                    // A decoded token stays in this popup. It must not be sent
                    // to the task parser, error index, or the save-view action.
                    if (utils.some(u => u.kind === "jwt")) {
                        root._parse = { tokens: [], text: "", tasks: [], total: 0, query: "" };
                        root._setRows(rows, free);
                        return;
                    }
                }
            }
            // Error memory ("Seen before"): match pasted errors/stacktraces.
            if (AppController.devTools.errorMemory !== false && free.length >= 12 && root.chips.length === 0) {
                root._queueMemory(rows, free);
            }
            const p = AppController.commandLine(root._fullText(), 50);
            root._parse = p;
            const words = p.expression ? "" : p.text;
            const fastOpts = { skipActiveTasks: true, bodyNotesOnly: true };
            const scored = words.length > 0 ? root._filterAndScore(words, fastOpts) : [];
            const isCmd = e => e.kind === "command" || e.kind === "setting";
            let cmds = scored.filter(e => isCmd(e) && root._nameHit(words, e)).slice(0, 8);
            // A command named by the whole line, even when its words also read
            // as a filter: "end of day" is a command, not "due today" (A2-32).
            const lineText = root.chips.map(c => String(c.words || "")).concat([free]).join(" ").trim();
            if (lineText !== words && lineText.length >= 2) {
                const byLine = root._filterAndScore(lineText, { commandsOnly: true }).filter(e => isCmd(e) && root._nameHit(lineText, e));
                const have = {};
                for (const e of cmds) have[e.commandId] = true;
                cmds = byLine.filter(e => !have[e.commandId]).concat(cmds).slice(0, 8);
            }
            // A command whose name starts with what was typed is what was
            // asked for: "save" opened a task that mentions saving, the
            // command "Save current view" third (PERSONA-24).
            const lw = Match.fold(words).trim();
            const lf = Match.fold(lineText).replace(/\s+/g, " ");
            const listDrafts = /^(?:drafts?|черновик[и]?)$/.test(lf);
            if (listDrafts) root._addDrafts(rows, lf, true);
            // The preview and the editor use the same local parser. Never
            // schedule or save on a palette search, including pasted text.
            const reminder = !p.expression && lf.length >= 7 && lf.length <= 2048
                && (lf.includes("напомни") || lf.includes("remind"))
                ? AppController.reminderCapture(lineText, new Date(), []) : null;
            const captureText = reminder && reminder.found && reminder.phraseStart === 0;
            if (captureText) {
                cmds = cmds.filter(e => e.commandId !== "capture.reminder");
                header(I18n.t("cmd.group.commands"));
                rows.push({kind: "action", action: "create", text: lineText + (reminder.title ? "" : " "),
                    label: reminder.title ? I18n.t("palette.cmd.remind").arg(reminder.title)
                                          : I18n.t("palette.cmd.newReminder"), keys: "", sub: ""});
            }
            // An unqualified tracker status is an offer, never a rewrite
            // of a literal note or task search. Keep both sets of results.
            if (!p.expression && !root.chips.length && lf.length >= 2 && lf.length <= 100 && !/[:="]/.test(lf)) {
                if (!root._statusCatalog) root._statusCatalog = AppController.taskFilterValues();
                const statuses = QueryWords.matchingRemoteStatuses(root._statusCatalog, lf);
                if (statuses.length) header(I18n.t("cmd.group.withFilter"));
                for (const match of statuses) {
                    rows.push({kind: "action", action: "byStatus", query: "remote:" + QueryWords.quote(QueryWords.statusWord(match)),
                        label: I18n.t("palette.cmd.status").arg(match), keys: "", sub: ""});
                }
            }
            const leadCmds = cmds.filter(e => (lw.length >= 2 && Match.fold(e.label).indexOf(lw) === 0)
                                           || (lf.length >= 2 && Match.fold(e.label).indexOf(lf) === 0)
                                           || root._aliasRank(lf, e) || e._exact
                || (e.keywords && Match.bodyHit(lineText, e.keywords)));
            if (leadCmds.length > 0) {
                if (!captureText) header(I18n.t("cmd.group.commands"));
                for (const e of leadCmds) rows.push(root._cmdRow(e));
            }
            // The tasks found.
            const page = root._textMatches(words);
            root.textTotal = page.total;
            const found = [];
            for (const t of (page.total ? p.tasks.slice(0, 4) : p.tasks)) {
                // The row ends with when it is due or planned (H2-Command).
                const when = root._quiet || t.archived ? "" : root._dateLabel(t, false) || root._dateLabel(t, true);
                found.push({ kind: "task", taskId: t.id, profileId: AppController.activeProfileId, key: t.key, label: (t.key || t.id) + " · " + t.title,
                             sub: root._quiet ? "" : (t.archived ? I18n.t("cmd.archived") : when),
                             archived: t.archived, category: t.category, keys: "" });
            }
            if (found.length > 0) {
                header(root._quiet ? I18n.t(p.total === 1 ? "cmd.group.task" : "cmd.group.tasksQuiet")
                                   : I18n.t("cmd.group.tasks").arg(p.total));
                for (const e of found) {
                    // Keep the parsed task filter, counts and Ctrl+Enter intact.
                    const point = p.query === "has:draft" ? WorkContext.draftFor(e.taskId) : null;
                    rows.push(point ? Object.assign({}, e, {action:"continueWork", point:point,
                                                            label:point.text + " · " + point.title}) : e);
                }
                if (p.total > found.length)
                    rows.push({ kind: "more", label: I18n.t("cmd.more").arg(p.total - found.length),
                                keys: AppController.keyText("Ctrl+Return"), sub: "" });
            }
            if (!listDrafts) root._addDrafts(rows, words, false);
            root._addTextMatches(rows, page);
            // Never mutate an arbitrary first page or an incomplete filter.
            if (found.length > 0 && found.length === p.total && !AppController.searchProblems(p.query).length) {
                const open = found.filter(e => e.category !== "done" && !e.archived).map(e => e.taskId);
                const acts = [];
                const hasTracker = open.length > 0 && !!AppController.estimateSummary(open).tracked;
                if (open.length > 0) {
                    const key = hasTracker ? "cmd.doneFoundHere" : "cmd.doneFound";
                    acts.push(root._taskAction("doneFound", open, key, "",
                                               { label: I18n.count(open.length, key) }));
                }
                const allBlocked = found.length > 0 && found.every(e => e.category === "blocked" && !e.archived);
                const prog = AppController.statuses.find(st => AppController.statusCategory(st.id) === "prog");
                if (allBlocked && prog)
                    acts.push({ kind: "action", action: "unblock", ids: found.map(e => e.taskId), status: prog.id,
                                label: I18n.count(found.length, hasTracker ? "cmd.found.unblockHere"
                                                                           : "cmd.found.unblock").arg(prog.name),
                                keys: "", sub: "" });
                if (acts.length > 0) {
                    header(root._quiet ? I18n.t(found.length === 1 ? "cmd.group.withIt" : "cmd.group.withThem")
                                       : I18n.t("cmd.group.withFound"));
                    const review = { owner: AppController.activeProfileId, query: p.query, tasks: JSON.stringify(p.tasks) };
                    for (const a of acts) rows.push(Object.assign(a, { review: review }));
                }
            }
            // What to do with this filter.
            const q = p.query;
            if (q.length > 0 && (root.chips.length > 0 || p.tokens.length > 0 || p.expression)) {
                header(I18n.t("cmd.group.withFilter"));
                // The parse already holds the chips' clauses: each once.
                const seen = {};
                const name = p.expression ? q : root.chips.concat(p.tokens).filter(c => !seen[c.clause] && (seen[c.clause] = true))
                    .map(c => root.chipValue(c)).join(" · ");
                rows.push({ kind: "action", action: "saveView", query: q,
                            label: root._quiet ? I18n.t("cmd.saveViewQuiet") : I18n.t("cmd.saveView").arg(name),
                            keys: AppController.keyText("Ctrl+S"), sub: root._quiet ? "" : I18n.t("cmd.saveView.sub") });
                // Bold opens it as a board (the list is Ctrl ↵ in the footer);
                // quiet, with no footer keys, offers the list.
                if (root._quiet)
                    rows.push({ kind: "action", action: "openList", query: q, label: I18n.t("cmd.openList"),
                                keys: AppController.keyText("Ctrl+Return"), sub: "" });
                else
                    rows.push({ kind: "action", action: "openBoard", query: q, label: I18n.t("cmd.openBoard"),
                                keys: I18n.shortcut("view.board"), sub: "" });
            }
            // The task the line opened on, then the commands, then the rest.
            const ctx = p.expression ? [] : root._contextActions(words);
            if (ctx.length > 0) {
                header(I18n.t("cmd.group.selected").arg(root._context.length === 1 ? root._context[0] : root._context.length));
                for (const a of ctx) rows.push(a);
            }
            const restCmds = cmds.filter(e => leadCmds.indexOf(e) < 0);
            const extra = root._unavailable(words);
            if (restCmds.length + extra.length > 0) header(I18n.t("cmd.group.commands"));
            for (const e of extra) rows.push(e);
            for (const e of restCmds) rows.push(root._cmdRow(e));
            const textKeys = new Set(page.rows.map(hit => root._docKey(hit)));
            function newDocument(e) {
                const key = root._docKey(e);
                if (!key) return true;
                if (textKeys.has(key)) return false;
                textKeys.add(key);
                return true;
            }
            // Only what matches by name (DG-081): a word met somewhere in a
            // doc's body is not a result of the line.
            const other = scored.filter(e => e.kind !== "command" && e.kind !== "setting" && !e._bodyOnly && root._nameHit(words, e)
                                             && newDocument(e)
                                             && !(e.kind === "task" && e.profileId === AppController.activeProfileId))
                .slice(0, 20);
            // Another profile's tasks under a header that says so, not under
            // "Notes, docs, people" (A1-16).
            const elsewhere = other.filter(e => e.kind === "task");
            // Meetings under their own header, not "Notes, docs, people"
            // (a-31).
            const meetings = other.filter(e => e.kind === "event");
            const rest = other.filter(e => e.kind !== "task" && e.kind !== "event");
            // Words met only inside notes: the full text is one Enter away in
            // the notes list (DG-081), not a junk task (A4-8). It sits in the
            // same group as a note found by name: one header, not two.
            const typed = raw.trim();
            const offerNotes = page.rows.some(e => e.kind === "note" && e.profileId === AppController.activeProfileId);
            if (rest.length > 0 || offerNotes) header(I18n.t("cmd.group.other"));
            for (const e of rest) rows.push(Object.assign({}, e, { keys: "" }));
            if (offerNotes) {
                rows.push({ kind: "action", action: "searchNotes", text: words, keys: "", sub: "",
                            label: I18n.t("cmd.searchHere").arg(words) });
                if (!captureText && !found.length && !rows.some(r => r.kind === "devutil")) rows.push({ kind: "action", action: "create", text: typed, keys: "", sub: "",
                            label: I18n.t("cmd.createRow").arg(typed) });
            }
            if (meetings.length > 0) header(I18n.t("cmd.group.meetings"));
            for (const e of meetings) rows.push(Object.assign({}, e, { keys: "" }));
            if (elsewhere.length > 0) header(I18n.t("cmd.group.otherProfiles"));
            for (const e of elsewhere) rows.push(Object.assign({}, e, { keys: "" }));
            // Nothing found: the same keys in the other keyboard layout
            // ("gjxbybnm" is "починить") before offering a task (A4-20).
            if (rows.length === 0 && root.chips.length === 0) {
                const swapped = Match.swapLayout(typed);
                if (swapped.length > 0) {
                    const p2 = AppController.commandLine(swapped, 20);
                    const alt = [];
                    for (const t of p2.tasks)
                        alt.push({ kind: "task", taskId: t.id, key: t.key, label: (t.key || t.id) + " · " + t.title, sub: "",
                                   archived: t.archived, category: t.category, keys: "" });
                    const altWords = p2.text || "";
                    if (altWords.length > 0)
                        for (const e of root._filterAndScore(altWords, fastOpts))
                            if (!e._bodyOnly && root._nameHit(altWords, e) && !(e.kind === "task")) alt.push(Object.assign({}, e, { keys: "" }));
                    if (alt.length > 0) {
                        header(I18n.t("cmd.group.otherLayout").arg(swapped));
                        for (const e of alt.slice(0, 20)) rows.push(e);
                        rows.push({ kind: "action", action: "create", text: typed, keys: "", sub: "",
                                    label: I18n.t("cmd.createRow").arg(typed) });
                    }
                }
            }
            // Nothing at all: make it a task.
            if (rows.length === 0)
                rows.push({ kind: "create", label: I18n.t("cmd.create").arg(typed), text: typed,
                            keys: AppController.keyText("Return"), sub: "" });
        }
        root._setRows(rows, free);
    }
    function _setRows(rows, free) {
        const matches = [];
        for (const r of rows) {
            if (r.header) continue;
            r._idx = matches.length;
            matches.push(r);
        }
        root._rows = rows;
        root._matches = matches;
        // On an empty line the actions for the task under the cursor come
        // first, and an impatient Enter marked it Done (IDIOT-SHELL-8): the
        // selection starts below them, on a recent or a command.
        // Continue is a destination. It is safe to open with Enter even if
        // other rows above it would change the selected task.
        root._selectedIdx = free.length === 0 && root.chips.length === 0 && !root._commandsOnly()
            ? matches.findIndex(m => !m.off && (m.kind !== "action" || m.action === "continueWork")) : 0;
    }

    function _move(step) {
        if (root._matches.length === 0) return;
        let i = root._selectedIdx;
        for (let n = 0; n < root._matches.length; n++) {
            i = Math.max(0, Math.min(root._matches.length - 1, i + step));
            if (!root._matches[i].off) break;
        }
        root._selectedIdx = i;
    }

    function _runAction(e) {
        const ids = e.ids || [];
        switch (e.action) {
        case "done": case "doneFound": AppController.toggleDone(ids); break;
        case "unblock": for (const id of ids) AppController.moveTaskTo(id, e.status, ""); break;
        case "schedule": case "due":
            root.scheduleRequested(ids, e.action === "due" ? "due" : "scheduled");
            break;
        case "timer":
            if (ids.length === 1) TaskTimer.request(root.contentItem.Window.window, ids[0], true);
            break;
        case "copyId":
            AppController.copyToClipboard(ids.map(id => AppController.displayKey(id)).join(", "));
            AppController.showToast(I18n.t("settings.theme.copied"));
            break;
        case "external": if (ids.length > 0) AppController.openTaskExternal(ids[0]); break;
        case "branch": if (ids.length > 0) AppController.createBranchForTask(ids[0]); break;
        case "archive":
            if (ids.length > 1) {
                const current = Array.from(AppController.selectedTaskIds);
                if (ids.length !== current.length || !ids.every((id, i) => current[i] === id)
                        || root._hasArchived !== (AppController.selectedArchivedCount() > 0)) {
                    AppController.showToast(I18n.t("cmd.resultsChanged"));
                    break;
                }
                AppController.setSelectedTasksArchived(!root._hasArchived);
            } else if (ids.length === 1) {
                const t = AppController.taskById(ids[0]);
                if (t && t.id) AppController.setArchived(t.id, !t.archived);
            }
            break;
        case "byStatus": root.queryRequested(e.query, "list", false); break;
        case "saveView": root.requestQuery("save"); break;
        case "openBoard": root.requestQuery("board"); break;
        case "openList": root.requestQuery("list"); break;
        case "searchNotes":
            AppController.currentView = "notes";
            root.searchNotes(e.text);
            break;
        case "create": root.createRequested(e.text); break;
        case "moveProfile": root.moveToProfileRequested(ids); break;
        }
    }

    function activateSelected() {
        const e = root._matches[root._selectedIdx];
        if (!e || e.off) return;
        if (e.action === "continueWork") {
            const point = e.point;
            root.close();
            WorkContext.open(point);
            return;
        }
        if (e.action === "resumeDraft") {
            const draft = e.draft;
            root.close();
            root.resumeDraft(draft);
            return;
        }
        if (e.action === "pageText") { root._pageText(e.offset); return; }
        if (e.action === "pageMemory") { root._pageMemory(e.offset); return; }
        if (e.action === "allMemory") { root.openWith("seen " + root._memoryQuery); return; }
        if (e.kind === "action") {
            if (e.review) {
                const current = AppController.commandLine(root._fullText(), 50);
                if (e.review.owner !== AppController.activeProfileId || e.review.query !== current.query
                        || current.total !== current.tasks.length || e.review.tasks !== JSON.stringify(current.tasks)
                        || AppController.searchProblems(current.query).length) {
                    root._rebuild();
                    AppController.showToast(I18n.t("cmd.resultsChanged"));
                    return;
                }
            }
            if (["saveView", "openBoard", "openList"].indexOf(e.action) >= 0) {
                root._runAction(e);
                return;
            }
            root.close();
            root._runAction(e);
            return;
        }
        if (e.kind === "more") {
            root.showAllAsList();
            return;
        }
        if (e.kind === "create") {
            root.close();
            root.createRequested(e.text);
            return;
        }
        root._activate(e);
    }
    // Ctrl+Enter: everything found, in Tasks as a list.
    function showAllAsList() {
        root.requestQuery("list");
    }
    function requestQuery(mode) {
        const q = root._parse.query || "";
        if (q.length === 0) return;
        const includeArchived = !!root._parse.hasArchived;
        root.close();
        root.queryRequested(q, mode, includeArchived);
    }

    onAboutToShow: {
        root.textOffset = 0;
        root._statusCatalog = null;
        const provider = root.contextProvider;
        root._context = Array.from(typeof provider === "function" ? provider() : []);
        root._allDone = root._context.length > 0 && root._context.every(id => {
            const t = AppController.taskById(id);
            return t && t.id && AppController.statusCategory(t.status) === "done";
        });
        root._hasArchived = root._context.length > 1 && AppController.selectedArchivedCount() > 0;
        root._loadEntries();
        root._snapshotDrafts();
        root._sync = true;
        root.chips = [];
        searchField.text = root._initial;
        root._initial = "";
        root._sync = false;
        // A query handed in whole ("статус:заблок p0 оформ") shows as chips
        // the way typing it would (DG-080).
        if (!root.commitTokens(true)) root._rebuild();
        root._takeKeyboard();
        Qt.callLater(root._takeKeyboard);
    }
    // The field holds the keyboard the moment the palette is open, in the
    // same key press as Ctrl+K (acceptance 2026-10-20, idiot test): taken a
    // tick later, letters typed right after Ctrl+K reached the board behind
    // it as Vim keys (j, k moved its cursor) whenever the opening was slow
    // (a Debug build, a big profile). A tick later it is taken again, should
    // something have moved it meanwhile.
    onOpened: root._takeKeyboard()
    onClosed: {
        root._entries = [];
        root._statusCatalog = null;
        root._settingIndex = null;
        root._cancelMemory();
        root._drafts = [];
        root._withinDocument = null;
        root._textQuery = "";
        if (root.memoryMode || root._matches.some(row => row.draft || row.kind === "devutil" || row.kind === "seen")) {
            root._sync = true;
            searchField.clear();
            root._sync = false;
            root._rows = [];
            root._matches = [];
            root._parse = { tokens: [], text: "", tasks: [], total: 0, query: "" };
        }
    }
    function _takeKeyboard() {
        if (!root.visible || searchField.activeFocus) return;
        searchField.forceActiveFocus();
        searchField.cursorPosition = searchField.text.length;
    }

    // Ctrl+K again closes it (APP-267).
    Shortcut {
        sequences: [AppController.shortcuts.length >= 0 ? AppController.shortcutFor("palette.open") : "",
                    AppController.shortcutFor("palette.open.alt")]
        context: Qt.WindowShortcut
        enabled: root.opened
        onActivated: root.close()
        onActivatedAmbiguously: root.close()
    }

    background: ModalSurface {}

    contentItem: RowLayout {
        spacing: 0

        Item {
            Layout.minimumWidth: 0
            Layout.fillWidth: true
            Layout.fillHeight: true

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                // Keep the caret on screen as long filters wrap onto more lines.
                Item {
                    Layout.fillWidth: true
                    id: inputRow
                    implicitHeight: Math.max(Theme.px(52), queryArea.implicitHeight + 2 * Theme.spXl)
                    Rectangle {
                        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                        height: 1; color: Theme.border
                    }
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: root._quiet ? Theme.px(18) : Theme.sp2xl
                        anchors.rightMargin: Theme.sp2xl
                        spacing: Theme.spMd
                        PillButton {
                            objectName: "cmd-back-to-results"
                            visible: !!root._withinDocument
                            small: true
                            text: "‹ " + I18n.t("cmd.text.allResults")
                            keyHint: "Esc"
                            onClicked: root._leaveSections()
                        }
                        Icon {
                            objectName: "cmd-prompt"
                            visible: !root._withinDocument && (!root._quiet || root._commandsOnly())
                            name: root._commandsOnly() ? "chevron-right" : "search"
                            size: Theme.iconSize
                            color: Theme.textMuted
                        }
                        Flickable {
                            id: queryArea
                            objectName: "cmd-input-area"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.alignment: Qt.AlignVCenter
                            implicitHeight: Math.min(inputFlow.implicitHeight, Math.max(searchField.height, root._heightLimit / 4))
                            clip: true
                            contentHeight: inputFlow.implicitHeight
                            contentWidth: width
                            boundsBehavior: Flickable.StopAtBounds
                            interactive: contentHeight > height
                            flickableDirection: Flickable.VerticalFlick
                            onContentHeightChanged: Qt.callLater(keepCaretVisible)
                            onHeightChanged: Qt.callLater(keepCaretVisible)
                            function keepCaretVisible() {
                                if (searchField.activeFocus)
                                    contentY = Math.max(0, contentHeight - height);
                            }
                            ScrollBar.vertical: ThinScrollBar {}
                            Flow {
                                id: inputFlow
                                width: queryArea.width
                                spacing: Theme.spSm
                                Repeater {
                                    id: chipRep
                                    model: root.chips
                                    delegate: PropertyChip {
                                        id: chip
                                        required property var modelData
                                        required property int index
                                        objectName: "cmd-chip-" + chip.index
                                        width: Math.min(implicitWidth, Math.max(0, inputFlow.width))
                                        small: !root._quiet
                                        removable: true
                                        // Plain chips; × only under the pointer (sheet H2/Q-Command, R4-078).
                                        removeOnHover: true
                                        key: root.chipKey(chip.modelData)
                                        value: root.chipValue(chip.modelData)
                                        tone: root.chipTone(chip.modelData)
                                        onRemoved: root.removeChip(chip.index)
                                    }
                                }
                                TextField {
                                    id: searchField
                                    objectName: "cmd-field"
                                    ContextMenu.menu: TextEditMenu { editor: searchField }
                                    // The rest of the chips' row, or a row of its own.
                                    readonly property Item _lastChip: chipRep.count > 0 ? chipRep.itemAt(chipRep.count - 1) : null
                                    readonly property real _after: _lastChip ? _lastChip.x + _lastChip.width + inputFlow.spacing : 0
                                    width: inputFlow.width - _after >= Theme.px(200) ? inputFlow.width - _after : inputFlow.width
                                    height: root._quiet ? Theme.chipH : Theme.chipHSmall
                                    topPadding: 0; bottomPadding: 0
                                    leftPadding: Theme.sp2xs
                                    verticalAlignment: TextInput.AlignVCenter
                                    placeholderText: root.chips.length > 0 ? "" : I18n.t("cmd.placeholder")
                                    background: Item {}
                                    color: Theme.text
                                    placeholderTextColor: Theme.textDim
                                    font.pixelSize: root._quiet ? Theme.typeStep(1) : Theme.typeStep(2)
                                    selectByMouse: true
                                    onActiveFocusChanged: if (activeFocus) queryArea.keepCaretVisible()
                                    onTextChanged: {
                                        if (root._sync) return;
                                        queryArea.keepCaretVisible();
                                        root._withinDocument = null;
                                        root.textOffset = 0;
                                        if (!root.commitTokens(false)) root._rebuild();
                                    }
                                    Keys.onDownPressed: root._move(1)
                                    Keys.onUpPressed: root._move(-1)
                                    Keys.onTabPressed: (event) => {
                                        event.accepted = root.commitTokens(true);
                                    }
                                    Keys.onPressed: (event) => {
                                        if (root._withinDocument && (event.key === Qt.Key_Escape
                                                || (event.key === Qt.Key_Left && event.modifiers === Qt.AltModifier))) {
                                            root._leaveSections();
                                            event.accepted = true;
                                            return;
                                        }
                                        if (event.key === Qt.Key_Right && root._selectedEntry && root._selectedEntry.sectionCount
                                                && (event.modifiers === Qt.AltModifier || (event.modifiers === Qt.NoModifier
                                                    && !searchField.selectedText && searchField.cursorPosition === searchField.length))) {
                                            root._showSections(root._selectedEntry);
                                            event.accepted = true;
                                            return;
                                        }
                                        if (searchField.inputMethodComposing) return;
                                        const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter;
                                        if (enter && event.isAutoRepeat) {
                                            event.accepted = true;
                                            return;
                                        }
                                        if (event.key === Qt.Key_PageUp || event.key === Qt.Key_PageDown) {
                                            const step = event.key === Qt.Key_PageUp ? -1 : 1;
                                            if ((event.modifiers & Qt.ControlModifier) && root.memoryMode)
                                                root._pageMemory(root.memoryOffset + step * root.memoryPageSize);
                                            else if (event.modifiers & Qt.ControlModifier)
                                                root._pageText(root.textOffset + step * root.textPageSize);
                                            else root._move(step * 5);
                                            event.accepted = true;
                                        } else if (enter && (event.modifiers & Qt.ControlModifier)) {
                                            root.showAllAsList();
                                            event.accepted = true;
                                        } else if (enter) {
                                            root.activateSelected();
                                            event.accepted = true;
                                        } else if (event.key === Qt.Key_D && (event.modifiers & Qt.ControlModifier)
                                                   && root._selectedEntry && root._selectedEntry.kind === "task") {
                                            if (!event.isAutoRepeat) root._toggleSelectedDone(root._selectedEntry.taskId);
                                            event.accepted = true;
                                        } else if (event.key === Qt.Key_T && (event.modifiers & Qt.ControlModifier)
                                                   && root._selectedEntry && root._selectedEntry.kind === "task") {
                                            if (!event.isAutoRepeat) root._toggleSelectedTimer(root._selectedEntry.taskId);
                                            event.accepted = true;
                                        } else if (event.key === Qt.Key_S && (event.modifiers & Qt.ControlModifier)) {
                                            root.requestQuery("save");
                                            event.accepted = true;
                                        } else if (event.key === Qt.Key_Backspace && searchField.text.length === 0
                                                   && root.chips.length > 0) {
                                            root.removeChip(root.chips.length - 1);
                                            event.accepted = true;
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Results, in groups.
                ListView {
                    id: resultsView
                    objectName: "cmd-results"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 0
                    Layout.preferredHeight: root._resultsHeight
                    clip: true
                    model: root._rows
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ThinScrollBar {}
                    topMargin: Theme.spSm
                    bottomMargin: Theme.spSm
                    Connections {
                        target: root
                        function on_SelectedIdxChanged() {
                            const e = root._matches[root._selectedIdx];
                            if (!e) return;
                            const i = root._rows.indexOf(e);
                            if (i >= 0) resultsView.positionViewAtIndex(i, ListView.Contain);
                        }
                    }

                    delegate: Item {
                        id: rowItem
                        required property var modelData
                        readonly property bool selected: !rowItem.modelData.header && rowItem.modelData._idx === root._selectedIdx
                        // Nothing found: two centred lines, not a row (R3-135).
                        readonly property bool isCreate: rowItem.modelData.kind === "create"
                        readonly property bool narrow: width < Theme.px(516)
                        readonly property string secondary: rowItem.modelData.note || rowItem.modelData.sub || ""
                        width: ListView.view.width
                        height: rowItem.modelData.header ? headText.implicitHeight + Theme.spLg + Theme.spXs
                              : rowItem.isCreate ? Theme.px(120) - 2 * Theme.spSm
                              : Math.max(Theme.px(36), rowTitle.implicitHeight + 2 * Theme.spMd)
                        Column {
                            objectName: "cmd-nothing"
                            visible: rowItem.isCreate
                            anchors.centerIn: parent
                            width: Math.max(0, parent.width - 2 * Theme.sp2xl)
                            spacing: Theme.spXs
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: rowItem.isCreate ? I18n.t("cmd.nothingFor").arg(rowItem.modelData.text) : ""
                                textFormat: Text.PlainText
                                elide: Text.ElideMiddle
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsMd
                            }
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: rowItem.isCreate ? I18n.t("cmd.createLine").arg(AppController.keyText("Return")).arg(rowItem.modelData.text) : ""
                                textFormat: Text.PlainText
                                elide: Text.ElideMiddle
                                color: createCA.hovered ? Theme.textMuted : Theme.textDim
                                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsMd
                                ClickArea {
                                    id: createCA
                                    label: parent.text
                                    onActivated: {
                                        root._selectedIdx = rowItem.modelData._idx;
                                        root.activateSelected();
                                    }
                                }
                            }
                        }

                        Text {
                            id: headText
                            visible: rowItem.modelData.header === true
                            anchors.left: parent.left; anchors.leftMargin: Theme.sp2xl
                            anchors.bottom: parent.bottom; anchors.bottomMargin: Theme.spXs
                            textFormat: Text.PlainText
                            anchors.right: parent.right; anchors.rightMargin: Theme.sp2xl
                            elide: Text.ElideRight
                            text: rowItem.modelData.header ? rowItem.modelData.label : ""
                            color: root._quiet ? Theme.textDim : Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                        Rectangle {
                            visible: !rowItem.modelData.header && !rowItem.isCreate
                            anchors.fill: parent
                            anchors.leftMargin: Theme.spSm; anchors.rightMargin: Theme.spSm
                            radius: Theme.radiusMd
                            color: rowItem.selected ? Theme.rowHighlight : "transparent"
                            // The selected row's marker (bold): a bright line on
                            // its left edge, 3:1 against the panel.
                            Rectangle {
                                objectName: "palette-row-marker"
                                visible: rowItem.selected && !root._quiet
                                anchors.left: parent.left
                                anchors.top: parent.top; anchors.bottom: parent.bottom
                                width: 2
                                color: Theme.focusRing
                            }
                            RowLayout {
                                z: 1
                                anchors.fill: parent
                                anchors.leftMargin: Theme.spMd; anchors.rightMargin: Theme.spMd
                                spacing: Theme.spMd
                                Column {
                                    id: rowTitle
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: Theme.sp2xs
                                    Text {
                                        id: rowLabel
                                        width: parent.width
                                        text: rowItem.modelData.label || ""
                                        textFormat: Text.PlainText
                                        color: rowItem.modelData.off || rowItem.modelData.archived ? Theme.textDim
                                             : rowItem.selected || !root._quiet ? Theme.text : Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsMd
                                        font.weight: rowItem.modelData.kind === "task" && !root._quiet ? Theme.fwTitle : Theme.fwBody
                                        elide: Text.ElideRight
                                        maximumLineCount: rowItem.narrow ? 2 : 1
                                        wrapMode: rowItem.narrow ? Text.Wrap : Text.NoWrap
                                    }
                                    Text {
                                        visible: text.length > 0
                                        width: parent.width
                                        textFormat: Text.StyledText
                                        text: rowItem.modelData._snippet || ""
                                        color: Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsSm
                                        elide: Text.ElideRight
                                        maximumLineCount: 1
                                    }
                                    Text {
                                        visible: rowItem.narrow && !!text
                                        width: parent.width
                                        textFormat: Text.PlainText
                                        text: rowItem.secondary
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsXs
                                        color: Theme.textMuted
                                        elide: Text.ElideRight
                                    }
                                }
                                Text {
                                    visible: !rowItem.narrow && !!text
                                    Layout.maximumWidth: Math.min(Theme.px(260), rowItem.width * 0.3)
                                    textFormat: Text.PlainText
                                    text: rowItem.secondary
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                    elide: Text.ElideRight
                                }
                                Text {
                                    visible: !!rowItem.modelData.kind && rowItem.modelData.kind !== "task"
                                             && rowItem.modelData.kind !== "action" && rowItem.modelData.kind !== "command"
                                             && rowItem.modelData.kind !== "more" && rowItem.modelData.kind !== "create"
                                             && rowItem.modelData.kind !== "note" && rowItem.modelData.kind !== "docPage"
                                             && rowItem.modelData.kind !== "event"
                                    textFormat: Text.PlainText
                                    text: rowItem.modelData.kind ? root._kindLabel(rowItem.modelData.kind) : ""
                                    color: Theme.textDim
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                }
                                PillButton {
                                    objectName: "cmd-matching-sections"
                                    visible: Number(rowItem.modelData.sectionCount || 0) > 1
                                    small: true
                                    text: visible ? I18n.count(rowItem.modelData.sectionCount, "cmd.text.sections") + " ›" : ""
                                    actionHint: I18n.t("cmd.text.sectionsTip")
                                    keyHint: rowItem.narrow ? "" : "→"
                                    onClicked: root._showSections(rowItem.modelData)
                                }
                                // Shortcuts stay stable as selection moves.
                                Text {
                                    Layout.minimumWidth: 0
                                    Layout.maximumWidth: Math.max(0, rowItem.width * 0.21)
                                    elide: Text.ElideRight
                                    horizontalAlignment: Text.AlignRight
                                    textFormat: Text.PlainText
                                    text: root._k(rowItem.modelData.keys)
                                    visible: !rowItem.modelData.sectionCount && text.length > 0 && !rowItem.narrow
                                    color: root._quiet ? Theme.textDim : Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: Theme.fsXs
                                }
                            }
                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                enabled: !rowItem.modelData.off
                                // A rebuilt list can appear under a stationary mouse after typing.
                                // Only a deliberate move should replace a keyboard selection.
                                onPositionChanged: root._selectedIdx = rowItem.modelData._idx
                                onClicked: {
                                    root._selectedIdx = rowItem.modelData._idx;
                                    root.activateSelected();
                                }
                            }
                        }
                    }

                    // Empty state: nothing typed yet, or nothing found.
                    EmptyState {
                        objectName: "palette-empty"
                        visible: root._matches.length === 0
                        anchors.centerIn: parent
                        width: Math.min(parent.width - 2 * Theme.sp3xl, Theme.px(380))
                        compact: true
                        title: root.memoryMode ? I18n.t("cmd.group.errorMemory") :
                               searchField.text.length === 0 ? I18n.t("palette.empty.start") : I18n.t("palette.empty.miss")
                        line: root.memoryMode ? I18n.t(root.memoryBusy ? "cmd.memory.working"
                                : root._memoryQuery ? "cmd.memory.none" : "cmd.memory.empty") :
                              searchField.text.length === 0 ? "" : I18n.t("palette.empty.missHint")
                    }
                }

                // The footer. Bold: the keys (↵ выполнить · Tab · Ctrl ↵);
                // quiet: the language in one line. Tab's offer replaces both.
                Item {
                    Layout.fillWidth: true
                    id: footer
                    implicitHeight: footText.implicitHeight + (root._quiet ? Theme.spMd + Theme.spLg : 2 * Theme.spMd)
                    Rectangle {
                        visible: !root._quiet
                        anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                        height: 1; color: Theme.border
                    }
                    Text {
                        id: footText
                        objectName: "cmd-hints"
                        anchors.left: parent.left; anchors.leftMargin: root._quiet ? Theme.px(18) : Theme.sp2xl
                        anchors.right: parent.right; anchors.rightMargin: Theme.sp2xl
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.verticalCenterOffset: root._quiet ? -Theme.spXs : 0
                        readonly property var pending: root._parse.tokens
                            ? root._parse.tokens.filter(t => !root.chips.some(c => c.clause === t.clause)) : []
                        function k(key) {
                            return "<b><font face=\"" + Theme.fontMono + "\" color=\"" + Theme.text + "\">" + key + "</font></b>";
                        }
                        textFormat: pending.length > 0 ? Text.PlainText : Text.StyledText
                        text: pending.length > 0
                              ? I18n.t("cmd.tabHint").arg(pending.map(t => root.chipKey(t) + " " + root.chipValue(t)).join(" · "))
                              : root._quiet ? I18n.t("cmd.quietHint").replace(/</g, "&lt;").replace(/>/g, "&gt;")
                              : hints()
                        function hints() {
                            const e = root._selectedEntry;
                            const hints = [];
                            if (e && !e.off && e.kind !== "create") {
                                const opens = ["task", "note", "event", "person", "docPage", "setting"].includes(e.kind);
                                hints.push(k("↵") + " " + I18n.t(opens ? "cmd.hint.open" : "cmd.hint.run"));
                            }
                            if (root._parse.query && Number(root._parse.total) > 0)
                                hints.push(k(root._k(AppController.keyText("Ctrl+Return"))) + " " + I18n.t("cmd.hint.list"));
                            if (!hints.length || (e && e.kind === "create"))
                                hints.push(k("Esc") + " " + I18n.t(root._withinDocument ? "cmd.hint.back" : "cmd.hint.close"));
                            return hints.join("&nbsp;&nbsp;&nbsp;&nbsp;");
                        }
                        color: root._quiet ? Theme.textDim : Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        elide: Text.ElideRight
                    }
                }
            }
        }

        // Keep the search field and the selected row in place as the pointer
        // crosses from results into a preview, even for long notes and checklists.
        Flickable {
            id: side
            objectName: "cmd-syntax"
            visible: root._cardFits
            Layout.preferredWidth: root._cardW
            Layout.minimumWidth: root._cardW
            Layout.fillHeight: true
            Layout.topMargin: 1
            Layout.bottomMargin: 1
            contentWidth: width
            contentHeight: (root._showPreview ? prevCol.implicitHeight : synCol.implicitHeight) + 2 * Theme.sp2xl
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            ScrollBar.vertical: ThinScrollBar {}
            Connections {
                target: root
                function on_SelectedEntryChanged() { side.contentY = 0; }
            }
            Rectangle {
                x: 0
                y: side.contentY
                width: 1
                height: side.height
                color: Theme.border
            }
            ColumnLayout {
                id: prevCol
                objectName: "cmd-preview"
                visible: root._showPreview
                x: Theme.sp2xl
                y: Theme.sp2xl
                width: Math.max(0, side.width - 2 * Theme.sp2xl)
                spacing: Theme.spLg
                readonly property var entry: root._cardFits && root._showPreview && root._selectedEntry || ({})
                readonly property bool isTask: entry.kind === "task" && (!entry.profileId || entry.profileId === AppController.activeProfileId)
                readonly property bool isNote: entry.kind === "note"
                readonly property var taskData: {
                    return root._previewRev >= 0 && isTask && entry.taskId ? (AppController.taskById(entry.taskId) || ({})) : ({});
                }
                readonly property var checklistItems: {
                    return root._previewRev >= 0 && isTask && entry.taskId ? AppController.taskChecklist(entry.taskId) : [];
                }
                readonly property string noteContent: {
                    if (root._previewRev < 0 || !isNote || !entry.noteId) return "";
                    if (entry.matchLine !== undefined || (entry.profileId && entry.profileId !== AppController.activeProfileId))
                        return entry.body || "";
                    return AppController.noteBody(entry.noteId);
                }
                readonly property bool isDone: isTask && taskData.id
                                               ? AppController.statusCategory(taskData.status || "") === "done"
                                               : false
                readonly property string columnName: {
                    if (!prevCol.isTask || !prevCol.taskData.status) return "";
                    const status = AppController.statuses.find(st => st.id === prevCol.taskData.status);
                    return status ? status.name : String(prevCol.taskData.status);
                }
                readonly property string due: prevCol.isTask ? root._dateLabel(prevCol.taskData, false) : ""
                readonly property string plan: prevCol.isTask && !TaskDates.sameSlot(prevCol.taskData.dueAt,
                    prevCol.taskData.dueHasTime, prevCol.taskData.scheduledAt, prevCol.taskData.scheduledHasTime)
                    ? root._dateLabel(prevCol.taskData, true) : ""
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spSm
                    StatusRing {
                        visible: prevCol.isTask && !!prevCol.taskData.status
                        category: visible ? AppController.statusCategory(prevCol.taskData.status) : "todo"
                        size: Theme.fsSm
                    }
                    Text {
                        objectName: "cmd-preview-meta"
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: prevCol.taskData.reminder ? I18n.t("eventLog.src.reminder") + " · "
                                  + TaskDates.reminderText(prevCol.taskData.remindAt, AppController.today)
                            : prevCol.isTask ? [prevCol.entry.key || prevCol.taskData.externalKey || prevCol.taskData.id,
                                  prevCol.taskData.archived ? I18n.t("cmd.archived") : prevCol.columnName].filter(Boolean).join("  ·  ")
                            : prevCol.entry.sub || I18n.t("cmd.preview.note")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        elide: Text.ElideMiddle
                    }
                    Text {
                        visible: prevCol.isTask && Theme.priorityShown(prevCol.taskData.priority)
                        textFormat: Text.PlainText
                        text: prevCol.taskData.priority || ""
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.fsSm
                        color: Theme.priorityInk(text)
                    }
                }
                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: prevCol.isTask ? prevCol.taskData.title || prevCol.entry.label || "" : prevCol.entry.label || ""
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsLg
                    font.weight: Theme.fwHeading
                }
                Repeater {
                    model: [prevCol.due, prevCol.plan, String(prevCol.taskData.branch || "")]
                    delegate: RowLayout {
                        id: fact
                        required property int index
                        required property string modelData
                        objectName: "cmd-preview-fact-" + index
                        visible: fact.modelData.length > 0
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        Icon {
                            name: fact.index === 0 ? "flag" : fact.index === 1 ? "calendar" : "branch"
                            size: Theme.fsSm
                            color: factLabel.color
                        }
                        Text {
                            id: factLabel
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: fact.modelData
                            font.family: fact.index === 2 ? Theme.fontMono : Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            elide: fact.index === 2 ? Text.ElideMiddle : Text.ElideRight
                            color: fact.index === 0 && !prevCol.isDone && !prevCol.taskData.archived
                                   && TaskDates.daysFrom(prevCol.taskData.dueAt, AppController.today) < 0
                                   ? Theme.danger : Theme.textMuted
                            Accessible.name: fact.index === 2 ? I18n.t("cmd.preview.branch") + " " + text : text
                        }
                    }
                }
                Text {
                    Layout.fillWidth: true
                    visible: prevCol.isTask && String(prevCol.taskData.desc || "").trim().length > 0
                    textFormat: Text.PlainText
                    text: String(prevCol.taskData.desc || "").trim().slice(0, 220)
                    wrapMode: Text.Wrap
                    maximumLineCount: 4
                    elide: Text.ElideRight
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    visible: prevCol.isTask && prevCol.checklistItems.length > 0
                    spacing: Theme.spSm
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: I18n.t("cmd.preview.checklist") + "  " + prevCol.checklistItems.filter(c => c.done).length
                              + "/" + prevCol.checklistItems.length
                        elide: Text.ElideRight
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    Repeater {
                        // Include the first unfinished step even after a long run of completed ones.
                        model: {
                            const items = prevCol.checklistItems;
                            const next = items.findIndex(c => !c.done);
                            const start = Math.max(0, Math.min(next - 1, items.length - 3));
                            return items.slice(start, start + 3);
                        }
                        delegate: Text {
                            id: pvStep
                            required property var modelData
                            required property int index
                            objectName: "cmd-preview-step-" + pvStep.index
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: pvStep.modelData.text || ""
                            leftPadding: previewMark.width + Theme.spSm
                            font.strikeout: !!pvStep.modelData.done
                            ChecklistMark {
                                id: previewMark
                                objectName: "cmd-preview-mark-" + pvStep.index
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                done: !!pvStep.modelData.done
                                size: Theme.fsXs
                            }
                            color: pvStep.modelData.done ? Theme.textDim : Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            elide: Text.ElideRight
                        }
                    }
                }
                Text {
                    Layout.fillWidth: true
                    visible: prevCol.isNote && prevCol.noteContent.trim().length > 0
                    textFormat: Text.PlainText
                    text: prevCol.noteContent.trim().slice(0, 320)
                    wrapMode: Text.Wrap
                    maximumLineCount: 8
                    elide: Text.ElideRight
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                Flow {
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spXs
                    spacing: Theme.spXs
                    PillButton {
                        primary: true
                        small: true
                        objectName: "cmd-preview-open"
                        text: I18n.t("cmd.preview.open")
                        onClicked: root.activateSelected()
                    }
                    PillButton {
                        objectName: "cmd-preview-done"
                        visible: prevCol.isTask && !!prevCol.taskData.id
                        small: true
                        text: I18n.t(IntegrationActivity.taskCompletionKey(prevCol.taskData, prevCol.isDone, true))
                        onClicked: root._toggleSelectedDone(prevCol.entry.taskId)
                    }
                    PillButton {
                        objectName: "cmd-preview-timer"
                        visible: prevCol.isTask && !!prevCol.taskData.id
                        small: true
                        text: prevCol.taskData.isTiming ? I18n.t("cmd.preview.timerStop") : I18n.t("cmd.preview.timerStart")
                        onClicked: root._toggleSelectedTimer(prevCol.entry.taskId)
                    }
                }
            }
            ColumnLayout {
                id: synCol
                visible: !root._showPreview
                x: Theme.sp2xl
                y: Theme.sp2xl
                width: Math.max(0, side.width - 2 * Theme.sp2xl)
                spacing: 0
                Text {
                    textFormat: Text.PlainText
                    text: I18n.t("cmd.syntax.title")
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    font.weight: Theme.fwHeading
                }
                Text {
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spXs
                    Layout.bottomMargin: Theme.spLg
                    textFormat: Text.PlainText
                    text: I18n.t("cmd.syntax.intro")
                    wrapMode: Text.WordWrap
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                Repeater {
                    model: ["priority", "when", "due", "label", "status", "ticket", "commands"]
                    delegate: Item {
                        id: syn
                        required property string modelData
                        Layout.fillWidth: true
                        implicitHeight: synRow.implicitHeight + 2 * Theme.spSm
                        RowLayout {
                            id: synRow
                            anchors.left: parent.left; anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Theme.spLg
                            Text {
                                Layout.preferredWidth: Theme.px(128)
                            wrapMode: Text.Wrap
                                textFormat: Text.PlainText
                                text: I18n.t("cmd.syntax." + syn.modelData + ".example")
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: Theme.fsSm
                            }
                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: I18n.t("cmd.syntax." + syn.modelData)
                                wrapMode: Text.WordWrap
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                            }
                        }
                        Rectangle {
                            anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                            height: 1
                            color: Theme.border
                            opacity: 0.6
                        }
                    }
                }
            }
        }
    }
}
