// A query clause as words (R2-016/017): "is:archived" reads "статус в архиве"
// on a chip and in "Ничего под «…»", never as the raw token.
// Not a library: it uses the I18n and AppController singletons of the file
// that imports it.

// Same boundaries for token editing, chips, presets, and the empty state.
function tokens(text) {
    return String(text || "").match(/(?:[^\s"]+|"[^"]*"?)+/g) || [];
}

function isOr(text) {
    return /^(or|или|\|)$/i.test(text);
}

function fieldName(key) {
    const aliases = { "статус": "status", "приоритет": "priority", "метка": "tag",
                      "трекер": "remote", "источник": "source", "срок": "due", "deadline": "due" };
    const k = key.toLowerCase();
    return Object.prototype.hasOwnProperty.call(aliases, k) ? aliases[k] : k;
}

function quote(value) {
    return /\s/.test(value) ? '"' + value + '"' : value;
}

// Find the entire token under the caret (including a quoted value on the
// right). Clicking a suggestion must not overwrite the rest of the query.
function context(text, caret, catalog) {
    let start = 0, quoted = false;
    for (let i = 0; i <= text.length; i++) {
        if (text[i] === '"') quoted = !quoted;
        if (i !== text.length && (quoted || !/\s/.test(text[i]))) continue;
        if (i >= caret) {
            const left = text.slice(0, caret);
            // Jira users type status = "On Hold". Replace the complete
            // expression, including the operator, when accepting a suggestion.
            const eq = /(?:^|\s)(-?(?:status|статус)\s*=\s*("[^"]*"?|[^\s"]*))$/i.exec(left);
            if (eq && left.slice(0, -eq[1].length).split('"').length % 2 === 1)
                return {start: caret - eq[1].length, end: i,
                        word: (eq[1].startsWith("-") ? "-" : "") + "remote:" + eq[2]};
            const match = /(?:^|\s)(-?(status|remote|статус|трекер):([^":\s]+ [^":]*))$/i.exec(left);
            if (match && statusNames(catalog, fieldName(match[2])).some(s => s.name.toLowerCase().startsWith(match[3].toLowerCase())))
                start = caret - match[1].length;
            return {start: start, end: i, word: text.slice(start, caret)};
        }
        start = i + 1;
    }
    return {start: caret, end: caret, word: ""};
}

function statusNames(catalog, field) {
    const local = field === "remote" ? [] : AppController.statuses.map(s => ({name: String(s.name || s.id), field: "status"}));
    return local.concat((catalog.remote || []).map(s => ({name: s, field: "remote"})));
}

// Keep free text untouched unless the whole phrase is a known status.
// Prefer a local column when a tracker uses exactly the same label.
function completeStatuses(text, catalog) {
    if (!/(?:^|\s)-?(?:status|remote|статус|трекер)(?::|\s*=)/i.test(text)) return text;
    const words = tokens(text), result = [];
    for (let n = 0; n < words.length; n++) {
        let value = words[n];
        const eq = /^(-?)(?:status|статус)(?:=(.*))?$/i.exec(value);
        if (eq && (eq[2] !== undefined || (words[n + 1] || "").startsWith("="))) {
            const rhs = eq[2] !== undefined ? eq[2] : words[++n].slice(1);
            value = eq[1] + "remote:" + (rhs || (words[n + 1] ? words[++n] : ""));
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
    return result.join(" ") + (/\s$/.test(text) ? " " : "");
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
    const fields = ["status", "priority", "source", "due", "is", "tag", "remote", "scheduled", "has"];
    if (!field) {
        for (const id of fields) {
            const label = fieldLabel(id);
            if (id.startsWith(prefix) || label.toLowerCase().includes(prefix))
                add(label, neg + id + ":", neg + id + ":", true);
        }
    }
    const values = {
        priority: ["P0", "P1", "P2", "P3", "none"],
        is: ["open", "done", "blocked", "overdue", "archived", "undated", "new", "tracker", "local"],
        due: ["today", "tomorrow", "week", "overdue", "none"],
        scheduled: ["today", "tomorrow", "week", "none"],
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
        for (const name of catalog.remote || []) offerValue("remote", name, name);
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
    return items;
}

function fieldLabel(id) {
    const names = {status:"status", remote:"remote", priority:"priority", tag:"label", due:"due", source:"source",
                   is:"is", mention:"mention", scheduled:"when", has:"has"};
    return I18n.t("query.key." + (Object.prototype.hasOwnProperty.call(names, id) ? names[id] : "other"));
}

// "status:review" -> { key: "статус", value: "На ревью", neg: false }; null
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
    // "is:open" is the default "статус не готово" of the sheets (DG-020);
    // "is:archived" is a status too: "статус в архиве" (X-Oth-Archive-People).
    const notDone = !neg && k === "is" && lv === "open";
    const asStatus = notDone || (k === "is" && lv === "archived");
    const key = fieldLabel(asStatus ? "status" : k);
    let value = v;
    if (notDone) value = I18n.t("query.notDone");
    else if (k === "is") value = I18n.t("query.is." + lv);
    else if (k === "priority") value = lv === "none" ? I18n.t("list.group.noPriority") : v.toUpperCase().split(",").join(", ");
    else if (k === "has") value = I18n.t("query.has." + lv);
    else if (k === "status") {
        const sts = AppController.statuses;
        // By id, else by the start of the name ("заблок" → Заблокировано).
        value = v.split(",").map(id => {
            const l = id.toLowerCase();
            const st = sts.find(x => x.id === l) || sts.find(x => String(x.name || "").toLowerCase() === l);
            return st ? st.name : id;
        }).join(", ");
    } else if (k === "due" || k === "scheduled") {
        const words = ["today", "tomorrow", "week", "overdue", "none"];
        value = words.indexOf(lv) >= 0 ? I18n.t("query.due." + lv) : v;
    }
    if (value.indexOf("query.") === 0) value = v;
    return { key: (neg ? I18n.t("query.not") + " " : "") + key, value: value, neg: neg };
}

// The whole filter as words for an empty state: clauses as "key value",
// plain words as typed, priorities picked in the bar last.
function label(searchText, priorities) {
    const parts = tokens(searchText).map(raw => {
        const c = clause(raw);
        return c ? c.key + " " + c.value : raw;
    });
    for (const p of priorities || []) parts.push(String(p).toUpperCase());
    return parts.join(" · ");
}
