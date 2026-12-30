pragma ComponentBehavior: Bound
import "IssueType.js" as IssueKind
import QtQuick
import QtQuick.Layouts
import TodoCpp
import "TaskFormDraft.js" as Form

// Links drawn by hand (APP-240), in the document's side column: related
// cards (both ways, any tracker), what this waits on and what waits on it,
// and the card it is part of. Each with its status, opening in Tabless or in
// the browser in one click. Added by key, URL or id; nothing links itself,
// and nothing here goes to a tracker.
ColumnLayout {
    id: root
    objectName: "task-doc-links"

    property string taskId: ""
    property int rev: 0
    signal openTask(string id)
    signal revealRequested(Item field)
    signal returnToDocument()

    readonly property var links: root.rev >= 0 && root.taskId.length > 0 ? AppController.taskRelations(root.taskId) : []
    // The issues the tracker puts around this one (dogfood 2026-10-30 #12),
    // read only and above the hand-drawn ones: part of, sub-tasks, an
    // epic's issues, the tracker's own links by kind. Never removed here.
    property var ticket: ({})
    readonly property bool jira: root.ticket.provider === "jira" && !!root.ticket.key
    readonly property bool epic: (root.ticket.details || {}).isEpic === true || IssueKind.kind(root.ticket.issueType) === "epic"
    readonly property bool allowChild: root.jira && !(root.ticket.details || {}).isSubtask && IssueKind.kind(root.ticket.issueType) !== "subtask"

    property string trackerName: ""
    readonly property var tracker: root.rev >= 0 && root.taskId.length > 0 ? AppController.trackerRelations(root.taskId) : ({})
    readonly property int _trackerCount: root.tracker.count || 0
    // "related" | "blocks" | "blockedBy": what the field below adds.
    property string _adding: ""
    property var _form: null
    // An epic's issues past the first eight, shown on "ещё N".
    property bool _allEpic: false
    onTaskIdChanged: {
        if (relatedIssue.visible) relatedIssue.close();
        root._allEpic = false;
        root.finish(true);
    }

    // Not in the sheets' meta column (DG-061): drawn only while there are
    // links or one is being added ("+ свойство → Связь" starts it).
    readonly property bool shown: root.allowChild || root.links.length > 0 || root._adding.length > 0 || root._trackerCount > 0

    RelatedIssueDialog {
        id: relatedIssue
        onOpenTask: id => root.openTask(id)
    }

    function viewFields(task) {
        if (!root.jira || !task) return;
        relatedIssue.start(root.taskId, { key: root.ticket.key, issueType: root.ticket.issueType,
            summary: task.title, url: task.externalUrl }, false, true);
    }

    function openIssue(issue) {
        if (!issue) return;
        if (String(issue.localId || "").length > 0) root.openTask(issue.localId);
        else if (root.jira && issue.key) relatedIssue.start(root.taskId, issue);
        else if (AppController.isSafeLink(String(issue.url || ""))) AppController.openExternalLink(issue.url);
    }

    // Wide rows show all three fields together. In a narrow inspector,
    // the key and tracker status share a line above the readable summary.
    component IssueRow: Item {
        id: issueRow
        required property var issue
        property string note: ""
        property string trackerName: ""
        signal open(var issue)
        readonly property bool isSelf: !!issue.self
        readonly property bool here: !!issue.localId
        readonly property bool stacked: width < Theme.px(380)
        Layout.fillWidth: true
        implicitHeight: Math.max(Theme.px(24), line.implicitHeight)
        GridLayout {
            id: line
            width: parent.width
            anchors.verticalCenter: parent.verticalCenter
            columns: 4
            rowSpacing: Theme.spXs
            columnSpacing: Theme.spSm
            IssueTypeIcon {
                Layout.row: 0
                Layout.column: 0
                visible: !!issueRow.issue.issueType
                Layout.preferredWidth: Theme.iconSize
                size: Theme.iconSize
                typeName: String(issueRow.issue.issueType || "")
                opacity: issueRow.issue.done ? 0.6 : 1
            }
            Text {
                id: ref
                Layout.row: 0
                Layout.column: 1
                Layout.columnSpan: issueRow.stacked ? 2 : 1
                Layout.fillWidth: issueRow.stacked
                Layout.maximumWidth: issueRow.stacked ? Number.POSITIVE_INFINITY : issueRow.width * 0.30
                Layout.minimumWidth: 0
                text: String(issueRow.issue.key || "")
                textFormat: Text.PlainText
                elide: Text.ElideMiddle
                color: rowCA.hovered ? Theme.link : Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsXs
            }
            Text {
                id: summary
                Layout.row: issueRow.stacked ? 1 : 0
                Layout.column: issueRow.stacked ? 0 : 2
                Layout.columnSpan: issueRow.stacked ? 4 : 1
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: String(issueRow.issue.summary || "") + (issueRow.isSelf ? " · " + I18n.t("relations.this") : "")
                textFormat: Text.PlainText
                elide: Text.ElideRight
                wrapMode: Text.Wrap
                maximumLineCount: 2
                color: issueRow.issue.done ? Theme.textMuted : (rowCA.hovered ? Theme.textStrong : Theme.text)
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: issueRow.isSelf ? Theme.fwTitle : Theme.fwBody
                font.strikeout: !!issueRow.issue.done
            }
            Text {
                id: stateLabel
                Layout.row: 0
                Layout.column: 3
                Layout.maximumWidth: issueRow.width * (issueRow.stacked ? 0.48 : 0.28)
                Layout.minimumWidth: 0
                text: issueRow.note.length > 0 ? issueRow.note
                        : (issueRow.here || root.jira ? String(issueRow.issue.status || "") : "↗ " + issueRow.trackerName)
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
        }
        ClickArea {
            id: rowCA
            enabled: !issueRow.isSelf && (issueRow.here || !!issueRow.issue.url)
            label: [ref.text, summary.text, stateLabel.text].filter(Boolean).join(" · ")
            tip: issueRow.here || root.jira ? label : label + "\n" + I18n.t("relations.openInTracker").arg(issueRow.trackerName)
            onActivated: issueRow.open(issueRow.issue)
        }
    }

    // "Блокирует", "Подзадачи · 2 из 5"
    component GroupHead: Text {
        Layout.fillWidth: true
        Layout.topMargin: Theme.spXs
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
        font.features: Theme.tabularNums
    }

    spacing: Theme.spSm
    visible: root.shown
    function startAdding(kind) {
        const type = kind || "related";
        const form = Form.context(AppController, root.taskId, "link", type);
        if (!form) return;
        if (!root._form || form.key !== root._form.key) {
            root.finish(true);
            root._adding = type;
            refField.text = Form.read(AppController, form);
            refField.cursorPosition = refField.length;
            root._form = form;
        }
        Qt.callLater(() => {
            if (root && root._form && root._form.key === form.key && root.visible) {
                refField.forceActiveFocus();
                root.revealRequested(linkForm);
            }
        });
    }
    function stash() {
        stashTimer.stop();
        if (root._form && refField) Form.store(AppController, root._form, refField.text);
    }
    function finish(keep) {
        if (!root._form) return false;
        if (keep) root.stash();
        else Form.clear(AppController, root._form);
        root._form = null;
        // A hidden child can still own the keyboard inside a FocusScope.
        // An identical id on the next profile must never keep that input.
        refField.focus = false;
        root._adding = "";
        root._pick = -1;
        refField.clear();
        return true;
    }
    function handleBack() {
        return root.dismiss(true);
    }
    function dismiss(keep) {
        const active = root._adding;
        if (!root.finish(keep)) return false;
        const button = actions.itemAt(actions.model.indexOf(active)) as AddRelationButton;
        if (button && button.visible) {
            button.focusControl();
            root.revealRequested(button);
        } else root.returnToDocument();
        return true;
    }
    function submit(selected) {
        if (!root._adding || refField.inputMethodComposing || !Form.current(AppController, root._form)) return;
        const match = selected || (root._pick >= 0 ? root._matches[root._pick] : null);
        const ref = match ? match.id : refField.text.trim();
        if (!ref) return;
        const ok = root._adding === "related" ? AppController.addRelatedLink(root.taskId, ref)
                                             : AppController.addBlockLink(root.taskId, ref, root._adding === "blocks");
        if (ok) root.dismiss(false);
        else refField.forceActiveFocus();
    }
    Timer { id: stashTimer; interval: 450; onTriggered: root.stash() }
    Component.onDestruction: root.stash()
    Connections { target: Qt.application; function onAboutToQuit() { root.stash(); } }
    Connections {
        target: AppController
        function onActiveProfileChanged() { root.finish(true); }
    }
    onVisibleChanged: if (!visible && root._form) root.finish(true)

    // "Связи                     из Jira · 6"
    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.spSm
        Text {
            objectName: "task-doc-links-head"
            textFormat: Text.PlainText
            text: I18n.t("local.links")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.weight: Style.fills ? Theme.fwHeading : Theme.fwBody
        }
        Item { Layout.fillWidth: true }
        Text {
            objectName: "task-doc-links-tracker-count"
            visible: root._trackerCount > 0
            Layout.maximumWidth: root.width * 0.60
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: I18n.t("relations.fromTracker").arg(root.trackerName).arg(root._trackerCount)
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            font.features: Theme.tabularNums
        }
    }

    // ── From the tracker ──
    GroupHead {
        objectName: "task-doc-rel-partof"
        visible: !!root.tracker.parent || !!root.tracker.epic
        text: I18n.t("relations.partOf")
    }
    IssueRow {
        objectName: "task-doc-rel-parent"
        visible: !!root.tracker.parent
        issue: root.tracker.parent || ({})
        trackerName: root.trackerName
        onOpen: (issue) => root.openIssue(issue)
    }
    IssueRow {
        objectName: "task-doc-rel-epic"
        visible: !!root.tracker.epic
        issue: root.tracker.epic || ({})
        note: I18n.t("relations.epic")
        trackerName: root.trackerName
        onOpen: (issue) => root.openIssue(issue)
    }

    PillButton {
        objectName: "task-doc-new-child"
        visible: root.allowChild
        Layout.maximumWidth: root.width
        text: "+ " + I18n.t(root.epic ? "ticketForm.createInEpic" : "ticketForm.createChild")
        small: true
        onClicked: relatedIssue.start(root.taskId, { key: root.ticket.key, issueType: root.ticket.issueType,
            summary: AppController.taskById(root.taskId).title, details: root.ticket.details, url: root.ticket.url }, true)
    }
    GroupHead {
        objectName: "task-doc-rel-subtasks"
        visible: (root.tracker.subtasks || []).length > 0
        text: I18n.t("relations.subtasks").arg(root.tracker.subtasksDone || 0).arg((root.tracker.subtasks || []).length)
    }
    Repeater {
        model: root.tracker.subtasks || []
        delegate: IssueRow {
            required property var modelData
            issue: modelData
            trackerName: root.trackerName
            onOpen: (issue) => root.openIssue(issue)
        }
    }

    GroupHead {
        objectName: "task-doc-rel-siblings"
        visible: (root.tracker.siblings || []).length > 0
        text: I18n.t("relations.siblings").arg(root.tracker.siblingsDone || 0).arg((root.tracker.siblings || []).length)
    }
    Repeater {
        model: root.tracker.siblings || []
        delegate: IssueRow {
            required property var modelData
            issue: modelData
            trackerName: root.trackerName
            onOpen: (issue) => root.openIssue(issue)
        }
    }

    GroupHead {
        objectName: "task-doc-rel-epic-issues"
        visible: (root.tracker.epicTotal || 0) > 0
        text: I18n.t("relations.epicIssues").arg(root.tracker.epicDone || 0).arg(root.tracker.epicTotal || 0)
    }
    Repeater {
        model: (root.tracker.epicIssues || []).slice(0, root._allEpic ? undefined : 8)
        delegate: IssueRow {
            required property var modelData
            issue: modelData
            trackerName: root.trackerName
            onOpen: (issue) => root.openIssue(issue)
        }
    }
    Text {
        objectName: "task-doc-rel-epic-more"
        visible: !root._allEpic && (root.tracker.epicTotal || 0) > 8
        textFormat: Text.PlainText
        text: I18n.t("relations.more").arg((root.tracker.epicTotal || 0) - 8)
        color: moreCA.hovered ? Theme.text : Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
        ClickArea { id: moreCA; label: parent.text; onActivated: root._allEpic = true }
    }

    // The tracker's own links, by how it reads them from here.
    Repeater {
        model: root.tracker.linkGroups || []
        delegate: ColumnLayout {
            id: linkGroup
            required property var modelData
            required property int index
            objectName: "task-doc-rel-links-" + linkGroup.index
            Layout.fillWidth: true
            spacing: Theme.spSm
            GroupHead {
                readonly property string label: String(linkGroup.modelData.label || "")
                text: label.length > 0 ? label.charAt(0).toUpperCase() + label.slice(1) : ""
            }
            Repeater {
                model: linkGroup.modelData.items || []
                delegate: IssueRow {
                    required property var modelData
                    issue: modelData
                    trackerName: root.trackerName
                    onOpen: (issue) => root.openIssue(issue)
                }
            }
        }
    }

    // ── Drawn by hand ──
    GroupHead {
        objectName: "task-doc-rel-manual"
        visible: root._trackerCount > 0 && root.links.length > 0
        text: I18n.t("relations.manual")
    }

    Repeater {
        model: root.links
        delegate: GridLayout {
            id: link
            required property var modelData
            required property int index
            objectName: "task-doc-link-" + link.index
            Layout.fillWidth: true
            readonly property bool stacked: root.width < Theme.px(405)
            columns: 5
            rowSpacing: 0
            columnSpacing: Theme.spXs
            Text {
                Layout.row: 0
                Layout.column: 0
                Layout.maximumWidth: root.width * 0.35
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: I18n.t("local.link." + link.modelData.kind)
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            Text {
                Layout.row: link.stacked ? 1 : 0
                Layout.column: link.stacked ? 0 : 1
                Layout.columnSpan: link.stacked ? 5 : 1
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.minimumHeight: Theme.px(24)
                verticalAlignment: Text.AlignVCenter
                text: (link.modelData.key && link.modelData.isTask
                    ? link.modelData.key + "  " : "") + link.modelData.title
                textFormat: Text.PlainText
                elide: Text.ElideRight
                wrapMode: Text.Wrap
                maximumLineCount: 2
                color: !link.modelData.exists ? Theme.textDim : (link.modelData.done ? Theme.textMuted : Theme.text)
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.strikeout: !!link.modelData.done
                ClickArea {
                    enabled: !!link.modelData.exists
                    label: parent.text
                    tip: parent.text
                    onActivated: {
                        if (link.modelData.isTask) root.openTask(link.modelData.target);
                        else AppController.openExternalLink(link.modelData.url);
                    }
                }
            }
            Text {
                Layout.row: 0
                Layout.column: 2
                Layout.fillWidth: link.stacked
                Layout.maximumWidth: link.stacked ? Number.POSITIVE_INFINITY : root.width * 0.23
                Layout.minimumWidth: 0
                elide: Text.ElideRight
                visible: String(link.modelData.statusName || "").length > 0
                textFormat: Text.PlainText
                text: link.modelData.statusName || ""
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            // In the browser, for a tracker card or a URL.
            Text {
                Layout.row: 0
                Layout.column: 3
                Layout.minimumWidth: Theme.px(24)
                Layout.minimumHeight: Theme.px(24)
                verticalAlignment: Text.AlignVCenter
                horizontalAlignment: Text.AlignHCenter
                visible: String(link.modelData.url || "").length > 0 && link.modelData.isTask
                textFormat: Text.PlainText
                text: "↗"
                color: Theme.textMuted
                font.pixelSize: Theme.fsSm
                ClickArea { label: I18n.t("local.link.openBrowser"); onActivated: AppController.openExternalLink(link.modelData.url) }
            }
            Text {
                objectName: "task-doc-link-remove"
                Layout.row: 0
                Layout.column: 4
                Layout.minimumWidth: Theme.px(24)
                Layout.minimumHeight: Theme.px(24)
                verticalAlignment: Text.AlignVCenter
                horizontalAlignment: Text.AlignHCenter
                visible: link.modelData.kind !== "partOf"
                textFormat: Text.PlainText
                text: "×"
                color: removeLink.hovered || removeLink.keyboardFocused ? Theme.danger : Theme.textMuted
                font.pixelSize: Theme.fsSm
                ClickArea {
                    id: removeLink
                    label: I18n.t("local.link.remove")
                    onActivated: {
                        const k = link.modelData.kind;
                        if (k === "related") AppController.removeRelatedLink(root.taskId, link.modelData.linkId);
                        else if (k === "blocks") AppController.removeBlockLink(root.taskId, link.modelData.target);
                        else if (k === "blockedBy") AppController.removeBlockLink(link.modelData.target, root.taskId);
                    }
                }
            }
        }
    }

    // + related · + waits on · + blocks
    Flow {
        Layout.fillWidth: true
        spacing: Theme.spMd
        visible: root._adding.length === 0
        Repeater {
            id: actions
            model: ["related", "blockedBy", "blocks"]
            delegate: AddRelationButton { height: Math.max(implicitHeight, Theme.px(24)) }
        }
    }
    component AddRelationButton: Text {
        id: addLink
        required property string modelData
        objectName: "task-doc-link-add-" + addLink.modelData
        function focusControl() { addCA.forceActiveFocus(Qt.OtherFocusReason); }
        verticalAlignment: Text.AlignVCenter
        textFormat: Text.PlainText
        text: "+ " + I18n.t("local.link.add." + addLink.modelData)
        color: addCA.hovered || addCA.keyboardFocused ? Theme.text : Theme.textMuted
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
        ClickArea {
            id: addCA
            label: addLink.text
            onActivated: root.startAdding(addLink.modelData)
        }
    }
    GridLayout {
        id: linkForm
        objectName: "task-doc-link-form"
        Layout.fillWidth: true
        visible: root._adding.length > 0
        columns: root.width >= Theme.px(500) ? 2 : 1
        rowSpacing: Theme.spXs
        columnSpacing: Theme.spSm
        onHeightChanged: if (visible && root._adding) root.revealRequested(linkForm)
        DesktopField {
            id: refField
            objectName: "task-doc-link-field"
            visible: root._adding.length > 0
            Layout.fillWidth: true
            placeholderText: I18n.t("local.link.ph")
            placeholderTextColor: Theme.textDim
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            leftPadding: Theme.spSm
            background: Rectangle { radius: Theme.radiusMd; color: Theme.panel2; border.width: 1; border.color: refField.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.border }
            onAccepted: root.submit(null)
            Keys.onEscapePressed: root.handleBack()
            Keys.onDownPressed: if (suggestions.count > 0) root._pick = Math.min(root._pick + 1, suggestions.count - 1)
            Keys.onUpPressed: root._pick = Math.max(-1, root._pick - 1)
            onTextChanged: {
                root._pick = -1;
                if (root._form && !refField.inputMethodComposing) stashTimer.restart();
            }
            onActiveFocusChanged: if (!activeFocus && root._form) {
                if (refField.text.length) root.stash();
                else root.finish(false);
            }
        }
        RowLayout {
            Layout.fillWidth: linkForm.columns === 1
            visible: root._adding.length > 0
            spacing: Theme.spXs
            PillButton {
                objectName: "task-doc-link-submit"
                small: true
                primary: true
                enabled: refField.text.trim().length > 0
                text: root._adding ? I18n.t("local.link.add." + root._adding) : ""
                onClicked: root.submit(null)
            }
            PillButton {
                objectName: "task-doc-link-cancel"
                small: true
                text: I18n.t("common.cancel")
                onClicked: root.dismiss(false)
            }
            Item { Layout.fillWidth: true }
        }
    }
    // By search: cards whose title or key hold the words typed.
    property int _pick: -1
    on_PickChanged: if (root._pick >= 0 && root._pick < suggestions.count)
        root.revealRequested(suggestions.itemAt(root._pick))
    readonly property var _matches: root._adding.length > 0 && !refField.inputMethodComposing && refField.text.trim().length >= 2
        && refField.text.indexOf("://") < 0 ? AppController.matchTasks(refField.text, 6, root.taskId) : []
    Repeater {
        id: suggestions
        model: root._matches
        delegate: Text {
            id: sug
            required property var modelData
            required property int index
            objectName: "task-doc-link-match-" + sug.index
            Layout.fillWidth: true
            Layout.minimumHeight: Theme.px(24)
            verticalAlignment: Text.AlignVCenter
            readonly property bool repeated: root._matches.some(other =>
                other.id !== sug.modelData.id && other.key === sug.modelData.key)
            readonly property string source: {
                if (!sug.repeated) return "";
                const task = AppController.taskById(sug.modelData.id);
                const url = String(task.externalUrl || "").split(/[?#]/)[0].replace(/^https?:\/\/(?:[^/]*@)?/i, "");
                return url || task.id;
            }
            text: (sug.modelData.key ? sug.modelData.key + "  " : "") + sug.modelData.title
                  + (sug.source ? "\n" + sug.source : "")
            textFormat: Text.PlainText
            elide: Text.ElideRight
            wrapMode: Text.Wrap
            maximumLineCount: sug.source ? 4 : 2
            font.underline: root._pick === sug.index
            color: root._pick === sug.index || sugCA.hovered || sugCA.keyboardFocused ? Theme.text : Theme.textMuted
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            ClickArea {
                id: sugCA
                label: sug.text
                onActivated: root.submit(sug.modelData)
            }
        }
    }
}
