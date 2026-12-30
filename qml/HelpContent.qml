pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "KeyRules.js" as KeyRules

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
    readonly property bool compact: width < Theme.px(555)
    readonly property bool shortPage: height < Theme.px(535)
    focus: true

    // The guide is written in both languages side by side; the one shown
    // follows I18n.lang, and switching repaints it.
    function tr2(en, ru) { return I18n.lang === "ru" ? ru : en; }
    // A key chip shows the live binding, so a rebind cannot leave the guide
    // naming the wrong keys.
    function kbd(id) { return I18n.shortcut(id); }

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
          bullets: [ ["Type “Check sign-in tomorrow at 10:00”. Check the date, then press Enter.",
                      "Введите «Проверить вход завтра в 10:00». Сверьте дату и нажмите Enter."],
                     ["To keep a date in the title, choose Keep as text. A lone key like PAY-211 creates a local task.",
                      "Чтобы оставить дату в названии, нажмите «Оставить текстом». Ключ PAY-211 создаст локальную задачу."],
                     ["Open your first undated task by its title. You can schedule it or show it on the board.",
                      "Откройте первую задачу без даты по названию, запланируйте её или перейдите на доску."],
                     ["You can also connect a tracker, import Markdown or try the example in a separate profile.",
                      "В разделе «Другие способы начать» можно подключить трекер, импортировать Markdown или открыть пример в отдельном профиле."] ] },
        { anchor: "help-tasks", show: "board",
          title: ["Tasks", "Задачи"],
          line: ["The same tasks as a board or a list.",
                 "Одни и те же задачи — доской или списком."],
          keys: [ { id: "section.tasks", w: ["tasks", "задачи"] },
                  { id: "view.board", w: ["board", "доска"] },
                  { id: "view.timeline", w: ["list", "список"] } ],
          bullets: [ ["Drag a card to move it to another column on your board.",
                      "Перетащите карточку в нужную колонку на своей доске."],
                     ["“Complete in Tabless” moves the task to your completed column. A tracker update needs separate confirmation.",
                      "«Завершить в Tabless» переносит задачу в колонку выполненных. Смену статуса в трекере нужно подтвердить отдельно."],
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
          line: ["Write a page or save a link to an existing document.",
                 "Создайте страницу или сохраните ссылку на готовый документ."],
          keys: [ { id: "view.docs", w: ["docs", "доки"] } ],
          bullets: [ ["Pages hold Markdown text. You can nest them inside other pages.", "На страницах можно писать в Markdown. Одну страницу можно вложить в другую."],
                     ["The reference holds sections, code snippets and contact cards.",
                      "В справочнике — разделы, сниппеты кода и карточки контактов."],
                     ["Use Search and commands to find a page or reference.", "Найти страницу или запись справочника можно через «Поиск и команды»."] ] },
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
        { anchor: "help-find", show: "palette.open",
          title: ["Search and commands", "Поиск и команды"],
          line: ["One box for commands, tasks, notes and people.",
                 "Одно поле для команд, задач, заметок и людей."],
          keys: [ { id: "palette.open", w: ["search and commands", "поиск и команды"] },
                  { id: "search.focus", w: ["filter the view", "фильтр вида"] } ],
          bullets: [ ["Enter part of a title or a phrase from a note. Check the profile before opening the result.",
                      "Введите часть названия или фразу из заметки. Проверьте профиль перед открытием результата."],
                     ["In Tasks, type remote:\"On Hold\" OR priority:P0 to find tickets on hold or with the highest priority.",
                      "В «Задачах» введите remote:\"On Hold\" OR priority:P0. В списке останутся тикеты со статусом On Hold или с приоритетом P0."],
                     ["Save a frequently used task filter as a view.", "Сохраните частый фильтр задач как вид."] ] },
        { anchor: "help-profiles", show: "profile.open",
          title: ["Profiles", "Профили"],
          line: ["Separate sets of tasks, people and notes: work, a side project.",
                 "Отдельные наборы задач, людей и заметок: работа, пет-проект."],
          keys: [ { id: "profile.open", w: ["switch", "сменить"] },
                  { id: "profile.next", w: ["next", "следующий"] },
                  { id: "profile.prev", w: ["previous", "предыдущий"] } ],
          bullets: [ ["Open the example to explore Tabless in a separate profile.",
                      "Откройте пример, чтобы попробовать Tabless в отдельном профиле."],
                     ["Choose “Leave example” on Today. Your changes stay in that profile.",
                      "На экране «Сегодня» выберите «Выйти из примера». Изменения сохранятся в профиле с примером."],
                     ["To change profiles, select the profile name in the sidebar.",
                      "Чтобы сменить профиль, нажмите на его название в боковой панели."],
                     ["Before deleting a profile, export its JSON in Settings → Data and check the attachments.",
                      "Перед удалением профиля экспортируйте JSON в разделе «Настройки → Данные» и проверьте вложения."] ] },
        { anchor: "help-integrations", show: "settings:integrations",
          title: ["Trackers", "Трекеры"],
          line: ["Bring issues from Jira, GitLab and GitHub onto your board.",
                 "Добавьте на доску тикеты из Jira, GitLab и GitHub."],
          keys: [ { id: "sync.all", w: ["sync", "синхронизировать"] } ],
          bullets: [ ["In Settings → Trackers, select the service. Check the server address before signing in.",
                      "В разделе «Настройки → Трекеры» выберите сервис. Перед входом проверьте адрес сервера."],
                     ["Choose the profile and project scope. Check the last successful refresh.",
                      "Выберите профиль и область загрузки. Сверьте время последнего успешного обновления."],
                     ["Connections start in read-only mode. Allow comments to reply in a thread, or enable reviews to approve changes.",
                      "По умолчанию доступно только чтение. Чтобы ответить в обсуждении, разрешите отправку комментариев. Для одобрения изменений включите права на ревью."],
                     ["Check the account and destination before confirming. Wait for the service to confirm the change.",
                      "Перед отправкой проверьте, от чьего имени и куда уйдут изменения. Дождитесь подтверждения сервера."] ] },
        { anchor: "help-git", show: "settings:git",
          title: ["Git", "Git"],
          line: ["Switch a branch and its task comes up.", "Переключили ветку — её задача уже под рукой."],
          keys: [],
          bullets: [ ["Select your repositories in Settings → Git.", "Выберите репозитории в разделе «Настройки → Git»."],
                     ["Open Changes or Discussions from a linked task. Select a line number in a discussion to see the code.",
                      "В связанной задаче откройте «Изменения» или «Обсуждения». Нажмите на номер строки в обсуждении, чтобы перейти к коду."],
                     ["When offered a status change, review the task before accepting it.",
                      "Если приложение предложит сменить статус, проверьте задачу перед подтверждением."] ] },
        { anchor: "help-retro", show: "retro.open",
          title: ["Retrospective", "Ретроспектива"],
          line: ["Review your activity, time in focus and meetings, and a summary of your achievements.",
                 "Карта активности, время в фокусе и на встречах, отчёт о достижениях."],
          keys: [ { id: "retro.open", w: ["open retro", "открыть ретро"] },
                  { id: "recap.open", w: ["weekly recap", "итоги недели"] } ],
          bullets: [ ["Choose a quarter, six months, a year or all time to see your work for that period.",
                      "Выберите квартал, полгода, год или всё время, чтобы посмотреть итоги за этот период."],
                     ["Compare focus time with time in meetings. See how long tasks took compared with your estimates.",
                      "Сравните время в фокусе и на встречах. Посмотрите, сколько заняли задачи и где разошлись план и факт."],
                     ["Copy or save a Markdown Brag Document for 1:1 and performance reviews.",
                      "Сохраните отчёт о достижениях в Markdown для встречи с руководителем или оценки работы."] ] },
        { anchor: "help-devtools", show: "devtools.open",
          title: ["Dev utilities", "Утилиты разработчика"],
          line: ["Calculate and convert values in a local window.",
                 "Расчёты и преобразования в отдельном окне на вашем компьютере."],
          keys: [ { id: "devtools.open", w: ["quick window", "окно утилит"] },
                  { id: "palette.open", w: ["search and commands", "поиск и команды"] } ],
          bullets: [ ["Pick an example or type a value such as 1 MiB, 0xff or a Unix timestamp.",
                      "Выберите пример или введите 1 MiB, 0xff или метку времени Unix."],
                     ["Try b64 Tabless for Base64, urld a%20b for URL decoding, or uuid for a new ID.",
                      "Попробуйте b64 Tabless для Base64, urld a%20b для URL или uuid для нового ID."],
                     ["Click a result to copy it, or select it with the arrow keys and press Enter.",
                      "Щёлкните по результату, чтобы скопировать его, или выберите стрелками и нажмите Enter."],
                     ["Check what you paste. The window does not verify signatures.",
                      "Перед вставкой уберите секретные данные. Окно не проверяет подписи."] ] },
        { anchor: "help-debug-memory", show: "palette.open",
          title: ["Similar errors and debug log", "Похожие ошибки и журнал отладки"],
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
          bullets: [ ["“Show” opens the form. Review any logs or task titles before sharing them.",
                      "«Показать» откроет форму отчёта. Проверьте содержимое журналов и названия задач перед отправкой."],
                     ["Open GitHub puts the draft in the URL. Publish the issue on GitHub when you are ready.",
                      "«Открыть GitHub» передаст черновик в адресе страницы. Опубликовать его можно на самом GitHub."],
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
                sequence: k.id && hasBindings ? AppController.shortcutFor(k.id) : k.k || "",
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

    property alias query: searchField.text
    readonly property var keyFilter: KeyRules.keyFilter(root.query)
    readonly property var words: root.query.toLowerCase().replace(/ё/g, "е").split(/\s+/).filter(Boolean)
    // Every word of the query, in any order (as Settings search reads it).
    function matches(s) {
        if (root.keyFilter && KeyRules.filterMatches(root.keyFilter, s.keys.map(key => key.sequence))) return true;
        return root.words.every(word => s.hay.includes(word));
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
        const target = anchor === "help-search" ? "help-find" : anchor;
        root.currentAnchor = sections.some(section => section.anchor === target)
            ? target : (sections.length > 0 ? sections[0].anchor : "");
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
        const p = target.mapToItem(contentCol, 0, 0);
        content.contentY = Math.max(0, Math.min(p.y, content.contentHeight - content.height));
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
        root._followScroll();
    }
    // Enter: the part's screen, if it has one.
    function openCurrent() {
        const i = root.currentIndex;
        if (i < 0) return;
        const s = visibleSections[i];
        if (s.show.length > 0) root.showRequested(s.show);
    }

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
        if (content.atYEnd && !content.atYBeginning && root.visibleSections.length) {
            root.currentAnchor = root.visibleSections[root.visibleSections.length - 1].anchor;
            return;
        }
        let best = "";
        for (let i = 0; i < partsRep.count; i++) {
            const it = partsRep.itemAt(i);
            if (!it || !it.visible) continue;
            if (it.y <= content.contentY + Theme.spXl) best = it.objectName;
        }
        if (best.length > 0) root.currentAnchor = best;
    }

    // "/" and Ctrl+F search from anywhere in the guide; Esc clears, then closes.
    Keys.onShortcutOverride: event => {
        if (!searchField.inputMethodComposing && (event.key === Qt.Key_Escape
                || (event.key === Qt.Key_F && event.modifiers & Qt.ControlModifier))) event.accepted = true;
    }
    Keys.onPressed: (event) => {
        if (searchField.inputMethodComposing) return;
        if ((event.key === Qt.Key_F && (event.modifiers & Qt.ControlModifier))
                || (event.text === "/" && !searchField.activeFocus)) {
            root.focusSearch();
            event.accepted = true;
        } else if (event.key === Qt.Key_Escape) {
            if (event.isAutoRepeat) { event.accepted = true; return; }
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
            columns: root.compact ? 2 : 3
            Layout.fillWidth: true
            columnSpacing: Theme.spLg
            rowSpacing: Theme.spSm
            Text {
                objectName: "help-title"
                Layout.row: 0
                Layout.column: 0
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.tr2("Getting started", "С чего начать")
                color: Theme.text
                font.family: Theme.fontDisplay
                font.pixelSize: Theme.fsXl
                font.weight: Theme.fwHeading
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }
            Rectangle {
                Layout.row: root.compact ? 1 : 0
                Layout.column: root.compact ? 0 : 1
                Layout.columnSpan: root.compact ? 2 : 1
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
                    rightPadding: (slashHint.visible ? slashHint.width : resetSearch.visible ? resetSearch.width : 0) + Theme.spMd
                    verticalAlignment: TextInput.AlignVCenter
                    placeholderText: root.tr2("Search the guide", "Поиск по справке")
                    color: Theme.text
                    placeholderTextColor: Theme.textDim
                    background: Item {}
                    font.pixelSize: Theme.fsSm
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
                        if (event.isAutoRepeat) { event.accepted = true; return; }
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
                IconButton {
                    id: resetSearch
                    objectName: "help-search-clear"
                    visible: !!root.query.length
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.spXs
                    anchors.verticalCenter: parent.verticalCenter
                    label: I18n.t("settings.search.clear")
                    glyph: "×"
                    onActivated: {
                        searchField.clear();
                        root.focusSearch();
                    }
                }
            }
            IconButton {
                objectName: "help-close"
                Layout.row: 0
                Layout.column: root.compact ? 1 : 2
                Layout.preferredWidth: Theme.px(26)
                Layout.preferredHeight: Theme.px(26)
                label: I18n.t("common.close")
                glyph: "×"
                onActivated: root.closeRequested()
            }
        }

        GridLayout {
            columns: root.compact || root.nothingFound ? 1 : 2
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.topMargin: root.shortPage ? Theme.spMd : Theme.spXl
            columnSpacing: root.shortPage ? Theme.spLg : Theme.sp2xl
            rowSpacing: Theme.spMd

            // ── Contents ──
            FocusScope {
                id: toc
                objectName: "help-toc"
                visible: !root.nothingFound
                Layout.preferredWidth: Theme.px(root.width > Theme.px(845) ? 238 : 195)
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
                                height: Math.max(Theme.px(28), tocLabel.implicitHeight + 2 * Theme.spSm)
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
                                    wrapMode: Text.Wrap
                                    CursorBar {
                                        shown: tocRow.current
                                        anchors.left: parent.left
                                        anchors.top: parent.bottom
                                        anchors.topMargin: Theme.sp2xs
                                    }
                                }
                                // The contents' keyboard cursor, while it has the keys.
                                FocusRing {
                                    anchors.margins: 0
                                    haloInside: true
                                    visible: toc.activeFocus && tocRow.current && AppController.keyboardNavigation
                                }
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
                ScrollBar.vertical: ThinScrollBar { id: readerBar }
                // Reflow after End may briefly clamp contentY to a previous
                // section, especially on a short screen. Follow the reader's
                // own scroll, never a layout correction.
                onContentYChanged: if (moving || readerBar.pressed) root._followScroll()
                onMovementEnded: root._followScroll()

                ColumnLayout {
                    id: contentCol
                    x: Theme.inset
                    width: Math.max(0, content.width - Theme.spLg - Theme.inset)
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
                                    role: Accessible.Link
                                    onActiveFocusChanged: {
                                        if (!activeFocus || !showLink.visible) return;
                                        const y = showLink.mapToItem(contentCol, 0, 0).y;
                                        const maxY = Math.max(0, content.contentHeight - content.height);
                                        content.contentY = Math.max(0, Math.min(maxY, y - Theme.spSm,
                                            Math.max(content.contentY, y + showLink.height - content.height + Theme.spSm)));
                                        root.currentAnchor = part.modelData.anchor;
                                    }
                                    showTip: false
                                    onActivated: {
                                        root.currentAnchor = part.modelData.anchor;
                                        root.showRequested(part.modelData.show);
                                    }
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
                        line: I18n.t("settings.search.emptyLine")
                    }
                }
            }
        }
    }
}
