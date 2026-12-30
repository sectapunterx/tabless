pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp
import "DesktopKeys.js" as DesktopKeys

// Shared by create metadata and workflow transition screens. Choice labels
// are for people, ids are kept verbatim for the selected Jira instance.
ColumnLayout {
    id: root
    property bool personal: false
    property var preferences: ({})
    property string query: ""
    readonly property string queryKey: root.query.trim().toLowerCase()
    readonly property var hidden: root.fields.filter(f => root.isHidden(f))
    function isHidden(f) {
        const pref = root.preferences[f.key] || {};
        return root.personal && !f.required && !f.mandatory && pref.hidden === true
            && pref.kind === f.kind && (pref.schemaType || "") === (f.schemaType || "")
                && (!pref.value || root.valid(f, pref.value)) && root.valid(f);
    }
    function matchesField(f) {
        return !root.queryKey || (f.label + " " + f.key + " " + (f.kind || "")).toLowerCase().includes(root.queryKey);
    }
    function calendarOpen() { return pickerDate.visible; }
    function closeCalendar() { if (pickerDate && pickerDate.visible) pickerDate.close(); }
    function pickDate(f, value, anchor) {
        const timed = f.kind === "datetime";
        const when = timed ? new Date(value) : pickerDate.typedDate(value);
        pickerDate.fieldKey = f.key;
        pickerDate.withTimes = timed;
        pickerDate.requireTime = timed;
        pickerDate.clearable = !!value && !f.required;
        pickerDate.y = anchor.height + Theme.spXs;
        pickerDate.openAt(when && !isNaN(when.getTime()) ? when : null, anchor, timed && !!value);
    }
    DatePickerPopup {
        id: pickerDate
        objectName: "ticket-field-calendar"
        property string fieldKey: ""
        allowTyping: true
        onPicked: d => root.put(pickerDate.fieldKey, Qt.formatDate(d, "yyyy-MM-dd"))
        onPickedAt: (d, timed) => {
            if (!timed) return;
            root.put(pickerDate.fieldKey, Qt.formatDateTime(d, "yyyy-MM-dd'T'HH:mm:ssttt"));
        }
        onCleared: root.put(pickerDate.fieldKey, "")
        onClosed: {
            if (pickerDate.parent && pickerDate.parent.visible) pickerDate.parent.forceActiveFocus(Qt.OtherFocusReason);
            pickerDate.parent = root;
        }
    }
    property var controller: AppController
    property QQC.ScrollView scroller: null
    property var fields: []
    property var values: ({})
    property bool server: false
    property string taskId: ""
    property string address: ""
    property string project: ""
    property string issue: ""
    property var names: ({})
    property int sequence: 0
    property var searches: ({})
    readonly property string unchosen: Object.values(root.searches)[0] || ""
    function searchChanged(field, active) {
        const next = Object.assign({}, root.searches);
        if (active) next[field.key] = field.label;
        else delete next[field.key];
        root.searches = next;
    }
    property bool optionalFields: false
    property bool validated: true
    onFieldsChanged: {
        root.requestedField = "";
        root.searches = ({});
        root.optionalFields = false;
        root.query = "";
        root.names = ({});
        root.closeCalendar();
    }
    onAddressChanged: { root.names = ({}); root.requestedField = ""; }
    signal edited(var next)
    readonly property var unknownKeys: root.validated
        ? Object.keys(root.values).filter(k => !!String(root.values[k] || "").trim() && !root.fields.some(f => f.key === k)) : []
    // The validation message already knows which field blocks submission.
    // Reuse that address after clearing a search or loading a long Jira form.
    readonly property string focusKey: root.unchosen ? Object.keys(root.searches)[0]
        : root.unknownKeys.length || !root.problem || !root.problem.kind ? "" : root.problem.key
    property string requestedField: ""
    function focusProblem() {
        if (!root.focusKey) return;
        root.requestedField = root.focusKey;
        if (!root.personal) root.optionalFields = true;
        Qt.callLater(root.focusRequested);
    }
    function focusRequested() {
        if (!root.requestedField || !root.visible || root.requestedField !== root.focusKey) return;
        for (const group of [requiredFields, optionalFieldsList]) {
            for (let i = 0; i < group.count; ++i) {
                const slot = group.itemAt(i) as FieldSlot;
                if (!slot || slot.modelData.key !== root.requestedField || !slot.visible) continue;
                if (!slot.item) return;
                const target = slot.item as FieldRow;
                root.requestedField = "";
                if (target) target.focusValue();
                return;
            }
        }
        root.requestedField = "";
    }
    readonly property var problem: root.fields.find(f => !root.valid(f)) || null
    readonly property bool complete: !root.unchosen && !root.problem && root.unknownKeys.length === 0
    readonly property string feedback: root.unchosen ? I18n.t("ticketForm.finishSearch").arg(root.unchosen)
                                          : root.unknownKeys.length ? I18n.t("ticketForm.removed")
        : !root.problem ? "" : !root.problem.kind ? I18n.t("ticketForm.unavailable").arg(root.problem.label)
        : I18n.t(String(root.values[root.problem.key] || "").trim() ? "ticketForm.correct" : "ticketForm.required").arg(root.problem.label)

    function valid(f, candidate) {
        const value = String(candidate ?? root.values[f.key] ?? "").trim();
        if (!value) return !f.required;
        if (!f.kind) return false;
        if (["choice", "many", "user", "users", "strings"].includes(f.kind)) {
            const ids = value.split(",").map(id => id.trim());
            if ((f.kind === "choice" || f.kind === "user") && ids.length !== 1) return false;
            return ids.every((id, idx) => !!id && (f.kind === "strings" || ids.indexOf(id) === idx)
                           && (f.kind !== "choice" && f.kind !== "many" || (f.options || []).filter(o => o.id === id).length === 1));
        }
        if (f.kind === "number") return /^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$/.test(value) && isFinite(Number(value));
        if (f.kind === "date" || f.kind === "datetime") {
            const date = value.slice(0, 10);
            const stamp = Date.parse(date + "T00:00:00Z");
            if (isNaN(stamp) || new Date(stamp).toISOString().slice(0, 10) !== date) return false;
            return f.kind === "date" ? value === date
                : /^T\d\d:\d\d(:\d\d(\.\d{1,3})?)?(Z|[+-]\d\d:\d\d)$/.test(value.slice(10)) && !isNaN(Date.parse(value));
        }
        return true;
    }

    // Both screens use one scroll surface. An editor can span several
    // viewports, so reveal its caret, not just the first line of the field.
    function reveal(extra = 0) {
        const view = root.scroller;
        if (!view || !view.visible || view.height <= 0) return;
        const item = view.Window.activeFocusItem;
        const flick = view.contentItem as Flickable;
        if (!item || !flick || !item.visible) return;
        let container = item;
        while (container && container !== flick.contentItem) container = container.parent;
        if (!container) return;
        const editor = item as TextEdit;
        const caret = editor ? editor.cursorRectangle : null;
        const gap = Theme.spMd;
        const top = item.mapToItem(flick.contentItem, 0, caret ? caret.y : 0).y;
        const bottom = top + Math.min((caret ? caret.height : item.height) + extra, view.height - 2 * gap);
        flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, top - gap,
                                            Math.max(flick.contentY, bottom + gap - flick.height)));
    }
    Connections {
        target: root.scroller ? root.scroller.Window.window : null
        function onActiveFocusItemChanged() { if (root.scroller.visible) Qt.callLater(root.reveal); }
    }
    Connections {
        target: root.scroller
        function onHeightChanged() { if (root.scroller.visible) Qt.callLater(root.reveal); }
    }
    function editKey(field, event) {
        if (field.inputMethodComposing || DesktopKeys.atEdge(field, event)) return;
        if ((event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)
            && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
            const forward = event.key === Qt.Key_Tab && !(event.modifiers & Qt.ShiftModifier);
            field.nextItemInFocusChain(forward).forceActiveFocus(forward ? Qt.TabFocusReason : Qt.BacktabFocusReason);
            event.accepted = true;
        }
    }
    function put(key, value) {
        const next = Object.assign({}, root.values);
        if (value) next[key] = value;
        else delete next[key];
        root.edited(next);
    }
    function person(id) {
        return root.names["." + id] ? root.names["." + id] + " (" + id + ")" : id;
    }
    function summary() { return root.summaryFor(root.fields, root.values); }
    function summaryFor(schema, data) {
        const rows = schema.filter(f => !!data[f.key]).map(f => {
            const value = String(data[f.key]);
            if (f.kind === "user" || f.kind === "users")
                return f.label + " · " + value.split(",").map(id => root.person(id.trim())).join(", ");
            if (f.kind !== "choice" && f.kind !== "many") return f.label + " · " + value;
            // Stale forms are still readable. Preserve order and every retired id.
            const names = value.split(",").map(token => {
                const matches = (f.options || []).filter(o => o.id === token.trim());
                return matches.length === 1 ? matches[0].label + " (" + matches[0].id + ")" : token;
            });
            return f.label + " · " + names.join(", ");
        });
        for (const key of Object.keys(data)) {
            if (data[key] && !schema.some(f => f.key === key))
                rows.push(key + " · " + data[key]);
        }
        return rows.join("\n");
    }
    spacing: Theme.spSm
    Repeater {
        model: root.unknownKeys
        delegate: ColumnLayout {
            id: stale
            required property string modelData
            Layout.fillWidth: true
            spacing: Theme.spXs
            SelectableText {
                Layout.fillWidth: true
                textFormat: TextEdit.PlainText
                text: stale.modelData + " · " + String(root.values[stale.modelData] || "")
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: TextEdit.Wrap
                color: Theme.warning
            }
            PillButton {
                objectName: "ticket-clear-" + stale.modelData
                text: I18n.t("taskdoc.edit.clear")
                actionHint: text + " · " + stale.modelData
                small: true
                onClicked: root.put(stale.modelData, "")
            }
        }
    }
    Repeater {
        id: requiredFields
        model: root.fields.filter(f => f.required)
        delegate: FieldSlot {}
    }
    PillButton {
        objectName: "ticket-optional-fields"
        visible: !root.personal && root.fields.some(f => !f.required)
        small: true
        text: I18n.t(root.optionalFields ? "ticketForm.hideOptional" : "ticketForm.optional")
        selected: root.optionalFields
        onClicked: root.optionalFields = !root.optionalFields
    }
    Repeater {
        id: optionalFieldsList
        model: root.fields.filter(f => !f.required)
        delegate: FieldSlot {}
    }
    PillButton {
        objectName: "jira-hidden-fields"
        visible: root.personal && root.hidden.length > 0 && !root.queryKey
        small: true
        text: root.optionalFields ? I18n.t("ticketForm.collapseFields") : I18n.t("ticketForm.expandFields").arg(root.hidden.length)
        selected: root.optionalFields
        onClicked: root.optionalFields = !root.optionalFields
    }
    Text {
        Layout.fillWidth: true
        visible: root.personal && !!root.queryKey && !root.fields.some(f => root.matchesField(f))
        textFormat: Text.PlainText
        text: I18n.t("ticketForm.noResults")
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        wrapMode: Text.Wrap
    }

    // Corporate create screens can have hundreds of fields. Build just the
    // first screen synchronously. Don't force all pending controls to finish
    // loading when someone types a query while the form is opening.
    component FieldSlot: Loader {
        id: slot
        required property int index
        required property var modelData
        readonly property bool wanted: root.personal
            ? root.matchesField(slot.modelData) && (!root.isHidden(slot.modelData) || root.optionalFields || !!root.queryKey)
            : !!slot.modelData.required || root.optionalFields || !!root.values[slot.modelData.key]
        active: slot.wanted || !!root.searches[slot.modelData.key] || slot.loadedOnce
        property bool loadedOnce: false
        onLoaded: {
            slot.loadedOnce = true;
            if (root.requestedField === slot.modelData.key) Qt.callLater(root.focusRequested);
        }
        visible: slot.wanted
        asynchronous: root.fields.length > 24 && slot.index >= 10
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.preferredHeight: status === Loader.Loading ? Theme.chipH + Theme.spSm : -1
        sourceComponent: FieldRow { modelData: slot.modelData }
    }

    component FieldRow: GridLayout {
        id: row
        required property var modelData
        readonly property var field: row.modelData
        readonly property string value: String(root.values[row.field.key] || "")
        readonly property bool choose: row.field.kind === "choice" || row.field.kind === "many"
        readonly property bool people: row.field.kind === "user" || row.field.kind === "users"
        readonly property string label: row.field.label + (row.field.required ? " *" : "")
        function focusValue() {
            if (row.people && peoplePicker.item) peoplePicker.focusSearchRequested();
            else if (choiceBox.visible) choiceBox.forceActiveFocus(Qt.TabFocusReason);
            else if (rich.visible) rich.forceActiveFocus(Qt.TabFocusReason);
            else if (input.visible) input.forceActiveFocus(Qt.TabFocusReason);
        }
        readonly property var options: row.field.options || []
        readonly property bool multiple: row.field.kind === "many"
        readonly property var ids: row.value.split(",").map(id => id.trim()).filter(Boolean)
        readonly property var remaining: row.multiple ? row.options.filter(o => !row.ids.includes(o.id)) : row.options
        readonly property var captions: {
            const seen = new Set();
            const repeated = new Set();
            for (const opt of row.options) {
                if (seen.has(opt.label)) repeated.add(opt.label);
                seen.add(opt.label);
            }
            return row.remaining.map(o => repeated.has(o.label) ? o.id + " · " + o.label : o.label);
        }
        objectName: "ticket-field-row-" + row.field.key
        Layout.fillWidth: true
        readonly property bool wide: root.personal && row.width >= Theme.px(500) && !!row.field.kind
        columns: row.wide ? 2 : 1
        columnSpacing: Theme.spLg
        rowSpacing: Theme.spXs
        Text {
            Layout.preferredWidth: row.wide ? row.width * 0.26 : -1
            Layout.fillWidth: !row.wide
            Layout.alignment: row.wide ? Qt.AlignTop : Qt.AlignVCenter
            Layout.topMargin: row.wide ? Theme.spSm : 0
            text: !row.field.kind ? I18n.t("ticketForm.unavailable").arg(row.label)
                : !row.value && !row.choose && row.field.defaultLabel ? row.label + " · " + I18n.t("ticketForm.serverDefault").arg(row.field.defaultLabel)
                : row.label
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: (!row.field.kind && row.field.required) || (!!row.value && !root.valid(row.field))
                ? Theme.warning : row.field.required ? Theme.text : Theme.textMuted
            font.weight: row.field.required ? Theme.fwTitle : Theme.fwBody
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: Theme.spXs
            AppComboBox {
                id: choiceBox
                Layout.fillWidth: true
                objectName: "ticket-choice-" + row.field.key
                Accessible.name: row.label
                visible: row.choose && (!row.multiple || row.remaining.length > 0)
                readonly property string firstItem: row.multiple ? I18n.t("ticketForm.addChoice")
                                                    : row.field.defaultLabel ? I18n.t("ticketForm.serverDefault").arg(row.field.defaultLabel) : "—"
                model: row.visible && row.choose ? [choiceBox.firstItem].concat(row.captions) : []
                currentIndex: row.multiple ? 0 : row.options.findIndex(o => o.id === row.value.trim()) + 1
                onActivated: index => {
                    const selected = row.remaining[index - 1];
                    if (row.multiple) {
                        if (selected) root.put(row.field.key, row.ids.concat([selected.id]).join(","));
                        choiceBox.currentIndex = 0;
                    } else root.put(row.field.key, selected ? selected.id : "");
                }
            }
            Repeater {
                model: row.visible && row.choose && (row.multiple || !root.valid(row.field)) ? row.ids : []
                delegate: RowLayout {
                    id: selectedChoice
                    required property string modelData
                    readonly property var option: row.options.find(o => o.id === selectedChoice.modelData)
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        text: (selectedChoice.option ? selectedChoice.option.label + " · " : "") + selectedChoice.modelData
                        color: selectedChoice.option ? Theme.text : Theme.warning
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                    }
                    PillButton {
                        small: true
                        text: "×"
                        actionHint: I18n.t("ticketForm.removeChoice").arg(selectedChoice.option?.label || selectedChoice.modelData)
                        Accessible.name: actionHint
                        onClicked: root.put(row.field.key, row.ids.filter(id => id !== selectedChoice.modelData).join(","))
                    }
                }
            }
            Loader {
                Layout.fillWidth: true
                id: peoplePicker
                signal focusSearchRequested()
                active: row.people && (row.visible || !!root.searches[row.field.key])
                visible: active
                sourceComponent: Component {
                    ColumnLayout {
                        id: picker
                        Connections {
                            target: peoplePicker
                            function onFocusSearchRequested() {
                                (picker.manual ? manualId.input : query).forceActiveFocus(Qt.TabFocusReason);
                            }
                        }
                        property bool manual: false
                        readonly property bool single: row.field.kind === "user" && !!row.value
                        readonly property bool canSearch: !picker.manual && query.text.trim().length >= 2 && query.text.trim().length <= 128
                                                          && !picker.pending && !!root.address && !!root.taskId
                        property string pending: ""
                        property var people: []
                        property string feedback: ""
                        readonly property var ids: row.value.split(",").map(item => item.trim()).filter(item => !!item)
                        spacing: Theme.spXs
                        Timer {
                            id: lookupDelay
                            interval: 380
                            onTriggered: if (query.activeFocus && !query.inputMethodComposing && picker.canSearch) picker.lookup()
                        }
                        function clearResults() {
                            picker.pending = "";
                            picker.feedback = "";
                            results.selection = -1;
                            picker.people = [];
                        }
                        function lookup() {
                            lookupDelay.stop();
                            if (!picker.canSearch) return;
                            picker.clearResults();
                            const value = query.text.trim();
                            picker.pending = JSON.stringify([root.taskId, root.address, root.project, root.issue,
                                                            row.field.key, ++root.sequence, Date.now()]);
                            root.controller.searchJiraFormPeople(root.taskId, root.address, root.project, root.issue,
                                                                 row.field.key, value, picker.pending);
                        }
                        Connections {
                            target: root
                            function onAddressChanged() { query.text = ""; picker.clearResults(); }
                            function onTaskIdChanged() { query.text = ""; picker.clearResults(); }
                            function onProjectChanged() { query.text = ""; picker.clearResults(); }
                            function onIssueChanged() { query.text = ""; picker.clearResults(); }
                        }
                        Connections {
                            target: root.controller
                            function onJiraFormPeopleFound(request: string, users: var, error: string) {
                                if (!request || request !== picker.pending) return;
                                picker.pending = "";
                                picker.people = users;
                                picker.feedback = error || (!users.length ? I18n.t("ticketForm.noPeople") : "");
                                results.selection = users.length ? 0 : -1;
                                results.positionViewAtBeginning();
                                if (users.length && query.activeFocus) Qt.callLater(() => root.reveal(results.height + Theme.spXs));
                            }
                        }
                        Repeater {
                            model: !picker.manual && (!picker.single || query.text) ? picker.ids : []
                            delegate: RowLayout {
                                id: selectedUser
                                required property string modelData
                                Layout.fillWidth: true
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    wrapMode: Text.Wrap
                                    text: root.person(selectedUser.modelData)
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                }
                                PillButton {
                                    small: true
                                    text: "×"
                                    Accessible.name: I18n.t("ticketForm.removePerson").arg(selectedUser.modelData)
                                    onClicked: root.put(row.field.key, picker.ids.filter(id => id !== selectedUser.modelData).join(","))
                                }
                            }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spSm
                            DesktopField {
                                id: query
                                objectName: "ticket-query-" + row.field.key
                                Layout.minimumWidth: 0
                                Layout.fillWidth: true
                                visible: !picker.manual
                                implicitHeight: Theme.chipH + Theme.spSm
                                leftPadding: Theme.spMd
                                rightPadding: Theme.spMd
                                placeholderText: picker.single ? root.person(row.value) : I18n.t("ticketForm.userName")
                                placeholderTextColor: picker.single ? Theme.text : Theme.textDim
                                Accessible.name: row.label
                                Accessible.description: picker.feedback || String((picker.people[results.selection] || {}).name || placeholderText)
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                color: Theme.text
                                background: FieldFrame {}
                                selectByMouse: true
                                onTextChanged: {
                                    picker.clearResults();
                                    root.searchChanged(row.field, !!query.text.trim());
                                    if (query.activeFocus && !query.inputMethodComposing && query.text.trim().length >= 2) lookupDelay.restart();
                                    else lookupDelay.stop();
                                }
                                onActiveFocusChanged: if (activeFocus && picker.canSearch && !picker.people.length) lookupDelay.restart()
                                onInputMethodComposingChanged: if (activeFocus && !inputMethodComposing && picker.canSearch) lookupDelay.restart()
                                Keys.onPressed: event => {
                                    if (query.inputMethodComposing || event.modifiers !== Qt.NoModifier) return;
                                    if (event.key === Qt.Key_Escape && query.text) {
                                        query.text = "";
                                    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                        if (!event.isAutoRepeat) {
                                            if (results.selection >= 0) results.chosen(results.selection);
                                            else if (picker.canSearch) picker.lookup();
                                        }
                                    } else if (!picker.people.length) return;
                                    else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down)
                                        results.moveBy(event.key === Qt.Key_Up ? -1 : 1);
                                    else if (event.key === Qt.Key_PageUp || event.key === Qt.Key_PageDown)
                                        results.movePage(event.key === Qt.Key_PageUp ? -1 : 1);
                                    else return;
                                    event.accepted = true;
                                }
                            }
                            DialogField {
                                id: manualId
                                fieldName: "ticket-field-" + row.field.key
                                visible: picker.manual
                                Layout.minimumWidth: 0
                                maximumLength: 2147483647
                                placeholderText: (root.server ? "username" : "accountId")
                                                 + (row.field.kind === "users" ? " · " + I18n.t("ticketForm.separate") : "")
                                text: row.value
                                Connections {
                                    target: manualId.input
                                    function onTextEdited() { root.put(row.field.key, manualId.text); }
                                }
                            }
                            PillButton {
                                small: true
                                visible: !picker.manual && (!!query.text || picker.single)
                                text: "×"
                                Accessible.name: query.text ? I18n.t("ticketForm.clearSearch")
                                                           : I18n.t("ticketForm.removePerson").arg(root.person(row.value))
                                onClicked: {
                                    if (query.text) query.text = "";
                                    else root.put(row.field.key, "");
                                    query.forceActiveFocus(Qt.OtherFocusReason);
                                }
                            }
                            PillButton {
                                small: true
                                selected: picker.manual
                                text: picker.manual ? I18n.t("ticketForm.users") : "ID"
                                actionHint: I18n.t(picker.manual ? "ticketForm.userName" : "ticketForm.manual")
                                Accessible.name: actionHint + " · " + row.label
                                onClicked: {
                                    query.text = "";
                                    picker.clearResults();
                                    picker.manual = !picker.manual;
                                    peoplePicker.focusSearchRequested();
                                }
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: !!picker.pending || !!picker.feedback || query.text.trim().length > 128
                            text: query.text.trim().length > 128 ? I18n.t("ticketForm.userLimit")
                                : picker.pending ? I18n.t("taskdoc.edit.searching") : picker.feedback
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                        }
                        TrackerUserResults {
                            id: results
                            objectName: "ticket-users-" + row.field.key
                            namePrefix: "ticket-user-" + row.field.key + "-"
                            Layout.fillWidth: true
                            Layout.preferredHeight: Math.min(Theme.px(144), Math.max(Theme.chipH, contentHeight))
                            visible: picker.people.length > 0
                            Accessible.name: I18n.t("ticketForm.chooseUser")
                            users: picker.people
                            onChosen: index => {
                                const user = picker.people[index];
                                if (!user || !user.id || user.id.includes(",")) return;
                                const known = Object.assign({}, root.names);
                                known["." + user.id] = user.name;
                                root.names = known;
                                const selection = row.field.kind === "user" ? [] : picker.ids.filter(id => id !== user.id);
                                selection.push(user.id);
                                root.put(row.field.key, selection.join(","));
                                query.text = "";
                                query.forceActiveFocus(Qt.TabFocusReason);
                            }
                        }
                    }
                }
            }
            RowLayout {
                visible: !row.choose && !row.people && !!row.field.kind && row.field.kind !== "textarea"
                Layout.fillWidth: true
                spacing: Theme.spXs
                DesktopField {
                    id: input
                    objectName: row.people ? "" : "ticket-field-" + row.field.key
                    Accessible.name: row.label
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    implicitHeight: Theme.chipH + Theme.spSm
                    leftPadding: Theme.spMd
                    rightPadding: Theme.spMd
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    color: Theme.text
                    placeholderTextColor: Theme.textDim
                    maximumLength: 2147483647
                    selectByMouse: true
                    background: FieldFrame {}
                    text: row.value
                    placeholderText: row.field.kind === "date" ? "YYYY-MM-DD"
                                   : row.field.kind === "datetime" ? "YYYY-MM-DDT09:00+03:00"
                                   : row.field.kind === "strings" ? I18n.t("ticketForm.separate") : ""
                    onTextEdited: root.put(row.field.key, text)
                    Keys.onPressed: event => {
                        if (dateButton.visible && event.key === Qt.Key_Down && (event.modifiers & Qt.AltModifier)) {
                            event.accepted = true;
                            if (!event.isAutoRepeat) root.pickDate(row.field, row.value, dateButton);
                        }
                    }
                }
                PillButton {
                    id: dateButton
                    objectName: "ticket-pick-" + row.field.key
                    visible: row.field.kind === "date" || row.field.kind === "datetime"
                    text: I18n.t("ticketForm.pickDate")
                    Accessible.name: text + " · " + row.label
                    keyHint: row.width > Theme.px(405) ? "Alt+↓" : ""
                    actionHint: text + "  Alt+↓"
                    small: true
                    onClicked: root.pickDate(row.field, row.value, dateButton)
                }
            }
            QQC.TextArea {
                id: rich
                objectName: "ticket-textarea-" + row.field.key
                visible: row.field.kind === "textarea"
                Layout.fillWidth: true
                Layout.minimumHeight: Theme.px(78)
                padding: Theme.spMd
                background: FieldFrame {}
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.Wrap
                selectByMouse: true
                text: row.value
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                Accessible.name: row.label
                QQC.ContextMenu.menu: TextEditMenu { editor: rich }
                Keys.onPressed: event => root.editKey(rich, event)
                onCursorRectangleChanged: if (activeFocus) Qt.callLater(root.reveal)
                onTextChanged: if (activeFocus && text !== row.value) root.put(row.field.key, text)
            }
        }
    }
}
