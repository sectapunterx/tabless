pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "DesktopKeys.js" as DesktopKeys
import "PopupStack.js" as PopupStack

// The editable fields are the entire payload. Nothing from a log or a
// ticket is read until its box is checked. Copy never opens a browser.
Popup {
    id: root
    objectName: "report-issue"
    PopupArrival { popup: root }
    modal: true
    focus: true
    padding: 0
    anchors.centerIn: Overlay.overlay
    parent: Overlay.overlay
    width: Theme.popupWidth(Theme.px(580), Overlay.overlay)
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    closePolicy: Popup.NoAutoClose
    Overlay.onPressed: if (PopupStack.isTopmost(root, Overlay.overlay)
        && PopupStack.pressedOutside(root, AppController.lastPressGlobalPos())) root.dismissTop()
    Overlay.modal: ModalScrim {}
    background: ModalSurface {}

    signal noticeRequested(string text)
    property bool withDiagnostics: false
    property bool withTitles: false
    property bool failed: false
    property bool opening: false
    property string owner: ""
    property string ownerKey: ""
    property var drafts: ({})
    property string originalDiagnostics: ""
    property string originalTitles: ""
    property bool readTitles: false
    property bool readDiagnostics: false
    readonly property string preview: [message.value, withDiagnostics ? diagnostics.value : "",
                                        withTitles ? titles.value : ""].filter(s => s.trim().length).join("\n\n")
    readonly property bool fits: AppController.issueReportFits(root.preview)
    readonly property bool current: root.owner.length > 0 && root.owner === AppController.activeProfileId
    onPreviewChanged: root.failed = false
    function showNow() {
        if (root.visible) return;
        root.owner = AppController.activeProfileId;
        const profile = AppController.profileById(root.owner);
        root.ownerKey = JSON.stringify([root.owner, String(profile.createdAt || "")]);
        message.value = root.drafts[root.ownerKey] || "";
        root.failed = false;
        root.opening = false;
        root.resetExtras();
        root.open();
    }
    function resetExtras() {
        root.withDiagnostics = false;
        root.withTitles = false;
        root.readDiagnostics = false;
        root.readTitles = false;
        diagnostics.value = "";
        titles.value = "";
        root.originalDiagnostics = "";
        root.originalTitles = "";
    }
    // Keep only the user's message for this session. Diagnostics and task
    // titles always require a new opt-in. Warn before dropping manual edits.
    function dismissTop() {
        if (!root.opened || discardExtras.visible) return false;
        if (diagnostics.value !== root.originalDiagnostics || titles.value !== root.originalTitles)
            discardExtras.open();
        else root.close();
        return true;
    }
    onOpened: {
        reportScroll.contentItem.contentY = 0;
        message.edit();
    }
    onAboutToHide: {
        if (root.ownerKey) {
            if (message.value.trim()) root.drafts[root.ownerKey] = message.value;
            else delete root.drafts[root.ownerKey];
        }
        discardExtras.close();
    }
    onClosed: {
        root.resetExtras();
        message.value = "";
    }
    SmallDialog {
        id: discardExtras
        objectName: "report-extras-discard"
        title: I18n.t("report.extraDiscard")
        fact: I18n.t("report.extraLocal")
        onOpened: keepEditing.forceActiveFocus(Qt.TabFocusReason)
        onAccepted: discardExtras.close()
        buttons: [
            PillButton { id: keepEditing; text: I18n.t("common.cancel"); onClicked: discardExtras.close() },
            PillButton {
                objectName: "report-extra-discard-button"
                text: I18n.t("report.discardExtras")
                danger: true
                onClicked: {
                    if (!discardExtras.opened) return;
                    discardExtras.close();
                    root.close();
                }
            }
        ]
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            if (root.owner === AppController.activeProfileId) return;
            root.close();
            message.value = "";
            root.resetExtras();
        }
    }

    component Part: ScrollView {
        id: part
        property alias value: field.text
        property alias hint: field.placeholderText
        property alias name: field.objectName
        required property string label
        property bool mono: false
        function edit() { field.forceActiveFocus(Qt.TabFocusReason); }
        Layout.fillWidth: true
        Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
        Layout.preferredHeight: Math.max(Theme.px(84), Math.min(field.implicitHeight + 2, Theme.px(166)))
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        clip: true
        background: Rectangle {
            radius: Theme.radiusMd
            color: field.activeFocus ? Theme.panel : Theme.panel2
            border.color: field.activeFocus ? Theme.accent : Theme.fieldBorder
        }
        TextArea {
            id: field
            Accessible.name: part.label
            ContextMenu.menu: TextEditMenu { editor: field }
            textFormat: TextEdit.PlainText
            wrapMode: TextEdit.Wrap
            selectByMouse: true
            color: Theme.text
            placeholderTextColor: Theme.textDim
            font.family: part.mono ? Theme.fontMono : Theme.fontUi
            font.pixelSize: part.mono ? Theme.fsSm : Theme.fsMd
            padding: Theme.spMd
            background: null
            Keys.onPressed: e => {
                if (DesktopKeys.atEdge(field, e)) return;
                if (e.key === Qt.Key_Tab || e.key === Qt.Key_Backtab) {
                    const forward = e.key === Qt.Key_Tab && !(e.modifiers & Qt.ShiftModifier);
                    field.nextItemInFocusChain(forward).forceActiveFocus(forward ? Qt.TabFocusReason : Qt.BacktabFocusReason);
                    e.accepted = true;
                }
            }
        }
    }

    contentItem: ColumnLayout {
        spacing: Theme.spMd
        Keys.onShortcutOverride: event => { if (event.key === Qt.Key_Escape) event.accepted = true; }
        Keys.onEscapePressed: event => { if (!event.isAutoRepeat) root.dismissTop(); }
        ScrollView {
            id: reportScroll
            objectName: "report-issue-scroll"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: form.implicitHeight + Theme.inset
            contentWidth: availableWidth
            contentHeight: form.implicitHeight + Theme.inset
            clip: true
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            function reveal() {
                if (!root.opened || height <= 0) return;
                let item = reportScroll.Window.activeFocusItem;
                while (item && item.parent !== form) item = item.parent;
                if (!item || !item.visible) return;
                const flick = contentItem as Flickable;
                if (!flick) return;
                const top = item.mapToItem(flick.contentItem, 0, 0).y;
                const y = flick.contentY;
                const bottom = top + Math.min(item.height, height - 2 * Theme.spSm);
                flick.contentY = Math.max(0, Math.min(flick.contentHeight - height,
                    top - Theme.spSm, Math.max(y, bottom + Theme.spSm - height)));
            }
            onHeightChanged: if (root.opened) Qt.callLater(reportScroll.reveal)
            Connections {
                target: reportScroll.Window.window
                function onActiveFocusItemChanged() { if (root.opened) Qt.callLater(reportScroll.reveal); }
            }
            ColumnLayout {
                id: form
                y: Theme.inset
                width: reportScroll.availableWidth
                spacing: Theme.spMd
                Text {
                    Layout.fillWidth: true
                    Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
                    textFormat: Text.PlainText
                    text: I18n.t("report.title")
                    Accessible.role: Accessible.Heading
                    Accessible.name: text
                    wrapMode: Text.Wrap
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsLg
                    font.weight: Theme.fwHeading
                }
                Part {
                    id: message
                    name: "report-issue-preview"
                    label: I18n.t("report.title")
                    hint: I18n.t("report.placeholder")
                }
                Check {
                    objectName: "report-issue-diag"
                    text: I18n.t("report.diag")
                    checked: root.withDiagnostics
                    onToggled: {
                        if (!root.current) return;
                        if (!root.readDiagnostics) {
                            root.originalDiagnostics = AppController.issueReportBody();
                            diagnostics.value = root.originalDiagnostics;
                            root.readDiagnostics = true;
                        }
                        root.withDiagnostics = !root.withDiagnostics;
                    }
                }
                Part {
                    id: diagnostics
                    name: "report-issue-log"
                    label: I18n.t("report.diag")
                    mono: true
                    visible: root.withDiagnostics
                }
                Check {
                    objectName: "report-issue-titles"
                    text: I18n.t("report.titles").arg(AppController.profileById(root.owner).name || root.owner)
                    checked: root.withTitles
                    onToggled: {
                        if (!root.current) return;
                        if (!root.readTitles) {
                            const list = AppController.todayData(AppController.today, false).inProgress || [];
                            root.originalTitles = list.length ? I18n.t("report.titlesHead") + "\n"
                                + list.map(t => "- " + (t.title || t.id)).join("\n") : "";
                            titles.value = root.originalTitles;
                            root.readTitles = true;
                        }
                        root.withTitles = !root.withTitles;
                    }
                }
                Part {
                    id: titles
                    name: "report-issue-task-list"
                    label: I18n.t("report.titlesHead")
                    hint: I18n.t("report.noTitles")
                    visible: root.withTitles
                }
            }
        }
        Text {
            objectName: "report-issue-warning"
            Layout.fillWidth: true
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            text: root.failed ? I18n.t("report.failed") : !root.fits ? I18n.t("report.long")
                : root.preview.length ? I18n.t("report.review") : I18n.t("report.local")
            color: root.failed || !root.fits ? Theme.warning : Theme.textMuted
            lineHeight: 1.12
            Accessible.role: root.failed || !root.fits ? Accessible.AlertMessage : Accessible.StaticText
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        DialogFooter {
            Layout.fillWidth: true
            topGap: 0
            PillButton {
                text: I18n.t("common.close")
                onClicked: root.dismissTop()
            }
            PillButton {
                objectName: "report-issue-copy"
                text: I18n.t("report.copy")
                enabled: root.current && root.preview.length > 0
                onClicked: {
                    AppController.copyToClipboard(root.preview);
                    root.noticeRequested(I18n.t("report.copied"));
                }
            }
            PillButton {
                objectName: "report-issue-open"
                text: I18n.t("report.open")
                primary: true
                solid: Style.fills
                enabled: root.current && root.fits && root.preview.length > 0 && !root.opening
                onClicked: {
                    if (!enabled) return;
                    root.opening = true;
                    if (AppController.openIssueReport(root.preview)) {
                        root.close();
                    } else {
                        root.failed = true;
                        root.opening = false;
                    }
                }
            }
        }
    }

    component Check: Item {
        id: chk
        property string text: ""
        property bool checked: false
        signal toggled()
        Layout.fillWidth: true
        Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
        implicitHeight: Math.max(Theme.px(28), label.implicitHeight)
        Rectangle {
            id: box
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.px(16); height: width
            radius: Theme.px(4)
            color: chk.checked ? Theme.accent : "transparent"
            border.width: 1
            border.color: chk.checked ? Theme.accent : Theme.borderStrong
            Icon {
                anchors.centerIn: parent
                visible: chk.checked
                name: "check"
                size: Theme.px(12)
                color: Theme.textOn(box.color)
            }
        }
        Text {
            id: label
            anchors.left: box.right; anchors.leftMargin: Theme.spMd
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: chk.text
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            wrapMode: Text.Wrap
        }
        ClickArea {
            label: chk.text
            role: Accessible.CheckBox
            checked: chk.checked
            showTip: false
            onActivated: chk.toggled()
        }
    }
}
