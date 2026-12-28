pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC
import QtQuick.Layouts
import TodoCpp

QQC.Dialog {
    id: dialog
    objectName: "git-context"
    parent: QQC.Overlay.overlay
    anchors.centerIn: parent
    width: Theme.popupWidth(640, parent)
    padding: Theme.inset
    focus: true
    modal: true
    QQC.Overlay.modal: ModalScrim {}
    PopupArrival { popup: dialog }
    background: ModalSurface {}
    header: DialogHeader { text: I18n.t("git.context.title") }

    property var request: ({})
    property var rows: []
    property int limit: 80
    readonly property int total: rows.length ? rows[0].total : 0
    readonly property var tree: (request.choices || [])[repo.currentIndex] || ({})
    readonly property bool reviewing: !!request.status
    readonly property bool detached: tree.branch === "(detached HEAD)"
    readonly property var task: rows[tasks.currentIndex] || ({})
    readonly property bool ready: !!tree.repoPath && !tree.error && !!tree.branch
    readonly property string hash: String(tree.headSha || "").slice(0, 12)
    function refresh(more: bool): void {
        updateRows.stop();
        const previous = more ? task.id : "";
        limit = more ? limit + 80 : 80;
        rows = AppController.gitTaskOptions(request.token || "", tree.repoPath || "", search.text, limit);
        const exact = rows.length ? rows[0].exactCount : 0;
        const current = rows.findIndex(row => row.current);
        const kept = previous ? rows.findIndex(row => row.id === previous) : -1;
        tasks.currentIndex = kept >= 0 ? kept : exact === 1 || rows.length === 1 ? 0
                           : search.text.trim().length ? -1 : current;
    }
    Timer {
        id: updateRows
        interval: 80
        onTriggered: dialog.refresh(false)
    }
    onAboutToHide: updateRows.stop()
    function apply(id, create) {
        const token = request.token;
        const path = tree.repoPath;
        close();
        AppController.chooseGitTask(token, path, id, create);
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { dialog.close(); }
        function onGitContextRequested(context) {
            dialog.request = context;
            search.clear();
            const initial = context.choices.findIndex(item => item.repoPath === context.repo);
            repo.currentIndex = Math.max(0, initial);
            dialog.refresh(false);
            dialog.open();
            if (dialog.reviewing && bind.enabled && bind.visible) bind.forceActiveFocus();
            else if (search.visible) search.forceActiveFocus();
            else if (repo.enabled) repo.forceActiveFocus();
            else cancelButton.forceActiveFocus();
        }
    }

    component Info: Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        maximumLineCount: 2
        elide: Text.ElideRight
        color: Theme.text
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }
    contentItem: ColumnLayout {
        spacing: Theme.spMd
        QQC.ComboBox {
            id: repo
            objectName: "git-context-repo"
            Layout.fillWidth: true
            enabled: !dialog.reviewing && count > 1
            model: dialog.request.choices || []
            textRole: "repoPath"
            Accessible.name: I18n.t("git.work.select")
            onActivated: {
                search.clear();
                dialog.refresh(false);
            }
        }
        RowLayout {
            Info {
                text: [dialog.tree.remote ? "SSH" : "", dialog.tree.branch, dialog.hash,
                       dialog.tree.upstream ? "↑" + dialog.tree.ahead + "  ↓" + dialog.tree.behind + "  " + dialog.tree.upstream : ""]
                      .filter(Boolean).join("  ·  ")
                font.family: Theme.fontMono
            }
            PillButton {
                text: I18n.t("git.context.path")
                enabled: !!dialog.tree.repoPath
                onClicked: {
                    AppController.copyToClipboard(dialog.tree.repoPath);
                    AppController.showToast(I18n.t("settings.theme.copied"));
                }
            }
        }
        Info {
            visible: !!dialog.tree.error
            color: Theme.warning
            text: I18n.t("git.work.error") + (dialog.tree.checkedAt
                ? "  ·  " + Qt.formatDateTime(dialog.tree.checkedAt, "yyyy-MM-dd hh:mm") : "")
        }
        Info {
            visible: !!dialog.request.timer?.id
            color: Theme.textMuted
            text: I18n.t("git.context.timer").arg([dialog.request.timer?.profile, dialog.request.timer?.key,
                   dialog.request.timer?.title].filter(Boolean).join("  ·  "))
        }
        QQC.TextField {
            id: search
            objectName: "git-context-search"
            Layout.fillWidth: true
            visible: !dialog.reviewing && dialog.ready && (dialog.detached || dialog.request.link === true)
            selectByMouse: true
            placeholderText: I18n.t("git.context.search")
            QQC.ContextMenu.menu: TextEditMenu { editor: search }
            onTextEdited: {
                dialog.rows = [];
                updateRows.restart();
            }
            function showMatches() {
                if (updateRows.running) dialog.refresh(false);
                if (!tasks.enabled) return;
                tasks.forceActiveFocus();
                if (tasks.count > 1) tasks.popup.open();
            }
            onAccepted: showMatches()
            Keys.onDownPressed: showMatches()
        }
        QQC.ComboBox {
            id: tasks
            objectName: "git-context-task"
            Layout.fillWidth: true
            model: dialog.rows
            textRole: "label"
            enabled: !dialog.reviewing && count > 0
            visible: dialog.ready && (dialog.detached || dialog.request.link === true)
            displayText: currentIndex < 0 ? I18n.t(count ? "git.context.pick" : "git.context.none") : currentText
            Accessible.name: I18n.t("git.context.pick")
        }
        PillButton {
            objectName: "git-context-more"
            visible: search.visible && dialog.total > dialog.rows.length
            text: I18n.t("git.context.more").arg(dialog.rows.length).arg(dialog.total)
            onClicked: {
                dialog.refresh(true);
                tasks.forceActiveFocus();
                if (tasks.count > 1) tasks.popup.open();
            }
        }
        Info {
            visible: !!dialog.task.id && (dialog.detached || dialog.request.link === true)
            text: [dialog.task.key, dialog.task.project, dialog.task.domain, dialog.task.title].filter(Boolean).join("  ·  ")
        }
        Info {
            visible: (dialog.detached || dialog.request.link === true) && !!dialog.task.branch && dialog.task.branch !== dialog.tree.branch
            color: Theme.warning
            text: I18n.t("git.work.previous").arg(dialog.task.branch || "")
        }
    }
    footer: DialogFooter {
        PillButton { id: cancelButton; text: I18n.t("common.cancel"); onClicked: dialog.close() }
        PillButton {
            visible: !dialog.reviewing && dialog.tree.repoPath !== AppController.focusedRepo
            text: I18n.t("git.context.switch")
            enabled: dialog.ready
            onClicked: dialog.apply("", false)
        }
        PillButton {
            id: bind
            objectName: "git-context-apply"
            text: I18n.t(dialog.reviewing ? "git.context.review" : dialog.detached ? "git.context.create" : "git.context.link")
            primary: true
            visible: dialog.detached || dialog.request.link === true
            enabled: dialog.ready && !!dialog.task.id && (dialog.detached || dialog.request.link === true)
            onClicked: dialog.apply(dialog.task.id, dialog.detached)
        }
    }
}
