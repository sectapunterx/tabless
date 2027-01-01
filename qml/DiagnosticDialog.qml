pragma ComponentBehavior: Bound

import QtCore
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as Native
import TodoCpp

// The recording belongs to the application, not this popup or a profile.
// Build the summary only when a stopped recording is actually viewed.
SmallDialog {
    id: root
    objectName: "diagnostic-dialog"
    parent: Overlay.overlay
    preferredWidth: Theme.px(568)
    signal reportReady()
    readonly property bool finished: Diagnostics.hasData && !Diagnostics.recording
    property var report: null
    property bool expanded: false
    property string feedback: ""
    property bool savedCopy: false
    readonly property bool failed: feedback === "diagnostics.saveFailed" || feedback === "diagnostics.startFailed"

    title: I18n.t(Diagnostics.recording ? "diagnostics.recording"
                 : root.finished ? "diagnostics.report" : "diagnostics.title")
    fact: {
        if (Diagnostics.recording) return I18n.t("diagnostics.continues");
        if (!root.report) return I18n.t("diagnostics.instructions");
        const ms = root.report.durationMs;
        const duration = ms < 1000 ? I18n.fmtMilliseconds(ms) : I18n.fmtElapsed(ms / 1000);
        return I18n.t("diagnostics.summary").arg(I18n.count(root.report.count, "diagnostics.events")).arg(duration);
    }
    factColor: Theme.textMuted
    onAboutToShow: root.loadReport()
    onOpened: root.focusAction()
    onClosed: {
        root.report = null;
        root.expanded = false;
    }

    function focusAction() {
        if (root.opened && !confirmClear.visible && !filePicker.visible)
            (primaryButton.enabled ? primaryButton : closeButton).forceActiveFocus(Qt.TabFocusReason);
    }
    function loadReport() {
        // The recorder ranks by longest call once, just as in the saved file.
        if (root.finished && !root.report) root.report = Diagnostics.summary();
    }
    function afterStop() {
        if (!root.finished) return;
        // A manual stop in the sidebar opens this same dialog immediately.
        // On timeout offer a link without interrupting the current task.
        if (!root.visible) { root.reportReady(); return; }
        root.loadReport();
        root.focusAction();
    }
    function reset() {
        root.report = null;
        root.expanded = false;
        root.feedback = "";
        root.savedCopy = false;
    }
    function perform() {
        if (!root.opened || Diagnostics.saving || filePicker.visible || confirmClear.visible) return;
        if (Diagnostics.recording) {
            Diagnostics.stop();
        } else if (root.finished) {
            filePicker.choose();
        } else if (Diagnostics.start()) {
            root.close();
        } else {
            root.feedback = "diagnostics.startFailed";
        }
    }
    function saveTo(file) {
        if (!root.finished || Diagnostics.saving) return;
        root.feedback = "";
        if (!Diagnostics.save(file)) root.feedback = "diagnostics.saveFailed";
        root.focusAction();
    }
    Connections {
        target: Diagnostics
        function onRecordingChanged() {
            if (Diagnostics.recording) root.reset();
            else Qt.callLater(root.afterStop);
        }
        function onHasDataChanged() { if (!Diagnostics.hasData) root.reset(); }
        function onSaved(ok) {
            if (ok) root.savedCopy = true;
            root.feedback = ok ? "diagnostics.saved" : "diagnostics.saveFailed";
            if (!root.visible) AppController.showToast(I18n.t(root.feedback));
        }
    }

    component Detail: Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }
    Detail {
        objectName: "diagnostic-feedback"
        visible: root.feedback.length > 0
        text: root.feedback ? I18n.t(root.feedback) : ""
        color: root.failed ? Theme.danger : Theme.text
    }
    Detail {
        objectName: "diagnostic-stop-time"
        visible: !root.finished
        text: root.visible && Diagnostics.recording
            ? I18n.t("diagnostics.remaining").arg(I18n.fmtElapsed(Diagnostics.remainingSeconds))
            : I18n.t("diagnostics.autoStop")
        font.features: Theme.tabularNums
        font.pixelSize: Theme.fsMd
        color: Theme.text
    }
    Detail {
        visible: !!root.report && root.report.dropped > 0
        text: root.report ? I18n.t("diagnostics.dropped").arg(root.report.dropped) : ""
        color: Theme.warning
    }
    ColumnLayout {
        Layout.fillWidth: true
        visible: !!root.report
        spacing: Theme.spSm
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spMd
            Detail {
                text: I18n.t(root.report && root.report.operations.length ? "diagnostics.slowest" : "diagnostics.empty")
                color: Theme.text
                font.weight: Theme.fwTitle
            }
            Detail {
                Layout.fillWidth: false
                visible: !!root.report && root.report.operations.length > 0
                text: I18n.t("diagnostics.maximum")
                color: Theme.text
                font.weight: Theme.fwTitle
            }
        }
        Repeater {
            model: !root.report ? [] : root.expanded ? root.report.operations : root.report.operations.slice(0, 5)
            delegate: ColumnLayout {
                id: row
                required property var modelData
                required property int index
                Layout.fillWidth: true
                spacing: Theme.sp2xs
                Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Theme.border }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spMd
                    SelectableText {
                        objectName: "diagnostic-operation-" + row.index
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        readonly property string titleKey: "diagnostics.operation." + row.modelData.name
                        text: I18n.hasLang(I18n.lang, titleKey) ? I18n.t(titleKey) : row.modelData.name
                        textFormat: TextEdit.PlainText
                        wrapMode: TextEdit.Wrap
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        color: Theme.text
                    }
                    Text {
                        text: I18n.fmtMilliseconds(row.modelData.maxMs)
                        textFormat: Text.PlainText
                        font.family: Theme.fontUi
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsSm
                        font.weight: Theme.fwTitle
                        color: Theme.text
                    }
                }
                Detail {
                    objectName: "diagnostic-stats-" + row.index
                    visible: row.modelData.count > 1 || row.modelData.failures > 0
                    text: {
                        const fields = [];
                        if (row.modelData.count > 1) {
                            fields.push(I18n.count(row.modelData.count, "diagnostics.calls"));
                            fields.push(I18n.t("diagnostics.total").arg(I18n.fmtMilliseconds(row.modelData.totalMs)));
                        }
                        if (row.modelData.failures) fields.push(I18n.count(row.modelData.failures, "diagnostics.failures"));
                        return fields.join(" · ");
                    }
                    color: row.modelData.failures ? Theme.warning : Theme.textDim
                }
            }
        }
        PillButton {
            objectName: "diagnostic-expand"
            visible: !!root.report && root.report.operations.length > 5
            text: root.expanded ? I18n.t("diagnostics.fewer")
                : I18n.t("diagnostics.all").arg(root.report ? root.report.operations.length : 0)
            small: true
            onClicked: root.expanded = !root.expanded
        }
    }
    ColumnLayout {
        Layout.fillWidth: true
        spacing: Theme.spXs
        Detail { text: I18n.t("diagnostics.privacy") }
        Detail { text: I18n.t("diagnostics.local") }
    }

    buttons: [
        PillButton {
            id: clearButton
            objectName: "diagnostic-clear"
            visible: root.finished
            enabled: !Diagnostics.saving && !filePicker.visible
            text: I18n.t("diagnostics.clear")
            danger: true
            onClicked: if (enabled && root.finished) confirmClear.open()
        },
        PillButton {
            id: closeButton
            objectName: "diagnostic-close"
            text: I18n.t("common.close")
            onClicked: root.close()
        },
        PillButton {
            id: primaryButton
            objectName: "diagnostic-action"
            enabled: !Diagnostics.saving && !filePicker.visible
            text: I18n.t(Diagnostics.saving ? "diagnostics.saving"
                         : Diagnostics.recording ? "diagnostics.stop"
                         : root.finished ? "diagnostics.save" : "diagnostics.start")
            primary: true
            onClicked: root.perform()
        }
    ]

    Native.FileDialog {
        id: filePicker
        title: I18n.t("diagnostics.saveTitle")
        fileMode: Native.FileDialog.SaveFile
        nameFilters: [I18n.t("diagnostics.filter")]
        defaultSuffix: "json"
        function choose() {
            const folder = String(StandardPaths.writableLocation(StandardPaths.DocumentsLocation));
            if (folder) {
                const stamp = Qt.formatDateTime(new Date(), "yyyyMMdd-HHmmss");
                selectedFile = folder.replace(/\/$/, "") + "/tabless-" + stamp + ".json";
            }
            open();
        }
        onAccepted: root.saveTo(selectedFile)
        onRejected: Qt.callLater(root.focusAction)
    }

    SmallDialog {
        id: confirmClear
        objectName: "diagnostic-confirm"
        parent: Overlay.overlay
        title: I18n.t("diagnostics.confirm")
        fact: I18n.t(root.savedCopy ? "diagnostics.keepFile" : "diagnostics.unsaved")
        onOpened: cancelClear.forceActiveFocus(Qt.TabFocusReason)
        onClosed: {
            if (!root.opened) return;
            (root.finished ? clearButton : primaryButton).forceActiveFocus(Qt.TabFocusReason);
        }
        buttons: [
            PillButton {
                objectName: "diagnostic-confirm-delete"
                danger: true
                text: I18n.t("common.delete")
                enabled: root.finished && !Diagnostics.saving
                onClicked: {
                    if (!enabled) return;
                    Diagnostics.clear();
                    confirmClear.close();
                }
            },
            PillButton {
                id: cancelClear
                objectName: "diagnostic-confirm-keep"
                primary: true
                text: I18n.t("common.cancel")
                onClicked: confirmClear.close()
            }
        ]
    }
}
