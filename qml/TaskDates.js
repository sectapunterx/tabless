// How a task's date reads on a board card and in a list row (APP-262/263).
// Not a library: it uses the I18n and AppController singletons of the file
// that imports it.

// A tracker's date-only string is a local calendar day. Parsing that same
// string as a UTC instant would show the day before west of Greenwich.
function fieldDate(kind, raw) {
    const value = String(raw || "");
    if (kind === "date") {
        const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
        if (m) return I18n.fmtDate(new Date(+m[1], +m[2] - 1, +m[3]), "dayMonthYear");
    }
    if (kind === "datetime") {
        const when = new Date(value);
        if (!isNaN(when.getTime())) return I18n.fmtDateTime(when, "dayMonthYear");
    }
    return value;
}

// Whole days from `today` to `d` (negative = past); NaN for no date.
function daysFrom(d, today) {
    if (!d || !d.getTime || isNaN(d.getTime()) || !today || !today.getTime || isNaN(today.getTime())) return NaN;
    const a = new Date(today.getFullYear(), today.getMonth(), today.getDate()).getTime();
    const b = new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
    return Math.round((b - a) / 86400000);
}

// A day without a time and midnight on that day are different commitments.
function sameSlot(a, aTimed, b, bTimed) {
    if (!a || !a.getTime || !b || !b.getTime || !!aTimed !== !!bTimed) return false;
    return aTimed ? a.getTime() === b.getTime() : daysFrom(a, b) === 0;
}

// Only deadlines can become overdue. A missed plan still names its date.
function cardText(d, hasTime, today, plan) {
    const days = daysFrom(d, today);
    if (isNaN(days)) return "";
    const clock = hasTime ? " " + I18n.fmtTime(d) : "";
    if (days < 0) return (plan ? I18n.fmtDate(d, "dayMonth") : I18n.t("task.due.overdue").arg(-days)) + clock;
    if (days === 0) return I18n.t("task.due.today") + clock;
    if (days === 1) return I18n.t("task.due.tomorrow") + clock;
    if (days < 7) return I18n.dayName(d.getDay()) + clock;
    return I18n.fmtDate(d, "dayMonth") + clock;
}

// A standalone alarm can be moved or have its time cleared. Its clock
// is never an overdue flag, even if the alarm fired on an earlier day.
function reminderText(d, today) {
    return cardText(d, true, today, true) || I18n.t("today.someday");
}

function reminderAction(d, today, title) {
    const action = I18n.t("taskmenu.reminderTime").replace(/…$/, "");
    return [action, title, reminderText(d, today)].filter(Boolean).join(" · ");
}

// Calendar forecasts have no independent task yet. Name the displayed
// timestamp, especially when work and its deadline fall on different days.
function projectedTitle(g, showClock) {
    if (!g) return "";
    const clock = showClock && g.hasTime && g.hour >= 0
        ? I18n.fmtTime(new Date(2000, 0, 1, 0, Math.round(g.hour * 60))) : "";
    let label = clock;
    if (g.repeatKind === "due") {
        label = I18n.t("list.due").arg(clock).trim();
    } else if (g.repeatKind === "reminder") {
        label = I18n.t("today.reminder") + (clock ? " " + clock : "");
    } else if (g.repeatKind === "both") {
        const valid = g.dueAt && g.dueAt.getTime && !isNaN(g.dueAt.getTime());
        const same = !!g.hasTime === !!g.dueHasTime && (!g.hasTime
            || (valid && Math.round(g.hour * 60) === g.dueAt.getHours() * 60 + g.dueAt.getMinutes()));
        const deadline = showClock && g.dueHasTime && valid ? I18n.fmtTime(g.dueAt) : "";
        label = same ? I18n.t("list.sameDate").arg(clock).trim()
              : I18n.t("list.plan").arg(clock).trim() + " · " + I18n.t("list.due").arg(deadline).trim();
    } else if (g.dueAt && g.dueAt.getTime && !isNaN(g.dueAt.getTime())) {
        label = I18n.t("list.plan").arg(clock).trim();
    }
    return label ? label + " " + g.title : g.title;
}

function projectedTip(g) {
    if (!g) return "";
    return I18n.t("cal.ghost.tip").arg(projectedTitle(g, true)).arg(repeatText(g.recurrence));
}

// The list row, right-aligned (H2-List): "сегодня", "9 окт · 15:00" for
// tomorrow, "сб, 10 окт" further on. Quiet (Q-List, `plain`): a weekday
// alone while it is this week ("пт", "пт, 15:00"), then "пн, 12 окт".
function rowText(d, hasTime, today, plain) {
    const days = daysFrom(d, today);
    if (isNaN(days)) return "";
    const clock = hasTime ? (plain ? ", " : " · ") + I18n.fmtTime(d) : "";
    if (days === 0) return I18n.t("task.due.today") + clock;
    if (plain) {
        const toSunday = (7 - today.getDay()) % 7;
        if (days > 0 && days <= toSunday) return I18n.dayName(d.getDay()) + clock;
        if (days > 0 && days < 14) return I18n.fmtDate(d, "weekdayDay") + clock;
        return I18n.fmtDate(d, "dayMonth") + clock;
    }
    if (days === 1) return I18n.fmtDate(d, "dayMonth") + clock;
    if (days > 0 && days < 14) return I18n.fmtDate(d, "weekdayDay") + clock;
    return I18n.fmtDate(d, "dayMonth") + clock;
}

// A repeat rule in words ("каждый день", "по пятницам", "каждый месяц · 15"),
// for the ↻ mark of a recurring task on a card and a Today row (A2-25). The
// card said "daily" / "Mondays" in English in a Russian UI.
function repeatText(r) {
    const rule = String(r || "");
    if (rule.length === 0) return "";
    const interval = intervalText(rule);
    if (interval.length > 0) return interval;
    const monthly = /^every:month:(\d+)$/.exec(rule);
    if (monthly) return I18n.t("taskdoc.repeat.month") + " · " + monthly[1];
    const key = rule.replace("every:", "");
    const said = I18n.t("taskdoc.repeat." + key);
    return said.indexOf("taskdoc.") === 0 ? key : said;
}

// The rules B7 added, in words: "раз в 2 дня", "every 3 weeks", "раз в 2
// месяца · 15-го", "по пн, ср" / "every mon, wed". "" for any other rule,
// which the caller words its own way.
function intervalText(r) {
    const rule = String(r || "");
    const n = /^every:(\d+):(day|week|month)(?::(\d+))?$/.exec(rule);
    if (n) {
        const said = I18n.count(parseInt(n[1]), "repeat.everyN." + n[2]);
        return n[3] ? said + " · " + I18n.t("repeat.monthDay").arg(n[3]) : said;
    }
    const days = /^every:((?:mon|tue|wed|thu|fri|sat|sun)(?:,(?:mon|tue|wed|thu|fri|sat|sun))+)$/.exec(rule);
    if (days) {
        const js = { sun: 0, mon: 1, tue: 2, wed: 3, thu: 4, fri: 5, sat: 6 };
        const names = days[1].split(",").map(d => I18n.dayName(js[d]).toLowerCase());
        return I18n.t("repeat.onDays").arg(names.join(", "));
    }
    return "";
}

// A rule as the start of a line or a menu row: "Раз в 2 дня", "Every mon, wed".
function intervalTitle(r) {
    const s = intervalText(r);
    return s.length > 0 ? s.charAt(0).toUpperCase() + s.slice(1) : "";
}

function recurrenceText(r) {
    if (!r) return "";
    const keys = {
        "every:day": "daily", "every:week": "weekly", "every:weekday": "weekdays",
        "every:mon": "everyMon", "every:tue": "everyTue", "every:wed": "everyWed",
        "every:thu": "everyThu", "every:fri": "everyFri", "every:sat": "everySat",
        "every:sun": "everySun", "every:month": "monthly"
    };
    // "раз в 2 недели", "по пн, ср" (B7).
    const interval = intervalText(r);
    if (interval.length > 0) return interval;
    const monthly = /^every:month:(\d+)$/.exec(String(r || ""));
    if (monthly) {
        const l = I18n.t("editor.recur.monthlyOn").arg(monthly[1]);
        return l.charAt(0).toLowerCase() + l.slice(1);
    }
    // Mid-sentence: "Повтор: по будням", not "Повтор: По будням".
    const label = keys[r] ? I18n.t("editor.recur." + keys[r]) : String(r);
    return label.charAt(0).toLowerCase() + label.slice(1);
}
