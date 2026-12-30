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
    readonly property bool compact: !!parent && (parent.width < Theme.px(860) || parent.height < Theme.px(620))
    width: Theme.popupWidth(Theme.px(compact ? 650 : 764), parent)
    height: Theme.popupHeight(implicitHeight, parent)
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
    readonly property bool ready: !stale && !!tree.repoPath && !tree.error && !!tree.branch
        && request.owner === AppController.activeProfileId && !!request.token
    readonly property string hash: String(tree.headSha || "").slice(0, 12)
    // Navigation state belongs to this worktree and branch. Always obtain
    // fresh controller snapshots before restoring a highlighted task.
    property string navigationKey: ""
    property var history: ({})
    property bool stale: false
    function remember() {
        if (!navigationKey || reviewing) return;
        history[navigationKey] = { query: search.text, task: task.id ? task : null };
    }
    function changeTree() {
        remember();
        navigationKey = tree.repoPath && !reviewing
            ? JSON.stringify([request.owner, tree.repoPath, tree.branch, request.taskId || ""]) : "";
        const saved = navigationKey ? history[navigationKey] : null;
        search.text = saved ? saved.query : "";
        body.contentY = 0;
        refresh(false, saved ? saved.task : null);
    }
    function refresh(more, preferred) {
        updateRows.stop();
        const previous = more ? (task.id ? task : null) : preferred;
        limit = more ? limit + 80 : 80;
        rows = AppController.gitTaskOptions(request.token || "", tree.repoPath || "", search.text, limit);
        const exact = rows.length ? rows[0].exactCount : 0;
        const current = rows.findIndex(row => row.current);
        const kept = previous ? rows.findIndex(row => row.id === previous.id && row.key === previous.key
            && row.domain === previous.domain && row.project === previous.project && row.title === previous.title) : -1;
        tasks.currentIndex = kept >= 0 ? kept : previous ? -1
            : exact === 1 || (rows.length === 1 && dialog.total === 1) ? 0
            : search.text.trim().length ? -1 : current;
    }
    Timer {
        id: updateRows
        interval: 80
        onTriggered: dialog.refresh(false)
    }
    onAboutToHide: {
        updateRows.stop();
        dialog.remember();
    }
    function apply(id, create) {
        if (!dialog.ready || updateRows.running || (id && id !== dialog.task.id)) return;
        if (AppController.chooseGitTask(request.token, tree.repoPath, id, create)) dialog.close();
        else dialog.stale = true;
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { dialog.close(); }
        function onGitContextRequested(context) {
            if (context.owner !== AppController.activeProfileId) return;
            dialog.remember();
            dialog.navigationKey = ""
            dialog.stale = false;
            dialog.request = context;
            const initial = context.choices.findIndex(item => item.repoPath === context.repo);
            repo.currentIndex = initial < 0 && !context.repo && repo.count === 1 ? 0 : initial;
            dialog.changeTree();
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
    component Caption: Info {
        font.weight: Theme.fwTitle
        color: Theme.textStrong
    }
    component CopyAction: Item {
        id: copy
        required property string value
        required property string label
        required property string feedback
        implicitWidth: Theme.px(30)
        implicitHeight: implicitWidth
        visible: !!value
        Rectangle {
            anchors.fill: parent
            radius: Theme.radiusSm
            color: click.hovered ? Theme.rowHighlight : "transparent"
            Icon {
                anchors.centerIn: parent
                name: "copy"
                size: Theme.fsMd
                color: click.hovered ? Theme.text : Theme.textMuted
            }
        }
        ClickArea {
            id: click
            label: copy.label + " · " + copy.value
            tip: label
            onActivated: {
                AppController.copyToClipboard(copy.value);
                AppController.showToast(copy.feedback);
            }
        }
    }

    contentItem: DialogScrollBody {
        id: body
        Keys.onShortcutOverride: event => {
            if (search.visible && event.matches(StandardKey.Find)) event.accepted = true;
        }
        Keys.onPressed: event => {
            if (search.visible && event.matches(StandardKey.Find)) {
                event.accepted = true;
                search.forceActiveFocus(Qt.ShortcutFocusReason);
                search.selectAll();
            }
        }
        Caption { text: I18n.t("git.context.repoLabel") }
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spSm
            GitChoiceBox {
                id: repo
                objectName: "git-context-repo"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                enabled: !dialog.reviewing && count > 1 && !dialog.stale
                model: dialog.request.choices || []
                onActivated: dialog.changeTree()
            }
            CopyAction {
                objectName: "git-context-copy-path"
                value: dialog.tree.repoPath || ""
                label: I18n.t("git.context.path")
                feedback: I18n.t("git.context.pathCopied")
            }
        }
        RowLayout {
            visible: !!dialog.tree.repoPath && !!dialog.tree.branch
            Layout.fillWidth: true
            spacing: Theme.spSm
            Icon {
                name: "branch"
                size: Theme.fsMd
                color: Theme.textMuted
            }
            Info {
                Layout.minimumWidth: 0
                text: [dialog.tree.remote ? "SSH" : "", dialog.detached ? "HEAD" : dialog.tree.branch, dialog.hash]
                    .filter(Boolean).join("  ·  ")
                font.family: Theme.fontMono
                elide: Text.ElideRight
                maximumLineCount: 3
            }
            CopyAction {
                objectName: "git-context-copy-branch"
                value: dialog.detached ? dialog.tree.headSha || "" : dialog.tree.branch || ""
                label: I18n.t(dialog.detached ? "git.context.copyCommit" : "taskdoc.copyBranch")
                feedback: I18n.t(dialog.detached ? "git.context.commitCopied" : "taskdoc.branchCopied")
            }
        }
        Info {
            visible: !!dialog.tree.upstream && !dialog.tree.error
            text: ["↑" + (dialog.tree.ahead || 0), "↓" + (dialog.tree.behind || 0), dialog.tree.upstream]
                .filter(Boolean).join("  ")
            font.family: Theme.fontMono
            color: Theme.textMuted
        }
        Info {
            visible: dialog.stale
            color: Theme.warning
            text: I18n.t("git.work.stale")
        }
        Info {
            visible: !dialog.stale && !dialog.tree.repoPath
            color: Theme.textMuted
            text: I18n.t("git.context.chooseTree")
        }
        Info {
            visible: dialog.ready && dialog.request.link === false && !dialog.detached
            color: Theme.textMuted
            text: I18n.t("git.context.linkingOff")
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
        Caption {
            visible: tasks.visible
            Layout.topMargin: dialog.compact ? Theme.spXs : Theme.spMd
            text: I18n.t("git.context.taskLabel")
        }
        DesktopField {
            id: search
            objectName: "git-context-search"
            Layout.fillWidth: true
            visible: !dialog.reviewing && dialog.ready && (dialog.detached || dialog.request.link === true)
            Layout.minimumWidth: 0
            implicitHeight: Math.max(Theme.px(36), contentHeight + 2 * Theme.spSm)
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            color: Theme.text
            placeholderTextColor: Theme.textMuted
            leftPadding: searchIcon.width + Theme.spMd * 2
            rightPadding: clearSearch.visible ? clearSearch.width + Theme.spMd : Theme.spMd
            placeholderText: I18n.t("git.context.find")
            Accessible.name: I18n.t("git.context.search")
            background: FieldFrame {}
            Icon {
                id: searchIcon
                anchors.left: parent.left
                anchors.leftMargin: Theme.spMd
                anchors.verticalCenter: parent.verticalCenter
                name: "search"
                size: Theme.fsMd
                color: Theme.textMuted
            }
            IconButton {
                id: clearSearch
                objectName: "git-task-clear"
                visible: !!search.text
                anchors.right: parent.right
                anchors.rightMargin: Theme.spSm
                anchors.verticalCenter: parent.verticalCenter
                glyph: "×"
                label: I18n.t("docs.a11y.clearSearch")
                onActivated: search.resetQuery()
            }
            function resetQuery() {
                search.clear();
                dialog.refresh(false);
                search.forceActiveFocus();
            }
            Keys.onEscapePressed: event => {
                event.accepted = !search.inputMethodComposing && !!search.text;
                if (event.accepted) search.resetQuery();
            }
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
            Keys.onDownPressed: if (!inputMethodComposing) showMatches()
        }
        GitChoiceBox {
            id: tasks
            objectName: "git-context-task"
            Layout.fillWidth: true
            model: dialog.rows
            Layout.minimumWidth: 0
            enabled: !dialog.reviewing && count > 0
            visible: dialog.ready && (dialog.detached || dialog.request.link === true)
            taskMode: true
            emptyText: I18n.t(count || updateRows.running ? "git.context.pick" : "git.context.none")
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
            visible: tasks.visible && tasks.count > 1 && tasks.currentIndex < 0 && !dialog.reviewing
            text: I18n.t("git.context.matches")
            color: Theme.textMuted
        }
        Info {
            visible: (dialog.detached || dialog.request.link === true) && !!dialog.task.branch && dialog.task.branch !== dialog.tree.branch
            color: Theme.warning
            text: I18n.t("git.work.previous").arg(dialog.task.branch || "")
        }
    }
    footer: DialogFooter {
        topGap: dialog.compact ? Theme.spXs : Theme.spMd
        PillButton {
            visible: dialog.stale && !dialog.reviewing
            text: I18n.t("git.context.refresh")
            onClicked: AppController.showGitContext()
        }
        PillButton { id: cancelButton; text: I18n.t("common.cancel"); onClicked: dialog.close() }
        PillButton {
            visible: !dialog.reviewing && !!dialog.tree.repoPath && dialog.tree.repoPath !== AppController.focusedRepo && !dialog.stale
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
            enabled: dialog.ready && !!dialog.task.id && !updateRows.running && !search.inputMethodComposing
                    && (!dialog.reviewing || dialog.task.id === dialog.request.taskId)
            onClicked: dialog.apply(dialog.task.id, dialog.detached)
        }
    }
}
