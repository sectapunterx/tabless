// Each guide keeps its address across languages and uses a real capture in the reader’s language.
import { GITHUB_URL } from '../lib/site';
import type { Lang } from './i18n';
import type { ScreenName } from '../lib/screens';

export interface Topic {
  slug: string;
  /** Footer link text. */
  link: string;
  title: string;
  description: string;
  h: string;
  lede: string;
  img: { name: ScreenName; alt: string };
  related: string[];
  source?: { href: string; label: string };
  commands?: [string, string][];
  table?: { caption: string; headers: [string, string, string]; rows: [string, string, string][] };
  cards: [string, string][];
  moreH: string;
  more: string[];
  faqH: string;
  faq: [string, string][];
  ctaH: string;
  ctaP: string;
}

const en: Topic[] = [
  {
    slug: 'kanban',
    link: 'What is Kanban?',
    title: 'What is Kanban? Try a personal Kanban board · Tabless',
    description: 'Move three cards on a sample Kanban board. Learn how to limit work in progress, spot a bottleneck and decide what to finish next. No sign-up.',
    h: 'What is Kanban and how do you use a board?',
    lede: 'Kanban is a way to manage the flow of work. Visualize tasks on a board, agree on when each one can move and pull new work when you have capacity. A growing pile of cards in one column tells you where to look for delays.',
    img: { name: 'board', alt: 'A personal Kanban board in Tabless with local tasks and issues from connected trackers' },
    related: ['offline-kanban-board', 'jira-gitlab-github'],
    cards: [
      ['Ready', 'Break “Build payments” into tasks with a clear result. “Write a test for a duplicate charge” is small enough to finish and check on its own.'],
      ['In progress', 'In this example, work on one task at a time. This is a work in progress (WIP) limit. Adjust it to suit your capacity.'],
      ['Done', 'Pick a finish line before starting. For a bug it could be a merged fix with a passing test. A change still in review counts as work in progress.'],
    ],
    moreH: 'Set up a personal Kanban board',
    more: [
      'Write down the tasks you expect to tackle today. Put the one that unlocks the next task first. In Tabless, open the board with `Alt+B` in Classic.',
      'Open the column menu and choose `Work-in-progress limit…`. Try `1`. The counter warns when you go over the limit. Set it to `0` to remove the limit.',
      'Before a meeting, leave a next step on the card. Try “Send two identical requests and check the number of charges.” Start there when you get back.',
      'If a task needs an answer, record who can unblock it and when to follow up. Count the waiting time as part of the work in progress.',
      'At the end of the week, look for the stage where tasks waited longest. Change one rule at a time. For example, check outstanding reviews before starting another feature.',
    ],
    faqH: 'Common Kanban questions',
    faq: [
      ['How is Kanban different from a to-do list?', 'A list reminds you what to do. A board also shows the stage each task has reached. Kanban adds rules for starting new work and helps you spot delays.'],
      ['Does Kanban require sprints?', 'No. New tasks can join the queue when they arrive. If your team uses sprints, a personal board can help you choose the next task within a sprint.'],
      ['How many columns should I start with?', 'Try three. If tasks regularly wait for review, give review its own column. A task in that column still counts toward your work in progress.'],
      ['What if an urgent bug comes in?', 'Mark the current task as paused. Leave a next step and a reason for switching. Decide when an exception to your limit makes sense and how you will get back to it.'],
    ],
    source: { href: 'https://kanbanguides.org/the-kanban-guide/', label: 'The Kanban Guide · practices and flow metrics' },
    ctaH: 'Make your own board in Tabless',
    ctaP: 'Start with personal tasks on your desktop. Connect Jira, GitLab or GitHub later if you need them.',
  },
  {
    slug: 'offline-kanban-board',
    link: 'Offline Kanban board',
    title: 'Offline Kanban board for Windows, macOS and Linux · Tabless',
    description: 'Download a free desktop Kanban board. Move cards, set your next step and find tasks offline. No account needed. Connect Jira, GitLab or GitHub when you want to.',
    h: 'An offline Kanban board for personal tasks',
    lede: 'Keep your own board on Windows, macOS or Linux. Add a task, set its status and keep working when the VPN drops. You can try it without signing in or moving your team.',
    related: ['kanban', 'jira-gitlab-github'],
    img: { name: 'board', alt: 'Personal board in Tabless with payment issues grouped by status' },
    cards: [
      ['Start locally', 'In Today, enter “Review login” and press Enter. Press Alt+B in Classic to open the board. No account is required.'],
      ['Move a task', 'Drag the card to another column as you start work. Press Ctrl+Z to undo a local move.'],
      ['Finish and find it', 'Select the task and press Ctrl+D in Classic to complete it. Search by title with Ctrl+K.'],
    ],
    moreH: 'Keep both hands on the keyboard',
    more: [
      'New installations use `Classic`. Switch from board to list with `Alt+L` or return with `Alt+B`.',
      'Prefer `Vim`? Select it in Settings → Keys. Press `G` then `B` for the board and `D` on a selected task to mark it done.',
      'Check your own bindings with `Ctrl+/`. Use ⌘ on Mac where shown by the app.',
    ],
    faqH: 'Using a board at work',
    faq: [
      ['How can I check that the board works offline?', 'Start without connecting any accounts. Create a test card, disconnect from the network and move it. Close and reopen Tabless while still offline. Search for the card to check its new status.'],
      ['Is there a portable Kanban board for Windows?', 'Download the portable ZIP, extract it and start `tabless.exe` without an installer. By default, your board lives in your Windows profile. Copying the app folder alone will leave your data behind. Find the data folder in Settings → About → Storage.'],
      ['Can my team see this board?', 'It belongs to your local workspace. Connect your team tracker in Settings → Trackers to read shared issues. Verify your company’s server address before signing in.'],
      ['Does moving a card change a remote issue?', 'By default the move is local. For supported trackers, enable status writes separately and check the response after submitting a change.'],
      ['What if the VPN drops?', 'Your local board stays available. A cached issue may be stale. After reconnecting, refresh the source and verify the current status before retrying.'],
    ],
    ctaH: 'Start with a local task',
    ctaP: 'Free and open source. Check your operating system and package on the download page.',
  },
  {
    slug: 'offline-task-manager',
    link: 'Offline task manager',
    title: 'Offline task manager for Windows, macOS and Linux · Tabless',
    description: 'Plan a task offline, add a note, then find your work after restarting. Learn how to disable automatic update checks and transfer attachments.',
    h: 'An offline task manager for your day',
    lede: 'Plan a task and return to it after a meeting. Your tasks, notes and schedule live on your computer. No Tabless account is required.',
    related: ['offline-kanban-board', 'super-productivity-alternative'],
    img: { name: 'today', alt: 'Sample Today view with scheduled work and meetings' },
    cards: [
      ['Capture', 'Type “Review login tomorrow 10:00 p1 #api” in Today. Check the suggestions and press Enter. In an existing profile, press Ctrl+N to begin.'],
      ['Plan', 'Check the scheduled time on the task. Adjust it directly or drag the task on the calendar. A deadline is a separate choice.'],
      ['Return', 'Reopen the app, press Ctrl+K and search for “Review login”. Open the task and add the next step to its checklist.'],
    ],
    moreH: 'Before you work offline',
    more: [
      'To skip the automatic GitHub update check from the first launch, start Tabless with `--no-update-check`. Manual checks still contact GitHub.',
      'Leave services disconnected if you only need local work. Previously connected trackers, calendars and Git repositories may contact their servers.',
      'Open Settings → Data to export a profile. Moving only `state.json` leaves attachment files behind.',
    ],
    faqH: 'Files and access',
    faq: [
      ['Can I take my tasks to another computer?', 'Export the profile as JSON, check for missing files, import it on the new computer and open the attachments. Keep the original until you verify the copy.'],
      ['Can I bring notes from Obsidian?', 'Preview a Markdown folder before importing it. Review files and any conflicts on subsequent imports.'],
      ['Does offline mean no connections at all?', 'No account is needed for local work. Automatic checks for new versions are on by default. Disable them in Settings → About. External services need a connection to refresh or publish changes.'],
    ],
    ctaH: 'Plan your first day',
    ctaP: 'Check the package and company policy before you install.',
  },
  {
    slug: 'jira-gitlab-github',
    link: 'Jira, GitLab and GitHub',
    title: 'Jira, GitLab and GitHub issues on one board · Tabless',
    description: 'Bring assigned issues into a personal task planner. Set up Jira Data Center and GitLab, block time on your calendar and find a draft reply after a meeting.',
    h: 'How to plan Jira, GitLab and GitHub issues on one board',
    lede: 'You own PAY-211 in Jira, a GitLab review needs a reply and a library bug lives on GitHub. Put all three on your personal board in Tabless. Decide what to finish before the next meeting without rearranging anyone else’s board.',
    img: { name: 'task', alt: 'The PAY-211 issue in Tabless with task details and the next step' },
    related: ['offline-kanban-board', 'terminal-logs'],
    cards: [
      ['Jira', 'Open Settings → Trackers. Enter the server URL. Use your account email and an API token for Cloud. For Data Center with a personal access token, leave email blank. Blank JQL starts with issues assigned to you.'],
      ['GitLab', 'For self-managed GitLab, check the host first. Choose a project by ID or group/project. Leave the project blank to start with issues assigned to you.'],
      ['GitHub', 'Connect GitHub.com and set owner/repo to follow one repository. Leave it blank for assigned issues. Only connect the sources you need.'],
    ],
    moreH: 'Return to the issue after a meeting',
    more: [
      'Press `Ctrl+K` and type the issue key. Check both the source and the project. Issue numbers can repeat across servers.',
      'Add a next step to the card. Reserve a 45-minute slot in the calendar to test the fix. Moving that block leaves the deadline alone.',
      'Interrupted mid-reply? Save a draft. Search Tasks for `has:draft`, open the thread and check the destination and message before sending.',
    ],
    faqH: 'Working with company accounts',
    faq: [
      ['Do I need admin access to configure webhooks?', 'Normal refreshes use polling without webhooks. Your employer’s policy determines which sign-in methods and tokens are available.'],
      ['Will my teammates see my changes?', 'Tracker access starts read-only. To write to a supported service, enable the relevant action, check the destination and confirm sending.'],
      ['How soon will I see CI finish?', 'The status appears after a successful refresh. Timing depends on your network, the server, app activity and power settings.'],
    ],
    source: { href: GITHUB_URL + '/blob/master/docs/INTEGRATIONS.md', label: 'Actions and limits for each service' },
    ctaH: 'Start with one source',
    ctaP: 'Connect one project and look up a familiar issue by key. Add the next tracker when you need it.',
  },
  {
    slug: 'super-productivity-alternative',
    link: 'Compare with Super Productivity',
    title: 'Super Productivity alternative for developers · Tabless',
    description: 'Compare Tabless and Super Productivity for personal tasks, Jira and GitLab, supported devices and sync. Try one interrupted workday before switching.',
    h: 'Tabless or Super Productivity for personal tasks?',
    lede: 'Both are free, open source and work offline. For tasks on a phone or in a browser, start with Super Productivity. For a desktop workflow that takes you back to an issue, a terminal log and a half-written reply after a meeting, try this exercise in Tabless.',
    img: { name: 'calendar', alt: 'Meetings and blocks of planned work in the desktop calendar in Tabless' },
    related: ['jira-gitlab-github', 'offline-task-manager'],
    table: {
      caption: 'Tabless and Super Productivity for personal tasks',
      headers: ['What to check', 'Tabless', 'Super Productivity'],
      rows: [
        ['Platforms', 'Windows, macOS and Linux', 'Desktop, Android, iOS and the web'],
        ['Issue trackers', 'Jira, GitLab, GitHub and more. Enable writes separately.', 'Includes Jira, GitLab and GitHub, with support for self-hosted Jira and GitLab.'],
        ['Moving between devices', 'Profile export or sync through a Git repository you choose', 'Options include WebDAV, Dropbox and Super Sync'],
      ],
    },
    cards: [
      ['Before a meeting', 'Create a sample task called “Replay the request”. Write down which response you expect and reserve half an hour on the calendar.'],
      ['When the build fails', 'Save the test output in a note from the terminal. Remember a distinctive error message. Check whether you can get back to the original file.'],
      ['After the meeting', 'Find the task and error again. Count the steps and check whether you can tell what to do next.'],
    ],
    moreH: 'How to compare the apps on your own work',
    more: [
      'Pick a real task without private data. In both apps, try planning the work and picking it up again an hour later.',
      'Go offline and check what you can still reach. Pay attention to the attachments and notes that matter to your workflow.',
      'Test export and recovery on sample data before moving anything. For Git sync, check that every profile can be shared with the chosen repository.',
    ],
    faqH: 'Before switching',
    faq: [
      ['Can I import a Super Productivity backup?', 'Tabless has no direct importer for that backup. Keep your original data and start with one local task or connect a familiar issue tracker.'],
      ['Can I manage tasks in a browser?', 'The Tabless website offers temporary examples. Saving work requires the desktop app. Super Productivity also offers a web app.'],
    ],
    source: { href: 'https://super-productivity.com/', label: 'Devices and sync options on the Super Productivity website' },
    ctaH: 'Test your own workflow',
    ctaP: 'A single local task is enough to get started. Leave your work accounts disconnected until you need them.',
  },
  {
    slug: 'terminal-logs',
    link: 'Terminal logs',
    title: 'Save terminal output to a note with a log file · Tabless',
    description: 'Pipe stdout and stderr into a note on Linux, macOS or Windows. Try a short command, find an error in the highlighted preview and open the original log.',
    h: 'How to save terminal output to a note',
    lede: 'Review a change while the tests run. Once the output stream closes, Tabless creates a separate note with a highlighted preview and attaches the complete stream. Try a short command with sample data first.',
    img: { name: 'knowledge', alt: 'An investigation in the Tabless workspace with searchable notes' },
    related: ['jira-gitlab-github', 'offline-task-manager'],
    commands: [
      ['Linux and macOS', 'printf "INFO start\\nERROR retry 42\\n" | tabless note --stdin --title "Build 42"'],
      ['Windows PowerShell', '"INFO start", "ERROR retry 42" | tabless-cli.exe note --stdin --title "Build 42"'],
      ['Linux and macOS · stdout and stderr', './my_app --debug 2>&1 | tabless note --stdin --title my_app'],
    ],
    cards: [
      ['Find the command', 'Check that your shell can find the executable. On Windows you can run .\\tabless-cli.exe from the app folder. Remove tokens and personal data from the stream before capture.'],
      ['Capture both streams', 'In the third example, 2>&1 directs standard error to the same stream as normal output. Substitute your own program and flags.'],
      ['Return to the error', 'Open Build 42 from the notification or find it in Notes. Look for retry 42. Open the terminal.log attachment to inspect the full stream.'],
    ],
    moreH: 'What happens with a large file?',
    more: [
      'The preview shows up to 2,000 lines within 256 KiB. Long logs keep the beginning and the final messages in view. The complete log stays attached.',
      'Empty streams and inputs over 100 MiB are rejected. Add `--json` to check the byte count and `previewClipped` field.',
      'A long command keeps the profile selected at the start of capture. Check the build exit status separately from the result of saving the note.',
    ],
    faqH: 'Working with logs',
    faq: [
      ['Why has the note not appeared yet?', 'Tabless waits for the end of the input stream. A command like tail -f keeps writing until you stop it.'],
      ['Can I save an existing file?', 'In Bash, run `tabless note --stdin < build.log` or import the file from the app.'],
    ],
    source: { href: GITHUB_URL + '/blob/master/docs/CLI.md#capture-a-terminal-log', label: 'Command options and recovery after a failed save' },
    ctaH: 'Capture your first log',
    ctaP: 'Start with two test lines and check the attached file.',
  },
];

const ru: Topic[] = [
  {
    slug: 'kanban',
    link: 'Что такое канбан',
    title: 'Что такое канбан и как вести доску · Пример в Tabless',
    description: 'Попробуйте канбан на примере из трёх задач. Перемещайте карточки, ограничьте работу в процессе и решите, что закончить первым. Без регистрации.',
    h: 'Что такое канбан и как вести доску',
    lede: 'Канбан — метод управления потоком работы. Задачи видны на доске, у каждого этапа есть правила перехода. Когда часть работы завершена, можно взять следующую задачу. Если карточки копятся в одной колонке, стоит разобраться, что мешает им двигаться дальше.',
    img: { name: 'board', alt: 'Канбан в Tabless. Личные задачи и карточки из трекеров на одной доске' },
    related: ['offline-kanban-board', 'jira-gitlab-github'],
    cards: [
      ['Очередь', 'Разбейте «Сделать платежи» на проверяемые задачи. «Написать тест на двойное списание» можно закончить и проверить отдельно.'],
      ['В работе', 'Для примера договоримся вести только одну задачу одновременно. Такой предел называют лимитом незавершённой работы, или WIP-лимитом. Подберите его по нагрузке.'],
      ['Готово', 'Заранее определите, что значит «готово». Для бага это может быть исправление в основной ветке и пройденный тест. Пока идёт ревью, работа ещё не закончена.'],
    ],
    moreH: 'Как настроить личный канбан',
    more: [
      'Запишите задачи на ближайший день. Первой поставьте ту, которая разблокирует следующую. В Tabless откройте доску через `Alt+B` в схеме Classic.',
      'В меню колонки выберите «Лимит незавершённого…» и укажите `1`. При превышении лимита счётчик предупредит об этом, карточки по-прежнему можно перемещать. Значение `0` снимает ограничение.',
      'Перед встречей оставьте следующий шаг на карточке. Например, «повторить два одинаковых запроса и проверить списание». После звонка продолжите отсюда.',
      'Если задача ждёт ответа, отметьте, от кого он нужен и когда стоит вернуться к вопросу. Сделайте ожидание видимым и учитывайте его в лимите.',
      'В конце недели посмотрите, на каком этапе чаще всего задерживалась работа. Меняйте одно правило за раз. Например, проверяйте входящие ревью перед началом следующей задачи.',
    ],
    faqH: 'Вопросы о канбане',
    faq: [
      ['Чем канбан отличается от списка дел?', 'Список напоминает, что нужно сделать. Доска показывает ещё и стадию каждой задачи. Канбан добавляет правила, по которым вы берёте новую работу, и помогает заметить задержки.'],
      ['Обязательно ли нужны спринты?', 'Нет. Можно пополнять очередь по мере поступления задач. Если у команды есть спринты, личная доска помогает выбрать следующую задачу внутри спринта.'],
      ['Сколько колонок нужно?', 'Начните с трёх. Если задачи часто ждут проверки, добавьте отдельный этап ревью. Задача в этой колонке по-прежнему считается начатой.'],
      ['Что делать, если пришёл срочный баг?', 'Обозначьте текущую задачу как приостановленную, запишите следующий шаг и причину смены приоритета. Договоритесь, когда можно временно превысить лимит и как вернуться к нему.'],
    ],
    source: { href: 'https://kanbanguides.org/the-kanban-guide/', label: 'The Kanban Guide · принципы метода и метрики потока' },
    ctaH: 'Соберите свою доску в Tabless',
    ctaP: 'Начните с личных задач на компьютере. Подключить Jira, GitLab или GitHub можно позже.',
  },
  {
    slug: 'offline-kanban-board',
    link: 'Офлайн-доска',
    title: 'Офлайн канбан-доска для Windows, macOS и Linux · Tabless',
    description: 'Скачайте бесплатную канбан-доску для компьютера. Создавайте карточки, добавляйте чек-листы и меняйте статусы без интернета и регистрации.',
    h: 'Личная канбан-доска без интернета',
    lede: 'Tabless — бесплатная офлайн-доска для задач на Windows, macOS и Linux. Распределяйте карточки по колонкам, отмечайте пункты чек-листа и продолжайте работу при разрыве VPN. Для локальной доски не нужна регистрация.',
    related: ['kanban', 'jira-gitlab-github'],
    img: { name: 'board', alt: 'Личная доска в Tabless с задачами по платежам, сгруппированными по статусу' },
    cards: [
      ['Создайте задачу', 'На экране «Сегодня» введите «Проверить вход» и нажмите Enter. В Classic откройте доску через Alt+B. Регистрация не нужна.'],
      ['Начните работу', 'Перетащите карточку в другую колонку. Чтобы отменить локальное перемещение, нажмите Ctrl+Z.'],
      ['Завершите задачу', 'Выберите задачу и нажмите Ctrl+D в Classic. Найти её по названию можно через Ctrl+K.'],
    ],
    moreH: 'Работа с клавиатуры',
    more: [
      'При новой установке включена схема `Classic`. Перейдите к списку через `Alt+L` или вернитесь к доске через `Alt+B`.',
      'Привыкли к `Vim`? Выберите эту схему в разделе «Настройки → Клавиши». Нажмите `G`, затем `B` для перехода к доске. Клавиша `D` завершит выбранную задачу.',
      'Проверьте свои сочетания через `Ctrl+/`. На Mac используйте ⌘ там, где он показан в приложении.',
    ],
    faqH: 'Работа с командой',
    faq: [
      ['Как проверить, что доска работает офлайн?', 'Создайте тестовую карточку без подключения трекеров. Отключите интернет и передвиньте её. Закройте и снова запустите Tabless без сети. Найдите карточку и проверьте, сохранился ли статус.'],
      ['Можно запустить доску без установки на Windows?', 'Да. Скачайте portable ZIP, распакуйте архив и запустите `tabless.exe`. По умолчанию доска хранится в профиле Windows. При копировании папки с программой данные останутся на этом компьютере. Путь к ним можно посмотреть в настройках в разделе «О программе».'],
      ['Коллеги увидят мою доску?', 'Это личная доска. Чтобы получить общие задачи, откройте «Настройки → Трекеры». Перед входом проверьте адрес сервера компании.'],
      ['Перенос карточки изменит статус в трекере?', 'По умолчанию перемещение локальное. Для поддерживаемых трекеров запись статуса разрешается отдельно. После отправки проверьте ответ сервиса.'],
      ['Что будет при разрыве VPN?', 'Локальная доска останется доступна. Данные тикета могут устареть. После восстановления связи обновите источник и проверьте статус перед повторной отправкой.'],
    ],
    ctaH: 'Начните с личной задачи',
    ctaP: 'Бесплатно, с открытым кодом. Сверьте операционную систему и сборку на странице загрузки.',
  },
  {
    slug: 'offline-task-manager',
    link: 'Менеджер задач офлайн',
    title: 'Менеджер задач без интернета для Windows, macOS и Linux · Tabless',
    description: 'Запланируйте задачу офлайн и найдите её после перезапуска. Узнайте, как отключить проверку обновлений и перенести вложения.',
    h: 'Менеджер задач для работы офлайн',
    lede: 'Запланируйте задачу и вернитесь к ней после встречи. Задачи, заметки и план дня хранятся на компьютере. Аккаунт Tabless не нужен.',
    related: ['offline-kanban-board', 'super-productivity-alternative'],
    img: { name: 'today', alt: 'Пример экрана «Сегодня» со встречами и задачами по времени' },
    cards: [
      ['Запишите', 'На экране «Сегодня» введите «Проверить вход завтра 10:00 p1 #api». Сверьте подсказки и нажмите Enter. В существующем профиле начните с Ctrl+N.'],
      ['Запланируйте', 'Проверьте время в карточке. Измените его в задаче или перетащите задачу в календаре. Срок сдачи задаётся отдельно.'],
      ['Вернитесь', 'Снова откройте приложение, нажмите Ctrl+K и введите «Проверить вход». Откройте задачу и добавьте следующий шаг в чек-лист.'],
    ],
    moreH: 'Перед работой в закрытом контуре',
    more: [
      'Чтобы пропустить автоматическую проверку обновлений с первого запуска, используйте параметр `--no-update-check`. Ручная проверка по-прежнему обращается к GitHub.',
      'Для локальной работы оставьте сервисы отключёнными. Ранее подключённые трекеры, календари и репозитории Git могут обращаться к своим серверам.',
      'Экспортируйте профиль через «Настройки → Данные». Если перенести только `state.json`, файлы вложений останутся на старом компьютере.',
    ],
    faqH: 'Файлы и доступ',
    faq: [
      ['Как перенести задачи на другой компьютер?', 'Экспортируйте профиль в JSON. Проверьте, все ли файлы вошли в экспорт. Импортируйте профиль на другом компьютере и откройте вложения. Сохраните оригинал до окончания проверки.'],
      ['Подойдут заметки из Obsidian?', 'Проверьте содержимое папки Markdown перед импортом. При повторном импорте проверьте изменения и возможные конфликты.'],
      ['Будут ли сетевые запросы?', 'Для локальной работы не нужна регистрация. Проверка новых версий по умолчанию включена. Отключите её в разделе «Настройки → О программе». Для обновления данных сервисов и отправки изменений потребуется сеть.'],
    ],
    ctaH: 'Запланируйте первый день',
    ctaP: 'Перед установкой сверьте пакет и правила вашей компании.',
  },
  {
    slug: 'jira-gitlab-github',
    link: 'Jira, GitLab и GitHub',
    title: 'Задачи Jira, GitLab и GitHub на одной доске · Tabless',
    description: 'Соберите задачи из рабочих трекеров на личной доске. Настройте Jira Data Center и GitLab, запланируйте время и найдите незаконченный ответ после встречи.',
    h: 'Как собрать задачи из Jira, GitLab и GitHub на одной доске',
    lede: 'В Jira вам назначили PAY-211, в GitLab ждут ревью, а в GitHub остался баг в библиотеке. В Tabless можно выбрать, чем заняться до следующей встречи, и оставить командные доски без изменений.',
    img: { name: 'task', alt: 'Карточка PAY-211 с деталями задачи и следующим шагом в Tabless' },
    related: ['offline-kanban-board', 'terminal-logs'],
    cards: [
      ['Jira', 'В разделе «Настройки → Трекеры» укажите адрес сервера. Для Cloud нужны почта и токен API. Для Data Center с персональным токеном оставьте почту пустой. Пустой JQL покажет назначенные вам задачи.'],
      ['GitLab', 'Для внутреннего GitLab проверьте адрес хоста. Укажите ID проекта или путь group/project. Чтобы начать с назначенных вам задач, оставьте поле проекта пустым.'],
      ['GitHub', 'Подключите GitHub.com и укажите owner/repo, если интересует конкретный репозиторий. Без него начните с назначенных задач. Добавляйте только нужные источники.'],
    ],
    moreH: 'Вернитесь к задаче после встречи',
    more: [
      'Нажмите `Ctrl+K` и введите ключ задачи. Сверьте источник и проект. Если работаете с несколькими серверами, один и тот же номер может означать разные задачи.',
      'Запишите следующий шаг на карточке. Выделите в календаре свободные 45 минут на проверку. При переносе рабочего блока срок задачи остаётся прежним.',
      'Если прервались на ответе, сохраните черновик. В поиске задач введите `has:draft`. Откройте нужное обсуждение и перед отправкой проверьте адресата и текст.',
    ],
    faqH: 'Доступ к рабочим сервисам',
    faq: [
      ['Нужен ли администратор для вебхуков?', 'Для обычной проверки обновлений вебхуки не нужны. Tabless опрашивает подключённые сервисы. Права на вход и выдачу токенов зависят от политики компании.'],
      ['Увидит ли команда изменения?', 'Изначально трекеры подключаются только для чтения. Для доступных действий с записью включите разрешение, проверьте цель и подтвердите отправку.'],
      ['Когда станет видно, что CI завершился?', 'После успешного обновления статуса. Скорость зависит от сети, ответа сервера, активности приложения и настроек энергосбережения.'],
    ],
    source: { href: GITHUB_URL + '/blob/master/docs/INTEGRATIONS.md', label: 'Доступные действия и ограничения для каждого сервиса' },
    ctaH: 'Начните с одного источника',
    ctaP: 'Подключите один проект и найдите знакомую задачу по ключу. Добавьте второй трекер, когда будете готовы.',
  },
  {
    slug: 'super-productivity-alternative',
    link: 'Сравнить с Super Productivity',
    title: 'Альтернатива Super Productivity для разработчиков · Tabless',
    description: 'Сравните Tabless и Super Productivity по платформам, работе с Jira и GitLab и переносу данных. Попробуйте один рабочий сценарий без переезда всей команды.',
    h: 'Tabless или Super Productivity для личных задач?',
    lede: 'Оба приложения бесплатны, имеют открытый код и работают офлайн. Если важно вести задачи с телефона и из браузера, присмотритесь к Super Productivity. Если нужно вернуться из встречи к конкретному тикету, логу и черновику ответа на компьютере, попробуйте этот сценарий в Tabless.',
    img: { name: 'calendar', alt: 'Календарь Tabless со встречами и рабочими блоками разработчика' },
    related: ['jira-gitlab-github', 'offline-task-manager'],
    table: {
      caption: 'Tabless и Super Productivity для личных задач',
      headers: ['Что проверить', 'Tabless', 'Super Productivity'],
      rows: [
        ['Устройства', 'Windows, macOS и Linux', 'Компьютер, Android, iOS и браузер'],
        ['Трекеры', 'Jira, GitLab, GitHub и другие. Доступ на запись включается отдельно.', 'В том числе Jira, GitLab и GitHub. Есть поддержка собственных серверов Jira и GitLab.'],
        ['Обмен данными', 'Экспорт профиля или синхронизация через свой Git-репозиторий', 'Среди вариантов есть WebDAV, Dropbox и Super Sync'],
      ],
    },
    cards: [
      ['Перед встречей', 'Создайте тестовую задачу «Повторить запрос». Запишите, какой ответ ждёте, и выделите полчаса в календаре.'],
      ['Когда сборка упала', 'Сохраните вывод тестов в заметку из терминала. Запомните характерную строку ошибки. Проверьте, получается ли вернуться к исходному файлу.'],
      ['После встречи', 'Снова найдите задачу и ошибку. Посмотрите, сколько действий вам понадобилось и осталось ли понятно, что делать дальше.'],
    ],
    moreH: 'Как сравнить приложения на своей работе',
    more: [
      'Выберите одну реальную задачу без закрытых данных. В обоих приложениях попробуйте спланировать её и вернуться к работе через час.',
      'Проверьте, что останется доступно в дороге без сети. Обратите внимание на вложения и заметки, которыми вы пользуетесь чаще всего.',
      'До переноса данных проверьте экспорт и восстановление на отдельном примере. Для Git убедитесь, что все профили можно передавать в выбранный репозиторий.',
    ],
    faqH: 'Перед переходом',
    faq: [
      ['Можно ли импортировать резервную копию Super Productivity?', 'Прямого импорта такой копии в Tabless нет. Сохраните исходные данные и начните с одной задачи или подключите знакомый трекер.'],
      ['Можно ли вести задачи в браузере?', 'На сайте Tabless доступны учебные примеры. Для сохранения задач нужен настольный клиент. У Super Productivity есть веб-версия.'],
    ],
    source: { href: 'https://super-productivity.com/', label: 'Платформы и варианты синхронизации на сайте Super Productivity' },
    ctaH: 'Проверьте свой сценарий',
    ctaP: 'Начните без подключения рабочих учётных записей. Для эксперимента достаточно одной локальной задачи.',
  },
  {
    slug: 'terminal-logs',
    link: 'Логи из терминала',
    title: 'Как сохранить вывод команды в заметку с логом · Tabless',
    description: 'Примеры команд для Linux, macOS и Windows. Соберите stdout и stderr в одну заметку, найдите ошибку в логе и сохраните исходный файл.',
    h: 'Как сохранить лог из терминала в заметку',
    lede: 'Пока тесты идут, отвечайте на ревью. Когда команда закроет поток вывода, Tabless создаст отдельную заметку с подсветкой и прикрепит весь полученный лог. Для проверки подойдёт короткая команда с тестовыми данными.',
    img: { name: 'knowledge', alt: 'Поиск по материалам расследования в рабочем пространстве Tabless' },
    related: ['jira-gitlab-github', 'offline-task-manager'],
    commands: [
      ['Linux и macOS', 'printf "INFO start\\nERROR retry 42\\n" | tabless note --stdin --title "Build 42"'],
      ['Windows PowerShell', '"INFO start", "ERROR retry 42" | tabless-cli.exe note --stdin --title "Build 42"'],
      ['Linux и macOS · вывод и ошибки процесса', './my_app --debug 2>&1 | tabless note --stdin --title my_app'],
    ],
    cards: [
      ['Подготовьте команду', 'Убедитесь, что исполняемый файл доступен в терминале. В Windows можно запустить .\\tabless-cli.exe из папки приложения. Удалите из потока токены и персональные данные до сохранения.'],
      ['Соберите обе части лога', 'В третьем примере 2>&1 направляет сообщения об ошибках в тот же поток, что и обычный вывод. Подставьте свою программу и её параметры.'],
      ['Вернитесь к ошибке', 'Откройте заметку Build 42 из уведомления или в разделе заметок. Найдите retry 42. Во вложении terminal.log останется весь полученный поток.'],
    ],
    moreH: 'Что произойдёт с большим файлом',
    more: [
      'Предпросмотр показывает до 2 000 строк в пределах 256 КиБ. В длинном логе видны начало и последние сообщения. Полный текст остаётся во вложении.',
      'Пустой поток и ввод больше 100 МиБ отклоняются. Параметр `--json` позволяет проверить размер вложения и признак `previewClipped`.',
      'При обработке длинной команды профиль определяется в начале записи. Успешная запись заметки сама по себе ничего не говорит об успехе сборки.',
    ],
    faqH: 'Работа с логами',
    faq: [
      ['Почему заметка ещё не появилась?', 'Программа ждёт конца входного потока. Непрерывная команда вроде tail -f продолжает писать, пока вы её не остановите.'],
      ['Как сохранить существующий файл?', 'В оболочке Bash выполните `tabless note --stdin < build.log` или импортируйте файл через приложение.'],
    ],
    source: { href: GITHUB_URL + '/blob/master/docs/CLI.md#capture-a-terminal-log', label: 'Команды, параметры и восстановление после ошибки' },
    ctaH: 'Сохраните первый лог',
    ctaP: 'Начните с двух тестовых строк и проверьте содержимое вложения.',
  },
];

export const topics: Record<Lang, Topic[]> = { en, ru };

export function topic(lang: Lang, slug: string): Topic {
  const t = topics[lang].find((x) => x.slug === slug);
  if (!t) throw new Error(`no topic ${slug} for ${lang}`);
  return t;
}
