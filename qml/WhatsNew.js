.pragma library

// Bundle only the tour for this release line. Earlier release notes live on
// GitHub. Patch updates stay on the same line and never replay the tour.
var notes = {
    "0.14": {
        sections: [
            { title: { en: "Add a task where it belongs", ru: "Добавить задачу прямо в колонке" },
              body: { en: "Use the plus in a column and press Enter to save. Keep typing to add another task. The filter menu lets you pick more than one tracker status, including names like On Hold.",
                      ru: "Нажмите плюс в колонке и сохраните задачу по Enter. Сразу можно ввести следующую. В меню фильтров выбирайте несколько статусов трекера, в том числе с пробелами, например On Hold." } },
            { title: { en: "Triage reviews and CI", ru: "Разобрать ревью и результаты CI" },
              body: { en: "Open a review from Inbox. Follow a comment to the matching lines of code, then press Esc to go back. Search Tasks for has:draft to find unfinished replies.",
                      ru: "Откройте ревью из «К разбору». Из комментария можно перейти к нужной строке кода, а по Esc вернуться. Для поиска начатых ответов введите has:draft в «Задачах»." } },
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
    }
};

function lineOf(version) {
    var m = /^(\d+)\.(\d+)/.exec(String(version || ""));
    return m ? m[1] + "." + m[2] : "";
}

function forVersion(version) {
    return notes[lineOf(version)] || null;
}
