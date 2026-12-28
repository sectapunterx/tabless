pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp

// The guide ("С чего начать", Settings → Help; Ctrl K "welcome.replay"),
// rebuilt after dogfood 2026-10-20 #12: it was a wall of paragraphs and not
// searchable. Now short parts: a contents list on the left, a search field
// on top (as in Settings), and each part is one line on what it is, the keys
// that run it and a few bullets, with "Show" taking you there.
//
// Keys: "/" or Ctrl+F — search; ↑/↓ — move through the parts; Enter — go to
// the part's screen; Esc — clear the search, then close.
FocusScope {
    id: root

    // A part was picked: the reader scrolls to it (kept for SettingsView).
    signal anchorRequested(string objectName)
    // Only the explicitly allowed help destinations are dispatched by SettingsView.
    signal showRequested(string target)
    // Esc with nothing left to clear.
    signal closeRequested()

    implicitWidth: Theme.px(760)
    implicitHeight: Theme.px(600)
    readonly property bool compact: width < Theme.px(490)
    focus: true

    // The guide is written in both languages side by side; the one shown
    // follows I18n.lang, and switching repaints it.
    function tr2(en, ru) { return I18n.lang === "ru" ? ru : en; }
    // A key chip shows the live binding, so a rebind cannot leave the guide
    // naming the wrong keys.
    function kbd(id) { return AppController.shortcutText(id); }

    // ── The parts ────────────────────────────────────────────────────
    // keys: {id} — a catalogue shortcut as bound now; {k} — a literal key.
    // Each with a word on what it does. show: where "Show" goes ("" = nowhere).
    readonly property var _raw: [
        { anchor: "help-today", show: "today",
          title: ["Today · First task", "Сегодня · Первая задача"],
          line: ["Plan your first task offline without connecting any services.",
                 "Запишите первое дело без регистрации и подключения сервисов."],
          keys: [ { id: "section.today", w: ["today", "сегодня"] },
                  { id: "task.new", w: ["new task", "новая задача"] },
                  { id: "palette.open", w: ["find it again", "найти снова"] } ],
          bullets: [ ["On the first screen type “Review login tomorrow 10:00 p1 #api”.",
                      "На первом экране введите «Проверить вход завтра 10:00 p1 #api»."],
                     ["Check the date. Remove it with × to keep the words in the title. Press Enter to save.",
                      "Сверьте дату. Крестик вернёт слова в название. Нажмите Enter, чтобы сохранить задачу."],
                     ["Open the task from the confirmation to adjust the plan or add a checklist.",
                      "Откройте задачу из уведомления о создании, чтобы изменить план или добавить чек-лист."],
                     ["After restarting, find “Review login” by title in the command line.",
                      "После перезапуска найдите «Проверить вход» по названию в командной строке."] ] },
        { anchor: "help-tasks", show: "board",
          title: ["Tasks", "Задачи"],
          line: ["The same tasks as a board or a list.",
                 "Одни и те же задачи — доской или списком."],
          keys: [ { id: "section.tasks", w: ["tasks", "задачи"] },
                  { id: "view.board", w: ["board", "доска"] },
                  { id: "view.timeline", w: ["list", "список"] } ],
          bullets: [ ["Board columns are statuses; drag a card between them.",
                      "Колонки доски — статусы, карточку можно перетащить."],
                     ["Select a task to open it, mark it done or change its scheduled time.",
                      "Выберите задачу, чтобы открыть её, завершить или изменить время в плане."],
                     ["Check your current keyboard shortcuts under Settings → Keys.",
                      "Проверьте сочетания клавиш в разделе «Настройки → Клавиши»."],
                     ["The archive is the list with is:archived.", "Архив — это список с запросом is:archived."] ] },
        { anchor: "help-capture", show: "quick-capture",
          title: ["Quick capture", "Быстрый ввод"],
          line: ["Write a thought down without leaving what you are doing.",
                 "Записать мысль, не отрываясь от дела."],
          keys: [ { id: "task.new", w: ["new task", "новая задача"] },
                  { id: "quick-capture", w: ["from anywhere", "из любого окна"] } ],
          bullets: [ ["“Review login tomorrow 17:00” schedules your work. “By Friday” sets a due date.",
                      "«Проверить вход завтра 17:00» задаёт план. «До пятницы» указывает срок."],
                     ["Use p1 for priority, #api for a label and ~30m for an estimate.",
                      "Укажите p1 для приоритета, #api для метки и ~30м для оценки."],
                     ["Check the destination profile before pressing Enter, particularly after pasting multiple lines.",
                      "До нажатия Enter проверьте профиль, особенно если вставили сразу несколько строк."],
                     ["Global capture requires a running app and permission to use the shortcut.",
                      "Глобальный ввод работает, когда приложение запущено и система разрешает сочетание."] ] },
        { anchor: "help-calendar", show: "week",
          title: ["Calendar", "Календарь"],
          line: ["Day, week and month: meetings, timed tasks, reminders and due dates.",
                 "День, неделя и месяц: встречи, задачи со временем, напоминания и сроки."],
          keys: [ { id: "section.calendar", w: ["open", "открыть"] },
                  { id: "view.month", w: ["month", "месяц"] },
                  { id: "cal.today", w: ["today", "сегодня"] } ],
          bullets: [ ["Use Layers above the calendar grid to choose what you see.",
                      "Выберите «Слои» над сеткой календаря, чтобы настроить отображение."],
                     ["Drag a task to an hour. Resizing its block keeps the original estimate.",
                      "Перетащите задачу на нужный час. Изменение длины блока сохранит оценку."],
                     ["Open a repeating meeting and check which dates the change will affect.",
                      "Откройте повторяющуюся встречу. Проверьте, на какие даты повлияет правка."],
                     ["ICS links are read-only. Responses require permission in CalDAV or classic Outlook on Windows.",
                      "ICS по ссылке доступен для чтения. Для ответа нужны права в CalDAV или классическом Outlook в Windows."] ] },
        { anchor: "help-notes", show: "notes",
          title: ["Notes", "Заметки"],
          line: ["Markdown notes with folders, links and a note for each day.",
                 "Markdown-заметки с папками, ссылками и заметкой дня."],
          keys: [ { id: "section.knowledge", w: ["notes", "заметки"] },
                  { id: "notes.new", w: ["new note", "новая заметка"] },
                  { id: "notes.recent", w: ["recent notes", "недавние"] } ],
          bullets: [ ["Type [[Title]] for a note link. Select a task from # suggestions.",
                      "Введите [[Название]] для ссылки на заметку. После # выберите задачу из подсказок."],
                     ["Press F6 to move on from the editor, or Shift+F6 to move back.",
                      "F6 переводит фокус из редактора дальше, Shift+F6 возвращает назад."],
                     ["Preview the files and attachments before importing a Markdown folder from Obsidian.",
                      "Перед импортом папки Markdown из Obsidian проверьте список файлов и вложений."] ] },
        { anchor: "help-docs", show: "docs",
          title: ["Docs", "Доки"],
          line: ["Long documents and a reference of snippets and contacts.",
                 "Длинные документы и справочник: сниппеты и контакты."],
          keys: [ { id: "view.docs", w: ["docs", "доки"] } ],
          bullets: [ ["Pages are a tree of markdown documents.", "Страницы — дерево markdown-документов."],
                     ["The reference holds sections, code snippets and contact cards.",
                      "В справочнике — разделы, сниппеты кода и карточки контактов."],
                     ["The command line searches all of it.", "Командная строка ищет по всему этому."] ] },
        { anchor: "help-people", show: "people.open",
          title: ["People", "Люди"],
          line: ["Who you need to reply to or write to.", "Кому нужно ответить или написать."],
          keys: [ { id: "people.open", w: ["everyone", "все"] } ],
          bullets: [ ["Open a colleague in “Who to message” to record a private question.",
                      "Откройте коллегу в разделе «Кому написать», чтобы сохранить личный вопрос."],
                     ["Set a reminder, or open a connected Mattermost conversation to reply.",
                      "Назначьте напоминание или откройте подключённую переписку Mattermost для ответа."],
                     ["Check the recipient and confirm the message. A private question stays local.",
                      "Проверьте адресата и подтвердите отправку. Личный вопрос останется в приложении."] ] },
        { anchor: "help-search", show: "palette.open",
          title: ["Search and the command line", "Поиск и командная строка"],
          line: ["One box for commands, tasks, notes and people.",
                 "Одно поле для команд, задач, заметок и людей."],
          keys: [ { id: "palette.open", w: ["command line", "командная строка"] },
                  { id: "search.focus", w: ["filter the view", "фильтр вида"] } ],
          bullets: [ ["Enter part of a title or a phrase from a note. Check the profile before opening the result.",
                      "Введите часть названия или фразу из заметки. Проверьте профиль перед открытием результата."],
                     ["Filter tasks by status:, priority:, #tag, due: or is:archived.",
                      "Фильтруйте задачи по status:, priority:, #метке, due: или is:archived."],
                     ["Save a frequently used task filter as a view.", "Сохраните частый фильтр задач как вид."] ] },
        { anchor: "help-profiles", show: "profile.open",
          title: ["Profiles", "Профили"],
          line: ["Separate sets of tasks, people and notes: work, a side project.",
                 "Отдельные наборы задач, людей и заметок: работа, пет-проект."],
          keys: [ { id: "profile.open", w: ["switch", "сменить"] },
                  { id: "profile.next", w: ["next", "следующий"] },
                  { id: "profile.prev", w: ["previous", "предыдущий"] } ],
          bullets: [ ["“Open the example” shows a separate profile with sample data.",
                      "«Открыть пример» покажет учебные данные в отдельном профиле."],
                     ["Choose “Leave example” on Today. Your changes stay in that profile.",
                      "На экране «Сегодня» выберите «Выйти из примера». Изменения сохранятся в профиле с примером."],
                     ["Use “Switch profile” in the command line to return to another workspace.",
                      "Команда «Сменить профиль» открывает выбор рабочего пространства."],
                     ["Before deleting a profile, export its JSON in Settings → Data and check the attachments.",
                      "Перед удалением профиля экспортируйте JSON в разделе «Настройки → Данные» и проверьте вложения."] ] },
        { anchor: "help-integrations", show: "settings:integrations",
          title: ["Trackers", "Трекеры"],
          line: ["Issues from GitHub, GitLab, Jira and others, as cards in your profile.",
                 "Задачи из GitHub, GitLab, Jira и других — карточками в профиле."],
          keys: [ { id: "sync.all", w: ["sync", "синхронизировать"] } ],
          bullets: [ ["Choose the service in Settings → Trackers. Check the company server address before signing in.",
                      "В «Настройки → Трекеры» выберите сервис и проверьте адрес сервера компании до входа."],
                     ["Choose the profile and project scope. Check the last successful refresh.",
                      "Выберите профиль и область загрузки. Сверьте время последнего успешного обновления."],
                     ["Writes are off by default. Allow actions separately, even with a token that permits writes.",
                      "По умолчанию запись выключена. Даже с правами токена разрешите нужные действия отдельно."],
                     ["A local change can precede a server refusal. Check the service response.",
                      "Сервер может отклонить локальное изменение. Проверьте ответ сервиса."] ] },
        { anchor: "help-git", show: "settings:git",
          title: ["Git", "Git"],
          line: ["Switch a branch and its task comes up.", "Переключили ветку — её задача уже под рукой."],
          keys: [],
          bullets: [ ["Pick the repositories in Settings → Git.", "Репозитории выбираются в Настройки → Git."],
                     ["Check the pull request status on the linked task.",
                      "Посмотрите статус пул-реквеста в связанной задаче."],
                     ["When offered a status change, review the task before accepting it.",
                      "Если приложение предложит сменить статус, проверьте задачу перед подтверждением."] ] },
        { anchor: "help-retro", show: "retro.open",
          title: ["Retrospective", "Ретроспектива"],
          line: ["Your quarter, half-year or year: heatmap, focus vs meetings and a Brag Doc.",
                 "Квартал, полгода или год: карта активности, код и встречи, Brag Doc."],
          keys: [ { id: "retro.open", w: ["open retro", "открыть ретро"] },
                  { id: "recap.open", w: ["weekly recap", "итоги недели"] } ],
          bullets: [ ["Switch Quarter, Half-year, Year or All time; view your 365-day heatmap.",
                      "Переключайте квартал, полгода, год или всё время и смотрите карту за 365 дней."],
                     ["Tracks focus vs meetings, estimate calibration and task cycle time.",
                      "Считает код против встреч, точность оценок и cycle time задач."],
                     ["Copy or save a Markdown Brag Document for 1:1 and performance reviews.",
                      "Копирует или сохраняет Markdown Brag Document для 1:1 и ревью."] ] },
        { anchor: "help-devtools", show: "devtools.open",
          title: ["Dev utilities", "Утилиты разработчика"],
          line: ["Convert a value locally. Enable Dev utilities in Settings to use the quick window.",
                 "Преобразуйте значение локально. Для быстрого окна включите утилиты в настройках."],
          keys: [ { id: "devtools.open", w: ["quick window", "окно утилит"] },
                  { id: "palette.open", w: ["command line", "командная строка"] } ],
          bullets: [ ["Paste a Unix timestamp, hex number, Base64 value or URL into the utility.",
                      "Вставьте Unix-время, шестнадцатеричное число, Base64 или URL в окно утилит."],
                     ["Check the result before copying it. Do not paste private access tokens.",
                      "Перед копированием проверьте результат. Не вставляйте секретные токены доступа."] ] },
        { anchor: "help-debug-memory", show: "palette.open",
          title: ["Error memory and debug log", "Память граблей и отладка"],
          line: ["Find errors you solved before and keep hypotheses right on the task.",
                 "Ищите ошибки, которые уже чинили, и ведите гипотезы прямо в задаче."],
          keys: [ { id: "palette.open", w: ["search error", "найти ошибку"] },
                  { id: "section.knowledge", w: ["notes", "заметки"] } ],
          bullets: [ ["Search for an error message to find related tasks and previous fixes.",
                      "Найдите текст ошибки, чтобы увидеть связанные задачи и прошлые решения."],
                     ["Remove personal data and secrets before pasting logs.",
                      "Перед вставкой очистите журнал от личных данных и секретов."],
                     ["Keep a hypothesis or a debug log on the task when these tools are enabled.",
                      "Если инструменты включены, сохраняйте гипотезы и журнал отладки в задаче."] ] },
        { anchor: "help-notifications", show: "settings:notifications",
          title: ["Notifications", "Уведомления"],
          line: ["Reminders for due dates and standup, and quiet hours.",
                 "Напоминания о сроках и стендапе, тихие часы."],
          keys: [],
          bullets: [ ["Check your notification preferences and operating system permissions.",
                      "Проверьте настройки уведомлений и разрешения операционной системы."],
                     ["Quiet hours and focus can delay reminders. The app must be running to notify you.",
                      "Тихие часы и фокус могут задержать напоминание. Приложение должно быть запущено."],
                     ["After a network interruption, check when the source last refreshed.",
                      "После разрыва связи проверьте время последнего обновления источника."] ] },
        { anchor: "help-hotkeys", show: "settings:shortcuts",
          title: ["Keys", "Клавиши"],
          line: ["New installations use Classic. Choose Vim for single-letter task commands.",
                 "Новые установки используют Classic. Для команд одной буквой выберите Vim."],
          keys: [ { id: "hotkeys.open", w: ["shortcuts", "сочетания"] },
                  { id: "task.done", w: ["done", "готово"] },
                  { id: "board.moveRight", w: ["move right", "перенести вправо"] } ],
          bullets: [ ["Check your preset in Settings → Keys. Existing installations can keep old assignments.",
                      "Проверьте схему в «Настройки → Клавиши». После обновления возможны прежние назначения."],
                     ["Use the bindings shown here with a task selected. Text fields keep their editing keys.",
                      "Применяйте показанные команды к выбранной задаче. В поле ввода работают команды редактирования."],
                     ["A taken combination shows who holds it.", "Занятое сочетание покажет, кому оно отдано."] ] },
        { anchor: "help-tweaks", show: "settings:appearance",
          title: ["Appearance", "Внешний вид"],
          line: ["Theme, accent, density, contrast and motion.", "Тема, акцент, плотность, контраст и анимации."],
          keys: [ { id: "view.settings", w: ["settings", "настройки"] },
                  { id: "workspace.customize", w: ["studio", "конструктор"] },
                  { id: "theme.toggle", w: ["light / dark", "светлая / тёмная"] } ],
          bullets: [ ["Changes apply at once, no restart.", "Меняется сразу, без перезапуска."],
                     ["Minimum turns animations off.", "«Минимум» выключает анимации."] ] },
        { anchor: "help-undo", show: "settings:data",
          title: ["Undo and your data", "Отмена и данные"],
          line: ["Undo recent local actions. Check backups before restoring older work.",
                 "Отменяйте недавние локальные действия. Для старых правок проверьте резервные копии."],
          keys: [ { id: "undo", w: ["undo", "отменить"] },
                  { id: "redo", w: ["redo", "вернуть"] } ],
          bullets: [ ["A local undo cannot recall a message or guarantee a server change.",
                      "Локальная отмена не отзывает сообщение и не гарантирует изменение на сервере."],
                     ["Tasks and notes live in state.json. Attachments have their own files.",
                      "Задачи и заметки хранятся в state.json. Вложения лежат в отдельных файлах."],
                     ["Export the profile and verify attachments before moving to another computer.",
                      "Перед переносом на другой компьютер экспортируйте профиль и проверьте вложения."] ] },
        { anchor: "help-feedback", show: "app.report",
          title: ["Report an issue", "Сообщить о проблеме"],
          line: ["Describe the issue, review the report and remove sensitive information before sharing.",
                 "Опишите ошибку и уберите из отчёта закрытые данные перед отправкой."],
          keys: [ { id: "app.report", w: ["feedback", "обратная связь"] },
                  { id: "app.quit", w: ["quit", "выйти"] } ],
          bullets: [ ["“Show” opens the report form. You choose whether to share it.",
                      "«Показать» откроет форму отчёта. Вы сами решите, отправлять ли его."],
                     ["If closing the window leaves Tabless in the tray, use Quit to stop the app.",
                      "Если при закрытии окна Tabless остаётся в трее, завершите работу командой выхода."] ] }
    ]

    // The parts in the current language, each with what the search reads:
    // both languages and the keys, so "notes" finds Заметки.
    readonly property var sections: {
        const ru = I18n.lang === "ru";
        const out = [];
        const tools = AppController.devTools;
        // shortcutText() is invokable. Observe the catalogue for preset/binding changes.
        const hasBindings = AppController.shortcuts.length > 0;
        for (const p of root._raw) {
            const disabled = (p.show === "retro.open" && tools.retrospective === false)
                          || (p.show === "devtools.open" && tools.devUtils === false)
                          || (p.anchor === "help-debug-memory" && tools.errorMemory === false && tools.debugLog === false);
            const keys = disabled ? [] : p.keys.map((k) => ({
                keys: k.id ? (hasBindings ? root.kbd(k.id) : "") : k.k,
                word: ru ? k.w[1] : k.w[0]
            })).filter((k) => k.keys.length > 0);
            const hay = [p.title[0], p.title[1], p.line[0], p.line[1]]
                .concat(p.bullets.map((b) => b[0] + " " + b[1]))
                .concat(p.keys.map((k) => k.w[0] + " " + k.w[1]))
                .concat(keys.map((k) => k.keys))
                .join(" ").toLowerCase().replace(/ё/g, "е");
            out.push({ anchor: p.anchor, show: disabled ? "settings:safety" : p.show, disabled: disabled,
                       title: ru ? p.title[1] : p.title[0],
                       line: disabled ? root.tr2("This tool is off. You can enable it in Settings under Developer tools.",
                                                "Функция отключена. Включить её можно в настройках инструментов разработчика.")
                                      : (ru ? p.line[1] : p.line[0]),
                       keys: keys,
                       bullets: p.bullets.map((b) => ru ? b[1] : b[0]),
                       hay: hay });
        }
        return out;
    }
    // The contents: {anchor, label}.
    readonly property var tocModel: sections.map((s) => ({ anchor: s.anchor, label: s.title }))

    property string query: ""
    // Every word of the query, in any order (as Settings search reads it).
    function matches(s) {
        const words = root.query.toLowerCase().replace(/ё/g, "е").split(/\s+/).filter((w) => w.length > 0);
        for (const w of words) if (s.hay.indexOf(w) < 0) return false;
        return true;
    }
    readonly property var visibleSections: sections.filter((s) => root.matches(s))
    readonly property bool nothingFound: visibleSections.length === 0

    // The part the contents' cursor is on, by anchor (it survives a filter).
    property string currentAnchor: "help-today"
    readonly property int currentIndex: {
        for (let i = 0; i < visibleSections.length; i++)
            if (visibleSections[i].anchor === root.currentAnchor) return i;
        return -1;
    }
    function _revealContentsRow() {
        if (root.currentIndex < 0) return;
        const row = tocRows.itemAt(root.currentIndex);
        if (!row) return;
        const y = Math.max(row.y + row.height - tocFlick.height, Math.min(row.y, tocFlick.contentY));
        tocFlick.contentY = Math.max(0, Math.min(y, tocFlick.contentHeight - tocFlick.height));
    }
    onCurrentAnchorChanged: Qt.callLater(root._revealContentsRow)
    onVisibleSectionsChanged: {
        Qt.callLater(root._revealContentsRow);
        if (root.currentIndex < 0 && visibleSections.length > 0) root.currentAnchor = visibleSections[0].anchor;
        Qt.callLater(root._scrollToCurrent);
    }

    // ── What the reader calls ────────────────────────────────────────
    // Open on a part (or the top), search cleared, the contents focused.
    function reset(anchor) {
        root.query = "";
        root.currentAnchor = anchor && anchor.length > 0 ? anchor : (sections.length > 0 ? sections[0].anchor : "");
        toc.forceActiveFocus();
        Qt.callLater(() => root.scrollToAnchor(root.currentAnchor));
    }
    function focusSearch() {
        searchField.forceActiveFocus();
        searchField.selectAll();
    }
    function scrollToAnchor(name) {
        if (!name || name.length === 0) { content.contentY = 0; return; }
        const target = root._sectionItem(name);
        if (!target || !target.visible) return;
        root._driving = true;
        const p = target.mapToItem(contentCol, 0, 0);
        content.contentY = Math.max(0, Math.min(p.y, content.contentHeight - content.height));
        root._driving = false;
    }
    // Step the contents' cursor and bring the part into view.
    function move(step) {
        const n = visibleSections.length;
        if (n === 0) return;
        const i = Math.max(0, Math.min(n - 1, (root.currentIndex < 0 ? 0 : root.currentIndex + step)));
        root.currentAnchor = visibleSections[i].anchor;
        root.anchorRequested(root.currentAnchor);
        root.scrollToAnchor(root.currentAnchor);
    }
    // PgUp / PgDn: the text by most of a screen.
    function page(dir) {
        const maxY = Math.max(0, content.contentHeight - content.height);
        content.contentY = Math.max(0, Math.min(maxY, content.contentY + dir * content.height * 0.9));
    }
    // Enter: the part's screen, if it has one.
    function openCurrent() {
        const i = root.currentIndex;
        if (i < 0) return;
        const s = visibleSections[i];
        if (s.show.length > 0) root.showRequested(s.show);
    }

    property bool _driving: false
    function _sectionItem(name) {
        for (let i = 0; i < partsRep.count; i++) {
            const it = partsRep.itemAt(i);
            if (it && it.objectName === name) return it;
        }
        return null;
    }
    function _scrollToCurrent() { root.scrollToAnchor(root.currentAnchor); }
    // Scrolling the text moves the contents' cursor to the part at the top.
    function _followScroll() {
        if (root._driving) return;
        let best = "";
        for (let i = 0; i < partsRep.count; i++) {
            const it = partsRep.itemAt(i);
            if (!it || !it.visible) continue;
            if (it.y <= content.contentY + Theme.spXl) best = it.objectName;
        }
        if (best.length > 0) root.currentAnchor = best;
    }

    // "/" and Ctrl+F search from anywhere in the guide; Esc clears, then closes.
    Keys.onPressed: (event) => {
        if (searchField.inputMethodComposing) return;
        if ((event.key === Qt.Key_F && (event.modifiers & Qt.ControlModifier))
                || (event.text === "/" && !searchField.activeFocus)) {
            root.focusSearch();
            event.accepted = true;
        } else if (event.key === Qt.Key_Escape) {
            if (root.query.length > 0) {
                root.query = "";
                toc.forceActiveFocus();
            } else {
                root.closeRequested();
            }
            event.accepted = true;
        }
    }

    // ── Words in chips ───────────────────────────────────────────────
    component Bullet: RowLayout {
        id: bullet
        property string text: ""
        Layout.fillWidth: true
        spacing: Theme.spSm
        Text {
            Layout.alignment: Qt.AlignTop
            textFormat: Text.PlainText
            text: "–"
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
        }
        Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: bullet.text
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            wrapMode: Text.WordWrap
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Title and the search field, as Settings has them.
        GridLayout {
            columns: root.compact ? 1 : 3
            Layout.fillWidth: true
            columnSpacing: Theme.spLg
            rowSpacing: Theme.spSm
            Text {
                objectName: "help-title"
                textFormat: Text.PlainText
                text: root.tr2("Getting started", "С чего начать")
                color: Theme.text
                font.family: Theme.fontDisplay
                font.pixelSize: Theme.fsXl
                font.weight: Theme.fwHeading
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }
            Item { Layout.fillWidth: true; visible: !root.compact }
            Rectangle {
                Layout.preferredWidth: Theme.px(260)
                Layout.fillWidth: root.compact
                Layout.preferredHeight: Theme.px(30)
                radius: Theme.radiusMd
                color: Theme.panel
                border.color: searchField.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.border
                border.width: searchField.activeFocus ? 2 : 1
                TextField {
                    id: searchField
                    objectName: "help-search"
                    ContextMenu.menu: TextEditMenu { editor: searchField }
                    anchors.fill: parent
                    leftPadding: Theme.spLg
                    rightPadding: slashHint.visible ? slashHint.width + Theme.spMd : Theme.spMd
                    verticalAlignment: TextInput.AlignVCenter
                    placeholderText: root.tr2("Search the guide", "Поиск по справке")
                    color: Theme.text
                    placeholderTextColor: Theme.textDim
                    background: Item {}
                    font.pixelSize: Theme.fsSm
                    text: root.query
                    onTextChanged: root.query = text
                    Accessible.name: placeholderText
                    // Enter or ↓: into the contents, on the first part found.
                    function focusResult() {
                        if (root.nothingFound || inputMethodComposing) return;
                        root.currentAnchor = root.visibleSections[0].anchor;
                        toc.forceActiveFocus();
                        root.scrollToAnchor(root.currentAnchor);
                    }
                    onAccepted: focusResult()
                    Keys.onDownPressed: (event) => {
                        if (inputMethodComposing) { event.accepted = false; return; }
                        focusResult();
                    }
                    Keys.onEscapePressed: (event) => {
                        if (inputMethodComposing) { event.accepted = false; return; }
                        if (text.length > 0) root.query = "";
                        else root.closeRequested();
                        event.accepted = true;
                    }
                }
                KeyHint {
                    id: slashHint
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.spSm
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !searchField.activeFocus && root.query.length === 0
                    keys: "/"
                }
            }
        }

        GridLayout {
            columns: root.compact ? 1 : 2
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.topMargin: Theme.spXl
            columnSpacing: Theme.sp2xl
            rowSpacing: Theme.spMd

            // ── Contents ──
            FocusScope {
                id: toc
                objectName: "help-toc"
                Layout.preferredWidth: Theme.px(190)
                Layout.preferredHeight: root.compact ? Math.min(Theme.px(84), tocFlick.contentHeight) : -1
                Layout.fillHeight: !root.compact
                Layout.fillWidth: root.compact
                activeFocusOnTab: true
                Accessible.role: Accessible.List
                Accessible.name: root.tr2("Contents", "Оглавление")
                Keys.onUpPressed: root.move(-1)
                Keys.onDownPressed: root.move(1)
                Keys.onPressed: (event) => {
                    if (event.key === Qt.Key_Home) { root.move(-1000); event.accepted = true; }
                    else if (event.key === Qt.Key_End) { root.move(1000); event.accepted = true; }
                    else if (event.key === Qt.Key_PageDown) { root.page(1); event.accepted = true; }
                    else if (event.key === Qt.Key_PageUp) { root.page(-1); event.accepted = true; }
                }
                Keys.onReturnPressed: root.openCurrent()
                Keys.onEnterPressed: root.openCurrent()

                Flickable {
                    id: tocFlick
                    objectName: "help-toc-scroll"
                    onHeightChanged: Qt.callLater(root._revealContentsRow)
                    anchors.fill: parent
                    clip: true
                    contentWidth: width
                    contentHeight: tocCol.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ThinScrollBar {}
                    Column {
                        id: tocCol
                        width: tocFlick.width
                        Repeater {
                            id: tocRows
                            model: root.visibleSections
                            delegate: Rectangle {
                                id: tocRow
                                required property var modelData
                                readonly property bool current: modelData.anchor === root.currentAnchor
                                objectName: "help-toc-" + modelData.anchor
                                width: tocCol.width
                                height: Theme.px(28)
                                radius: Theme.radiusMd
                                color: tocCA.hovered ? Theme.panel : "transparent"
                                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                Text {
                                    id: tocLabel
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.leftMargin: Theme.spMd
                                    anchors.rightMargin: Theme.spMd
                                    anchors.verticalCenter: parent.verticalCenter
                                    textFormat: Text.PlainText
                                    text: tocRow.modelData.title
                                    color: tocRow.current ? Theme.text : Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsMd
                                    font.weight: tocRow.current ? Theme.fwHeading : Theme.fwBody
                                    elide: Text.ElideRight
                                    CursorBar {
                                        shown: tocRow.current
                                        anchors.left: parent.left
                                        anchors.top: parent.bottom
                                        anchors.topMargin: Theme.sp2xs
                                    }
                                }
                                // The contents' keyboard cursor, while it has the keys.
                                FocusRing { target: toc; visible: toc.activeFocus && tocRow.current }
                                ClickArea {
                                    id: tocCA
                                    activeFocusOnTab: false
                                    role: Accessible.Link
                                    label: tocRow.modelData.title
                                    showTip: false
                                    onActivated: {
                                        root.currentAnchor = tocRow.modelData.anchor;
                                        root.anchorRequested(tocRow.modelData.anchor);
                                        root.scrollToAnchor(tocRow.modelData.anchor);
                                        toc.forceActiveFocus();
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // ── The parts ──
            Flickable {
                id: content
                objectName: "help-content"
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: width
                contentHeight: contentCol.implicitHeight + Theme.sp3xl
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ThinScrollBar {}
                onContentYChanged: root._followScroll()

                ColumnLayout {
                    id: contentCol
                    width: content.width - Theme.spLg
                    spacing: Theme.sp2xl

                    Repeater {
                        id: partsRep
                        model: root.sections
                        delegate: ColumnLayout {
                            id: part
                            required property var modelData
                            objectName: modelData.anchor
                            visible: root.matches(modelData)
                            Layout.fillWidth: true
                            spacing: Theme.spSm

                            SectionHeader {
                                Layout.fillWidth: true
                                title: part.modelData.title
                            }
                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: part.modelData.line
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsMd
                                wrapMode: Text.WordWrap
                            }
                            // The keys, each with a word on what it does.
                            Flow {
                                Layout.fillWidth: true
                                Layout.topMargin: Theme.sp2xs
                                visible: part.modelData.keys.length > 0
                                spacing: Theme.spLg
                                Repeater {
                                    model: part.modelData.keys
                                    delegate: Row {
                                        id: keyPair
                                        required property var modelData
                                        visible: modelData.keys.length > 0
                                        spacing: Theme.spXs
                                        KeyHint {
                                            keys: keyPair.modelData.keys
                                            always: true
                                            anchors.verticalCenter: parent.verticalCenter
                                        }
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            textFormat: Text.PlainText
                                            text: keyPair.modelData.word
                                            color: Theme.textDim
                                            font.family: Theme.fontUi
                                            font.pixelSize: Theme.fsSm
                                        }
                                    }
                                }
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.topMargin: Theme.sp2xs
                                spacing: Theme.spXs
                                Repeater {
                                    model: part.modelData.bullets
                                    delegate: Bullet {
                                        required property string modelData
                                        text: modelData
                                    }
                                }
                            }
                            // Go there.
                            Text {
                                id: showLink
                                objectName: "help-show-" + part.modelData.anchor
                                visible: part.modelData.show.length > 0
                                Layout.topMargin: Theme.spXs
                                textFormat: Text.PlainText
                                text: (part.modelData.disabled ? root.tr2("Open settings", "Открыть настройки")
                                                               : root.tr2("Show", "Показать")) + " →"
                                color: showCA.hovered || showCA.keyboardFocused ? Theme.text : Theme.textMuted
                                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                ClickArea {
                                    id: showCA
                                    label: showLink.text + " " + part.modelData.title
                                    onKeyboardFocusedChanged: {
                                        if (!keyboardFocused || !showLink.visible) return;
                                        const y = showLink.mapToItem(contentCol, 0, 0).y;
                                        if (y < content.contentY || y + showLink.height > content.contentY + content.height) {
                                            content.contentY = Math.max(0, y + showLink.height - content.height + Theme.spSm);
                                        }
                                    }
                                    showTip: false
                                    onActivated: root.showRequested(part.modelData.show)
                                }
                            }
                        }
                    }

                    EmptyState {
                        objectName: "help-search-empty"
                        visible: root.nothingFound
                        Layout.fillWidth: true
                        Layout.topMargin: Theme.sp2xl
                        compact: true
                        title: root.tr2("Nothing found", "Ничего не нашлось")
                        line: root.tr2("Try another word, or Esc to clear the search.",
                                       "Попробуйте другое слово или Esc, чтобы сбросить поиск.")
                    }
                }
            }
        }
    }
}
