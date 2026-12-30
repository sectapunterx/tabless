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
    title: I18n.t(dialog.scan ? "branchTodos.scan" : "git.work.branch")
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
        Layout.minimumWidth: 0
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Theme.text
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsMd
    }
    component Caption: Info {
        font.weight: Theme.fwTitle
        font.pixelSize: Theme.fsSm
        color: Theme.textStrong
    }
    contentItem: DialogScrollBody {
        id: body
        Info {
            text: [dialog.request.key, dialog.request.title].filter(Boolean).join(" · ")
            visible: !!text
            color: Theme.textStrong
            font.weight: Theme.fwTitle
            font.pixelSize: Theme.fsMd
            maximumLineCount: 2
            elide: Text.ElideRight
        }
        Info {
            visible: !!dialog.request.previous
            color: Theme.textMuted
            text: I18n.t("git.work.previous").arg(dialog.request.previous || "")
            font.pixelSize: Theme.fsSm
        }
        Caption {
            Layout.topMargin: dialog.compact ? Theme.spXs : Theme.spMd
            text: I18n.t("git.context.repoLabel")
        }
        GitChoiceBox {
            id: repoPicker
            Layout.minimumWidth: 0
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
            font.pixelSize: Theme.fsSm
            font.family: dialog.pending || !dialog.tree.sha ? Theme.fontUi : Theme.fontMono
        }
        PillButton {
            objectName: "git-work-retry"
            visible: !!dialog.path && !dialog.pending && !dialog.tree.sha
            small: true
            text: I18n.t("git.work.retry")
            onClicked: dialog.inspect(repoPicker.currentIndex)
        }
        Caption {
            id: nameCaption
            Layout.topMargin: dialog.compact ? Theme.spXs : Theme.spMd
            text: I18n.t(dialog.scan ? "git.work.compare" : "git.work.name")
        }
        DesktopField {
            id: nameField
            objectName: "git-work-name"
            Layout.fillWidth: true
            font.family: Theme.fontMono
            Layout.minimumWidth: 0
            implicitHeight: Math.max(Theme.px(36), contentHeight + 2 * Theme.spSm)
            font.pixelSize: Theme.fsMd
            color: Theme.text
            leftPadding: Theme.spMd
            rightPadding: Theme.spMd
            placeholderText: dialog.scan ? I18n.t("git.work.basePlaceholder") : dialog.request.name || "fix/PAY-211"
            placeholderTextColor: Theme.textMuted
            Accessible.name: nameCaption.text
            Accessible.description: dialog.nameError
            enabled: !!dialog.path
            background: FieldFrame {
                border.color: focused ? Theme.focusRing : dialog.nameError ? Theme.warning : Theme.fieldBorder
            }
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
            font.pixelSize: Theme.fsSm
        }
        Item {
            id: keepRow
            readonly property int markSize: Theme.px(19)
            visible: !dialog.scan && dialog.dirty
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            // The label wraps independently of the CheckBox's implicit size
            // and of the scroll bar toggling at the available height.
            implicitHeight: Math.max(markSize, keepLabel.implicitHeight) + 2 * Theme.spMd
            QQC.CheckBox {
                id: keepChanges
                objectName: "git-work-keep"
                anchors.fill: parent
                text: I18n.t("git.work.keep").arg(dialog.tree.dirty || 0)
                contentItem: Item {}
                background: Rectangle {
                    radius: Theme.radiusMd
                    color: keepChanges.checked ? Theme.workFill : Theme.withAlpha(Theme.warning, 0.09)
                    border.color: keepChanges.visualFocus ? Theme.focusRing
                        : keepChanges.checked ? Theme.workEdge : Theme.withAlpha(Theme.warning, 0.4)
                    border.width: keepChanges.visualFocus ? 2 : 1
                }
                indicator: Rectangle {
                    x: Theme.spMd
                    anchors.verticalCenter: parent.verticalCenter
                    implicitWidth: keepRow.markSize
                    implicitHeight: keepRow.markSize
                    radius: Theme.radiusSm
                    border.color: keepChanges.checked ? Theme.accent : Theme.textMuted
                    color: keepChanges.checked ? Theme.accent : "transparent"
                    Icon {
                        anchors.centerIn: parent
                        visible: keepChanges.checked
                        name: "check"
                        size: Theme.fsSm
                        color: Theme.textOnAccent
                    }
                }
            }
            Text {
                id: keepLabel
                x: Theme.spMd + keepRow.markSize + Theme.spSm
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(1, dialog.availableWidth - x - 2 * Theme.spMd)
                text: keepChanges.text
                color: Theme.text
                textFormat: Text.PlainText
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                wrapMode: Text.Wrap
                Accessible.ignored: true
            }
        }
        Info {
            visible: dialog.scan && !!dialog.path
            text: I18n.t("branchTodos.base")
            color: Theme.textMuted
            font.pixelSize: Theme.fsSm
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
            text: I18n.t(dialog.scan ? "git.work.find" : "git.work.create")
            enabled: dialog.ready
            onClicked: dialog.acceptWork()
        }
    }
}
