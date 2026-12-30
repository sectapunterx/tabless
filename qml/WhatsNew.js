.pragma library

// Bundle only the tour for this release line. Earlier release notes live on
// GitHub. Patch updates stay on the same line and never replay the tour.
var notes = {
    "0.14": {
        sections: [
            { command: "view.today", icon: "today",
              title: { en: "Pick up where you left off", ru: "Вернитесь к текущей задаче" },
              body: { en: "Today shows your current task and its next checklist item. Start the timer or open your note here. On a wide screen, meetings and reminders sit beside your plan.",
                      ru: "На экране «Сегодня» видны текущая задача и следующий пункт чек-листа. Здесь можно запустить таймер или открыть свою заметку. На широком экране встречи и напоминания собраны справа от плана." } },
            { command: "view.board", icon: "columns",
              title: { en: "Scan the board by task title", ru: "Найдите задачу по названию" },
              body: { en: "Each card starts with its title. A calendar icon marks planned work and a flag marks the due date. Search above the board by title or key.",
                      ru: "Карточка начинается с названия. Значок календаря отмечает план работы, флажок — срок. Поиск над доской находит задачу по названию или ключу." } },
            { command: "reviews.open", icon: "branch",
              title: { en: "Read a review in context", ru: "Читайте обсуждение рядом с кодом" },
              body: { en: "Open a GitLab or GitHub review. In Discussions, follow a comment to the matching lines in the diff. Press Esc to return.",
                      ru: "Откройте ревью из GitLab или GitHub. В обсуждениях перейдите от комментария к нужной строке в изменениях. Клавиша Esc вернёт к обсуждению." } },
            { command: "view.week", icon: "calendar",
              title: { en: "Go from a week to a single day", ru: "Откройте день из календаря" },
              body: { en: "In the week view, double-click a day heading to see that day’s schedule. You can do the same with a date in the month view.",
                      ru: "Дважды нажмите на дату над колонкой недели, чтобы открыть расписание на день. Так же можно открыть дату в календаре на месяц." } },
            { command: "settings:appearance", icon: "sun",
              title: { en: "Adjust the workspace to your screen", ru: "Настройте экран под себя" },
              body: { en: "Adjust the scale and density in Appearance. You can keep Tabless Default, choose a theme like Orchid or use your own colours.",
                      ru: "В разделе «Внешний вид» выберите масштаб и плотность интерфейса. Здесь же можно сменить тему Tabless Default на Orchid или настроить свои цвета." } }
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
