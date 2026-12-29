pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp

// Shared by create metadata and workflow transition screens. Choice labels
// are for people, ids are kept verbatim for the selected Jira instance.
ColumnLayout {
    id: root
    property var fields: []
    property var values: ({})
    property bool server: false
    property string taskId: ""
    property string address: ""
    property string project: ""
    property string issue: ""
    property var names: ({})
    property int sequence: 0
    property bool optionalFields: false
    onFieldsChanged: { root.optionalFields = false; root.names = ({}); }
    onAddressChanged: root.names = ({})
    signal edited(var next)
    readonly property bool complete: root.fields.every(f => {
        const value = String(root.values[f.key] || "").trim();
        if (!value) return !f.required;
        if (!f.kind) return false;
        if (["choice", "many", "user", "users", "strings"].includes(f.kind)) {
            const ids = value.split(",").map(id => id.trim());
            if ((f.kind === "choice" || f.kind === "user") && ids.length !== 1) return false;
            return ids.every((id, idx) => !!id && ids.indexOf(id) === idx
                           && (f.kind !== "choice" && f.kind !== "many" || f.options.some(o => o.id === id)));
        }
        if (f.kind === "number") return isFinite(Number(value));
        if (f.kind === "date" || f.kind === "datetime") {
            const date = value.slice(0, 10);
            const stamp = Date.parse(date + "T00:00:00Z");
            if (isNaN(stamp) || new Date(stamp).toISOString().slice(0, 10) !== date) return false;
            return f.kind === "date" ? value === date
                : /^T\d\d:\d\d(:\d\d(\.\d{1,3})?)?(Z|[+-]\d\d:\d\d)$/.test(value.slice(10)) && !isNaN(Date.parse(value));
        }
        return true;
    })
    function put(key, value) {
        const next = Object.assign({}, root.values);
        next[key] = value;
        root.edited(next);
    }
    function person(id) {
        return root.names["." + id] ? root.names["." + id] + " (" + id + ")" : id;
    }
    function summary() {
        return root.fields.filter(f => !!root.values[f.key]).map(f => {
            const value = String(root.values[f.key]);
            if (f.kind === "user" || f.kind === "users")
                return f.label + " · " + value.split(",").map(id => root.person(id.trim())).join(", ");
            const names = f.options.filter(o => value.split(",").includes(o.id)).map(o => o.label + " (" + o.id + ")");
            return f.label + " · " + (names.length ? names.join(", ") : value);
        }).join("\n");
    }
    spacing: Theme.spSm
    PillButton {
        visible: root.fields.some(f => !f.required)
        small: true
        text: I18n.t("ticketForm.optional")
        selected: root.optionalFields
        onClicked: root.optionalFields = !root.optionalFields
    }
    Repeater {
        model: root.fields
        delegate: ColumnLayout {
            id: row
            required property var modelData
            readonly property var field: row.modelData
            readonly property string value: String(root.values[row.field.key] || "")
            readonly property bool choose: row.field.kind === "choice" || row.field.kind === "many"
            readonly property bool people: row.field.kind === "user" || row.field.kind === "users"
            readonly property string label: row.field.label + (row.field.required ? " *" : "")
            visible: !!row.field.required || root.optionalFields || !!row.value
            Layout.fillWidth: true
            spacing: Theme.spXs
            Text {
                Layout.fillWidth: true
                visible: row.choose || row.people || !row.field.kind || row.field.kind === "textarea"
                text: row.field.kind ? row.label : I18n.t("ticketForm.unsupported").arg(row.label)
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: row.field.kind ? Theme.textMuted : Theme.warning
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
            AppComboBox {
                Layout.fillWidth: true
                objectName: "ticket-choice-" + row.field.key
                visible: row.field.kind === "choice"
                model: row.visible && row.field.kind === "choice" ? ["—"].concat(row.field.options.map(o => o.label)) : []
                currentIndex: row.field.options.findIndex(o => o.id === row.value) + 1
                onActivated: index => root.put(row.field.key, index > 0 ? row.field.options[index - 1].id : "")
            }
            Flow {
                Layout.fillWidth: true
                Layout.preferredHeight: childrenRect.height
                visible: row.field.kind === "many"
                spacing: Theme.spXs
                Repeater {
                    model: row.visible && row.field.kind === "many" ? row.field.options : []
                    delegate: PillButton {
                        id: choice
                        required property var modelData
                        small: true
                        text: choice.modelData.label
                        selected: row.value.split(",").includes(choice.modelData.id)
                        onClicked: {
                            const ids = row.value.split(",").filter(v => !!v && v !== choice.modelData.id);
                            if (!choice.selected) ids.push(choice.modelData.id);
                            root.put(row.field.key, ids.join(","));
                        }
                    }
                }
            }
            Loader {
                Layout.fillWidth: true
                active: row.visible && row.people
                visible: active
                sourceComponent: Component {
                    ColumnLayout {
                        id: picker
                        property bool manual: false
                        property string pending: ""
                        property var people: []
                        property string feedback: ""
                        readonly property var ids: row.value.split(",").map(item => item.trim()).filter(item => !!item)
                        spacing: Theme.spXs
                        function clearResults() {
                            picker.pending = "";
                            picker.feedback = "";
                            picker.people = [];
                        }
                        function lookup() {
                            if (!find.enabled) return;
                            picker.clearResults();
                            const value = query.text.trim();
                            picker.pending = JSON.stringify([root.taskId, root.address, root.project, root.issue,
                                                            row.field.key, ++root.sequence, Date.now()]);
                            AppController.searchJiraFormPeople(root.taskId, root.address, root.project, root.issue,
                                                               row.field.key, value, picker.pending);
                        }
                        Connections {
                            target: AppController
                            function onJiraFormPeopleFound(request: string, users: var, error: string) {
                                if (!request || request !== picker.pending) return;
                                picker.pending = "";
                                picker.people = users;
                                picker.feedback = error || (!users.length ? I18n.t("ticketForm.noPeople") : "");
                                results.currentIndex = -1;
                            }
                        }
                        Repeater {
                            model: picker.ids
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
                            visible: !picker.manual
                            DialogField {
                                id: query
                                label: I18n.t("ticketForm.userName")
                                fieldName: "ticket-query-" + row.field.key
                                enabled: row.enabled
                                maximumLength: 128
                                onAccepted: picker.lookup()
                                onTextChanged: picker.clearResults()
                            }
                            PillButton {
                                id: find
                                Layout.alignment: Qt.AlignBottom
                                enabled: query.text.trim().length >= 2 && !picker.pending && !!root.address && !!root.taskId
                                text: I18n.t("ticketForm.users")
                                onClicked: picker.lookup()
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: !!picker.pending || !!picker.feedback
                            text: picker.pending ? I18n.t("ticketForm.wait") : picker.feedback
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                        }
                        AppComboBox {
                            id: results
                            objectName: "ticket-users-" + row.field.key
                            Layout.fillWidth: true
                            visible: picker.people.length > 0
                            model: picker.people.map(u => u.name + " · " + u.id)
                            displayText: currentIndex < 0 ? I18n.t("ticketForm.chooseUser") : currentText
                            onActivated: index => {
                                const user = picker.people[index];
                                if (!user || !user.id || user.id.includes(",")) return;
                                const known = Object.assign({}, root.names);
                                known["." + user.id] = user.name;
                                root.names = known;
                                const selection = row.field.kind === "user" ? [] : picker.ids.filter(id => id !== user.id);
                                selection.push(user.id);
                                root.put(row.field.key, selection.join(","));
                                picker.clearResults();
                                query.text = "";
                            }
                        }
                        PillButton {
                            small: true
                            selected: picker.manual
                            text: I18n.t("ticketForm.manual")
                            onClicked: {
                                picker.clearResults();
                                picker.manual = !picker.manual;
                            }
                        }
                        DialogField {
                            id: manualId
                            fieldName: "ticket-field-" + row.field.key
                            visible: picker.manual
                            label: root.server ? "username" : "accountId"
                            placeholderText: row.field.kind === "users" ? I18n.t("ticketForm.separate") : ""
                            text: row.value
                            Connections {
                                target: manualId.input
                                function onTextEdited() { root.put(row.field.key, manualId.text); }
                            }
                        }
                    }
                }
            }
            DialogField {
                id: input
                visible: !row.choose && !row.people && !!row.field.kind && row.field.kind !== "textarea"
                fieldName: row.people ? "" : "ticket-field-" + row.field.key
                label: row.label
                text: row.value
                placeholderText: row.field.kind === "date" ? "YYYY-MM-DD"
                               : row.field.kind === "datetime" ? "YYYY-MM-DDT09:00+03:00"
                               : row.field.kind === "strings" ? I18n.t("ticketForm.separate") : ""
                Connections {
                    target: input.input
                    function onTextEdited() { root.put(row.field.key, input.text); }
                }
            }
            QQC.TextArea {
                id: rich
                objectName: "ticket-textarea-" + row.field.key
                visible: row.field.kind === "textarea"
                Layout.fillWidth: true
                Layout.minimumHeight: Theme.px(78)
                background: FieldFrame {}
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.Wrap
                selectByMouse: true
                text: row.value
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                Accessible.name: row.label
                QQC.ContextMenu.menu: TextEditMenu { editor: rich }
                onTextChanged: if (activeFocus && text !== row.value) root.put(row.field.key, text)
            }
        }
    }
}
