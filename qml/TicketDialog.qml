pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp
import "DesktopKeys.js" as DesktopKeys

QQC.Popup {
    id: root
    objectName: "ticket-dialog"
    modal: true
    focus: true
    anchors.centerIn: QQC.Overlay.overlay
    QQC.Overlay.modal: ModalScrim {}
    width: Theme.popupWidth(Theme.px(580), QQC.Overlay.overlay)
    height: Math.min(Theme.px(690), (QQC.Overlay.overlay ? QQC.Overlay.overlay.height : Theme.px(720)) - Theme.spXl)
    padding: Theme.inset
    closePolicy: QQC.Popup.CloseOnEscape
    background: ModalSurface {}
    PopupArrival { popup: root }

    signal openTask(string id)
    property string taskId: ""
    property var sources: []
    property var source: ({})
    property var form: ({})
    property var values: ({})
    property var submitted: ({})
    property var linked: ({})
    property string typeId: ""
    property bool creating: false
    property bool restoring: false
    property bool pending: false
    property string receipt: ""
    property string feedback: ""
    property string action: ""
    readonly property bool busy: root.action.length > 0
    readonly property bool jira: root.source.provider === "jira"
    readonly property bool canCreate: root.source.write === true
    readonly property bool showDraft: (root.creating || root.pending) && !root.linked.linked
    readonly property bool ready: !root.busy && !root.pending && root.canCreate && root.creating
                                  && !!root.form.stamp && !!summary.text.trim() && details.complete
                                  && (!root.form.requiresBody || !!body.text.trim())
                                  && (root.form.description !== false || !body.text)
                                  && (!root.form.requiresParent || (!!root.form.parent && root.form.parent === parentKey.text.trim().toUpperCase()))
    readonly property var types: root.form.types || []

    function start(id) {
        root.taskId = id;
        root.sources = AppController.ticketSources(id);
        if (!root.sources.length) return;
        sourcesBox.currentIndex = 0;
        root.selectSource(0);
        root.open();
    }
    function selectSource(i) {
        root.restoring = true;
        root.source = root.sources[i] || {};
        root.linked = ({});
        root.feedback = "";
        root.form = ({});
        const data = AppController.ticketDraft(root.taskId, root.source.key);
        root.pending = !!data.pending;
        root.receipt = String(data.receipt || "");
        root.creating = root.canCreate;
        root.action = root.source.busy ? "waiting" : "";
        root.typeId = String(data.type || "");
        root.values = data.values || {};
        project.text = String(data.project || root.source.project || "");
        parentKey.text = String(data.parent || root.source.parent || "");
        key.text = root.receipt;
        summary.text = String(data.title === undefined ? AppController.taskById(root.taskId).title || "" : data.title);
        body.text = String(data.body || "");
        root.restoring = false;
    }
    function payload() {
        return {project: root.jira ? project.text.trim().toUpperCase() : project.text.trim(),
                type: root.typeId, title: summary.text.trim(), body: body.text, values: root.values,
                parent: root.form.requiresParent ? parentKey.text.trim().toUpperCase() : "",
                lookup: key.text.trim(), stamp: root.form.stamp || ""};
    }
    function save() {
        if (root.visible && !root.busy && !root.restoring && root.creating && !root.pending && !root.linked.linked)
            AppController.saveTicketDraft(root.taskId, root.source.key, root.payload());
    }
    function editProject() {
        root.typeId = "";
        root.form = ({});
        root.values = ({});
        parentKey.text = "";
        root.feedback = "";
        root.save();
    }
    function request(which) {
        if (root.busy || !root.taskId) return;
        if (which === "form") root.save();
        const data = which === "create" ? root.submitted : root.payload();
        root.action = which;
        root.feedback = "";
        AppController.ticketAction(root.taskId, root.source.key, which, data);
    }
    function ask() {
        if (!root.ready || confirmation.visible) return;
        root.save();
        root.submitted = root.payload();
        confirmation.open();
    }
    onClosed: {
        confirmation.close();
        root.taskId = "";
        root.action = "";
        root.submitted = ({});
    }
    Connections {
        target: AppController
        enabled: root.visible
        function onActiveProfileChanged() { root.close(); }
        function onMrRevisionChanged() {
            if (root.visible && !AppController.ticketSources(root.taskId).some(s => s.key === root.source.key)) root.close();
        }
        function onTicketActionFinished(id: string, target: string, result: var, error: string) {
            if (id !== root.taskId || target !== root.source.key) return;
            root.action = "";
            root.feedback = error;
            const data = AppController.ticketDraft(root.taskId, root.source.key);
            root.pending = !!data.pending;
            root.receipt = String(data.receipt || "");
            if (error) {
                if (root.receipt) key.text = root.receipt;
                if (!root.pending && !root.form.requiresParent) root.form = ({});
                return;
            }
            if (result.candidate) {
                key.text = result.candidate;
                root.feedback = I18n.t("ticketForm.candidate").arg(result.candidate);
            } else if (result.linked) {
                root.linked = result;
            } else if (result.stamp) {
                root.form = result;
                root.typeId = String(result.type || "");
                if (result.requiresParent && !result.parent && !!parentKey.text.trim())
                    root.request("form");
                else root.save();
            }
        }
    }
    SmallDialog {
        id: confirmation
        objectName: "ticket-confirm"
        title: I18n.t("ticketForm.confirm")
        eyebrow: [root.source.account, root.source.site, root.submitted.project].filter(Boolean).join(" · ")
        fact: String(root.submitted.title || "") + (root.typeId ? "\n" + typeBox.currentText : "")
              + (root.submitted.parent ? " · " + root.submitted.parent + " · " + root.form.parentTitle : "")
              + (root.submitted.body ? "\n\n" + root.submitted.body : "")
              + (details.summary() ? "\n\n" + details.summary() : "")
        onOpened: cancel.forceActiveFocus(Qt.TabFocusReason)
        onAccepted: confirmation.close()
        buttons: [
            PillButton {
                id: cancel
                text: I18n.t("common.cancel")
                primary: true
                onClicked: confirmation.close()
            },
            PillButton {
                objectName: "ticket-confirm-send"
                text: I18n.t("ticketForm.create")
                enabled: confirmation.opened && root.ready && root.submitted.stamp === root.form.stamp
                onClicked: {
                    if (!enabled) return;
                    confirmation.close();
                    root.request("create");
                }
            }
        ]
    }
    component Caption: Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        color: Theme.textMuted
        wrapMode: Text.Wrap
    }

    contentItem: ColumnLayout {
        spacing: Theme.spMd
        RowLayout {
            Layout.fillWidth: true
            Caption { text: I18n.t("taskdoc.add.ticket"); font.weight: Theme.fwTitle; color: Theme.text }
            PillButton { small: true; text: I18n.t("review.close"); onClicked: root.close() }
        }
        AppComboBox {
            id: sourcesBox
            Layout.fillWidth: true
            enabled: !root.busy
            model: root.sources.map(s => s.name + " · " + s.site)
            onActivated: index => { if (index >= 0) root.selectSource(index); }
        }
        RowLayout {
            visible: !root.pending && !root.linked.linked && root.canCreate
            enabled: !root.busy
            PillButton {
                text: I18n.t("ticketForm.new")
                selected: root.creating
                small: true
                onClicked: root.selectSource(sourcesBox.currentIndex)
            }
            PillButton {
                text: I18n.t("ticketForm.existing")
                selected: !root.creating
                small: true
                onClicked: { root.creating = false; root.form = ({}); root.feedback = ""; key.text = ""; }
            }
        }
        QQC.ScrollView {
            id: scroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth
            ColumnLayout {
                width: scroll.availableWidth
                enabled: !root.busy
                spacing: Theme.spMd
                Caption {
                    visible: !root.canCreate && !root.pending && !root.linked.linked
                    text: I18n.t("ticketForm.readOnly")
                }
                Caption {
                    visible: root.pending
                    text: I18n.t("ticketForm.unknown")
                    color: Theme.warning
                }
                Caption {
                    visible: !!root.linked.linked
                    text: I18n.t("ticketForm.confirmed").arg(root.linked.key || "") + "\n" + String(root.linked.title || "")
                          + "\n" + String(root.linked.url || "")
                    color: Theme.text
                }
                DialogField {
                    id: project
                    fieldName: "ticket-project"
                    label: I18n.t(root.jira ? "ticketForm.project" : "ticketForm.repository")
                    visible: !root.linked.linked
                    enabled: !root.pending
                    mono: true
                    Connections {
                        target: project.input
                        function onTextEdited() { root.editProject(); }
                    }
                }
                DialogField {
                    id: key
                    fieldName: "ticket-key"
                    label: I18n.t(root.jira ? "ticketForm.key" : "ticketForm.number")
                    visible: (!root.creating || root.pending) && !root.linked.linked
                    enabled: !root.receipt
                    mono: true
                }
                AppComboBox {
                    id: typeBox
                    Layout.fillWidth: true
                    visible: root.showDraft && root.types.length > 0
                    enabled: !root.pending
                    model: root.types.map(t => t.label + (t.subtask ? " · " + I18n.t("ticketForm.child") : ""))
                    currentIndex: root.types.findIndex(t => t.id === root.typeId)
                    onActivated: index => {
                        if (index < 0 || root.typeId === root.types[index].id) return;
                        root.typeId = root.types[index].id;
                        root.values = ({});
                        root.request("form");
                    }
                }
                DialogField {
                    id: parentKey
                    fieldName: "ticket-parent"
                    label: I18n.t("ticketForm.parent")
                    visible: root.showDraft && root.form.requiresParent === true
                    enabled: !root.pending
                    mono: true
                    Connections {
                        target: parentKey.input
                        function onTextEdited() { root.save(); }
                    }
                }
                Caption {
                    visible: parentKey.visible && !!root.form.parent && parentKey.text.trim().toUpperCase() === root.form.parent
                    text: String(root.form.parentTitle || "")
                }
                PillButton {
                    objectName: "ticket-form-check"
                    visible: root.showDraft && !root.pending && (!root.form.stamp || (!!root.form.requiresParent && root.form.parent !== parentKey.text.trim().toUpperCase()))
                    enabled: !!project.text.trim() && (!root.form.requiresParent || !!parentKey.text.trim())
                    text: I18n.t(root.form.requiresParent ? "ticketForm.checkParent" : "ticketForm.checkProject")
                    onClicked: root.request("form")
                }
                DialogField {
                    id: summary
                    fieldName: "ticket-title"
                    label: I18n.t("ticketForm.title")
                    visible: root.showDraft
                    enabled: !root.pending
                    Connections {
                        target: summary.input
                        function onTextEdited() { root.save(); }
                    }
                }
                Caption {
                    visible: root.showDraft
                    text: I18n.t("ticketForm.body") + (root.form.requiresBody ? " *" : "")
                }
                QQC.TextArea {
                    id: body
                    objectName: "ticket-body"
                    visible: root.showDraft
                    Layout.fillWidth: true
                    Layout.minimumHeight: Theme.px(92)
                    enabled: !root.pending && (root.form.description !== false || !!body.text)
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    selectByMouse: true
                    placeholderText: root.form.description === false ? I18n.t("ticketForm.noBody") : I18n.t("ticketForm.private")
                    placeholderTextColor: Theme.textDim
                    QQC.ContextMenu.menu: TextEditMenu { editor: body }
                    Keys.onPressed: event => {
                        if (!body.inputMethodComposing && (event.modifiers & Qt.ControlModifier)
                            && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                            event.accepted = true;
                            if (!event.isAutoRepeat) root.ask();
                            return;
                        }
                        DesktopKeys.atEdge(body, event);
                    }
                    background: FieldFrame {}
                    onTextChanged: root.save()
                }
                TrackerFormFields {
                    id: details
                    Layout.fillWidth: true
                    visible: root.showDraft
                    enabled: !root.pending
                    fields: root.form.fields || []
                    taskId: root.taskId
                    address: String(root.source.key || "")
                    project: String(root.form.project || "")
                    values: root.values
                    server: !!root.form.server
                    onEdited: next => { root.values = next; root.save(); }
                }
            }
        }
        Caption {
            visible: root.busy || !!root.feedback
            text: root.busy ? I18n.t("ticketForm.wait") : root.feedback
            color: root.busy ? Theme.textMuted : Theme.warning
        }
        RowLayout {
            Layout.fillWidth: true
            enabled: !root.busy
            PillButton {
                visible: root.pending && !root.receipt
                text: I18n.t("ticketForm.find")
                onClicked: root.request("find")
            }
            Item { Layout.fillWidth: true }
            PillButton {
                visible: !root.pending && root.showDraft
                objectName: "ticket-create"
                enabled: root.ready
                text: I18n.t("ticketForm.create")
                actionHint: text + (Qt.platform.os === "osx" ? "  ⌘↵" : "  Ctrl+Enter")
                primary: true
                onClicked: root.ask()
            }
            PillButton {
                visible: !root.linked.linked && (!root.creating || root.pending)
                enabled: !!key.text.trim() && !!project.text.trim()
                objectName: "ticket-lookup"
                text: I18n.t("ticketForm.link")
                primary: true
                onClicked: root.request(root.pending ? "verify" : "lookup")
            }
            PillButton {
                visible: !!root.linked.linked
                text: I18n.t("ticketForm.open")
                primary: true
                onClicked: { const id = root.linked.linked; root.close(); root.openTask(id); }
            }
        }
    }
}
