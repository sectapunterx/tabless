pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import TodoCpp
import "Mention.js" as Mention

// Reusable autocomplete dropdown that floats above a target
// TextField/TextArea at the caret. Supports two triggers:
//
//   @<token>  → AppController.matchPeople (id, a login made of the name —
//               "r.losev", "roman.losev" — or the name's words, either
//               script; "@roman losev" may carry one space)
//   #<token>  → AppController.matchTasks (id, project key or title)
//   +<name>   → AppController.profiles (A5-21, capture only: enableProfiles);
//               the whole name, spaces and all, any case
//
// The owner wires it into the target's onTextChanged /
// onCursorPositionChanged hooks (→ refresh()) and routes keyboard
// navigation through moveSelection() / accept() / dismiss().
//
// Inserted format always uses the canonical id ("@<id> " or "#<id> ") —
// stable across renames and matches MdHighlighter's mention and
// ticket rules.
Popup {
    PopupArrival { popup: ac; dialog: false }
    id: ac
    objectName: "mention-autocomplete"

    property Item target: null
    readonly property TextInput _single: target as TextInput
    readonly property TextEdit _multi: target as TextEdit
    readonly property bool _writable: !!target && target.visible && target.enabled
        && (_single ? !_single.readOnly && !_single.inputMethodComposing
                    : !!_multi && !_multi.readOnly && !_multi.inputMethodComposing)
    property int maxRows: 8
    // Which trigger sources to enable. Disable a trigger by setting the
    // corresponding flag to false from the owner.
    property bool enablePeople: true
    property bool enableTickets: true
    property bool enableProfiles: false
    // Insert a person as @Their_Name rather than @their-id (for note text).
    property bool insertNames: false

    property var _suggestions: []
    property int _selectedIdx: 0
    property string _trigger: ""  // "@" or "#" while a suggestion list is live
    readonly property bool isOpen: visible && _suggestions.length > 0
    // True once the arrows have moved the highlight since the list opened —
    // the owner's cue that Enter means "take this one" rather than "submit".
    property bool navigated: false

    readonly property var _handleCharRe: /[A-Za-zА-Яа-яЁё0-9_.\-]/
    // The longest "@first last" query that still counts as one mention.
    readonly property int _maxPeopleQuery: 48

    padding: 0
    modal: false
    focus: false
    closePolicy: Popup.NoAutoClose
    parent: Overlay.overlay
    visible: _suggestions.length > 0
    margins: Theme.spSm
    property var _range: null
    property string _owner: ""
    property bool _committing: false
    readonly property real rowHeight: Math.max(Theme.px(36), Theme.fsMd + 2 * Theme.spSm)
    readonly property real desiredHeight: Math.min(Math.max(_suggestions.length, 1), maxRows + 1) * rowHeight + 2 * Theme.spXs
    property real freeSpace: desiredHeight
    width: Theme.popupWidth(Theme.px(_trigger === "#" ? 468 : 392), Overlay.overlay)
    height: Theme.popupHeight(Math.min(desiredHeight, freeSpace), Overlay.overlay)

    function _text() {
        return _single ? _single.text : _multi ? _multi.text : "";
    }

    function _caret() {
        return _single ? _single.cursorPosition : _multi ? _multi.cursorPosition : -1;
    }

    // Walks back from the caret across handle chars and returns the active
    // trigger range, or null if the caret isn't inside one. The trigger
    // char ("@" or "#") and the entered prefix are returned so the caller
    // (refresh / accept) can decide which source to query.
    // "+Side pr|": the '+' at the start or after a space, on this line, and
    // what follows it still the start of some profile's name.
    function _profileRange(text, caret) {
        const lineStart = text.lastIndexOf("\n", caret - 1) + 1;
        const plus = text.lastIndexOf("+", caret - 1);
        if (plus < lineStart || caret - plus > 65) return null;
        if (plus > 0 && !/\s/.test(text.charAt(plus - 1))) return null;
        const prefix = text.substring(plus + 1, caret);
        if (prefix.length > 0 && /^\s/.test(prefix)) return null;
        if (ac._profileSuggestions(prefix.toLowerCase()).length === 0) return null;
        return { trigger: "+", start: plus, end: caret, prefix: prefix };
    }

    function _profileSuggestions(q) {
        const out = [];
        const all = AppController.profiles || [];
        for (let i = 0; i < all.length && out.length < maxRows; i++) {
            const name = String(all[i].name || "");
            // A name typed out in full is done: nothing left to offer.
            if (name.toLowerCase().indexOf(q) === 0 && name.length > q.length)
                out.push({ id: all[i].id, name: name, role: I18n.t("capture.profile") });
        }
        return out;
    }

    function _currentTriggerRange() {
        const text = _text();
        const caret = _caret();
        if (caret < 0) return null;
        if (enableProfiles) {
            const pr = ac._profileRange(text, caret);
            if (pr) return pr;
        }
        let start = caret;
        while (start > 0 && _handleCharRe.test(text.charAt(start - 1))) --start;
        // "@roman losev": a person's query may hold one space, once a word
        // follows it — a bare "@roman " (and the "@id " accept() leaves
        // behind) still ends the mention. refresh() closes the list again
        // as soon as the two words stop matching anyone.
        if (enablePeople && start < caret && start >= 2 && text.charAt(start - 1) === " ") {
            let first = start - 1;
            while (first > 0 && _handleCharRe.test(text.charAt(first - 1))) --first;
            if (first < start - 1 && first > 0 && text.charAt(first - 1) === "@"
                    && caret - first <= _maxPeopleQuery)
                start = first;
        }
        if (start === 0) return null;
        const trig = text.charAt(start - 1);
        if (trig !== "@" && trig !== "#") return null;
        if (trig === "@" && !enablePeople) return null;
        if (trig === "#" && !enableTickets) return null;
        // Must be at start-of-text or after whitespace/punctuation —
        // otherwise we're inside an e-mail or some non-handle token.
        if (start >= 2) {
            const lead = text.charAt(start - 2);
            if (!/\s|[,;(]/.test(lead)) return null;
        }
        return {
            trigger: trig,
            start: start - 1,
            end: caret,
            prefix: text.substring(start, caret)
        };
    }

    // Best match first (heap::text::personMatchRank, shared with the people
    // picker and the palette).
    function _peopleSuggestions(q) {
        const hits = AppController.matchPeople(q, maxRows);
        const out = [];
        for (let i = 0; i < hits.length; ++i)
            out.push({id: String(hits[i].id || ""), name: String(hits[i].name || ""), role: String(hits[i].role || "")});
        // The last row adds the typed word as a person (R2-042, X-Dlg-Small).
        // Not for "@first last": past a space the query is a name being
        // matched, and nobody matching closes the list.
        if (q.length > 0 && q.indexOf(" ") < 0 && !out.some(p => p.id.toLowerCase() === q))
            out.push({id: "", name: q, role: "", add: true});
        return out;
    }

    function _ticketSuggestions(q) {
        if (q) return AppController.matchTasks(q, maxRows).map(t => ({
            id: String(t.id), name: String(t.title || ""), key: String(t.key || t.id)
        }));
        const out = [];
        const tasks = AppController.tasks;
        const idRole = tasks.roleOf("id");
        const titleRole = tasks.roleOf("title");
        const keyRole = tasks.roleOf("externalKey");
        for (let i = 0, count = Math.min(maxRows, tasks.rowCount()); i < count; ++i) {
            const idx = tasks.index(i, 0);
            const id = String(tasks.data(idx, idRole) || "");
            const title = String(tasks.data(idx, titleRole) || "");
            out.push({id: id, name: title, key: String(tasks.data(idx, keyRole) || id)});
        }
        return out;
    }

    // The popup is parented to the window overlay, outside its field's
    // dialog. Never carry the previous suggestions into another document.
    Connections {
        target: ac.target
        function onVisibleChanged() { if (!ac.target || !ac.target.visible) ac.dismiss(); }
        function onEnabledChanged() { if (!ac.target || !ac.target.enabled) ac.dismiss(); }
    }

    function refresh() {
        if (_committing) return;
        if (!ac._writable) {
            dismiss();
            return;
        }
        const r = _currentTriggerRange();
        if (!r) {
            dismiss();
            return;
        }
        _range = r;
        _owner = AppController.activeProfileId;
        const q = (r.prefix || "").toLowerCase();
        _trigger = r.trigger;
        _suggestions = (r.trigger === "@") ? _peopleSuggestions(q)
            : (r.trigger === "+") ? _profileSuggestions(q)
            : _ticketSuggestions(q);
        _selectedIdx = 0;
        navigated = false;
        if (_suggestions.length > 0) _reposition();
    }

    function accept(clicked) {
        if (!isOpen || !ac._writable || _committing) return false;
        const r = _currentTriggerRange();
        const pick = _suggestions[_selectedIdx];
        if (!r || !_range || !pick || _owner !== AppController.activeProfileId
                || r.trigger !== _range.trigger || r.start !== _range.start
                || r.end !== _range.end || r.prefix !== _range.prefix) {
            dismiss();
            return false;
        }
        const query = r.prefix.toLowerCase();
        const live = r.trigger === "@" ? _peopleSuggestions(query)
                   : r.trigger === "+" ? _profileSuggestions(query) : _ticketSuggestions(query);
        if (!live.some(candidate => candidate.id === pick.id && candidate.name === pick.name && !!candidate.add === !!pick.add
                && candidate.key === pick.key && candidate.role === pick.role)) {
            refresh();
            return false;
        }
        let id = pick.id, name = pick.name, draft = null;
        if (pick.add) {
            // Only a deliberate selection may create a new local contact.
            if (!navigated && !clicked) return false;
            name = r.prefix.charAt(0).toUpperCase() + r.prefix.slice(1);
            id = AppController.suggestPersonId(name);
            draft = AppController.newPersonDraft();
            draft.name = name;
            draft.id = id;
            draft.state = "idle";
        }
        const token = insertNames && r.trigger === "@" ? Mention.personToken(AppController, name, id)
                    : r.trigger === "+" ? String(name) : id;
        if (!token) {
            AppController.showToast(I18n.t("person.staleQuestion"));
            return false;
        }
        const insert = r.trigger + token + " ";
        if (!Mention.canCommit(target, r.start, r.end, insert)) return false;
        if (draft && !AppController.savePerson(draft)) {
            AppController.showToast(I18n.t("editor.err.refused"));
            refresh();
            return false;
        }
        _committing = true;
        try {
            return Mention.commit(target, r.start, r.end, insert) >= 0;
        } finally {
            _committing = false;
            dismiss();
        }
    }

    function moveSelection(delta) {
        if (!isOpen) return;
        _selectedIdx = Math.max(0, Math.min(_suggestions.length - 1,
            _selectedIdx + delta));
        navigated = true;
        list.positionViewAtIndex(_selectedIdx, ListView.Contain);
    }

    function dismiss() {
        _suggestions = [];
        _trigger = "";
        navigated = false;
        _range = null;
        _owner = "";
    }

    function _reposition() {
        const overlay = Overlay.overlay;
        if (!target || !visible || !overlay || !overlay.width || !overlay.height) return;
        const rect = _single ? _single.cursorRectangle : _multi ? _multi.cursorRectangle : null;
        const caret = !!rect && rect.height > 0;
        const point = target.mapToItem(overlay, caret ? rect.x : 0, caret ? rect.y : 0);
        const top = point.y - Theme.sp2xs;
        const bottom = point.y + (caret ? rect.height : target.height) + Theme.sp2xs;
        const above = Math.max(0, top - margins);
        const below = Math.max(0, overlay.height - bottom - margins);
        const down = below >= desiredHeight || below >= above;
        freeSpace = Math.max(rowHeight + 2 * Theme.spXs, down ? below : above);
        x = Math.max(margins, Math.min(point.x, overlay.width - width - margins));
        y = Math.max(margins, Math.min(down ? bottom : top - height, overlay.height - height - margins));
    }
    Connections {
        target: ac.parent
        function onWidthChanged() { ac._reposition(); }
        function onHeightChanged() { ac._reposition(); }
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { ac.dismiss(); }
    }
    onTargetChanged: ac.dismiss()

    onVisibleChanged: if (visible) _reposition()

    background: PopupSurface {}

    contentItem: ListView {
        clip: true
        model: ac._suggestions
        id: list
        currentIndex: ac._selectedIdx
        interactive: contentHeight + topMargin + bottomMargin > height
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ThinScrollBar {}
        bottomMargin: Theme.spXs
        topMargin: Theme.spXs
        delegate: Rectangle {
            id: acRow
            required property var modelData
            required property int index
            readonly property bool on: index === ac._selectedIdx
            x: Theme.spXs
            width: ListView.view.width - 2 * Theme.spXs
            height: ac.rowHeight
            radius: Theme.radiusSm
            color: acRow.on ? Theme.workFill : rowMA.containsMouse ? Theme.rowHighlight : "transparent"
            border.color: acRow.on ? Theme.workEdge : "transparent"
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            // A person: the name, the role on the right (sheet X-Dlg-Small).
            // A task: its id and title. The add row: one dim line.
            Accessible.role: Accessible.ListItem
            Accessible.name: [acName.text, acRole.text].filter(Boolean).join(" · ")
            Accessible.selected: acRow.on
            Accessible.onPressAction: acRow.choose()
            function choose() {
                ac._selectedIdx = acRow.index;
                ac.accept(true);
                if (ac._writable) ac.target.forceActiveFocus(Qt.OtherFocusReason);
            }
            ToolTip.visible: rowMA.containsMouse && (acName.truncated || acRole.truncated)
            ToolTip.text: acRow.Accessible.name
            ToolTip.delay: 450
            Text {
                id: acName
                anchors.left: parent.left
                anchors.leftMargin: Theme.spMd
                anchors.right: acRole.left
                anchors.rightMargin: Theme.spMd
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: acRow.modelData.add ? I18n.t("mention.addPerson").arg(acRow.modelData.name)
                    : ac._trigger === "#" ? (acRow.modelData.key || acRow.modelData.id) + " · " + acRow.modelData.name
                    : acRow.modelData.name + (ac._trigger === "@" && acRow.modelData.role ? " · " + acRow.modelData.role : "")
                color: acRow.modelData.add ? Theme.textMuted : Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                elide: Text.ElideRight
            }
            Text {
                id: acRole
                anchors.right: parent.right
                anchors.rightMargin: Theme.spMd
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                width: Math.min(implicitWidth, acRow.width * 0.42)
                elide: Text.ElideMiddle
                text: ac._trigger === "@" && acRow.modelData.id
                        ? "@" + acRow.modelData.id
                        : (acRow.modelData.role || "")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
            MouseArea {
                id: rowMA
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: acRow.choose()
            }
        }
    }
}
