pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "DesktopKeys.js" as DesktopKeys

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
    width: Theme.popupWidth(Theme.px(554), Overlay.overlay)
    height: Theme.popupHeight(form.implicitHeight + 2 * Theme.inset, Overlay.overlay)
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    Overlay.modal: ModalScrim {}
    background: ModalSurface {}

    signal noticeRequested(string text)
    property bool withDiagnostics: false
    property bool withTitles: false
    property bool failed: false
    property bool opening: false
    property string owner: ""
    property bool readTitles: false
    property bool readDiagnostics: false
    readonly property string preview: [message.value, withDiagnostics ? diagnostics.value : "",
                                        withTitles ? titles.value : ""].filter(s => s.trim().length).join("\n\n")
    readonly property bool fits: AppController.issueReportFits(root.preview)
    readonly property bool current: root.owner.length > 0 && root.owner === AppController.activeProfileId
    function showNow() {
        if (root.visible) return;
        if (root.owner !== AppController.activeProfileId) message.value = "";
        root.owner = AppController.activeProfileId;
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
    }
    onOpened: {
        reportScroll.contentItem.contentY = 0;
        message.edit();
    }
    onClosed: root.resetExtras()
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
            background: Rectangle {
                radius: Theme.radiusMd
                color: "transparent"
                border.width: 1
                border.color: field.activeFocus ? Theme.accent : Theme.fieldBorder
            }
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

    contentItem: ScrollView {
        id: reportScroll
        contentWidth: availableWidth
        contentHeight: form.implicitHeight + 2 * Theme.inset
        clip: true
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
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
                        diagnostics.value = AppController.issueReportBody();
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
                        titles.value = list.length ? I18n.t("report.titlesHead") + "\n"
                            + list.map(t => "- " + (t.title || t.id)).join("\n") : "";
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
            Text {
                objectName: "report-issue-warning"
                Layout.fillWidth: true
                Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                text: root.failed ? I18n.t("report.failed") : !root.fits ? I18n.t("report.long")
                    : root.preview.length ? I18n.t("report.review") : I18n.t("report.local")
                color: root.failed || !root.fits ? Theme.warning : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
            Flow {
                Layout.fillWidth: true
                Layout.topMargin: Theme.spSm
                Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
                spacing: Theme.spSm
                PillButton {
                    objectName: "report-issue-open"
                    text: I18n.t("report.open")
                    primary: true
                    solid: Style.fills
                    enabled: root.current && root.fits && !root.opening
                    onClicked: {
                        if (!enabled) return;
                        root.opening = true;
                        if (AppController.openIssueReport(root.preview)) {
                            message.value = "";
                            root.close();
                        } else {
                            root.failed = true;
                            root.opening = false;
                        }
                    }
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
                    text: I18n.t("common.close")
                    onClicked: root.close()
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
        implicitHeight: Math.max(box.height, label.implicitHeight)
        Rectangle {
            id: box
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.px(14); height: width
            radius: Theme.radiusSm
            color: chk.checked ? Theme.accent : "transparent"
            border.width: 1
            border.color: chk.checked ? Theme.accent : Theme.borderStrong
            Icon {
                anchors.centerIn: parent
                visible: chk.checked
                name: "check"
                size: Theme.px(10)
                color: Theme.bg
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
            font.pixelSize: Theme.fsSm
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
