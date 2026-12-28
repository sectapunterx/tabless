// Pages for what people search for ("offline kanban board", "offline task manager"), one per
// language. Each answers one query with facts from site/PROMISES.md; the home page stays the tour.
import type { Lang } from './i18n';

export interface Topic {
  slug: string;
  /** Footer link text. */
  link: string;
  title: string;
  description: string;
  kicker: string;
  h: string;
  lede: string;
  /** Picture under the lede: a file in public/img and its alt text. */
  img: { src: string; alt: string };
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
    slug: 'offline-kanban-board',
    link: 'Offline kanban board',
    title: 'Offline kanban board for your desktop · Tabless',
    description: 'Create a local board, move tasks between columns and find them again with Ctrl+K. Connect your team tracker only if you need it.',
    kicker: 'Tabless · Tasks',
    h: 'An offline kanban board for your work',
    lede: 'Start with one task on your computer. Arrange work by status, add a checklist and take the board with you when your VPN disconnects.',
    img: { src: 'img/board.png', alt: 'Sample Tabless board showing tasks in status columns' },
    cards: [
      ['Start locally', 'In Today, enter “Review login” and press Enter. Press Alt+B in Classic to open the board. No account is required.'],
      ['Move a task', 'Drag the card to another column as you start work. Press Ctrl+Z to undo a local move.'],
      ['Finish and find it', 'Select the task and press Ctrl+D in Classic to complete it. Search by title with Ctrl+K.'],
    ],
    moreH: 'Keep both hands on the keyboard',
    more: [
      'New installations use `Classic`. Switch from board to list with `Alt+L` or return with `Alt+B`.',
      'Prefer `Vim`? Select it in Settings → Hotkeys. Press `G` then `B` for the board and `D` on a selected task to mark it done.',
      'Check your own bindings with `Ctrl+/`. Use ⌘ on Mac where shown by the app.',
    ],
    faqH: 'Using a board at work',
    faq: [
      ['Can my team see this board?', 'It belongs to your local workspace. Connect your team tracker in Settings → Integrations to read shared issues. Verify your company’s server address before signing in.'],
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
    kicker: 'Tabless · Today',
    h: 'An offline task manager for your day',
    lede: 'Plan a task and return to it after a meeting. Your tasks, notes and schedule live on your computer. No Tabless account is required.',
    img: { src: 'img/today.png', alt: 'Sample Today view with scheduled work and meetings' },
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
];

const ru: Topic[] = [
  {
    slug: 'offline-kanban-board',
    link: 'Канбан-доска офлайн',
    title: 'Канбан-доска без интернета для компьютера · Tabless',
    description: 'Создайте локальную задачу, переместите её между колонками и найдите через Ctrl+K. Подключить трекер команды можно позже.',
    kicker: 'Tabless · Задачи',
    h: 'Канбан-доска для работы офлайн',
    lede: 'Начните с одной задачи. Распределите работу по колонкам, добавьте чек-лист и продолжайте работать на доске при разрыве VPN.',
    img: { src: 'img/board.png', alt: 'Пример доски Tabless с задачами в колонках по статусам' },
    cards: [
      ['Создайте задачу', 'На экране «Сегодня» введите «Проверить вход» и нажмите Enter. В Classic откройте доску через Alt+B. Регистрация не нужна.'],
      ['Начните работу', 'Перетащите карточку в другую колонку. Чтобы отменить локальное перемещение, нажмите Ctrl+Z.'],
      ['Завершите задачу', 'Выберите задачу и нажмите Ctrl+D в Classic. Найти её по названию можно через Ctrl+K.'],
    ],
    moreH: 'Работа с клавиатуры',
    more: [
      'При новой установке включена схема `Classic`. Перейдите к списку через `Alt+L` или вернитесь к доске через `Alt+B`.',
      'Привыкли к `Vim`? Выберите эту схему в разделе «Настройки → Горячие клавиши». Нажмите `G`, затем `B` для перехода к доске. Клавиша `D` завершит выбранную задачу.',
      'Проверьте свои сочетания через `Ctrl+/`. На Mac используйте ⌘ там, где он показан в приложении.',
    ],
    faqH: 'Работа с командой',
    faq: [
      ['Коллеги увидят мою доску?', 'Это личная доска. Чтобы получить общие задачи, откройте «Настройки → Интеграции». Перед входом проверьте адрес сервера компании.'],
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
    kicker: 'Tabless · Сегодня',
    h: 'Менеджер задач для работы офлайн',
    lede: 'Запланируйте задачу и вернитесь к ней после встречи. Задачи, заметки и план дня хранятся на компьютере. Аккаунт Tabless не нужен.',
    img: { src: 'img/today.png', alt: 'Пример экрана «Сегодня» со встречами и задачами по времени' },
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
];

export const topics: Record<Lang, Topic[]> = { en, ru };

export function topic(lang: Lang, slug: string): Topic {
  const t = topics[lang].find((x) => x.slug === slug);
  if (!t) throw new Error(`no topic ${slug} for ${lang}`);
  return t;
}
