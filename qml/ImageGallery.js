.pragma library

// The pictures the file viewer steps through with ← / → when a picture in a
// text is opened (dogfood 2026-10-21): a ticket's text (its description and
// its comments) goes through all the ticket's pictures, any other text
// through its own. Pure: the lists are the caller's.

// "attachments/<id>" → "<id>", else "".
function attIdOf(src) {
    const m = /^attachments\/([0-9a-f]{32}(?:\.[a-z0-9]{1,12})?)$/.exec(String(src || ""));
    return m ? m[1] : "";
}

// The file a stand-in names: "tracker-image:loading/<name>" or
// "tracker-image:failed/<name>/<why>" (integrations/TrackerImages.h).
function standInName(src) {
    const s = String(src || "");
    if (!s.startsWith("tracker-image:")) return "";
    const part = s.substring("tracker-image:".length).split("/")[1] || "";
    try { return decodeURIComponent(part); } catch (e) { return part; }
}

// Whether a picture's address is one the viewer can open.
function openable(src) {
    return attIdOf(src).length > 0 || standInName(src).length > 0;
}

// The ticket's pictures in the order they are read (dogfood 2026-10-23):
// those the description shows, then those the comments show, as `order`
// lists their addresses ("attachments/<id>" or a stand-in); the files no
// text shows after them, as the tracker lists them.
function ordered(ticketImages, order) {
    const ticket = ticketImages || [];
    const srcs = order || [];
    if (srcs.length === 0) return ticket.slice();
    const ids = new Map(), names = new Map();
    for (let i = 0; i < srcs.length; ++i) {
        const id = attIdOf(srcs[i]);
        const name = id ? "" : standInName(srcs[i]).toLowerCase();
        if (id && !ids.has(id)) ids.set(id, i);
        if (name && !names.has(name)) names.set(name, i);
    }
    const rank = img => Math.min(ids.get(String(img.attId || "")) ?? srcs.length,
                                 names.get(String(img.name || "").toLowerCase()) ?? srcs.length);
    return ticket.map((img, i) => ({ img: img, r: rank(img), i: i }))
                 .sort((a, b) => a.r - b.r || a.i - b.i)
                 .map((x) => x.img);
}

// {items: [{attId, name, taskId, attachmentId}], index} for the picture
// `src` was clicked on. `ticketImages` is AppController.trackerImages(taskId)
// (empty for a text that is not a ticket's); `docImages` the text's own
// pictures, [{src, alt}], in order; `order` (optional) the ticket's
// pictures as its texts show them (see ordered()). No items when nothing
// can be opened. For a stand-in naming several different files, return
// their indices so the viewer asks which one before loading anything.
function build(src, taskId, ticketImages, docImages, order) {
    const att = attIdOf(src);
    const name = standInName(src);
    const ticket = ordered(ticketImages, order);
    if (String(taskId || "").length > 0 && ticket.length > 0) {
        const direct = att ? ticket.findIndex(img => img.attId === att) : -1;
        const exact = [], folded = [];
        if (name) {
            const lower = name.toLowerCase();
            for (let i = 0; i < ticket.length; ++i) {
                if (ticket[i].name === name) exact.push(i);
                else if (String(ticket[i].name || "").toLowerCase() === lower) folded.push(i);
            }
        }
        const matches = exact.length ? exact : folded;
        if (direct >= 0 || matches.length > 0) {
            const items = [];
            for (let i = 0; i < ticket.length; i++)
                items.push({ attId: String(ticket[i].attId || ""), name: String(ticket[i].name || ""),
                             taskId: String(taskId), attachmentId: String(ticket[i].attachmentId || "") });
            return { items, index: direct >= 0 ? direct : matches.length === 1 ? matches[0] : matches };
        }
    }
    if (att.length === 0) return { items: [], index: 0 };
    const items = [];
    let index = 0;
    const seen = {};
    const doc = docImages || [];
    for (let i = 0; i < doc.length; i++) {
        const id = attIdOf(doc[i].src);
        if (id.length === 0 || seen[id]) continue;
        seen[id] = true;
        if (id === att) index = items.length;
        items.push({ attId: id, name: String(doc[i].alt || "") });
    }
    if (!seen[att]) {
        index = items.length;
        items.push({ attId: att, name: "" });
    }
    return { items: items, index: index };
}
