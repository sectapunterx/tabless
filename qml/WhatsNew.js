.pragma library

// Bundle only the tour for this release line. Earlier release notes live on
// GitHub. Patch updates stay on the same line and never replay the tour.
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
    }
};

function lineOf(version) {
    var m = /^(\d+)\.(\d+)/.exec(String(version || ""));
    return m ? m[1] + "." + m[2] : "";
}

function forVersion(version) {
    return notes[lineOf(version)] || null;
}
