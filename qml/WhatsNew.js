.pragma library

// "What's new" per release line (R2-054): what the line changed for someone
// coming from the one before, in the UI language. Facts of the release only
// — every entry here is something the build does. A line without an entry
// shows nothing after an update.
//
// line: "0.8" for 0.8.0, 0.8.1, …
var notes = {
    "0.14": {
        sections: [
            { title: { en: "Pick up an unfinished ticket", ru: "Вернуться к незавершённому тикету" },
              body: { en: "Type has:draft in Tasks to find unfinished replies and edits. Moving a card on your board stays local. Sending changes to a tracker needs your permission and confirmation.",
                      ru: "Введите has:draft в «Задачах», чтобы найти начатые ответы и правки. Перемещение карточки меняет личную доску. Для отправки изменений в трекер нужны ваше разрешение и подтверждение." } },
            { title: { en: "Triage reviews and CI", ru: "Разобрать ревью и результаты CI" },
              body: { en: "Open Inbox and select a row to see the discussion or failed job. Search with Ctrl+F or ⌘F. Right-click a row to see its actions.",
                      ru: "В разделе «К разбору» откройте обсуждение или упавшую задачу CI. Для поиска нажмите Ctrl+F или ⌘F. Дополнительные действия доступны по правому клику." } },
            { title: { en: "Find the exact line", ru: "Найти нужную строку" },
              body: { en: "Open a matching note or document from global search to jump to the line. In Notes you can now link a Markdown file on disk and review conflicting edits before updating it.",
                      ru: "Откройте заметку или документ из общего поиска, чтобы перейти к совпадению. Заметку можно связать с Markdown-файлом на диске и сравнить изменения при конфликте." } },
            { title: { en: "Bring your work to another computer", ru: "Продолжить на другом компьютере" },
              body: { en: "Git Sync now includes notes and documents. Choose whether to transfer attachments to your own repository. A local recovery copy is saved before applying changes.",
                      ru: "Синхронизация через Git теперь переносит заметки и документы. Передачу вложений в свой репозиторий можно включить отдельно. Перед применением изменений Tabless сохраняет локальную копию." } },
            { title: { en: "Six new themes", ru: "Шесть новых тем" },
              body: { en: "Try Orchid, a near-black theme with muted red accents, in Settings → Appearance. Tabless Default and your custom themes are still available.",
                      ru: "В «Настройках» → «Внешний вид» попробуйте Orchid с почти чёрным фоном и приглушёнными красными акцентами. Стандартная тема Tabless и ваши собственные темы остались доступны." } }
        ]
    },
    "0.13": {
        sections: [
            { title: { en: "Working with tickets (0.13.10)", ru: "Работа с тикетами (0.13.10)" },
              body: { en: "Click a parent to find it on the board, or double-click to open it. The list groups Jira subtasks under their parent. Type status: to choose a column or a tracker status, then use OR for alternatives.",
                      ru: "Нажмите на родителя, чтобы найти его на доске, или дважды, чтобы открыть. В списке подзадачи Jira собраны под родителем. Введите status: и выберите колонку или статус трекера. Для альтернатив используйте OR." } },
            { title: { en: "Tracker updates and comments", ru: "Обновления и комментарии" },
              body: { en: "Tabless checks Jira, GitLab and GitHub more often, including in the tray. CI on your open GitLab merge requests is checked separately. To reply on a ticket, enable Publish comments in its tracker settings. Confirm each comment before sending.",
                      ru: "Tabless чаще проверяет Jira, GitLab и GitHub, даже в трее. CI ваших открытых MR в GitLab проверяется отдельно. Чтобы отвечать в тикете, включите «Публиковать комментарии» в настройках трекера. Каждую отправку нужно подтвердить." } },
            { title: { en: "Desktop shortcuts (0.13.9)", ru: "Удобнее с мышью и клавиатурой (0.13.9)" },
              body: { en: "Right-click an attachment to show it in its folder or copy its path. Search text files and logs with Ctrl+F (⌘F on Mac). Click outside the widget picker to close it. Leaving a changed layout offers to save your work.",
                      ru: "Правый клик по вложению позволяет показать файл в папке или скопировать путь. В текстовых файлах и логах работает поиск по Ctrl+F (⌘F на Mac). Каталог виджетов закрывается кликом снаружи. При выходе из редактора можно сохранить изменения экрана." } },
            { title: { en: "Your screens (0.13.8)", ru: "Свои экраны (0.13.8)" },
              body: { en: "Use + next to Screens to start with a blank screen and add any combination of widgets. The pencil lets you replace any default screen, rearrange widgets and restore the original layout.",
                      ru: "Нажмите + рядом с «Экранами», чтобы начать с пустого экрана и собрать любой набор виджетов. Карандаш позволяет заменить любой стандартный экран, переместить виджеты и вернуть исходный вид." } },
            { title: { en: "Terminal logs in Notes (0.13.7)", ru: "Логи из терминала в заметках (0.13.7)" },
              body: { en: "Run my_app 2>&1 | tabless note --stdin --title my_app to save a highlighted log and the original file. You can also import .log files or paste logs directly into Notes.",
                      ru: "Команда my_app 2>&1 | tabless note --stdin --title my_app сохранит лог с подсветкой и исходный файл. В «Заметках» можно импортировать .log или вставить текст лога из буфера обмена." } },
            { title: { en: "Retrospective & Brag Doc", ru: "Ретроспектива и Brag Doc" },
              body: { en: "quarter, half-year, year and all-time stats with a 365-day activity heatmap, focus vs meetings, estimate calibration, cycle time and 1-click Markdown Brag Document export (G, Y / Alt+Y)",
                      ru: "статистика за квартал, полгода, год и всё время с картой активности за 365 дней, кодом против встреч, точностью оценок, cycle time и экспортом Markdown Brag Document в один клик (G, Y / Alt+Y)" } },
            { title: { en: "Instant Dev Utilities", ru: "Офлайн-утилиты разработчика" },
              body: { en: "Unix timestamps, JWT with expiry check, Base64, hex/dec/bin, URL encode/decode, byte sizes, date diffs, math and UUID right inside Ctrl+K or over any app via Ctrl+Alt+U",
                      ru: "Unix-время, JWT с проверкой срока, Base64, hex/dec/bin, URL encode/decode, размеры в байтах, разница дат, математика и UUID прямо в Ctrl+K или поверх любого приложения по Ctrl+Alt+U" } },
            { title: { en: "Error Memory & Post-Mortems", ru: "Память граблей и постмортемы" },
              body: { en: "paste an error or stacktrace into Ctrl+K (or run tabless seen) to match past fixes, and save any solved task as a Post-Mortem note in one click",
                      ru: "вставьте ошибку или стектрейс в Ctrl+K (или выполните tabless seen), чтобы найти прошлые решения, и сохраняйте любую задачу как Post-Mortem-заметку в один клик" } },
            { title: { en: "Terminal Debug Log & Hypotheses", ru: "Лог отладки и гипотезы" },
              body: { en: "append timestamped entries to your active task from any terminal with tabless log \"<msg>\", plus /hyp and /log blocks in Notes",
                      ru: "добавляйте записи со временем в активную задачу из терминала командой tabless log \"<текст>\", а также блоки /hyp и /log в Заметках" } },
            { title: { en: "Soft WIP Limit & Cycle Time", ru: "Мягкий WIP-лимит и Cycle Time" },
              body: { en: "gentle active-task warning (default 3) on the board and cycle time on tasks, recaps and retrospectives",
                      ru: "мягкое предупреждение об активных задачах (по умолчанию 3) на доске и cycle time в задачах, итогах и ретроспективе" } },
            { title: { en: "Optional Tools (Settings → Safety)", ru: "Дополнительно (Настройки → Подстраховка)" },
              body: { en: "opt-in Context Breadcrumb when pausing a timer, Deep Work budget slots on Today, and Git diff TODO/FIXME scanner on tasks (all off by default)",
                      ru: "опциональные «хлебные крошки» контекста при остановке таймера, окна Deep Work на Сегодня и TODO/FIXME-сканер git diff в задачах (выключены по умолчанию)" } },
            { title: { en: "0.13.1 Speed, Power & Thermals", ru: "Скорость, батарея и охлаждение (0.13.1)" },
              body: { en: "lazy C++ I18n JSON catalog, cached full-text & error-memory search (59x faster), lazy-loaded dialogs, zero JSON.parse settings fan-out, compact state.json saves, Canvas heatmap & dashed rules, clipboard auto-prefill in Dev Utilities, branch-wide TODO scan, and macOS idle power fixes (no idle 1s timers, no 120 FPS spotlight FrameAnimation, background caret pause, Qt::VeryCoarseTimer coalescing)",
                      ru: "ленивый C++ каталог переводов (JSON), кэшированный поиск и память граблей (в 59 раз быстрее), ленивая загрузка диалогов, убран шторм JSON.parse настроек, компактный state.json, Canvas-карта активности и разделители, автоподстановка буфера в окне утилит, TODO-сканер по ветке и снижение нагрева/расхода батареи на macOS (убраны холостые 1-секундные таймеры, 120 FPS FrameAnimation, фоновое мигание курсора и включена коалесценция таймеров)" } }
        ]
    },
    "0.12": {
        sections: [
            { title: { en: "Daily flow", ru: "Ритм дня" },
              body: { en: "daily note button right on Today, 1-click free-slot task scheduling, inline task checklist ticks on cards, query presets (Open / Overdue / P0–P1 / With branch / Blocked), and starter templates on empty notes",
                      ru: "кнопка заметки дня прямо на Сегодня, планирование задачи в свободное окно в 1 клик, отметка следующего шага чек-листа на карточке, быстрые пресеты фильтров и шаблоны в пустой заметке" } },
            { title: { en: "Capture & Search", ru: "Быстрый ввод и поиск" },
              body: { en: "clickable priority chip in Quick Capture, developer task templates and inline checklist composer in Full Create, and live task/note preview with Ctrl D / Ctrl T right inside Ctrl K",
                      ru: "кликабельный чип приоритета в быстром вводе, шаблоны и чек-лист в форме новой задачи, а в Ctrl K — предпросмотр задачи или заметки с быстрыми действиями (Ctrl D / Ctrl T)" } },
            { title: { en: "Focus, Companion & Notes", ru: "Фокус, Компаньон и Заметки" },
              body: { en: "optional 25m / 50m timebox and interactive checklist in the Focus Pill, Quick Switch & Scratchpad → tasks in Companion, bidirectional note ↔ task checklist sync, and snippet variables ({{task_id}}, {{branch}}, {{today}})",
                      ru: "мягкий таймбокс 25/50 мин и чек-лист в пилюле фокуса, смена задачи и перенос чек-листа в Компаньоне, двусторонняя синхронизация галочек между заметками и задачами, переменные в сниппетах" } },
            { title: { en: "Git Sync & CLI 2.0", ru: "Git-синхронизация и CLI 2.0" },
              body: { en: "background Git auto-sync, branch templates and switch prompts, plus `tabless now --format bar`, `status`, `standup`, `focus`, and `sync` in the CLI",
                      ru: "фоновая автосинхронизация по Git, шаблон ветки и запрос при переключении, а также `tabless now --format bar`, `status`, `standup`, `focus` и `sync` в CLI" } },
            { title: { en: "Workspace Studio", ru: "Конструктор пространства" },
              body: { en: "built-in top Studio bar with categorized elements catalog, free 24-column layered canvas, click-to-select Element Inspector (surface, opacity, accent, size, layers), and background wallpaper with blur — with instant Save/Cancel preview and zero-lockout recovery",
                      ru: "встроенная верхняя панель конструктора с каталогом всех элементов по категориям, свободный холст 24 колонок со слоями, инспектор характеристик по клику (поверхность, прозрачность, акцент, размер, слой) и фон с размытием — с живым предпросмотром, кнопкой «Сохранить» и защитой от пустого экрана" } },
            { title: { en: "Themes & Motion", ru: "Темы и анимации" },
              body: { en: "curated deep-dark and neutral themes (OLED Pitch, Obsidian Amber, Carbon Emerald, Noir Rose, Alabaster Mono) and smooth motion across switches, cards and settings",
                      ru: "коллекция глубоких тёмных и нейтральных тем (OLED Pitch, Obsidian Amber, Carbon Emerald, Noir Rose, Alabaster Mono) и плавные анимации переключателей, карточек и настроек" } },
            { title: { en: "Instant speed", ru: "Мгновенный отклик" },
              body: { en: "viewport-virtualized Live Preview for large notes without paste or caret lag, instant zero-rebuild tab switching across kept-alive views, and fast Ctrl K filtering",
                      ru: "оконная виртуализация Live Preview для больших заметок без подвисаний при вставке и навигации, мгновенное переключение вкладок без пересборки экранов и быстрый поиск в Ctrl K" } }
        ]
    },
    "0.11": {
        sections: [
            { title: { en: "The task, redone", ru: "Задача заново" },
              body: { en: "a task opens as a wide sheet over the board, f for the full window; description, checklist, your notes and comments in one scroll; the sections of the right column fold and stay folded",
                      ru: "задача открывается широким листом поверх доски, f — на всё окно; описание, чеклист, свои заметки и комментарии — одной прокруткой; разделы правой колонки сворачиваются и такими остаются" } },
            { title: { en: "Editing Jira", ru: "Правка Jira" },
              body: { en: "switch it on per tracker: description, checklist, title, due date and assignee go back to Jira, with a conflict shown when Jira changed too; off by default, comments are never sent",
                      ru: "включается для каждого трекера: описание, чеклист, заголовок, срок и исполнитель уходят в Jira, а если там тоже поменяли — покажет конфликт; по умолчанию выключено, комментарии не отправляются никогда" } },
            { title: { en: "Jira, more of it", ru: "Больше из Jira" },
              body: { en: "the issue type with its icon; parent, sub-tasks and links in the task, “↳ PARENT” or “sub-tasks N of M” on the card; checklist statuses as Jira names them",
                      ru: "тип задачи с иконкой; родитель, подзадачи и связи — в задаче, «↳ РОДИТЕЛЬ» или «подзадачи N из M» — на карточке; статусы чеклиста — как они названы в Jira" } },
            { title: { en: "Undo any time", ru: "Отмена в любой момент" },
              body: { en: "Ctrl Z reaches any step of the session, in Notes too",
                      ru: "Ctrl Z дотягивается до любого шага за сессию, и в заметках тоже" } },
            { title: { en: "Weekly recap", ru: "Итоги недели" },
              body: { en: "how each ticket moved, what is in progress now, and the week's meetings",
                      ru: "как двигался каждый тикет, что сейчас в работе и встречи недели" } },
            { title: { en: "The meeting now", ru: "Встреча сейчас" },
              body: { en: "in Today the meeting that is on says “N min left” and fills a thin bar",
                      ru: "в «Сегодня» идущая встреча пишет «ещё N мин» и заполняет тонкую полоску" } },
            { title: { en: "Notes", ru: "Заметки" },
              body: { en: "Import ▾ brings a table from xlsx, csv or the clipboard; tables are edited in their grid, Tab between cells; Ctrl F finds in the text; Alt ↑ / ↓ open the previous / next note; a copied picture pastes as a picture",
                      ru: "«Импорт ▾» — таблица из xlsx, csv или буфера; таблицы правятся в сетке, Tab — между ячейками; Ctrl F — поиск по тексту; Alt ↑ / ↓ — предыдущая / следующая заметка; скопированная картинка вставляется картинкой" } },
            { title: { en: "Also", ru: "Ещё" },
              body: { en: "a tracker switches off and on without signing out · comment authors with their pictures, Ctrl click opens the contact · code highlighted in descriptions · the release date in What's new and About",
                      ru: "трекер выключается и включается без выхода из аккаунта · авторы комментариев с аватарами, Ctrl+клик открывает контакт · подсветка кода в описаниях · дата выхода версии в «Что нового» и «О программе»" } }
        ]
    },
    "0.10": {
        sections: [
            { title: { en: "Waiting for me", ru: "Ждут меня" },
              body: { en: "the sidebar lists the merge requests where someone waits for you — a review asked, a thread without your answer, a mention; i sets a thread aside, s puts a row off until tomorrow",
                      ru: "в сайдбаре — MR, где ждут тебя: просят ревью, тред без твоего ответа, упоминание; i — тред в игнор, s — отложить строку на завтра" } },
            { title: { en: "CI, the same everywhere", ru: "CI везде одинаково" },
              body: { en: "the card, the task and the sidebar read one verdict; c i opens the failed jobs and the end of the log; you hear when a pipeline fails and when it passes",
                      ru: "карточка, задача и сайдбар показывают одно и то же; c i — упавшие джобы и хвост лога; уведомление и когда упало, и когда прошло" } },
            { title: { en: "Calendar of its own", ru: "Календарь отдельным разделом" },
              body: { en: "Ctrl 4 opens the calendar, Ctrl 5 the docs",
                      ru: "Ctrl 4 — календарь, Ctrl 5 — доки" } },
            { title: { en: "Small screens", ru: "Маленькие экраны" },
              body: { en: "drag the sidebar between 160 and 320, narrower it becomes a rail; board columns fold by themselves when the window is tight",
                      ru: "сайдбар тянется от 160 до 320, уже — превращается в рейл; колонки доски сворачиваются сами, когда окну тесно" } },
            { title: { en: "Due dates ahead", ru: "Ближайшие сроки" },
              body: { en: "Today → Deadlines: “Due today” and “Upcoming” for 1 to 30 days",
                      ru: "Сегодня → Сроки: «Срок сегодня» и «Ближайшие» на 1–30 дней" } },
            { title: { en: "Pictures at full size", ru: "Картинки в полный размер" },
              body: { en: "screenshots in notes, tasks and Jira comments open full size; ← / → walk through the ticket's pictures",
                      ru: "скриншоты в заметках, задачах и комментариях Jira открываются в полный размер; ← / → листают картинки тикета" } },
            { title: { en: "Settings", ru: "Настройки" },
              body: { en: "one section per screen, with search; they open about thirteen times faster",
                      ru: "один раздел на экран и поиск; открываются примерно в 13 раз быстрее" } },
            { title: { en: "A calmer network", ru: "Спокойнее с сетью" },
              body: { en: "one retry rule up to 24 hours for every tracker and forge; a service that keeps failing pauses itself and says so; GitLab is no longer hammered",
                      ru: "одно правило повторов до 24 часов для всех трекеров и форджей; сервис, который раз за разом падает, сам встаёт на паузу и говорит об этом; GitLab больше не засыпается запросами" } },
            { title: { en: "Also", ru: "Ещё" },
              body: { en: "CODEOWNERS without gh / glab · repositories over SSH · tables pasted into notes · mouse back / forward",
                      ru: "CODEOWNERS без gh / glab · репозитории по SSH · вставка таблиц в заметки · кнопки мыши «назад / вперёд»" } }
        ],
        moved: { en: "Calendar is Ctrl 4 now, Docs Ctrl 5",
                 ru: "Календарь теперь Ctrl 4, Доки — Ctrl 5" }
    },
    "0.9": {
        sections: [
            { title: { en: "Move to profile", ru: "Перенос в профиль" },
              body: { en: "M → “Move to profile…”, or the selection bar; Ctrl N and quick capture take “+Work” for the profile",
                      ru: "M → «Перенести в профиль…» или панель выделения; Ctrl N и быстрый ввод понимают «+Работа»" } },
            { title: { en: "Repeats", ru: "Повторы" },
              body: { en: "“every 2 weeks”, “every mon, wed”, “every other day”; the next ones show faintly in Week and Month",
                      ru: "«каждые 2 недели», «каждый пн и ср», «через день»; следующие видны бледно в Неделе и Месяце" } },
            { title: { en: "Time zones", ru: "Часовые пояса" },
              body: { en: "a meeting keeps its own zone: pick it in the meeting, or type “15:00 EST”; your local time stays next to it",
                      ru: "у встречи свой пояс: выбрать во встрече или написать «15:00 по Москве»; рядом — ваше время" } },
            { title: { en: "Today for every profile", ru: "Сегодня по всем профилям" },
              body: { en: "Settings → Calendar → “Today shows”: this profile or all of them",
                      ru: "Настройки → Календарь → «Сегодня» показывает: этот профиль или все" } },
            { title: { en: "Hints that show once", ru: "Подсказки один раз" },
              body: { en: "when Tabless does something on its own — folds a merge request into its Jira ticket, keeps a move local, reads dates from text — it says so once, beside the thing, with where to change it",
                      ru: "когда Tabless делает что-то сам — склеивает MR с тикетом Jira, сдвигает карточку только у себя, понимает даты из текста, — он один раз говорит об этом рядом и подсказывает, где это изменить" } },
            { title: { en: "Notes as on the page", ru: "Заметки как на листе" },
              body: { en: "rich mode by default: airier lines, “/” on an empty line for blocks, task links as pills, inline code and pictures drawn in place",
                      ru: "rich-режим по умолчанию: просторные строки, «/» на пустой строке — блоки, ссылки на задачи плашками, код и картинки рисуются на месте" } },
            { title: { en: "Tabless Blue", ru: "Tabless Blue" },
              body: { en: "Settings → Appearance → Themes: “Tabless Blue”, the blue-black palette of the first designs; grey stays the default",
                      ru: "Настройки → Внешний вид → Темы: «Tabless Blue», сине-чёрная палитра первых макетов; серая остаётся по умолчанию" } },
            { title: { en: "Fewer stumbles", ru: "Меньше заминок" },
              body: { en: "about two hundred fixes from a day-long test by twenty kinds of engineers: keys, dates in Russian, the week grid, end of day, undo",
                      ru: "около двухсот исправлений после теста «рабочий день» двадцати разных инженеров: клавиши, даты по-русски, сетка недели, конец дня, отмена" } }
        ],
        moved: { en: "“When” and “Due” are now “Target start” and “Due date” · Scale and Contrast → Settings → Appearance, under More · Docs got a key: g d · n / p step the week",
                 ru: "«Когда» и «Срок» теперь «Целевое начало» и «Срок исполнения» · Масштаб и Контраст → Настройки → Внешний вид, под «ещё» · у Доков своя клавиша: g d · n / p листают неделю" }
    },
    "0.8": {
        sections: [
            { title: { en: "New name", ru: "Новое имя" },
              body: { en: "lowkey is now called Tabless; your data and settings are where you left them",
                      ru: "lowkey теперь называется Tabless; данные и настройки на месте" } },
            { title: { en: "Today", ru: "Сегодня" },
              body: { en: "the home screen: the day by the hour, in progress, deadlines",
                      ru: "главный экран: день по часам, в работе, сроки" } },
            { title: { en: "Tasks", ru: "Задачи" },
              body: { en: "board, list and calendar — one section with one filter",
                      ru: "доска, список и календарь — один раздел с общим фильтром" } },
            { title: { en: "Task as a document", ru: "Задача — документ" },
              body: { en: "a panel on the right, saves by itself, “Done” — d",
                      ru: "панель справа, сохраняется сама, «Готово» — d" } },
            { title: { en: "One input", ru: "Один ввод" },
              body: { en: "“tomorrow 15:00 p1” is understood wherever a task is created",
                      ru: "«завтра 15:00 p1» понимается везде, где создаётся задача" } },
            { title: { en: "Two styles", ru: "Два стиля" },
              body: { en: "“Bold” by default, “Quiet” in Settings → Appearance",
                      ru: "«Насыщенный» по умолчанию, «Тихий» — в Настройки → Внешний вид" } }
        ],
        moved: { en: "“Focus” and “Saved views” → “My views” · Timeline, Week, Month → Tasks · Tweaks → Settings",
                 ru: "«Фокус» и «Сохранённые виды» → «Мои виды» · Лента, Неделя, Месяц → Задачи · Твики → Настройки" }
    }
};

function lineOf(version) {
    var m = /^(\d+)\.(\d+)/.exec(String(version || ""));
    return m ? m[1] + "." + m[2] : "";
}

function forVersion(version) {
    return notes[lineOf(version)] || null;
}
