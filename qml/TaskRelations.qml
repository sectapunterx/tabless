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

    readonly property var allLinks: root.rev >= 0 && root.taskId.length > 0 ? AppController.taskRelations(root.taskId) : []
    // Only the explicit, symmetric "related" link can move to Code.
    // Dependencies and offline snapshots keep their normal label.
    property bool groupReviews: false
    readonly property var reviews: root.groupReviews && AppController.mrRevision >= 0 && AppController.mrThreadsRevision >= 0
        ? WorkContext.linkedReviews(root.allLinks) : []
    readonly property var links: root.reviews.length
        ? root.allLinks.filter(link => !root.reviews.some(row => row.linkId === link.linkId)) : root.allLinks
    // The issues the tracker puts around this one (dogfood 2026-10-30 #12),
    // read only and above the hand-drawn ones: part of, sub-tasks, an
    // epic's issues, the tracker's own links by kind. Never removed here.
    property var ticket: ({})
    readonly property bool jira: root.ticket.provider === "jira" && !!root.ticket.key
    property bool localCopy: false
    readonly property bool epic: (root.ticket.details || {}).isEpic === true || IssueKind.kind(root.ticket.issueType) === "epic"
    readonly property bool allowChild: root.jira && !root.localCopy && !root.ticket.gone && !(root.ticket.details || {}).isSubtask && IssueKind.kind(root.ticket.issueType) !== "subtask"

    property string trackerName: ""
    readonly property var tracker: root.rev >= 0 && root.taskId.length > 0 ? AppController.trackerRelations(root.taskId) : ({})
    // A snapshot can arrive on the other end first. Show an unambiguous
    // incoming Jira dependency here too, without duplicating a mirror link.
    readonly property var linkGroups: {
        const groups = Array.from(root.tracker.linkGroups || []);
        if (!root.jira || !root.taskId) return groups;
        const hint = Planning.summary(root.taskId);
        if (!hint.waits && !hint.blocks) return groups;
        const flow = Planning.inspect(root.taskId);
        const known = new Set();
        for (const group of groups)
            for (const item of group.items) {
                if (item.localId && ["blocks", "блокирует"].includes(String(item.type || "").trim().toLowerCase()))
                    known.add(item.localId);
            }
        for (const name of ["before", "after"]) {
            const rows = (flow[name] || []).filter(r => r.imported && !known.has(r.id));
            if (rows.length)
                groups.push({label: I18n.t("plan." + name), items: rows.map(r => ({key:r.key, localId:r.id, summary:r.title}))});
        }
        return groups;
    }
    readonly property int _trackerCount: (root.tracker.count || 0) + root.linkGroups.slice((root.tracker.linkGroups || []).length)
        .reduce((n, group) => n + group.items.length, 0)
    // "related" | "blocks" | "blockedBy": what the field below adds.
    property string _adding: ""
    property var _form: null
    // An epic's issues past the first eight, shown on "ещё N".
    readonly property int subtaskCount: (root.tracker.subtasks || []).length
    readonly property bool onlySubtasks: !root.epic && (root.allowChild || root.subtaskCount > 0)
        && !root.tracker.parent && !root.tracker.epic && !root.links.length && root._trackerCount <= root.subtaskCount
    property bool _allEpic: false
    onTaskIdChanged: {
        relatedIssue.close();
        linkOptions.close();
        root._allEpic = false;
        root.finish(true);
    }

    // Not in the sheets' meta column (DG-061): drawn only while there are
    // links or one is being added ("+ свойство → Связь" starts it).
    readonly property bool shown: root.allowChild || root.links.length > 0 || root._adding.length > 0 || root._trackerCount > 0

    RelatedIssueHost {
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

    // Titles carry the meaning. The second line keeps the exact issue key
    // and tracker status together, including for off-board parent issues.
    component IssueRow: Rectangle {
        id: issueRow
        required property var issue
        property string note: ""
        property string trackerName: ""
        signal open(var issue)
        readonly property bool isSelf: !!issue.self
        readonly property bool here: !!issue.localId
        readonly property bool highlight: rowCA.hovered || rowCA.keyboardFocused
        readonly property string keyText: String(issue.key || "")
        readonly property string summaryText: String(issue.summary || "").trim()
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: Math.max(Theme.px(32), line.implicitHeight + 2 * Theme.spSm)
        color: highlight ? Theme.panel2 : "transparent"
        radius: Theme.radiusMd
        border.width: rowCA.keyboardFocused ? 1 : 0
        border.color: Theme.focusRing
        RowLayout {
            id: line
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: Theme.spXs
            anchors.rightMargin: Theme.spXs
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.spMd
            IssueTypeIcon {
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: Theme.spXs
                visible: !!issueRow.issue.issueType
                size: Theme.iconSize
                typeName: String(issueRow.issue.issueType || "")
                opacity: issueRow.issue.done ? 0.6 : 1
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Theme.spXs
                Text {
                    objectName: "task-doc-rel-title"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: issueRow.summaryText || issueRow.keyText
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    color: issueRow.issue.done ? Theme.textMuted : issueRow.highlight ? Theme.link : Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    font.weight: issueRow.isSelf ? Theme.fwHeading : Theme.fwBody
                    font.strikeout: !!issueRow.issue.done
                }
                Text {
                    id: details
                    objectName: "task-doc-rel-details"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: !!text
                    text: [issueRow.summaryText ? issueRow.keyText : "", issueRow.note, issueRow.issue.status,
                           issueRow.isSelf ? I18n.t("relations.this") : ""].filter(Boolean).join(" · ")
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    font.features: Theme.tabularNums
                }
            }
            Icon {
                visible: rowCA.enabled
                name: issueRow.here || root.jira ? "chevron-right" : "arrow-out"
                size: Theme.iconSize - Theme.spXs
                color: issueRow.highlight ? Theme.text : Theme.textDim
            }
        }
        ClickArea {
            id: rowCA
            enabled: !issueRow.isSelf && (issueRow.here || (root.jira && !!issueRow.keyText)
                || AppController.isSafeLink(String(issueRow.issue.url || "")))
            label: [issueRow.summaryText || issueRow.keyText, details.text].filter(Boolean).join(" · ")
            tip: issueRow.here || root.jira ? label : label + "\n" + I18n.t("relations.openInTracker").arg(issueRow.trackerName)
            onActivated: issueRow.open(issueRow.issue)
        }
    }

    component GroupHead: Text {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.topMargin: Theme.spSm
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        font.weight: Theme.fwTitle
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
    // Choosing another direction before committing keeps the search term.
    // Independent drafts for each direction are still restored on reopen.
    function switchKind(kind) {
        const query = root._adding ? refField.text : "";
        root.startAdding(kind);
        if (root._form && query && !refField.text) {
            refField.text = query;
            refField.cursorPosition = query.length;
        }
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
        if (!root.finish(keep)) return false;
        if (linkButton.visible) {
            linkButton.forceActiveFocus(Qt.OtherFocusReason);
            root.revealRequested(linkButton);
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

    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.spSm
        Text {
            objectName: "task-doc-links-head"
            Layout.minimumWidth: 0
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: I18n.t(root.onlySubtasks ? "relations.children" : "local.links")
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsLg
            font.weight: Theme.fwHeading
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }
        Text {
            objectName: "task-doc-links-tracker-count"
            visible: root.onlySubtasks && root.subtaskCount > 0
            textFormat: Text.PlainText
            text: I18n.t("taskdoc.smart.count").arg(root.tracker.subtasksDone || 0).arg(root.subtaskCount)
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.features: Theme.tabularNums
        }
        PillButton {
            objectName: "task-doc-new-child"
            visible: root.allowChild
            Layout.maximumWidth: root.width * 0.48
            actionHint: I18n.t(root.epic ? "ticketForm.createInEpic" : "ticketForm.createChild")
            text: root.width < Theme.px(285) ? "+" : "+ " + I18n.t(root.epic ? "relations.inEpic" : "relations.child")
            small: true
            Accessible.name: actionHint
            onClicked: relatedIssue.start(root.taskId, { key: root.ticket.key, issueType: root.ticket.issueType,
                summary: AppController.taskById(root.taskId).title, details: root.ticket.details, url: root.ticket.url }, true)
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

    GroupHead {
        objectName: "task-doc-rel-subtasks"
        visible: !root.onlySubtasks && root.subtaskCount > 0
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
        model: root.linkGroups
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
                visible: !!link.modelData.isTask && !!link.modelData.url && !!String(AppController.externalUrlFor(link.modelData.target))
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

    // A single, named entry keeps all three kinds of local links available.
    PillButton {
        id: linkButton
        objectName: "task-doc-link-add"
        Layout.maximumWidth: root.width
        visible: root._adding.length === 0
        small: true
        text: I18n.t("relations.link")
        onClicked: linkOptions.showAt(linkButton)
    }
    PopupSlot {
        id: linkOptions
        host: root
        factory: AppMenu {
            id: linkMenu
            property var context: null
            onAboutToShow: context = Form.context(AppController, root.taskId, "link")
            Instantiator {
                model: ["related", "blockedBy", "blocks"]
                delegate: AppMenuItem {
                    required property string modelData
                    objectName: "task-doc-link-add-" + modelData
                    text: I18n.t("local.link.add." + modelData)
                    onTriggered: if (Form.current(AppController, linkMenu.context) && linkMenu.context.task === root.taskId)
                        root.switchKind(modelData)
                }
                onObjectAdded: (i, o) => linkMenu.insertItem(i, o)
                onObjectRemoved: (i, o) => linkMenu.removeItem(o)
            }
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
        PillButton {
            id: typePicker
            objectName: "task-doc-link-type"
            Layout.columnSpan: linkForm.columns
            Layout.maximumWidth: linkForm.width
            small: true
            text: root._adding ? I18n.t("local.link.add." + root._adding) + " ▾" : ""
            onClicked: linkOptions.showAt(typePicker)
        }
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
                text: I18n.t("relations.commit")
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
