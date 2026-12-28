pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp

// Modal dialog for creating an issue or subtask directly in a connected
// tracker where opt-in writeCreate is enabled.
Popup {
    id: root
    objectName: "create-in-tracker-dialog"
    PopupArrival { popup: root }

    modal: true
    Overlay.modal: ModalScrim {}
    focus: true
    anchors.centerIn: Overlay.overlay
    parent: Overlay.overlay
    padding: 0
    margins: Theme.spSm
    width: Theme.popupWidth(520, Overlay.overlay)
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

    property string providerId: ""
    property string project: ""
    property string parentId: ""
    property string initialTitle: ""
    property string initialBody: ""
    property bool _busy: false
    property string _error: ""

    readonly property var eligibleProviders: {
        const out = [];
        const cat = AppController.integrationCatalog();
        for (let i = 0; i < cat.length; i++) {
            const p = cat[i];
            if (p.createsIssues && AppController.trackerCreateIssueEnabled(String(p.id))) {
                out.push(p);
            }
        }
        return out;
    }

    function openFor(taskTitle, taskBody, preferredProvider, preferredProject, preferredParent) {
        root._error = "";
        root._busy = false;
        titleField.text = String(taskTitle || "");
        bodyField.text = String(taskBody || "");
        projectField.text = String(preferredProject || "");
        parentField.text = String(preferredParent || "");
        labelsField.text = "";
        if (preferredProvider && AppController.trackerCreateIssueEnabled(preferredProvider)) {
            root.providerId = preferredProvider;
        } else if (root.eligibleProviders.length > 0) {
            root.providerId = String(root.eligibleProviders[0].id);
        } else {
            root.providerId = "";
        }
        root.open();
        titleField.forceActiveFocus();
    }

    Connections {
        target: AppController
        function onTrackerIssueCreated(pid, ok, error, extId, url) {
            if (!root._busy || pid !== root.providerId) return;
            root._busy = false;
            if (ok) {
                root.close();
            } else {
                root._error = error || I18n.t("tracker.create.failed");
            }
        }
    }

    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: Theme.spMd

        DialogHeader {
            Layout.fillWidth: true
            text: I18n.t("tracker.create.title")
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Theme.inset
            Layout.rightMargin: Theme.inset
            spacing: Theme.spSm

            Text {
                visible: root.eligibleProviders.length === 0
                Layout.fillWidth: true
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                text: I18n.t("tracker.create.noneEnabled")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }

            RowLayout {
                Layout.fillWidth: true
                visible: root.eligibleProviders.length > 1
                spacing: Theme.spSm
                Repeater {
                    model: root.eligibleProviders
                    delegate: PillButton {
                        required property var modelData
                        readonly property bool active: root.providerId === String(modelData.id)
                        text: String(modelData.name)
                        primary: active
                        onClicked: root.providerId = String(modelData.id)
                    }
                }
            }

            DialogField {
                label: I18n.t("tracker.create.project")
                QQC.TextField {
                    id: projectField
                    objectName: "create-tracker-project"
                    Layout.fillWidth: true
                    placeholderText: "PROJ / owner/repo / ENG"
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fsSm
                }
            }

            DialogField {
                label: I18n.t("tracker.create.summary")
                QQC.TextField {
                    id: titleField
                    objectName: "create-tracker-title"
                    Layout.fillWidth: true
                    placeholderText: I18n.t("tracker.create.summaryPh")
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
            }

            DialogField {
                label: I18n.t("tracker.create.body")
                QQC.TextArea {
                    id: bodyField
                    objectName: "create-tracker-body"
                    Layout.fillWidth: true
                    Layout.minimumHeight: Theme.px(96)
                    wrapMode: TextEdit.Wrap
                    textFormat: TextEdit.PlainText
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    background: Rectangle {
                        radius: Theme.radiusMd
                        color: Theme.panel2
                        border.width: 1
                        border.color: Theme.border
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spSm
                DialogField {
                    Layout.fillWidth: true
                    label: I18n.t("tracker.create.parent")
                    QQC.TextField {
                        id: parentField
                        objectName: "create-tracker-parent"
                        Layout.fillWidth: true
                        placeholderText: I18n.t("tracker.create.parentPh")
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.fsSm
                    }
                }
                DialogField {
                    Layout.fillWidth: true
                    label: I18n.t("tracker.create.labels")
                    QQC.TextField {
                        id: labelsField
                        objectName: "create-tracker-labels"
                        Layout.fillWidth: true
                        placeholderText: "bug, backend"
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                    }
                }
            }

            Text {
                objectName: "create-tracker-error"
                visible: root._error.length > 0
                Layout.fillWidth: true
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                text: root._error
                color: Theme.danger
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
        }

        DialogFooter {
            Layout.fillWidth: true
            PillButton {
                text: I18n.t("common.cancel")
                onClicked: root.close()
            }
            PillButton {
                primary: true
                text: root._busy ? I18n.t("tracker.create.creating") : I18n.t("tracker.create.submit")
                enabled: !root._busy && root.providerId.length > 0 && titleField.text.trim().length > 0
                onClicked: {
                    root._busy = true;
                    root._error = "";
                    const labels = labelsField.text.split(",").map(s => s.trim()).filter(s => s.length > 0);
                    AppController.createIssueInTracker(root.providerId,
                                                         projectField.text.trim(),
                                                         titleField.text.trim(),
                                                         bodyField.text,
                                                         parentField.text.trim(),
                                                         labels,
                                                         "");
                }
            }
        }
    }
}
