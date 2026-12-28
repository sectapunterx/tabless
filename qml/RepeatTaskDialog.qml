pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import TodoCpp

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

    function start() {
        const t = AppController.taskById(root.taskId);
        if (!t || !t.id || AppController.activeProfileId !== root.owner) {
            AppController.showToast(I18n.t("notes.link.noTask").arg(root.taskId));
            root.destroy();
            return;
        }
        root.task = t;
        root.stepCount = AppController.taskChecklist(root.taskId).length;
        titleField.text = t.title || "";
        root.open();
    }
    function submit() {
        if (!root.opened || root.sending || !titleField.text.trim()) return;
        root.sending = true;
        const id = AppController.repeatPersonalTask(root.owner, root.taskId, titleField.text, {
            description: description.visible && description.checked,
            priority: priority.checked, plan: plan.visible && plan.checked,
            estimate: estimate.visible && estimate.checked, tags: tags.visible && tags.checked
        });
        if (!id) {
            root.sending = false;
            root.problem = I18n.t("repeatTask.failed");
            return;
        }
        const profile = root.owner;
        root.close();
        AppController.openTaskRequested(id, profile);
    }

    width: Theme.popupWidth(466, Overlay.overlay)
    title: I18n.t("repeatTask.title")
    fact: I18n.t("repeatTask.scope")
    onOpened: titleField.focusField()
    onAccepted: root.submit()
    onClosed: root.destroy()
    Connections {
        target: AppController
        function onActiveProfileChanged() { if (root.opened) root.close(); }
    }
    DialogField {
        id: titleField
        fieldName: "repeat-task-title"
        label: I18n.t("taskdoc.edit.field.title")
        maximumLength: 500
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
            text: I18n.t("common.cancel")
            onClicked: root.close()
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
