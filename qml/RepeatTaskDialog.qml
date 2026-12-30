pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import TodoCpp
import "TaskFormDraft.js" as Form

// Created under the window, not a recycled card. The source remains in
// place until the user signs off on the fields of the new personal task.
SmallDialog {
    id: root
    objectName: "repeat-task"
    required property string taskId
    required property string owner
    property var task: ({})
    property bool sending: false
    property string problem: ""
    property int stepCount: 0
    property string _planStamp: ""
    property var _form: null

    function planStamp(rows) {
        return Qt.md5(JSON.stringify(rows.map(row => [row.id, row.text, row.level, row.cardId || ""])));
    }
    function captureSource(task, rows) {
        root.task = task;
        root.stepCount = rows.length;
        root._planStamp = root.planStamp(rows);
    }
    function selection() {
        return {
            description: description.visible && description.checked,
            priority: priority.checked, plan: plan.visible && plan.checked,
            estimate: estimate.visible && estimate.checked, tags: tags.visible && tags.checked
        };
    }
    function stash() {
        stashTimer.stop();
        if (!root._form || !titleField || root.sending) return;
        Form.store(AppController, root._form, titleField.text === root.task.title ? "" : titleField.text,
                   root.selection());
    }
    function forget() {
        stashTimer.stop();
        Form.clear(AppController, root._form);
        root._form = null;
    }
    Timer { id: stashTimer; interval: 450; onTriggered: root.stash() }
    Connections { target: Qt.application; function onAboutToQuit() { root.stash(); } }

    function start() {
        const t = AppController.taskById(root.taskId);
        if (!t || !t.id || AppController.activeProfileId !== root.owner) {
            AppController.showToast(I18n.t("notes.link.noTask").arg(root.taskId));
            root.destroy();
            return;
        }
        root.captureSource(t, AppController.taskChecklist(root.taskId));
        const form = Form.context(AppController, root.taskId, "repeat");
        const draft = Form.snapshot(AppController, form);
        titleField.text = draft.text || t.title || "";
        if (draft.origin) {
            // An earlier authorization to copy a private description
            // never carries over to another opening.
            priority.checked = !!draft.origin.priority;
            estimate.checked = !!draft.origin.estimate;
            plan.checked = !!draft.origin.plan;
            tags.checked = !!draft.origin.tags;
        }
        root._form = form;
        root.open();
    }
    function submit() {
        if (!root.opened || root.sending || titleField.input.inputMethodComposing || !titleField.text.trim()) return;
        if (!Form.current(AppController, root._form)) {
            root.problem = I18n.t("repeatTask.failed");
            return;
        }
        const t = AppController.taskById(root.taskId);
        const options = root.selection();
        const steps = AppController.taskChecklist(root.taskId);
        if (t.title !== root.task.title || (options.priority && t.priority !== root.task.priority)
            || (options.estimate && t.estimateMinutes !== root.task.estimateMinutes)
            || (options.description && t.desc !== root.task.desc)
            || (options.plan && root.planStamp(steps) !== root._planStamp)
            || (options.tags && JSON.stringify([t.localTags, t.labels]) !== JSON.stringify([root.task.localTags, root.task.labels]))) {
            if (titleField.text === root.task.title) titleField.text = t.title || "";
            if (t.desc !== root.task.desc) description.checked = false;
            root.captureSource(t, steps);
            root.problem = I18n.t("ticket.repeat.changed");
            return;
        }
        root.sending = true;
        const id = AppController.repeatPersonalTask(root.owner, root.taskId, titleField.text, options);
        if (!id) {
            root.sending = false;
            root.problem = I18n.t("repeatTask.failed");
            return;
        }
        const profile = root.owner;
        root.forget();
        root.close();
        AppController.openTaskRequested(id, profile);
    }

    width: Theme.popupWidth(Theme.px(466), Overlay.overlay)
    title: I18n.t("repeatTask.title")
    fact: I18n.t("repeatTask.scope")
    onOpened: {
        titleField.focusField();
        if (titleField.text !== root.task.title) titleField.input.cursorPosition = titleField.input.length;
    }
    onAccepted: root.submit()
    onAboutToHide: root.stash()
    onClosed: root.destroy()
    Connections {
        target: AppController
        function onActiveProfileChanged() { if (root.visible) root.close(); }
    }
    DialogField {
        id: titleField
        fieldName: "repeat-task-title"
        label: I18n.t("taskdoc.edit.field.title")
        onTextChanged: if (root._form && !titleField.input.inputMethodComposing) stashTimer.restart()
        onAccepted: root.submit()
    }
    Flickable {
        id: options
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(rows.implicitHeight, Math.max(Theme.px(78),
                                      (Overlay.overlay ? Overlay.overlay.height : Theme.px(640)) - Theme.px(330)))
        contentWidth: width
        contentHeight: rows.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        ScrollBar.vertical: ScrollBar {}
        ColumnLayout {
            id: rows
            width: parent.width - Theme.spSm
            spacing: Theme.spXs
            Option {
                id: plan
                objectName: "repeat-task-plan"
                visible: root.stepCount > 0
                text: I18n.t("repeatTask.plan").arg(root.stepCount)
                checked: true
            }
            Option {
                id: priority
                objectName: "repeat-task-priority"
                text: I18n.t("repeatTask.priority").arg(root.task.priority || "")
                checked: true
            }
            Option {
                id: estimate
                objectName: "repeat-task-estimate"
                visible: (root.task.estimateMinutes || 0) > 0
                text: I18n.t("repeatTask.estimate").arg(root.task.estimateMinutes || 0)
                checked: true
            }
            Option {
                id: tags
                objectName: "repeat-task-tags"
                visible: (root.task.labels || []).length + (root.task.localTags || []).length > 0
                text: I18n.t("repeatTask.tags")
                checked: true
            }
            Option {
                id: description
                objectName: "repeat-task-description"
                visible: !!root.task.desc
                text: I18n.t("repeatTask.description")
            }
        }
    }
    component Option: AppSwitch {
        Layout.fillWidth: true
        onActiveFocusChanged: if (activeFocus) {
            if (y < options.contentY) options.contentY = y;
            if (y + height > options.contentY + options.height) options.contentY = y + height - options.height;
        }
        Keys.onReturnPressed: root.submit()
        Keys.onEnterPressed: root.submit()
    }
    Text {
        objectName: "repeat-task-problem"
        Layout.fillWidth: true
        visible: root.problem.length > 0
        textFormat: Text.PlainText
        text: root.problem
        color: Theme.danger
        wrapMode: Text.Wrap
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }
    buttons: [
        PillButton {
            objectName: "repeat-task-cancel"
            text: I18n.t("common.cancel")
            onClicked: { root.forget(); root.close(); }
        },
        PillButton {
            objectName: "repeat-task-create"
            primary: true
            solid: Style.fills
            text: I18n.t("repeatTask.create")
            enabled: !!titleField.text.trim() && !root.sending
            onClicked: root.submit()
        }
    ]
}
