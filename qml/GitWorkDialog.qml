pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC
import QtQuick.Layouts
import TodoCpp

QQC.Dialog {
    id: dialog
    objectName: "git-work-dialog"
    property var request: ({})
    property var tree: ({})
    property string path: ""
    property bool pending: false
    readonly property bool scan: request.name === ""
    readonly property bool dirty: Number(tree.dirty || 0) > 0
    readonly property bool ready: !pending && !!tree.sha && !!nameField.text.trim() && (scan || !dirty || keepChanges.checked)
    parent: QQC.Overlay.overlay
    anchors.centerIn: parent
    width: Theme.popupWidth(610, parent)
    padding: Theme.inset
    focus: true
    modal: true
    title: I18n.t(dialog.scan ? "branchTodos.scan" : "git.work.create")
    QQC.Overlay.modal: ModalScrim {}
    PopupArrival { popup: dialog }
    GitContextDialog {}
    background: ModalSurface {}
    header: DialogHeader { text: dialog.title }

    function inspect(index) {
        tree = {};
        keepChanges.checked = false;
        untracked.checked = false;
        const row = (request.choices || [])[index];
        path = row ? row.repoPath : "";
        if (dialog.scan) nameField.text = row?.pr?.baseRef || "main";
        pending = !!path;
        if (path) AppController.inspectGitWorktree(request.token, path);
    }
    function acceptWork() {
        if (!dialog.ready) return;
        dialog.pending = true;
        AppController.confirmGitWork(request.token, path, nameField.text.trim(), dialog.scan ? untracked.checked : keepChanges.checked);
        close();
    }
    onClosed: AppController.cancelGitWork(dialog.request.token || "")
    Connections {
        target: AppController
        function onActiveProfileChanged() { dialog.close(); }
        function onGitWorkRequested(context) {
            dialog.request = context;
            nameField.text = context.name;
            const initial = context.choices.findIndex(item => item.repoPath === context.suggested);
            repoPicker.currentIndex = initial;
            dialog.open();
            dialog.inspect(initial);
            if (initial < 0) repoPicker.forceActiveFocus();
            else nameField.forceActiveFocus();
        }
        function onGitTreeReviewed(token, repo, snapshot) {
            if (token !== dialog.request.token || repo !== dialog.path) return;
            dialog.pending = false;
            dialog.tree = snapshot;
        }
    }

    component Info: Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        wrapMode: Text.WrapAnywhere
        color: Theme.text
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsMd
    }
    contentItem: ColumnLayout {
        spacing: Theme.spMd
        Info {
            text: (dialog.request.key || "") + "  ·  " + (dialog.request.title || "")
            maximumLineCount: 2
            elide: Text.ElideRight
        }
        Info {
            visible: !!dialog.request.previous
            color: Theme.textMuted
            text: I18n.t("git.work.previous").arg(dialog.request.previous || "")
        }
        QQC.ComboBox {
            id: repoPicker
            objectName: "git-work-repo"
            Layout.fillWidth: true
            model: dialog.request.choices || []
            textRole: "repoPath"
            displayText: currentIndex < 0 ? I18n.t("git.work.select") : currentText
            onActivated: (index) => dialog.inspect(index)
        }
        Info {
            visible: !!dialog.path
            font.family: Theme.fontMono
            text: (dialog.tree.remote ? "SSH  " : "") + dialog.path
        }
        Info {
            visible: !!dialog.path
            text: dialog.pending ? I18n.t("git.work.reading")
                : !dialog.tree.sha ? I18n.t("git.work.error")
                : I18n.t("git.work.base").arg(dialog.tree.branch).arg(dialog.tree.sha.slice(0, 12))
            color: dialog.pending || dialog.tree.sha ? Theme.textMuted : Theme.warning
        }
        QQC.CheckBox {
            id: keepChanges
            objectName: "git-work-keep"
            visible: !dialog.scan && dialog.dirty
            Layout.fillWidth: true
            text: I18n.t("git.work.keep").arg(dialog.tree.dirty || 0)
        }
        Info {
            visible: dialog.scan
            text: I18n.t("branchTodos.base")
        }
        QQC.TextField {
            id: nameField
            objectName: "git-work-name"
            Layout.fillWidth: true
            font.family: Theme.fontMono
            selectByMouse: true
            QQC.ContextMenu.menu: TextEditMenu { editor: nameField }
            onAccepted: if (!dialog.dirty && !dialog.tree.remote) dialog.acceptWork()
        }
        Info {
            visible: !dialog.scan
            text: I18n.t(dialog.tree.remote ? "git.work.remote" : "git.work.local")
            color: dialog.tree.remote ? Theme.warning : Theme.textMuted
        }
        QQC.CheckBox {
            id: untracked
            visible: dialog.scan && !dialog.tree.remote
            Layout.fillWidth: true
            text: I18n.t("branchTodos.untracked")
        }
        Info {
            visible: dialog.scan
            color: Theme.textMuted
            text: I18n.t(dialog.tree.remote ? "branchTodos.remote" : "branchTodos.tracked")
        }
    }
    footer: DialogFooter {
        PillButton { text: I18n.t("common.cancel"); onClicked: dialog.close() }
        PillButton {
            objectName: "git-work-submit"
            primary: true
            text: I18n.t(dialog.scan ? "branchTodos.scan" : "git.work.create")
            enabled: dialog.ready
            onClicked: dialog.acceptWork()
        }
    }
}
