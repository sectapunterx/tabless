pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import "ArmGuard.js" as ArmGuard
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
    property var recovery: AppController.storageRecovery
    property bool showProgress: false
    signal proceed()
    signal restore()
    signal exportCopy()

    function start(install: bool) : void {
        if (waiting) return;
        armedAt = 0;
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
        (recovery.edited ? stay : retry).forceActiveFocus(Qt.TabFocusReason);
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
    closePolicy: waiting ? Popup.NoAutoClose : Popup.CloseOnEscape | Popup.CloseOnPressOutside
    property double armedAt: 0
    onClosed: {
        guard.armedAt = 0;
        disarm.stop();
    }
    Timer { id: disarm; interval: 8000; onTriggered: guard.armedAt = 0 }
    parent: Overlay.overlay
    anchors.centerIn: parent
    margins: Theme.spSm
    readonly property bool compact: !!guard.parent && (guard.parent.height < Theme.px(400)
                                                     || guard.parent.width < Theme.px(410))
    width: Theme.popupWidth(Theme.px(454), Overlay.overlay)
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    padding: guard.compact ? Theme.spMd : Theme.inset
    onAboutToShow: details.contentY = 0
    Overlay.modal: ModalScrim { visible: guard.showProgress || guard.failed }
    background: ModalSurface { visible: guard.showProgress || guard.failed }
    contentItem: ColumnLayout {
        spacing: guard.compact ? Theme.spSm : Theme.spMd
        Keys.onPressed: event => details.scrollPage(event)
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
        DialogScrollBody {
            id: details
            objectName: "exit-guard-details"
            visible: guard.failed
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: Math.ceil(details.implicitHeight)
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t(guard.recovery.key ? "exit.copied" : guard.installing ? "exit.installBlocked"
                             : guard.recovery.edited ? "exit.readOnly" : "exit.protectEdits")
                color: Theme.textMuted
                font.pixelSize: guard.compact ? Theme.fsSm : Theme.fsMd
                wrapMode: Text.Wrap
            }
        }
        Flow {
            visible: guard.failed
            Layout.fillWidth: true
            Layout.preferredHeight: implicitHeight
            spacing: Theme.spSm
            PillButton {
                id: retry
                objectName: "exit-try-again"
                visible: !guard.recovery.edited
                primary: true
                small: guard.compact
                text: I18n.t(guard.compact ? "storage.retry" : "exit.retry")
                onClicked: guard.start(guard.installing)
            }
            PillButton {
                id: stay
                objectName: "exit-stay"
                small: guard.compact
                text: I18n.t(guard.compact ? "common.cancel" : "exit.stay")
                onClicked: guard.close()
            }
            PillButton {
                objectName: "exit-export"
                small: guard.compact
                text: I18n.t("exit.export")
                onClicked: {
                    guard.close();
                    guard.exportCopy();
                }
            }
            PillButton {
                objectName: "exit-discard"
                visible: !guard.installing
                small: guard.compact
                text: I18n.t(guard.armedAt ? "exit.confirmDiscard" : "exit.discard")
                onActiveFocusChanged: if (!activeFocus) guard.armedAt = 0
                danger: true
                onClicked: {
                    if (!guard.failed || guard.installing || guard.waiting) return;
                    if (!guard.armedAt || Date.now() - guard.armedAt > 8000 || Date.now() < guard.armedAt) {
                        guard.armedAt = Date.now();
                        disarm.restart();
                        return;
                    }
                    if (ArmGuard.tooSoon(guard.armedAt)) return;
                    guard.armedAt = 0;
                    guard.close();
                    guard.proceed();
                }
            }
        }
    }
}
