pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import TodoCpp

// Resolve drafts first. Once here, close only on a durable save or a separate,
// deliberate discard. An update is never allowed to discard the current work.
Popup {
    id: guard
    objectName: "exit-guard"
    property bool installing: false
    property bool waiting: false
    property bool failed: false
    property bool showProgress: false
    signal proceed()
    signal restore()
    signal exportCopy()

    function start(install: bool) : void {
        if (waiting) return;
        installing = install;
        waiting = true;
        failed = false;
        showProgress = false;
        open();
        patience.restart();
        AppController.prepareExit(install);
    }

    function finish(ready: bool, unsaved: bool) : void {
        if (!waiting) return;
        patience.stop();
        waiting = false;
        if (ready) {
            close();
            proceed();
            return;
        }
        restore();
        if (!unsaved) {
            close();
            return;
        }
        failed = true;
        retry.forceActiveFocus(Qt.TabFocusReason);
    }

    Connections {
        target: AppController
        function onExitPrepared(ready: bool, unsaved: bool) { guard.finish(ready, unsaved); }
    }
    Timer {
        id: patience
        interval: 180
        onTriggered: guard.showProgress = true
    }
    modal: true
    focus: true
    closePolicy: waiting ? Popup.NoAutoClose : Popup.CloseOnEscape
    parent: Overlay.overlay
    anchors.centerIn: parent
    margins: Theme.spSm
    width: Theme.popupWidth(454, Overlay.overlay)
    padding: Theme.inset
    Overlay.modal: ModalScrim { visible: guard.showProgress || guard.failed }
    background: ModalSurface { visible: guard.showProgress || guard.failed }
    contentItem: ColumnLayout {
        spacing: Theme.spMd
        Text {
            visible: guard.failed || guard.showProgress
            Layout.fillWidth: true
            textFormat: Text.PlainText
            color: Theme.text
            text: guard.failed ? I18n.t("exit.failed")
                : I18n.t(guard.installing ? "exit.updating" : "exit.saving")
            font.pixelSize: Theme.fsLg
            font.weight: Theme.fwHeading
            wrapMode: Text.Wrap
        }
        Text {
            visible: guard.failed
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t(guard.installing ? "exit.installBlocked" : "exit.protectEdits")
            color: Theme.textMuted
            font.pixelSize: Theme.fsMd
            wrapMode: Text.Wrap
        }
        Flow {
            visible: guard.failed
            Layout.fillWidth: true
            Layout.preferredHeight: childrenRect.height
            spacing: Theme.spSm
            PillButton {
                id: retry
                objectName: "exit-try-again"
                primary: true
                text: I18n.t("exit.retry")
                onClicked: guard.start(guard.installing)
            }
            PillButton {
                objectName: "exit-stay"
                text: I18n.t("exit.stay")
                onClicked: guard.close()
            }
            PillButton {
                objectName: "exit-export"
                text: I18n.t("exit.export")
                onClicked: {
                    guard.close();
                    guard.exportCopy();
                }
            }
            PillButton {
                objectName: "exit-discard"
                visible: !guard.installing
                text: I18n.t("exit.discard")
                danger: true
                onClicked: {
                    if (!guard.failed || guard.installing || guard.waiting) return;
                    guard.close();
                    guard.proceed();
                }
            }
        }
    }
}
