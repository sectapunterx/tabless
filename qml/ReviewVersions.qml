pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// Select a read-only comparison. Keep the current patch on screen while the
// server verifies a pair, and never turn a late result into a new selection.
PillButton {
    id: picker
    objectName: "review-versions"
    required property string taskId
    required property string targetKey
    required property string provider
    required property string source
    required property var version
    required property bool locked
    property bool compact: false
    property var reviewPoint: ({})
    property var pending: null
    property var displayed: null
    property int serial: 0
    readonly property bool comparing: version.readOnly === true
    readonly property bool waiting: !!pending
    readonly property bool previous: !!reviewPoint.head && reviewPoint.head !== version.head
    readonly property bool ready: !!version.head && !!version.base && !!version.target
        && (provider === "github" || (provider === "gitlab" && !!version.start))
    signal result(var data, bool extend)
    signal current()
    signal report(string message, bool failed)

    small: true
    enabled: ready && (!locked || waiting)
    selected: actions.visible || history.visible || comparing
    text: picker.waiting ? "…" : picker.comparing
          ? picker.rangeName + " ▾" : I18n.t("review.versions") + " ▾"
    actionHint: picker.waiting ? I18n.t("common.cancel") : picker.comparing
        ? picker.caption : I18n.t(picker.previous ? "review.sinceLast" : "review.browseVersions")
    Accessible.name: picker.actionHint
    onClicked: {
        if (picker.waiting) picker.cancel();
        else actions.popup(picker, 0, picker.height + Theme.spXs);
    }

    function shortId(sha) { return String(sha || "").slice(0, 7); }
    function dateOf(date) {
        const when = date ? new Date(date) : null;
        return when && !isNaN(when.getTime()) ? I18n.fmtDateTime(when, "dayMonth") : "";
    }
    readonly property string rangeName: !picker.comparing ? "" : picker.version.mode === "commit" || picker.compact
        ? picker.shortId(picker.version.to) : picker.shortId(picker.version.from) + " → " + picker.shortId(picker.version.to)
    readonly property string caption: !picker.comparing ? "" : picker.version.mode === "commit"
        ? [picker.shortId(picker.version.to), picker.displayed?.to?.title].filter(Boolean).join(" · ")
        : [picker.shortId(picker.version.from), picker.shortId(picker.version.to)].join(" → ")
    function syncMark() {
        picker.reviewPoint = picker.ready && picker.taskId
            ? AppController.reviewBaseline(picker.taskId, picker.targetKey, picker.version.target) : {};
    }
    function mark(announce) {
        if (!picker.ready || picker.comparing || !picker.taskId) return;
        const ok = AppController.markReviewBaseline(picker.taskId, picker.targetKey, picker.version.head, picker.version.target);
        if (ok) picker.syncMark();
        if (announce || !ok) picker.report(I18n.t(ok ? "review.baselineSaved" : "review.baselineFailed"), !ok);
    }
    function clear() {
        picker.cancel();
        picker.displayed = null;
        actions.close();
        if (checkout.visible) checkout.close();
        history.close();
        history.reset();
        picker.reviewPoint = {};
    }
    function cancel() {
        // The HTTP read can complete later. Only this request owns the
        // visible loading state and is allowed to replace a comparison.
        picker.pending = null;
    }
    function fetch(options, page, extend) {
        if (!picker.ready || picker.locked || picker.waiting) return;
        const addr = {head: picker.version.head, base: picker.version.base, start: picker.version.start || "",
                      target: picker.version.target, requestId: "versions-" + Date.now() + "-" + (++picker.serial)};
        const input = Object.assign({}, options, addr);
        const listing = input.mode === "commits" || input.mode === "versions";
        picker.pending = {input:input, page:page, extend:!!extend, listing:listing, inPopup:history.visible};
        history.issue = "";
        AppController.fetchReviewPage(picker.taskId, picker.targetKey, page, input);
    }
    function pageOfRange(page) {
        if (picker.displayed) picker.fetch(picker.displayed, page, true);
    }
    function receive(token, data, error) {
        const req = picker.pending;
        if (!req || req.input.requestId !== token) return;
        picker.pending = null;
        if (req.inPopup && !history.visible) return;
        if (!error && (!data || data.mode !== req.input.mode || data.page !== req.page
                || ["head", "base", "start", "target"].some(key =>
                    String(req.input[key] || "") !== String(data[key] || "")
                    || String(picker.version[key] || "") !== String(data[key] || ""))))
            error = I18n.t("review.changed");
        if (!error && !req.listing && (!data.readOnly || !data.files || typeof data.files.length !== "number" || !data.to
                || (req.input.to && data.to !== req.input.to.sha)
                || (req.input.from && data.from !== req.input.from.sha)
                || (req.input.baseline && data.from !== req.input.baseline)
                || (req.input.mode !== "commit" && !req.input.to && data.to !== req.input.head)))
            error = I18n.t("review.changed");
        if (error) {
            if (req.inPopup) history.issue = error;
            else picker.report(error, true);
            return;
        }
        if (req.listing) {
            history.listing = data;
            history.revealFirst();
            return;
        }
        if (req.inPopup) history.close();
        picker.displayed = req.input;
        picker.result(data, req.extend);
    }
    Connections {
        target: AppController
        function onReviewRevisionReady(taskId, key, requestId, data, error) {
            if (taskId === picker.taskId && key === picker.targetKey) picker.receive(requestId, data, error);
        }
    }

    AppMenu {
        id: actions
        objectName: "review-versions-menu"
        AppMenuItem {
            objectName: "review-versions-current"
            visible: picker.comparing
            text: I18n.t("review.showCurrent")
            onTriggered: picker.current()
        }
        AppMenuItem {
            objectName: "review-versions-since"
            visible: picker.previous
            text: I18n.t("review.sinceLast")
            note: picker.dateOf(picker.reviewPoint.date)
            onTriggered: picker.fetch({mode:"since", baseline:picker.reviewPoint.head}, 1, false)
        }
        AppMenuItem {
            objectName: "review-versions-commit"
            text: I18n.t("review.chooseCommit")
            onTriggered: history.showList(false)
        }
        AppMenuItem {
            objectName: "review-versions-compare"
            text: I18n.t("review.compareVersions")
            onTriggered: history.showList(true)
        }
        AppMenuSeparator { visible: !picker.comparing }
        AppMenuItem {
            objectName: "review-versions-mark"
            visible: !picker.comparing
            readonly property bool known: !!picker.reviewPoint.head && picker.reviewPoint.head === picker.version.head
            marked: known
            enabled: !known
            text: I18n.t(known ? "review.baselineHere" : "review.rememberVersion")
            noteTip: I18n.t("review.rememberLocally")
            onTriggered: picker.mark(true)
        }
        AppMenuItem {
            objectName: "review-tree-open"
            visible: !picker.comparing
            text: I18n.t("review.tree.action")
            onTriggered: checkout.start()
        }
    }

    ReviewWorktreeDialog {
        id: checkout
        taskId: picker.taskId
        targetKey: picker.targetKey
        head: picker.version.head || ""
        source: picker.source
    }

    QQC.Popup {
        id: history
        objectName: "review-history"
        modal: true
        focus: true
        anchors.centerIn: QQC.Overlay.overlay
        margins: Theme.spSm
        padding: Theme.inset
        width: Theme.popupWidth(Theme.px(640), QQC.Overlay.overlay)
        height: Theme.popupHeight(historyBody.implicitHeight + 2 * padding, QQC.Overlay.overlay)
        closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutside
        QQC.Overlay.modal: ModalScrim {}
        background: ModalSurface {}
        PopupArrival { popup: history }
        property bool compareMode: false
        property bool pickingTo: false
        property string source: "commits"
        property var listing: ({})
        property var from: null
        property var to: null
        property string issue: ""
        readonly property string toHead: to ? to.sha : picker.version.head || ""
        readonly property bool complete: !!from && from.sha !== toHead && !picker.locked && !picker.waiting
        function focusFilter() {
            filterField.forceActiveFocus(Qt.ShortcutFocusReason);
            filterField.selectAll();
        }
        function reset() {
            filterField.clear();
            history.pickingTo = false;
            history.listing = {};
            history.from = null;
            history.to = null;
            history.issue = "";
        }
        function showList(compare) {
            history.reset();
            history.compareMode = compare;
            history.open();
            history.switchList(compare && picker.provider === "gitlab" ? "versions" : "commits");
        }
        function switchList(mode) {
            filterField.clear();
            if (mode !== history.source) {
                history.listing = {};
                history.source = mode;
            }
            history.load(1);
        }
        function load(page) {
            if (page > 0) picker.fetch({mode:history.source}, page, false);
        }
        function revealFirst() {
            rows.currentIndex = rows.count ? 0 : -1;
            rows.positionViewAtBeginning();
        }
        function choose(index) {
            if (picker.locked || picker.waiting || index < 0 || !rows.model[index]) return;
            const item = rows.model[index];
            if (!history.compareMode) {
                picker.fetch({mode:"commit", to:item}, 1, false);
            } else if (history.pickingTo) {
                history.to = item.sha === picker.version.head ? null : item;
                history.pickingTo = false;
            } else {
                history.from = item;
            }
        }
        function comparePair() {
            if (!history.complete) return;
            const options = {mode:"compare", from:history.from};
            if (history.to) options.to = history.to;
            picker.fetch(options, 1, false);
        }
        onOpened: history.focusFilter()
        onAboutToHide: {
            if (picker.pending?.inPopup) picker.cancel();
        }
        onClosed: if (picker.visible && !picker.comparing) picker.forceActiveFocus(Qt.TabFocusReason)

        contentItem: ColumnLayout {
            id: historyBody
            spacing: Theme.spMd
            Keys.onShortcutOverride: event => {
                if (event.matches(StandardKey.Find)) event.accepted = true;
            }
            Keys.onPressed: event => {
                if (event.matches(StandardKey.Find)) {
                    event.accepted = true;
                    history.focusFilter();
                } else if (history.compareMode && (event.modifiers & Qt.ControlModifier)
                           && (event.key === Qt.Key_Enter || event.key === Qt.Key_Return)) {
                    event.accepted = true;
                    if (!event.isAutoRepeat) history.comparePair();
                }
            }
            RowLayout {
                Layout.fillWidth: true
                Text {
                    Layout.fillWidth: true
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsLg
                    font.weight: Theme.fwHeading
                    text: I18n.t(history.compareMode ? "review.compareVersions" : "review.chooseCommit")
                    color: Theme.text
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                }
                IconButton {
                    glyph: "×"
                    label: I18n.t("review.close") + "  Esc"
                    onActivated: history.close()
                }
            }
            RowLayout {
                visible: history.compareMode
                Layout.fillWidth: true
                spacing: Theme.spXs
                PillButton {
                    objectName: "review-history-from"
                    small: true
                    selected: !history.pickingTo
                    text: I18n.t("review.compareFrom") + (history.from ? " · " + picker.shortId(history.from.sha) : "")
                    actionHint: history.from ? [history.from.title,history.from.sha].filter(Boolean).join("\n") : text
                    onClicked: history.pickingTo = false
                }
                Text {
                    text: "→"
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                }
                PillButton {
                    objectName: "review-history-to"
                    small: true
                    selected: history.pickingTo
                    text: history.to ? I18n.t("review.compareTo") + " · " + picker.shortId(history.to.sha) : I18n.t("review.toHead")
                    actionHint: [history.to?.title,history.toHead].filter(Boolean).join("\n")
                    onClicked: {
                        history.pickingTo = !history.pickingTo;
                        if (history.pickingTo) filterField.clear();
                    }
                }
                Item { Layout.fillWidth: true }
                RowLayout {
                    visible: picker.provider === "gitlab" && history.compareMode
                    enabled: !picker.waiting && !picker.locked
                    spacing: Theme.spXs
                    PillButton {
                        objectName: "review-history-versions"
                        small: true
                        text: I18n.t("review.versions")
                        selected: history.source === "versions"
                        onClicked: if (!selected) history.switchList("versions")
                    }
                    PillButton {
                        objectName: "review-history-commits"
                        small: true
                        text: I18n.t("review.commits")
                        selected: history.source === "commits"
                        onClicked: if (!selected) history.switchList("commits")
                    }
                }
            }
            DesktopField {
                id: filterField
                objectName: "review-history-filter"
                Layout.fillWidth: true
                placeholderText: I18n.t(history.source === "commits" ? "review.searchCommit" : "review.searchVersion")
                Accessible.name: placeholderText
                leftPadding: Theme.spMd * 2 + findIcon.width
                rightPadding: clearFilter.visible ? clearFilter.width + Theme.spSm : Theme.spMd
                Icon {
                    id: findIcon
                    anchors.left: parent.left
                    anchors.leftMargin: Theme.spMd
                    anchors.verticalCenter: parent.verticalCenter
                    name: "search"
                    size: Theme.fsSm
                    color: Theme.textMuted
                }
                IconButton {
                    id: clearFilter
                    visible: !!filterField.text
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.spXs
                    glyph: "×"
                    restColor: "transparent"
                    label: I18n.t("review.clearFilter")
                    onActivated: { filterField.clear(); history.focusFilter(); }
                }
                onTextChanged: history.revealFirst()
                Keys.onEscapePressed: event => {
                    event.accepted = !!text;
                    if (text) clear();
                }
                Keys.onDownPressed: if (rows.count) rows.forceActiveFocus(Qt.TabFocusReason)
                onAccepted: history.choose(rows.currentIndex)
            }
            ChoiceList {
                id: rows
                objectName: "review-history-list"
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 0
                Layout.preferredHeight: Math.min(7, Math.max(1, count)) * Theme.px(57)
                clip: true
                enabled: !picker.waiting
                activeFocusOnTab: count > 0
                keyNavigationWraps: false
                readonly property string needle: filterField.text.trim().toLowerCase()
                model: (history.listing.items || []).filter(it => !rows.needle ||
                    [it.sha, it.author, it.title, picker.dateOf(it.date)].join(" ").toLowerCase().includes(rows.needle))
                Keys.onReturnPressed: history.choose(currentIndex)
                Keys.onEnterPressed: history.choose(currentIndex)
                Keys.onUpPressed: event => {
                    if (currentIndex <= 0) filterField.forceActiveFocus(Qt.BacktabFocusReason);
                    else event.accepted = false;
                }
                delegate: Rectangle {
                    id: entry
                    required property int index
                    required property var modelData
                    readonly property bool chosen: history.compareMode && (history.pickingTo
                        ? history.toHead === modelData.sha : history.from?.sha === modelData.sha)
                    width: Math.max(0, rows.width - Theme.spMd)
                    height: Theme.px(57)
                    color: chosen ? Theme.workFill : rows.activeFocus && rows.currentIndex === index
                           ? Theme.rowHighlight : pick.hovered ? Theme.surfaceCardHover : "transparent"
                    border.color: rows.activeFocus && rows.currentIndex === index ? Theme.focusRing
                                  : chosen ? Theme.workEdge : "transparent"
                    radius: Theme.radiusMd
                    readonly property string subject: entry.modelData.kind === "version"
                        ? [picker.dateOf(entry.modelData.date), entry.modelData.sha === picker.version.head
                            ? I18n.t("review.toHead") : ""].filter(Boolean).join(" · ") || picker.shortId(entry.modelData.sha)
                        : entry.modelData.title || picker.shortId(entry.modelData.sha)
                    readonly property string byline: [picker.shortId(entry.modelData.sha), entry.modelData.author,
                        entry.modelData.kind === "commit" ? picker.dateOf(entry.modelData.date) : ""].filter(Boolean).join(" · ")
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        x: Theme.spMd
                        width: Math.max(0, parent.width - 2 * x)
                        spacing: Theme.spXs
                        Text {
                            width: parent.width
                            text: entry.subject
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            color: Theme.textStrong
                            font.weight: entry.chosen ? Theme.fwHeading : Theme.fwTitle
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                        }
                        Text {
                            width: parent.width
                            text: entry.byline
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                        }
                    }
                    ClickArea {
                        id: pick
                        objectName: "review-revision-" + entry.index
                        activeFocusOnTab: false
                        label: entry.subject + " · " + entry.byline
                        tip: entry.subject + "\n" + entry.modelData.sha
                        onActivated: {
                            rows.currentIndex = entry.index;
                            history.choose(entry.index);
                        }
                    }
                }
                Text {
                    anchors.centerIn: parent
                    width: Math.max(0, rows.width - 2 * Theme.spSm)
                    visible: !rows.count && !history.issue
                    text: I18n.t(picker.waiting ? "review.historyWait" : "review.noRevisions")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                }
            }
            Text {
                Layout.fillWidth: true
                visible: !!text
                text: history.issue || (history.compareMode && history.from && history.from.sha === history.toHead
                      ? I18n.t("review.sameRevision") : history.listing.limited ? I18n.t("review.historyLimit") : "")
                color: history.issue ? Theme.warning : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
                QQC.ToolTip.visible: truncated && issueHover.hovered
                QQC.ToolTip.text: text
                HoverHandler { id: issueHover }
            }
            RowLayout {
                Layout.fillWidth: true
                visible: history.compareMode || history.listing.page > 1 || !!history.listing.next
                    || !!history.issue || picker.waiting
                PillButton {
                    objectName: "review-history-prev"
                    small: true
                    visible: history.listing.page > 1
                    text: "←"
                    actionHint: I18n.t("review.back")
                    enabled: !picker.waiting
                    onClicked: history.load(history.listing.page - 1)
                }
                PillButton {
                    objectName: "review-history-next"
                    small: true
                    visible: !!history.listing.next
                    enabled: !picker.waiting
                    text: "→"
                    actionHint: I18n.t("review.moreHistory")
                    onClicked: history.load(history.listing.page + 1)
                }
                PillButton {
                    small: true
                    visible: !!history.issue && !history.listing.items && !picker.waiting
                    text: I18n.t("review.refresh")
                    onClicked: history.load(1)
                }
                Item { Layout.fillWidth: true }
                PillButton {
                    small: true
                    visible: history.pickingTo && !!history.to && !picker.waiting
                    text: I18n.t("review.toHead")
                    onClicked: {
                        history.to = null;
                        history.pickingTo = false;
                    }
                }
                PillButton {
                    objectName: "review-history-run"
                    small: true
                    primary: true
                    enabled: history.complete
                    visible: history.compareMode || picker.waiting
                    text: I18n.t(picker.waiting ? "review.historyWait" : "review.runComparison")
                    onClicked: history.comparePair()
                }
            }
        }
    }
}
