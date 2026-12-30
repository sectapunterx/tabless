pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import QtQuick.Controls.Basic as QQC
import TodoCpp

QQC.Dialog {
    id: root
    objectName: "note-source-dialog"
    property string noteId: ""
    property string owner: ""
    property string token: ""
    property string pending: ""
    property string pendingAction: ""
    property var info: ({})
    property var vaultResult: ({})
    property var comparison: ({})
    readonly property bool reviewing: !pending && !!comparison.page && ["disk", "local", "conflict"].includes(status)
    readonly property string status: pending ? (pendingAction === "inspect" ? "reading" : "applying")
                                            : vaultResult.state || "changed"
    readonly property bool canWatch: status === "same" || status === "local"
    readonly property string operation: status === "local" ? "push" : status === "disk" ? "pull"
        : status === "conflict" ? "both" : status === "missing" ? "locate" : status === "same" ? "" : "check"
    title: I18n.t("notes.file.title")
    focus: true
    modal: true
    parent: QQC.Overlay.overlay
    anchors.centerIn: parent
    width: Theme.popupWidth(Theme.px(820), parent)
    height: Theme.popupHeight(implicitHeight, parent)
    readonly property bool compact: !!parent && parent.height < Theme.px(640)
    padding: compact ? Theme.spMd : Theme.inset
    QQC.Overlay.modal: ModalScrim {}
    PopupArrival { popup: root }
    background: ModalSurface {}
    header: DialogHeader { text: root.title }
    onOpened: closeButton.forceActiveFocus(Qt.TabFocusReason)

    function openFor(id) {
        locate.cancelReview();
        if (root.pending || root.token) AppController.releaseVaultReview(root.pending || root.token);
        root.pending = "";
        root.noteId = id;
        root.owner = AppController.activeProfileId;
        root.info = AppController.vaultFileInfo(id);
        root.vaultResult = ({});
        root.comparison = ({});
        root.token = "";
        viewport.contentY = 0;
        root.open();
        root.send("inspect");
    }
    function send(action, picked) {
        if (root.pending || !root.noteId || root.owner !== AppController.activeProfileId) return;
        root.comparison = ({});
        root.pendingAction = action;
        root.pending = AppController.requestVaultFile(root.noteId, action, root.token, picked || "");
        if (!root.pending) root.vaultResult = { state: picked ? "invalid" : "changed" };
    }
    function showPage(number) {
        if (!root.reviewing || number < 1 || number > root.comparison.pages) return;
        root.comparison = AppController.vaultReviewPage(root.token, number);
        if (!root.comparison.page) root.vaultResult = { state: "changed" };
    }
    Shortcut {
        sequence: "F7"
        enabled: root.opened && root.reviewing && !!root.comparison.nextChange
        onActivated: root.showPage(root.comparison.nextChange)
    }
    Shortcut {
        sequence: "Shift+F7"
        enabled: root.opened && root.reviewing && !!root.comparison.prevChange
        onActivated: root.showPage(root.comparison.prevChange)
    }
    onAboutToHide: {
        locate.cancelReview();
        AppController.releaseVaultReview(root.pending || root.token);
        root.pending = "";
        root.token = "";
        root.noteId = "";
        root.owner = "";
        root.info = ({});
        root.comparison = ({});
        root.vaultResult = ({});
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { if (root.owner !== AppController.activeProfileId) root.close(); }
        function onVaultFileReady(request, id, summary) {
            if (request !== root.pending || id !== root.noteId || root.owner !== AppController.activeProfileId) return;
            root.pending = "";
            root.token = request;
            root.info = AppController.vaultFileInfo(id);
            root.vaultResult = summary;
            root.comparison = root.vaultResult.comparison || ({});
        }
    }
    FileDialog {
        id: locate
        property string review: ""
        function cancelReview() {
            locate.review = "";
            if (locate.visible) locate.close();
        }
        title: I18n.t("notes.file.locate")
        nameFilters: ["Markdown (*.md *.markdown)"]
        onAccepted: {
            const token = locate.review;
            locate.review = "";
            if (token && token === root.token && root.visible && root.operation === "locate")
                root.send("inspect", selectedFile);
        }
        onRejected: locate.review = ""
    }
    contentItem: Flickable {
        id: viewport
        clip: true
        implicitHeight: reviewColumn.implicitHeight
        contentWidth: width
        contentHeight: reviewColumn.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        QQC.ScrollBar.vertical: ThinScrollBar {}
        ColumnLayout {
            id: reviewColumn
            width: Math.max(0, viewport.width - Theme.spSm)
            spacing: root.compact ? Theme.spSm : Theme.spMd
            SelectableText {
                objectName: "note-source-path"
                Layout.fillWidth: true
                textFormat: TextEdit.PlainText
                text: root.vaultResult.path || root.info.path || ""
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsSm
                wrapMode: TextEdit.WrapAnywhere
            }
            Text {
                objectName: "note-source-status"
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t("notes.file." + root.status)
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                color: ["conflict", "failed", "invalid", "changed", "savedEarlier", "missing", "unreadable"].includes(root.status)
                    ? Theme.warning : Theme.text
                wrapMode: Text.Wrap
            }
            RowLayout {
                Layout.fillWidth: true
                visible: root.reviewing
                spacing: Theme.spSm
                IconButton {
                    objectName: "note-source-prev-change"
                    glyph: "↑"
                    enabled: !!root.comparison.prevChange
                    opacity: enabled ? 1 : 0.4
                    label: I18n.t("notes.file.prevChange") + " · Shift+F7"
                    onActivated: root.showPage(root.comparison.prevChange)
                }
                Text {
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    text: root.comparison.change
                        ? I18n.t("notes.file.change").arg(root.comparison.change).arg(root.comparison.changes)
                        : I18n.t("notes.file.unchanged")
                }
                IconButton {
                    objectName: "note-source-next-change"
                    glyph: "↓"
                    enabled: !!root.comparison.nextChange
                    opacity: enabled ? 1 : 0.4
                    label: I18n.t("notes.file.nextChange") + " · F7"
                    onActivated: root.showPage(root.comparison.nextChange)
                }
                Item { Layout.fillWidth: true }
                IconButton {
                    objectName: "note-source-prev-page"
                    glyph: "←"
                    enabled: root.comparison.page > 1
                    opacity: enabled ? 1 : 0.4
                    label: I18n.t("notes.file.prevPage")
                    onActivated: root.showPage(root.comparison.page - 1)
                }
                Text {
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    text: I18n.t("notes.file.page").arg(root.comparison.page || 1).arg(root.comparison.pages || 1)
                }
                IconButton {
                    objectName: "note-source-next-page"
                    glyph: "→"
                    enabled: root.comparison.page < root.comparison.pages
                    opacity: enabled ? 1 : 0.4
                    label: I18n.t("notes.file.nextPage")
                    onActivated: root.showPage(root.comparison.page + 1)
                }
            }
            RowLayout {
                Layout.fillWidth: true
                visible: root.reviewing
                spacing: root.compact ? Theme.spMd : Theme.spLg
                Repeater {
                    model: ["before", "after"]
                    delegate: ColumnLayout {
                        id: changePane
                        required property string modelData
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Text {
                            Layout.fillWidth: true
                            color: Theme.textMuted
                            text: I18n.t("notes.file." + changePane.modelData).arg(root.comparison[changePane.modelData + "Line"] || 1)
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                        }
                        QQC.ScrollView {
                            id: scroller
                            Layout.fillWidth: true
                            Layout.preferredHeight: Math.max(Theme.px(110), Math.min(Theme.px(300), (root.parent ? root.parent.height : 0) - Theme.px(380)))
                            clip: true
                            background: FieldFrame {}
                            QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
                            contentWidth: availableWidth
                            Column {
                                width: scroller.availableWidth
                                Repeater {
                                    model: ["leading", changePane.modelData, "trailing"]
                                    delegate: Rectangle {
                                        id: segment
                                        required property string modelData
                                        readonly property bool primaryText: modelData === changePane.modelData
                                        readonly property string sourceText: root.comparison[modelData] || ""
                                        width: scroller.availableWidth
                                        visible: primaryText || !!sourceText
                                        height: visible ? segmentText.implicitHeight : 0
                                        color: primaryText && root.comparison.change
                                            ? Theme.withAlpha(changePane.modelData === "before" ? Theme.warning : Theme.success, 0.11)
                                            : "transparent"
                                        SelectableText {
                                            id: segmentText
                                            width: parent.width
                                            padding: Theme.spSm
                                            textFormat: TextEdit.PlainText
                                            text: segment.sourceText || (segment.primaryText ? I18n.t("notes.file.empty") : "")
                                            color: segment.primaryText && segment.sourceText ? Theme.text : Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: Theme.fsSm
                                            font.italic: !segment.sourceText
                                            wrapMode: TextEdit.WrapAnywhere
                                        }
                                    }
                                }
                            }
                            Connections {
                                target: root
                                function onComparisonChanged() {
                                    scroller.contentItem.contentY = 0;
                                }
                            }
                        }
                    }
                }
            }
            Text {
                Layout.fillWidth: true
                visible: !root.pending && !!root.vaultResult.attachments && root.status === "local"
                text: I18n.t("notes.vault.attachments").arg(root.vaultResult.attachments || 0)
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                color: Theme.textMuted
            }
            SelectableText {
                Layout.fillWidth: true
                visible: !root.pending && !!text
                textFormat: TextEdit.PlainText
                text: root.vaultResult.backup || ""
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsSm
                wrapMode: TextEdit.WrapAnywhere
            }
            ListView {
                id: warnings
                objectName: "note-source-warnings"
                model: root.vaultResult.warnings || []
                visible: !root.pending && count > 0
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(Theme.px(root.compact ? 72 : 145), Math.max(Theme.px(34), contentHeight))
                clip: true
                activeFocusOnTab: true
                onActiveFocusChanged: if (activeFocus) {
                    if (y < viewport.contentY) viewport.contentY = y;
                    else if (y + height > viewport.contentY + viewport.height) viewport.contentY = y + height - viewport.height;
                }
                boundsBehavior: Flickable.StopAtBounds
                QQC.ScrollBar.vertical: ThinScrollBar {}
                delegate: SelectableText {
                    required property string modelData
                    width: Math.max(0, warnings.width - Theme.spMd)
                    wrapMode: TextEdit.WrapAnywhere
                    text: modelData
                    textFormat: TextEdit.PlainText
                    color: Theme.warning
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
            }
            Text {
                visible: root.info.watching || root.canWatch
                Layout.fillWidth: true
                text: I18n.t(root.info.fallback ? "notes.file.fallback" : "notes.file.watchHint")
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                color: Theme.textMuted
                wrapMode: Text.Wrap
            }
        }
    }
    footer: DialogFooter {
        topGap: root.compact ? Theme.spSm : Theme.inset
        PillButton {
            objectName: "note-source-watch"
            visible: root.info.watching || root.canWatch
            enabled: !root.pending
            text: I18n.t(root.info.watching ? "notes.file.stop" : "notes.file.watch")
            onClicked: {
                if (!root.visible || root.owner !== AppController.activeProfileId || !root.noteId) return;
                if (root.info.watching) {
                    AppController.stopVaultWatch(root.noteId);
                    root.openFor(root.noteId);
                } else root.send("watch");
            }
        }
        PillButton { id: closeButton; text: I18n.t("common.close"); onClicked: root.close() }
        PillButton {
            objectName: "note-source-apply"
            visible: !root.pending && !!root.operation
            primary: true
            text: root.operation ? I18n.t("notes.file." + root.operation) : ""
            onClicked: {
                if (root.operation === "locate") {
                    if (!root.visible || !root.token || root.owner !== AppController.activeProfileId) return;
                    locate.review = root.token;
                    locate.open();
                }
                else root.send(root.operation === "check" ? "inspect" : root.operation);
            }
        }
    }
}
