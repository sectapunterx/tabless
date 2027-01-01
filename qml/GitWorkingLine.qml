pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp
import "ReviewAddress.js" as ReviewAddress

// Keep the current checkout reachable without leaving the task. Click to
// switch context, right click or use the menu key to copy its exact address.
Item {
    id: root
    objectName: "git-working-line"

    property string taskId: ""
    property string branch: ""
    property string repo: ""
    property string sha: ""
    property bool stale: false
    // The focused repo's PR ({ number, state, draft, url, checks }) or null.
    property var pr: null
    signal openTask()
    signal dismiss()

    property var viewer: null
    Component { id: reviewComponent; ReviewDialog {} }

    readonly property var paths: AppController.appSettings.git?.watchedRepos || []
    readonly property bool compact: width < Theme.px(580)
    readonly property var resumePoint: root.visible && !root.stale && !!root.taskId && root.taskId === WorkContext.branchTask
        && root.branch === AppController.focusedBranch && root.repo === AppController.focusedRepo
        && WorkContext.revision >= 0 && AppController.mrRevision >= 0 ? WorkContext.checkout() : null
    readonly property bool canResume: !!root.resumePoint && root.resumePoint.action !== "task"
    readonly property string staleTip: stale ? "\n" + I18n.t("git.line.stale") : ""

    // Use the shortest suffix which distinguishes this checkout from its siblings.
    function shortPath(path, watched) {
        const clean = value => String(value || "").replace(/\\/g, "/").replace(/\/+$/, "");
        const key = value => Qt.platform.os === "windows" ? clean(value).toLowerCase() : clean(value);
        const parts = clean(path).split("/");
        const others = (watched || []).map(key).filter(item => item && item !== key(path));
        for (let i = parts.length - 1; i >= 0; --i) {
            const suffix = parts.slice(i).join("/");
            if (suffix && !others.some(p => p === key(suffix) || p.endsWith("/" + key(suffix)))) return suffix;
        }
        return path;
    }

    readonly property bool _hasPr: !!(root.pr && String(root.pr.state || "").length > 0
                                       && Number(root.pr.number || 0) > 0)
    readonly property string _ci: root.pr ? String(root.pr.checks || "") : ""
    // "PR #482 · CI прошёл": an open PR is just its number; merged, closed
    // and draft say so. Words, not glyphs (DG-003).
    readonly property string prText: {
        const parts = [];
        if (root._hasPr) {
            const s = String(root.pr.state || "");
            const merge = root.pr.flavor === "gitlab" || /\/-\/merge_requests\/\d+/.test(root.pr.url || "");
            let t = (merge ? "MR !" : "PR #") + root.pr.number;
            if (s === "merged" || s === "closed") t += " " + I18n.t("topbar.pr." + s);
            if (root.pr.draft === true) t += " " + I18n.t("topbar.pr.draft");
            parts.push(t);
        }
        if (["passing", "failing", "pending", "running"].indexOf(root._ci) >= 0)
            parts.push("CI " + I18n.t(root._ci === "passing" ? "topbar.ci.passing"
                                      : root._ci === "failing" ? "topbar.ci.failing" : "topbar.ci.running"));
        return parts.join(" · ");
    }

    readonly property string sourceIdentity: JSON.stringify(
        [AppController.activeProfileId, root.repo, root.branch, root.sha, root.stale])
    onSourceIdentityChanged: if (branchMenu?.visible) branchMenu.close()
    onVisibleChanged: if (!visible && branchMenu?.visible) branchMenu.close()

    function copy(value, feedback) {
        if (!value) return;
        AppController.copyToClipboard(value);
        AppController.showToast(I18n.t(feedback));
    }

    AppMenu {
        id: branchMenu
        objectName: "git-line-menu"
        AppMenuItem {
            objectName: "git-line-copy-branch"
            text: I18n.t("taskdoc.copyBranch")
            visible: !!root.branch && root.branch !== "(detached HEAD)"
            enabled: visible && !root.stale
            onTriggered: root.copy(root.branch, "taskdoc.branchCopied")
        }
        AppMenuItem {
            objectName: "git-line-copy-commit"
            text: I18n.t("git.context.copyCommit")
            visible: !!root.sha
            enabled: visible && !root.stale
            onTriggered: root.copy(root.sha, "git.context.commitCopied")
        }
        AppMenuItem {
            objectName: "git-line-copy-path"
            text: I18n.t("git.context.path")
            enabled: !!root.repo
            onTriggered: root.copy(root.repo, "git.context.pathCopied")
        }
    }

    component ContextAction: ClickArea {
        id: action
        enabled: !!root.repo
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        label: I18n.t("git.context.title") + " · " + root.repo
        onActivated: AppController.showGitContext()
        onContextRequested: (x, y) => branchMenu.popup(action, x, y)
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Menu ||
                (event.key === Qt.Key_F10 && event.modifiers === Qt.ShiftModifier)) {
                event.accepted = true;
                if (!event.isAutoRepeat) branchMenu.popup(action, 0, height);
            }
        }
    }

    implicitHeight: Theme.px(32)
    implicitWidth: row.implicitWidth + row.anchors.leftMargin + row.anchors.rightMargin

    Rectangle {
        objectName: "git-working-line-rule"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 1
        color: Theme.border
    }

    RowLayout {
        id: row
        anchors.fill: parent
        anchors.leftMargin: Theme.spXs
        anchors.rightMargin: Theme.spXs
        spacing: root.compact ? Theme.spXs : Theme.spMd

        Text {
            textFormat: Text.PlainText
            objectName: "git-working-line-repo"
            Layout.maximumWidth: root.width * (root.compact ? 0.22 : 0.28)
            elide: Text.ElideMiddle
            text: root.repo ? (root.stale ? "⚠  " : "") + root.shortPath(root.repo, root.paths) + "  ▾" : I18n.t("topbar.git.workingOn")
            color: root.stale ? Theme.warning : repoCA.hovered ? Theme.accentStrong : Theme.textMuted
            ContextAction {
                id: repoCA
                objectName: "topbar-git-context"
                tip: root.repo + root.staleTip + "\n" + I18n.t("git.context.title")
            }
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
        }
        Text {
            objectName: "git-working-line-task"
            textFormat: Text.PlainText
            visible: !!root.taskId
            Layout.maximumWidth: root.width * 0.19
            elide: Text.ElideMiddle
            text: AppController.displayKey(root.taskId)
            color: taskCA.hovered ? Theme.accentStrong : Theme.text
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            font.family: Theme.fontUi
            font.pixelSize: root.compact ? Theme.fsXs : Theme.fsSm
            font.weight: Theme.fwTitle
            ClickArea {
                id: taskCA
                objectName: "topbar-git-open"
                label: I18n.t("topbar.git.open") + " " + parent.text
                tip: label + " · " + (AppController.taskById(root.taskId).title || root.taskId)
                onActivated: root.openTask()
            }
        }
        Icon {
            visible: !!root.branch && !root.compact
            size: Theme.fsSm
            name: "branch"
            color: Theme.textMuted
        }
        Text {
            objectName: "git-working-line-branch"
            visible: root.branch.length > 0
            Layout.fillWidth: true
            Layout.maximumWidth: implicitWidth
            Layout.minimumWidth: Math.min(implicitWidth, Math.max(0, root.width * 0.13))
            textFormat: Text.PlainText
            text: root.branch === "(detached HEAD)" ? "HEAD · " + root.sha.slice(0, 10) : root.branch
            ContextAction {
                id: branchCA
                objectName: "git-working-branch-action"
                label: I18n.t("git.context.title") + " · " + root.branch + root.staleTip
                tip: root.branch + (root.sha ? " · " + root.sha.slice(0, 12) : "") + root.staleTip
            }
            elide: Text.ElideMiddle
            color: branchCA.hovered ? Theme.accentStrong : Theme.textMuted
            font.underline: branchCA.hovered
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsXs
        }
        Text {
            objectName: "git-working-line-pr"
            Layout.maximumWidth: root.width * (root.compact ? 0.33 : 0.30)
            elide: Text.ElideRight
            visible: root.prText.length > 0
            textFormat: Text.PlainText
            text: root.prText
            color: root.stale ? Theme.textMuted : prCA.hovered ? Theme.accentStrong
                : root._ci === "failing" ? Theme.dangerInk : root._ci === "passing" ? Theme.success : Theme.text
            font.underline: prCA.hovered
            font.weight: Theme.fwTitle
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            font.family: Theme.fontUi
            font.features: Theme.tabularNums
            font.pixelSize: Theme.fsXs
            ClickArea {
                id: prCA
                objectName: "topbar-pr-badge"
                enabled: !!(root._hasPr && root.pr.url && !root.stale)
                label: parent.text
                tip: [root.prText, ReviewAddress.fullSource(root.pr), I18n.t("git.line.openReview")].filter(Boolean).join("\n")
                onActivated: ReviewAddress.open(AppController, { taskId: root.taskId, url: root.pr.url },
                                                root, reviewComponent, null, false)
            }
        }
        Text {
            objectName: "git-working-continue"
            visible: root.canResume
            Layout.maximumWidth: root.compact ? Theme.px(28) : root.width * 0.22
            Layout.minimumWidth: root.compact ? Theme.px(22) : 0
            horizontalAlignment: Text.AlignHCenter
            text: root.compact ? "→" : root.resumePoint ? root.resumePoint.text + " →" : ""
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Theme.accentStrong
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.underline: resumeAction.hovered || resumeAction.keyboardFocused
            ClickArea {
                id: resumeAction
                objectName: "git-working-resume"
                label: root.resumePoint ? root.resumePoint.text + " · " + root.resumePoint.title : ""
                tip: label
                onActivated: if (root.canResume) WorkContext.open(root.resumePoint)
            }
        }
        Item { Layout.fillWidth: true }
        // Keep the entire close target clickable.
        Item {
            Layout.preferredWidth: Theme.px(26)
            Layout.preferredHeight: Theme.px(26)
            Icon {
                anchors.centerIn: parent
                name: "close"
                size: Theme.px(12)
                color: dismissMA.hovered ? Theme.text : Theme.textDim
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            }
            ClickArea {
                id: dismissMA
                objectName: "topbar-git-dismiss"
                label: I18n.t("topbar.git.dismiss")
                onActivated: root.dismiss()
            }
        }
    }
}
