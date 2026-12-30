// A query clause as words (R2-016/017): "is:archived" reads "задачи в архиве"
// on a chip and in "Ничего под «…»", never as the raw token.
// Not a library: it uses the I18n and AppController singletons of the file
// that imports it.

// Search hints only. These names must never change the user's imported
// workflow, the status mapping, or the meaning of an explicit query.
const statusTranslations = [
    ["on hold", "paused", "на паузе", "приостановлено"],
    ["in progress", "в работе", "в процессе"],
    ["in review", "code review", "на ревью", "на проверке"],
    ["to do", "к работе", "к выполнению"],
    ["done", "готово", "выполнено"],
    ["blocked", "заблокировано"]
];

// Same boundaries for token editing, chips, presets, and the empty state.
function tokens(text) {
    return String(text || "").match(/(?:[^\s"]+|"[^"]*"?)+/g) || [];
}

function isOr(text) {
    return /^(or|или|\|)$/i.test(text);
}

function fieldName(key) {
    const aliases = { "статус": "status", "приоритет": "priority", "метка": "tag",
                      "трекер": "remote", "источник": "source", "срок": "due", "deadline": "due",
                      "колонка":"status", "column":"status", "план":"scheduled", "оценка":"estimate",
                      "задачи":"is", "tasks":"is", "есть":"has", "ветка":"branch", "спринт":"sprint",
                      "профиль":"profile", "лимит":"limit", "сортировка":"sort", "упоминает":"mention" };
    const k = key.toLowerCase();
    return Object.prototype.hasOwnProperty.call(aliases, k) ? aliases[k] : k;
}

function quote(value) {
    return /[\s()]/.test(value) ? '"' + value + '"' : value;
}

// An explicit list of values, using TaskQuery's existing comma syntax. Keep
// spaces readable. Delimiters in a single tracker status are data, not OR.
function statusWord(s) {
    return String(s).replace(/[%",<>]/g, c => encodeURIComponent(c));
}

function statusText(s) {
    return String(s).replace(/%(?:25|22|2c|3c|3e)/ig, c => decodeURIComponent(c));
}

// Only offer a lossless editor for plain positive conditions at one level.
// Advanced input and saved boolean expressions remain under text control.
function statusSelection(query, field) {
    const words = tokens(query);
    if (hasLogic(query) || /(?:^|\s)-?(?:status|статус)\s*=/i.test(query)
            || (String(query).match(/"/g) || []).length % 2) return null;
    const values = [], rest = [];
    let at = -1;
    for (const word of words) {
        const f = /^(-?)([a-zа-яё]+):(.*)$/i.exec(word);
        if (!f || fieldName(f[2]) !== field) {
            rest.push(word);
            continue;
        }
        if (f[1] || !f[3] || /^(?:[<>]|"[^"]*"[^"]+)/.test(f[3])) return null;
        if (at < 0) at = rest.length;
        const names = f[3].replace(/^"|"$/g, "").split(",");
        for (const name of names) {
            let item = name.trim();
            if (field === "remote") item = statusText(item);
            else {
                const exact = AppController.statuses.find(st =>
                    String(st.id).toLowerCase() === item.toLowerCase()
                    || String(st.name).toLowerCase() === item.toLowerCase());
                if (exact) item = String(exact.id);
            }
            if (item && !values.some(v => v.toLowerCase() === item.toLowerCase())) values.push(item);
        }
    }
    return {values, rest, at};
}

function toggleStatus(query, field, value) {
    const selected = statusSelection(query, field);
    if (!selected) return query;
    const ids = selected.values, words = selected.rest;
    if (value) {
        const index = ids.findIndex(id => id.toLowerCase() === value.toLowerCase());
        if (index >= 0) ids.splice(index, 1);
        else ids.push(value);
        const names = field === "remote" ? ids.map(statusWord) : ids;
        if (names.length)
            words.splice(selected.at < 0 ? words.length : selected.at, 0, field + ":" + quote(names.join(",")));
    }
    return words.join(" ");
}

// An explicit operator or a group is edited as one expression. Moving just
// the last clause into a chip would change which branch it belongs to.
function hasLogic(text) {
    return tokens(text).some(w => isOr(w) || w === "AND" || w === "И" || /^-?\(/.test(w) || /\)$/.test(w));
}

// The folded Done column is a board convenience only in the default view.
// Stripping is:open inside arbitrary expressions changes what OR means.
function boardQuery(text) {
    return /^is:open$/i.test(String(text).trim()) ? "" : text;
}

function asksArchived(text) {
    return expressionTokens(text).some(w => /^is:(?:[^,]+,)*archived(?:,|$)/i.test(w));
}

// Split brackets only at clause boundaries, never inside a quoted value,
// a function name or a link.
function expressionTokens(text) {
    const words = tokens(text), out = [];
    let depth = 0;
    for (let word of words) {
        while (/^-?\(/.test(word)) {
            const n = word.startsWith("-") ? 2 : 1;
            out.push(word.slice(0, n));
            word = word.slice(n);
            ++depth;
        }
        let close = 0;
        const rest = word.replace(/"[^"]*"?/g, "");
        const unmatched = (rest.match(/\)/g) || []).length - (rest.match(/\(/g) || []).length;
        while (word.endsWith(")") && close < unmatched && depth) {
            --depth;
            ++close;
            word = word.slice(0, -1);
        }
        if (word) out.push(word);
        while (close-- > 0) out.push(")");
    }
    return out;
}

function joinExpression(words) {
    let result = "", last = "";
    for (const w of words) {
        if (result && last !== "(" && last !== "-(" && w !== ")") result += " ";
        result += w;
        last = w;
    }
    return result;
}

// Presets apply to the top-level alternatives. Everything between brackets
// stays a single term, including nested ORs, even while typing.
function branches(text) {
    const parts = [[]], group = [];
    let depth = 0;
    for (const word of expressionTokens(text)) {
        if (word === "(" || word === "-(") ++depth;
        if (depth > 0) {
            group.push(word);
            if (word === ")" && --depth === 0) {
                parts[parts.length - 1].push(joinExpression(group));
                group.length = 0;
            }
        } else if (isOr(word)) parts.push([]);
        else parts[parts.length - 1].push(word);
    }
    if (group.length) parts[parts.length - 1].push(joinExpression(group));
    return parts;
}

function uniqueClauses(text) {
    if (hasLogic(text)) return String(text || "");
    const seen = new Set();
    return tokens(text).filter(word => {
        if (!/^-?[a-zа-яё]+:(?!\/\/)/i.test(word)) return true;
        const key = word.toLowerCase();
        if (seen.has(key)) return false;
        seen.add(key);
        return true;
    }).join(" ");
}

function context(text, caret, catalog) {
    let start = 0, quoted = false;
    for (let i = 0; i <= text.length; i++) {
        const c = text[i];
        if (c === '"') quoted = !quoted;
        if (i !== text.length && (quoted || !/[\s()]/.test(c))) continue;
        if (i >= caret) {
            const left = text.slice(0, caret);
            // Replacing a value in the middle must preserve the other branches.
            const eq = /(?:^|[\s(])(-?(?:status|статус)\s*=\s*("[^"]*"?|[^":()]*))$/i.exec(left);
            if (eq && left.slice(0, -eq[1].length).split('"').length % 2 === 1 &&
                    (!/\s/.test(eq[2]) || eq[2].startsWith('"') ||
                     statusNames(catalog, "remote").some(s => s.name.toLowerCase().startsWith(eq[2].toLowerCase()))))
                return {start: caret - eq[1].length, end: i,
                        word: (eq[1].startsWith("-") ? "-" : "") + "remote:" + eq[2]};
            const match = /(?:^|[\s(])(-?(status|remote|статус|трекер)(?::\s*|\s+)([^":()]*))$/i.exec(left);
            if (match && statusNames(catalog, fieldName(match[2])).some(s => s.name.toLowerCase().startsWith(match[3].toLowerCase())))
                return {start: caret - match[1].length, end: i,
                        word: (match[1].startsWith("-") ? "-" : "") + fieldName(match[2]) + ":" + match[3]};
            // A bare "On H…" is one suggestion. Replacing only the last
            // token left a stray "On" filtering out every matching ticket.
            // Preserve any earlier search terms and leave quoted text alone.
            if (start > 0 && !quoted && /\S\s+\S+$/.test(left)) {
                let best = start;
                const choices = statusNames(catalog, "status");
                for (const group of statusTranslations) {
                    if ((catalog.remote || []).some(name => group.includes(name.toLowerCase())))
                        for (const name of group) choices.push({name});
                }
                for (const {name} of choices) {
                    if (!/\s/.test(name)) continue;
                    const lower = name.toLowerCase();
                    const from = Math.max(0, caret - lower.length);
                    const tail = left.slice(from).toLowerCase();
                    for (let k = tail.indexOf(lower[0]); k >= 0 && k + from < best; k = tail.indexOf(lower[0], k + 1)) {
                        if (k + from > 0 && !/[\s(]/.test(left[k + from - 1])) continue;
                        if (lower.startsWith(tail.slice(k)) && left.slice(0, from + k).split('"').length % 2 === 1)
                            best = from + k;
                    }
                }
                if (best < start) return {start: best, end: i, word: text.slice(best, caret)};
            }
            return {start: start, end: i, word: text.slice(start, caret)};
        }
        start = i + 1;
    }
    return {start: caret, end: caret, word: ""};
}

function matchingRemoteStatuses(catalog, text) {
    const query = text.toLowerCase().trim();
    const available = catalog.remote || [];
    const exact = available.find(name => name.toLowerCase() === query);
    if (exact) return [exact];
    const group = statusTranslations.find(row => row.includes(query));
    return group ? available.filter(name => group.includes(name.toLowerCase())) : [];
}

function statusNames(catalog, field) {
    const local = field === "remote" ? [] : AppController.statuses.map(s => ({name: String(s.name || s.id), field: "status"}));
    return local.concat((catalog.remote || []).map(s => ({name: s, field: "remote"})));
}

// At "status = In " the space is part of "In Review". A tracker accepts
// arbitrary status names, so syntax validation alone cannot decide this.
// Explicit quotes and accepting a suggestion still finish a shorter name.
function awaitingStatusWord(text, catalog) {
    if (!/\s$/.test(text)) return false;
    const word = context(text, text.length, catalog).word;
    const match = /^-?(status|remote|статус|трекер):\s*([^",]+?)\s+$/i.exec(word);
    if (!match) return false;
    const prefix = match[2].trim().toLowerCase() + " ";
    return statusNames(catalog, fieldName(match[1])).some(s => s.name.toLowerCase().startsWith(prefix));
}

// Keep free text untouched unless the whole phrase is a known status.
// Prefer a local column when a tracker uses exactly the same label.
function completeStatuses(text, catalog) {
    if (!/(?:^|[\s(])-?(?:status|remote|статус|трекер)(?::|=|\s)/i.test(text)) return text;
    const words = expressionTokens(text), result = [];
    for (let n = 0; n < words.length; n++) {
        let value = words[n];
        const eq = /^(-?)(?:status|статус)(?:=(.*))?$/i.exec(value);
        if (eq && (eq[2] !== undefined || (words[n + 1] || "").startsWith("="))) {
            const rhs = eq[2] !== undefined ? eq[2] : words[++n].slice(1);
            value = eq[1] + "remote:" + (rhs || (words[n + 1] ? words[++n] : ""));
        }
        // "status On Hold" and "status: On Hold" are convenient when the
        // exact name exists. Never reinterpret ordinary words as statuses.
        const bare = /^(-?)(status|remote|статус|трекер):?$/i.exec(value);
        if (bare && words[n + 1]) {
            const field = fieldName(bare[2]);
            const names = statusNames(catalog, field).sort((a, b) => b.name.length - a.name.length);
            for (const st of names) {
                const count = words[n + 1].startsWith('"') ? 1 : st.name.split(/\s+/).length;
                if (words.slice(n + 1, n + 1 + count).join(" ").replace(/"/g, "").toLowerCase() !== st.name.toLowerCase()) continue;
                value = bare[1] + st.field + ":" + quote(st.name);
                n += count;
                break;
            }
        }
        const m = /^(-?)(status|remote|статус|трекер):(.+)$/i.exec(value);
        if (m && !m[3].includes(",") && (!m[3].startsWith('"') || m[3].endsWith('"'))) {
            const field = fieldName(m[2]);
            const first = m[3].replace(/"/g, "").toLowerCase();
            let extra = -1;
            for (const st of statusNames(catalog, field)) {
                const name = st.name.toLowerCase();
                if (!name.startsWith(first) || /[",]/.test(name)) continue;
                const count = m[3].startsWith('"') ? 0 : name.split(/\s+/).length - 1;
                if (count <= extra) continue;
                const phrase = [first].concat(words.slice(n + 1, n + 1 + count)).join(" ").toLowerCase();
                if (phrase !== name) continue;
                extra = count;
                if (count || field !== st.field) value = m[1] + st.field + ":" + quote(st.name);
            }
            if (extra > 0) n += extra;
        }
        result.push(value);
    }
    return joinExpression(result) + (/\s$/.test(text) ? " " : "");
}

function offers(ctx, catalog, canJoin) {
    const neg = ctx.word.startsWith("-") ? "-" : "";
    const word = ctx.word.slice(neg.length);
    const pos = word.indexOf(":");
    const prefix = word.slice(pos + 1).replace(/"/g, "").toLowerCase();
    const field = pos < 0 ? "" : fieldName(word.slice(0, pos));
    const items = [];
    function add(label, hint, insert, more) {
        items.push({label: label, hint: hint, insert: insert, more: !!more});
    }
    if (canJoin && !neg && pos < 0 && (!word || isOr(word) || /^(o|и|ил)$/i.test(word))) {
        add(I18n.t("query.or"), I18n.t("query.orHint"), "OR ", true);
    }
    const fields = ["status", "priority", "source", "due", "is", "tag", "remote", "scheduled", "has",
                    "estimate", "branch", "sprint", "id", "mention"];
    if (!field) {
        for (const id of fields) {
            const label = fieldLabel(id);
            if (id.startsWith(prefix) || label.toLowerCase().includes(prefix) || fieldName(prefix) === id)
                add(label, neg + id + ":", neg + id + ":", true);
        }
    }
    const values = {
        priority: ["P0", "P1", "P2", "P3", "none"],
        is: ["open", "done", "blocked", "overdue", "archived", "undated", "new", "tracker", "local", "unscheduled", "someday", "recurring"],
        due: ["today", "tomorrow", "week", "overdue", "none"],
        scheduled: ["today", "tomorrow", "week", "none", "overdue"],
        has: ["notes", "draft", "checklist", "links", "tags", "priority", "estimate", "deadline", "branch"]
    };
    function offerValue(id, name, value) {
        const label = name || value;
        if (prefix && !label.toLowerCase().includes(prefix) && !value.toLowerCase().includes(prefix)) return;
        const raw = neg + id + ":" + quote(value);
        add(label, fieldLabel(id), raw + " ", false);
    }
    if (field === "status" || (!field && prefix)) {
        for (const st of AppController.statuses) {
            const name = String(st.name || st.id);
            offerValue("status", name, /[",]/.test(name) ? String(st.id) : name);
        }
    }
    if (field === "status" || field === "remote" || (!field && prefix)) {
        const alternatives = matchingRemoteStatuses(catalog, prefix);
        for (const name of catalog.remote || []) {
            if (alternatives.includes(name) && !name.toLowerCase().includes(prefix))
                add(name, fieldLabel("remote"), neg + "remote:" + quote(statusWord(name)) + " ", false);
            else offerValue("remote", name, statusWord(name));
        }
    }
    if (field === "source" || field === "tag" || (!field && word.startsWith("#"))) {
        const id = field || "tag";
        const names = catalog[id] || [];
        for (const name of names) {
            if (items.length >= 100) break;
            if (!field) {
                if (name.toLowerCase().includes(prefix.slice(1))) add(name, fieldLabel(id), neg + "tag:" + quote(name) + " ", false);
            } else {
                const badge = id === "source" ? AppController.providerBadges[name] : null;
                offerValue(id, badge ? badge.name : name, name);
            }
        }
    }
    if (Object.prototype.hasOwnProperty.call(values, field)) {
        for (const value of values[field]) offerValue(field, clause(field + ":" + value).value, value);
    }
    // A mistyped value should leave useful corrections under the caret.
    if (!items.length && field && prefix && (Object.prototype.hasOwnProperty.call(values, field) ||
            ["source", "tag", "remote", "status"].includes(field))) {
        return offers({word: neg + field + ":"}, catalog, false).slice(0, 12).map(row =>
            Object.assign({}, row, {correction: true}));
    }
    return items;
}

function fieldLabel(id) {
    const names = {id:"id", status:"status", remote:"remote", priority:"priority", tag:"label", due:"due", source:"source",
                   is:"is", mention:"mention", scheduled:"when", has:"has", estimate:"estimate", branch:"branch", sprint:"sprint",
                   profile:"profile", sort:"sort", limit:"limit"};
    return I18n.t("query.key." + (Object.prototype.hasOwnProperty.call(names, id) ? names[id] : "other"));
}

// "status:review" -> { key: "колонка", value: "На ревью", neg: false }; null
// for a plain word (it stays as typed).
function clause(raw) {
    const neg = raw.startsWith("-");
    const body = neg ? raw.slice(1) : raw;
    const at = body.indexOf(":");
    // "status:" not finished yet stays as typed: it read "status Backlog",
    // the first column (IDIOT-TASKS-22).
    if (at <= 0 || at === body.length - 1) return null;
    // The chips' Russian keys typed back ("статус:заблок", "приоритет:p0")
    // are the same clauses (DG-080, R3-136).
    const k = fieldName(body.slice(0, at));
    const v = body.slice(at + 1).replace(/"/g, "");
    const lv = v.toLowerCase();
    // An open task can be in any non-final column. A tracker status
    // and a personal column are two independent filter fields.
    const key = fieldLabel(k);
    let value = v;
    if (k === "id") {
        const parts = v.split(",");
        try { value = parts.slice(0, 3).map(code => decodeURIComponent(code)).join(", "); }
        catch (error) { value = parts.slice(0, 3).join(", "); }
        if (parts.length > 3) value += "  +" + (parts.length - 3);
    }
    else if (k === "is" || k === "has") {
        value = lv.split(",").map(token => {
            const id = k === "is" && token === "closed" ? "done" : k === "has" && token === "due" ? "deadline" : token;
            const label = I18n.t("query." + k + "." + id);
            return label.startsWith("query.") ? token : label;
        }).join(" " + I18n.t("query.or").toLowerCase() + " ");
    }
    else if (k === "priority") value = lv === "none" ? I18n.t("list.group.noPriority") : v.toUpperCase().split(",").join(", ");
    else if (k === "remote") value = v.split(",").map(statusText).join(" " + I18n.t("query.or").toLowerCase() + " ");
    else if (k === "status") {
        const sts = AppController.statuses;
        // By id, else by the start of the name ("заблок" → Заблокировано).
        value = v.split(",").map(id => {
            const l = id.toLowerCase();
            const st = sts.find(x => x.id === l) || sts.find(x => String(x.name || "").toLowerCase() === l);
            return st ? st.name : id;
        }).join(" " + I18n.t("query.or").toLowerCase() + " ");
    } else if (k === "due" || k === "scheduled") {
        const words = ["today", "tomorrow", "week", "overdue", "none"];
        value = k === "scheduled" && lv === "overdue" ? I18n.t("query.pastPlan")
            : words.indexOf(lv) >= 0 ? I18n.t("query.due." + lv) : v;
    }
    if (value.indexOf("query.") === 0) value = v;
    return { key: (neg ? I18n.t("query.not") + " " : "") + key, value: value, neg: neg };
}

// Empty states and saved views share the same reading of the filter.
// The short form drops field names, but never negation, grouping or OR.
function label(searchText, priorities, shortForm) {
    const words = expressionTokens(searchText);
    for (const p of priorities || []) words.push(String(p).toUpperCase());
    let out = "", join = "", previousKey = "";
    const either = " " + I18n.t("query.or").toLowerCase() + " ";
    for (const raw of words) {
        if (isOr(raw)) {
            join = either;
            continue;
        }
        if (raw === "AND" || raw === "И") continue;
        if (raw === ")") { out += ")"; previousKey = ""; continue; }
        if (raw === "(" || raw === "-(") {
            out += join + (raw === "-(" ? I18n.t("query.not") + " (" : "(");
            join = "";
            previousKey = "";
            continue;
        }
        const item = !/^https?:/i.test(raw) ? clause(raw) : null;
        let part = raw;
        if (item) {
            const valueOnly = shortForm || item.key === I18n.t("query.key.is")
                           || (join === either && previousKey === item.key && !item.neg);
            if (valueOnly) part = (item.neg ? I18n.t("query.not") + " " : "") + item.value;
            else if (item.neg && /^-(priority|приоритет|status|колонка|статус|remote|трекер):/i.test(raw))
                part = I18n.t("query.excluding").arg(item.value);
            else if (item.key !== I18n.t("query.key.other")) part = item.key + " " + item.value;
        } else if (shortForm) {
            part = raw.replace(/^"|"$/g, "");
            if (/^p[0-3]$/i.test(part)) part = part.toUpperCase();
        }
        if (!part) continue;
        out += join + part;
        previousKey = item ? item.key : "";
        join = " · ";
    }
    return out || String(searchText || "");
}
