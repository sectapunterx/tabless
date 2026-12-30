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
    readonly property bool remote: !!tree.remote || !!repoPicker.entry?.remote || AppController.isRemoteRepo(path)
    readonly property string nameError: {
        const n = nameField.text;
        if (!n || dialog.scan) return "";
        if (n === tree.branch) return I18n.t("git.work.sameName");
        if (n === "HEAD" || n.startsWith("-") || n.endsWith(".") || n.includes("..") || n.includes("@{")
            || /[\u0000-\u0020\u007f~^:?*\\\[]/.test(n)
            || n.split("/").some(part => !part || part.startsWith(".") || part.endsWith(".lock")))
            return I18n.t("git.work.badName");
        return "";
    }
    readonly property bool ready: !pending && !!request.token && request.owner === AppController.activeProfileId
        && !!path && path === repoPicker.entry?.repoPath && !!tree.sha && !!nameField.text.trim()
        && !nameError && (scan || !dirty || keepChanges.checked)
    parent: QQC.Overlay.overlay
    anchors.centerIn: parent
    readonly property bool compact: !!parent && (parent.width < Theme.px(860) || parent.height < Theme.px(620))
    width: Theme.popupWidth(Theme.px(compact ? 640 : 740), parent)
    height: Theme.popupHeight(implicitHeight, parent)
    padding: Theme.inset
    focus: true
    modal: true
    title: I18n.t(dialog.scan ? "branchTodos.scan" : "git.work.create")
    QQC.Overlay.modal: ModalScrim {}
    PopupArrival { popup: dialog }
    GitContextDialog {}
    background: ModalSurface {}
    header: DialogHeader { text: dialog.title }

    // Keep only typed names in this session. A dirty-worktree or
    // untracked-files consent is never restored, even on a retry.
    property var drafts: ({})
    property var locations: ({})
    property string draftKey: ""
    property string defaultName: ""
    property bool restored: false
    property bool submitted: false
    function taskAddress() {
        return JSON.stringify([request.owner, request.taskId, request.binding || request.url || "",
            request.previous || "", scan]);
    }
    function remember() {
        if (!dialog.draftKey) return;
        dialog.locations[dialog.taskAddress()] = dialog.path;
        if (nameField.text !== dialog.defaultName)
            drafts[draftKey] = { text: nameField.text, cursor: nameField.cursorPosition };
        else delete drafts[draftKey];
    }
    function inspect(index) {
        dialog.remember();
        tree = {};
        keepChanges.checked = false;
        untracked.checked = false;
        const row = (request.choices || [])[index];
        path = row ? row.repoPath : "";
        draftKey = path ? JSON.stringify([taskAddress(), path]) : "";
        defaultName = dialog.scan ? row?.pr?.baseRef || "" : request.name || "";
        const saved = drafts[draftKey];
        restored = !!saved && saved.text !== defaultName;
        nameField.text = saved ? saved.text : defaultName;
        nameField.cursorPosition = Math.min(nameField.length, saved ? saved.cursor : nameField.length);
        pending = !!path;
        if (path) AppController.inspectGitWorktree(request.token, path);
    }
    function acceptWork() {
        if (!dialog.ready || nameField.inputMethodComposing) return;
        dialog.pending = true;
        dialog.submitted = true;
        AppController.confirmGitWork(request.token, path, nameField.text.trim(),
            dialog.scan ? !dialog.remote && untracked.checked : keepChanges.checked);
        dialog.close();
    }
    onAboutToHide: {
        dialog.remember();
        if (!dialog.submitted && dialog.request.token) AppController.cancelGitWork(dialog.request.token);
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { dialog.close(); }
        function onGitWorkRequested(context) {
            if (context.owner !== AppController.activeProfileId) return;
            dialog.remember();
            dialog.draftKey = "";
            dialog.submitted = false;
            dialog.request = context;
            const saved = dialog.locations[dialog.taskAddress()];
            const selected = context.suggested || saved || "";
            const initial = context.choices.findIndex(item => item.repoPath === selected);
            repoPicker.currentIndex = initial;
            dialog.open();
            dialog.inspect(initial);
            if (initial < 0) repoPicker.forceActiveFocus();
            else nameField.forceActiveFocus();
        }
        function onGitTreeReviewed(token, repo, snapshot) {
            if (!dialog.visible || token !== dialog.request.token || repo !== dialog.path
                    || dialog.request.owner !== AppController.activeProfileId) return;
            dialog.pending = false;
            dialog.tree = snapshot;
        }
    }

    component Info: Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Theme.text
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsMd
    }
    contentItem: DialogScrollBody {
        id: body
        Info {
            text: [dialog.request.key, dialog.request.title].filter(Boolean).join(" · ")
            maximumLineCount: 2
            elide: Text.ElideRight
        }
        Info {
            visible: !!dialog.request.previous
            color: Theme.textMuted
            text: I18n.t("git.work.previous").arg(dialog.request.previous || "")
        }
        GitChoiceBox {
            id: repoPicker
            objectName: "git-work-repo"
            Layout.fillWidth: true
            model: dialog.request.choices || []
            onActivated: (index) => dialog.inspect(index)
        }
        Info {
            visible: !!dialog.path
            text: dialog.pending ? I18n.t("git.work.reading")
                : !dialog.tree.sha ? I18n.t("git.work.error")
                : [dialog.remote ? "SSH" : "", I18n.t("git.work.base").arg(dialog.tree.branch || "HEAD").arg(dialog.tree.sha.slice(0, 12))].filter(Boolean).join(" · ")
            color: dialog.pending || dialog.tree.sha ? Theme.textMuted : Theme.warning
        }
        PillButton {
            objectName: "git-work-retry"
            visible: !!dialog.path && !dialog.pending && !dialog.tree.sha
            small: true
            text: I18n.t("git.work.retry")
            onClicked: dialog.inspect(repoPicker.currentIndex)
        }
        QQC.CheckBox {
            id: keepChanges
            objectName: "git-work-keep"
            visible: !dialog.scan && dialog.dirty
            Layout.fillWidth: true
            text: I18n.t("git.work.keep").arg(dialog.tree.dirty || 0)
            contentItem: Text {
                text: keepChanges.text
                leftPadding: (keepChanges.indicator ? keepChanges.indicator.width : Theme.px(18)) + Theme.spSm
                color: Theme.text
                textFormat: Text.PlainText
                font.pixelSize: Theme.fsMd
                verticalAlignment: Text.AlignVCenter
                wrapMode: Text.Wrap
            }
        }
        Info {
            visible: dialog.scan && !!dialog.path
            text: I18n.t("branchTodos.base")
        }
        QQC.TextField {
            id: nameField
            objectName: "git-work-name"
            Layout.fillWidth: true
            font.family: Theme.fontMono
            selectByMouse: true
            QQC.ContextMenu.menu: TextEditMenu { editor: nameField }
            placeholderText: I18n.t(dialog.scan ? "git.work.basePlaceholder" : "git.work.branch")
            Accessible.name: placeholderText
            enabled: !!dialog.path
            background: FieldFrame {}
            onTextEdited: {
                dialog.restored = false;
                keepChanges.checked = false;
                untracked.checked = false;
            }
            onAccepted: {
                if (inputMethodComposing || dialog.pending) return;
                if (!dialog.scan && dialog.dirty && !keepChanges.checked) keepChanges.forceActiveFocus(Qt.TabFocusReason);
                else if (dialog.remote || dialog.dirty) submit.forceActiveFocus(Qt.TabFocusReason);
                else dialog.acceptWork();
            }
        }
        Info {
            objectName: "git-work-name-error"
            visible: !!dialog.path && !!text
            text: dialog.nameError
            color: Theme.warning
        }
        RowLayout {
            visible: dialog.restored
            Layout.fillWidth: true
            Info {
                text: I18n.t("git.work.saved")
                color: Theme.textMuted
            }
            PillButton {
                objectName: "git-work-reset"
                text: I18n.t("git.work.restore")
                small: true
                onClicked: {
                    dialog.restored = false;
                    nameField.text = dialog.defaultName;
                    keepChanges.checked = false;
                    untracked.checked = false;
                    nameField.forceActiveFocus();
                }
            }
        }
        Info {
            visible: !dialog.scan && !!dialog.tree.sha && !dialog.pending
            text: I18n.t(dialog.remote ? "git.work.remote" : "git.work.local")
            color: dialog.remote ? Theme.warning : Theme.textMuted
        }
        QQC.CheckBox {
            id: untracked
            objectName: "git-work-untracked"
            visible: dialog.scan && !dialog.remote && !!dialog.tree.sha && !dialog.pending
            Layout.fillWidth: true
            text: I18n.t("branchTodos.untracked")
        }
        Info {
            visible: dialog.scan && !!dialog.tree.sha && !dialog.pending
            color: Theme.textMuted
            text: I18n.t(dialog.remote ? "branchTodos.remote" : untracked.checked ? "branchTodos.all" : "branchTodos.tracked")
        }
    }
    footer: DialogFooter {
        topGap: dialog.compact ? Theme.spXs : Theme.spMd
        PillButton { text: I18n.t("common.cancel"); onClicked: dialog.close() }
        PillButton {
            id: submit
            objectName: "git-work-submit"
            primary: true
            text: I18n.t(dialog.scan ? "branchTodos.scan" : "git.work.create")
            enabled: dialog.ready
            onClicked: dialog.acceptWork()
        }
    }
}
