pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Dialogs as Native
import QtQuick.Layouts
import TodoCpp

// Work with a pinned checkout. Selecting a source does not add it to the
// user's watched projects or switch the branch of any existing worktree.
SmallDialog {
    id: dialog
    objectName: "review-tree"
    preferredWidth: Theme.px(610)
    required property string taskId
    required property string targetKey
    required property string head
    required property string source
    property string repo: ""
    property string location: ""
    property var choices: []
    property string operation: ""
    property string message: ""
    readonly property var plan: checkout.plan
    readonly property bool ready: !!plan.destination && !plan.error && !checkout.busy
    readonly property bool exists: ready && !!plan.exists
    title: I18n.t("review.tree.title")
    eyebrow: dialog.source + " · " + dialog.head.slice(0, 12)
    fact: dialog.exists ? "" : I18n.t("review.tree.explained")
    closePolicy: checkout.busy && operation !== "inspect" ? QQC.Popup.NoAutoClose
                 : QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutside

    function start() {
        dialog.reset();
        dialog.choices = AppController.gitRepoChoices().filter(row => !row.remote && row.repoPath);
        const here = dialog.choices.findIndex(row => row.pr && row.pr.url === AppController.reviewTarget(dialog.taskId).url);
        const index = dialog.choices.length === 1 ? 0
            : here >= 0 && dialog.choices.filter(row => row.pr && row.pr.url === dialog.choices[here].pr.url).length === 1 ? here : -1;
        repositories.currentIndex = index;
        dialog.open();
        if (index >= 0) dialog.selectRepo(dialog.choices[index].repoPath);
    }
    function selectRepo(repo) {
        dialog.repo = repo;
        dialog.location = "";
        dialog.inspect();
    }
    function inspect() {
        if (!dialog.visible || checkout.busy || !dialog.repo) return;
        dialog.message = "";
        dialog.operation = "inspect";
        checkout.inspect(AppController, dialog.taskId, dialog.targetKey, dialog.head, dialog.repo, dialog.location);
    }
    function run(remove) {
        if (!dialog.ready || remove !== dialog.exists) return;
        dialog.message = "";
        dialog.operation = remove ? "remove" : "create";
        checkout.execute(remove);
    }
    function reset() {
        removeConfirmation.close();
        if (folderDialog.visible) folderDialog.close();
        checkout.clear();
        dialog.repo = "";
        dialog.location = "";
        dialog.message = "";
        dialog.choices = [];
    }
    onClosed: dialog.reset()

    ReviewWorktree {
        id: checkout
        onFinished: action => {
            if (action === "create") dialog.inspect();
            else if (action === "remove") dialog.message = I18n.t("review.tree.removed");
        }
    }
    Native.FolderDialog {
        id: folderDialog
        property bool sourceFolder: true
        title: I18n.t(sourceFolder ? "git.work.select" : "review.tree.destination")
        onAccepted: {
            if (!dialog.visible || checkout.busy) return;
            if (folderDialog.sourceFolder) {
                repositories.currentIndex = -1;
                dialog.selectRepo(selectedFolder.toString());
            } else {
                dialog.location = selectedFolder.toString();
                dialog.inspect();
            }
        }
    }

    Text {
        Layout.fillWidth: true
        text: I18n.t("review.tree.source")
        visible: dialog.choices.length > 0 || !!dialog.repo
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        font.weight: Theme.fwHeading
        color: Theme.textStrong
    }
    GridLayout {
        Layout.fillWidth: true
        columns: width >= Theme.px(430) ? 2 : 1
        columnSpacing: Theme.spSm
        rowSpacing: Theme.spXs
        GitChoiceBox {
            id: repositories
            objectName: "review-tree-source"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            visible: dialog.choices.length > 0
            enabled: !checkout.busy
            model: dialog.choices
            onActivated: index => dialog.selectRepo(dialog.choices[index].repoPath)
        }
        PillButton {
            objectName: "review-tree-choose"
            text: I18n.t(dialog.choices.length ? "review.tree.other" : "review.tree.repo")
            primary: !dialog.choices.length && !dialog.repo
            small: dialog.choices.length > 0
            enabled: !checkout.busy
            onClicked: {
                folderDialog.sourceFolder = true;
                folderDialog.open();
            }
        }
    }
    SelectableText {
        Layout.fillWidth: true
        visible: !!text
        text: repositories.currentIndex < 0 && dialog.repo ? dialog.plan.repo || dialog.repo : ""
        textFormat: TextEdit.PlainText
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        wrapMode: TextEdit.Wrap
    }
    ColumnLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        visible: !!dialog.plan.destination
        spacing: Theme.spXs
        Text {
            text: I18n.t(dialog.exists ? "review.tree.ready" : "review.tree.folder")
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.weight: Theme.fwHeading
            color: Theme.text
        }
        SelectableText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Accessible.name: I18n.t("review.tree.folder")
            objectName: "review-tree-path"
            text: dialog.plan.destination || ""
            textFormat: TextEdit.PlainText
            color: Theme.text
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsSm
            wrapMode: TextEdit.Wrap
        }
        PillButton {
            objectName: "review-tree-parent"
            visible: !dialog.exists
            small: true
            enabled: !checkout.busy
            text: I18n.t("review.tree.destination")
            onClicked: {
                folderDialog.sourceFolder = false;
                folderDialog.open();
            }
        }
    }
    Text {
        Layout.fillWidth: true
        objectName: "review-tree-status"
        text: checkout.busy ? I18n.t("review.tree.busy." + dialog.operation)
            : dialog.plan.error ? I18n.t(dialog.plan.error)
            : dialog.message || (dialog.plan.dirty ? I18n.t("review.tree.dirty")
            : dialog.plan.fetch ? I18n.t("review.tree.fetchedFrom").arg(dialog.plan.remote) : "")
        textFormat: Text.PlainText
        color: dialog.plan.error || dialog.plan.dirty ? Theme.warning : Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        visible: !!text
        wrapMode: Text.Wrap
    }
    PillButton {
        objectName: "review-tree-remove"
        visible: dialog.exists && !dialog.plan.dirty
        danger: true
        small: true
        text: I18n.t("review.tree.remove")
        onClicked: removeConfirmation.open()
    }
    SmallDialog {
        id: removeConfirmation
        objectName: "review-tree-confirm-remove"
        title: I18n.t("review.tree.removeQuestion")
        fact: dialog.plan.destination || ""
        onOpened: keepTree.forceActiveFocus(Qt.TabFocusReason)
        buttons: [
            PillButton {
                id: keepTree
                text: I18n.t("common.cancel")
                onClicked: removeConfirmation.close()
            },
            PillButton {
                objectName: "review-tree-confirmed"
                danger: true
                enabled: dialog.exists && !dialog.plan.dirty
                text: I18n.t("common.delete")
                onClicked: {
                    removeConfirmation.close();
                    dialog.run(true);
                }
            }
        ]
    }
    buttons: [
        PillButton {
            enabled: !checkout.busy || dialog.operation === "inspect"
            text: I18n.t(dialog.exists ? "common.close" : "common.cancel")
            onClicked: dialog.close()
        },
        PillButton {
            objectName: "review-tree-run"
            enabled: !checkout.busy && (dialog.ready || !!dialog.plan.error)
            visible: !!dialog.repo
            primary: true
            text: I18n.t(dialog.plan.error ? "git.work.retry" : dialog.exists ? "review.tree.reveal"
                : dialog.plan.fetch ? "review.tree.fetch" : "review.tree.create")
            onClicked: {
                if (dialog.plan.error) dialog.inspect();
                else if (dialog.exists) {
                    if (checkout.reveal()) dialog.close();
                    else dialog.message = I18n.t("review.tree.notOpened");
                } else dialog.run(false);
            }
        }
    ]
}
