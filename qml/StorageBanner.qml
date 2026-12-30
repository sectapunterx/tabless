import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import TodoCpp

// The last save failed, or the data file was unavailable at launch.
// One way out per state. Never replace local edits by retrying a read.
Item {
    id: banner
    objectName: "storage-banner"

    // Bound to the controller; a test or a preview can set them by hand.
    property string state_: AppController.storageState
    property string reason: AppController.storageReason
    property var recovery: AppController.storageRecovery
    readonly property bool needsCopy: recovery.edited && (!recovery.key || state_ === "tooNew")

    function chooseCopy() {
        if (!recovery.busy && !copyDialog.visible) copyDialog.open();
    }

    readonly property bool shown: state_ === "writeFailed" || state_ === "unreadable" || state_ === "tooNew"

    visible: shown
    readonly property int inset: width < Theme.px(580) ? Theme.spSm : Theme.spLg
    implicitHeight: shown ? frame.implicitHeight + 2 * banner.inset : 0

    Rectangle {
        id: frame
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: banner.inset
        implicitHeight: Math.max(Theme.chipH + Theme.spLg, row.implicitHeight + 2 * Theme.spMd)
        radius: Theme.radiusMd
        // Bold says it in red; quiet in form and words.
        color: Style.urgency ? Theme.withAlpha(Theme.danger, 0.08) : Theme.workFill
        border.width: 1
        border.color: Style.urgency ? Theme.danger : Theme.workEdge

        GridLayout {
            id: row
            readonly property bool stacked: width < Theme.px(500)
            columns: stacked ? 1 : 3
            anchors.fill: parent
            anchors.topMargin: Theme.spMd
            anchors.bottomMargin: Theme.spMd
            anchors.leftMargin: Theme.spLg
            anchors.rightMargin: Theme.spMd
            columnSpacing: Theme.spLg
            rowSpacing: Theme.spSm

            Icon {
                visible: !row.stacked
                Layout.alignment: Qt.AlignVCenter
                name: "info"
                color: Style.urgency ? Theme.danger : Theme.text
            }
            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: !title.visible || width < title.implicitWidth + detail.implicitWidth + Theme.spMd ? 1 : 2
                columnSpacing: Theme.spMd
                rowSpacing: Theme.sp2xs
                Text {
                    id: title
                    objectName: "storage-banner-title"
                    // The initial read error already identifies read-only mode.
                    visible: banner.state_ === "writeFailed" || banner.recovery.edited
                    Layout.fillWidth: parent.columns === 1
                    text: banner.state_ === "writeFailed"
                          ? (banner.reason.length > 0
                             ? I18n.t("storage.strip.title").arg(banner.reason)
                             : I18n.t("storage.strip.unwritable"))
                          : I18n.t("storage.strip.readOnly")
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    font.weight: Theme.fwHeading
                }
                Text {
                    id: detail
                    objectName: "storage-banner-text"
                    Layout.fillWidth: true
                    text: banner.recovery.key ? I18n.t("storage.recovery.saved")
                          : banner.state_ === "writeFailed" ? I18n.t("storage.strip.detail")
                          : banner.needsCopy ? I18n.t("storage.recovery.saveFirst")
                          : AppController.storageMessage
                    textFormat: Text.PlainText
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    // The end says which backup is shown (PLAT-8).
                    wrapMode: Text.Wrap
                }
            }
            PillButton {
                objectName: "storage-banner-copy"
                Layout.alignment: row.stacked ? Qt.AlignLeft : Qt.AlignVCenter
                visible: banner.state_ === "writeFailed" || banner.needsCopy
                enabled: !banner.recovery.busy
                text: I18n.t("storage.strip.saveCopy")
                primary: true
                solid: Style.fills
                small: true
                onClicked: banner.chooseCopy()
            }
            PillButton {
                id: retry
                objectName: "storage-banner-retry"
                Layout.alignment: row.stacked ? Qt.AlignLeft : Qt.AlignVCenter
                visible: banner.state_ === "unreadable" && !banner.needsCopy
                enabled: !banner.recovery.busy
                text: I18n.t(banner.recovery.key ? "storage.recovery.reload" : "storage.retry")
                primary: true
                solid: Style.fills
                small: true
                onClicked: {
                    if (!banner.recovery.key) {
                        AppController.retryStorage();
                        return;
                    }
                    confirmReload.copyKey = banner.recovery.key;
                    confirmReload.copyPath = banner.recovery.path;
                    confirmReload.open();
                }
            }
        }
    }

    SmallDialog {
        id: confirmReload
        objectName: "storage-reload-confirmation"
        property string copyKey: ""
        property string copyPath: ""
        preferredWidth: Theme.px(510)
        readonly property bool sourceMatches: banner.state_ === "unreadable" && !!copyKey
               && banner.recovery.key === copyKey && banner.recovery.path === copyPath
        // Disable immediately. Defer closing, since onClosed clears both
        // members used by sourceMatches even when animations are disabled.
        onSourceMatchesChanged: if (visible && !sourceMatches) Qt.callLater(confirmReload.closeIfStale)
        function closeIfStale() {
            if (visible && !sourceMatches) close();
        }
        title: I18n.t("storage.recovery.reloadTitle")
        factColor: Theme.textMuted
        fact: I18n.t("storage.recovery.reloadBody").arg(copyPath)
        onOpened: cancelReload.forceActiveFocus(Qt.TabFocusReason)
        onClosed: {
            copyKey = "";
            copyPath = "";
            if (retry.visible && retry.enabled) retry.forceActiveFocus(Qt.TabFocusReason);
        }
        buttons: [
            PillButton {
                id: cancelReload
                objectName: "storage-reload-cancel"
                text: I18n.t("common.cancel")
                onClicked: confirmReload.close()
            },
            PillButton {
                objectName: "storage-reload-accept"
                text: I18n.t("storage.recovery.reload")
                enabled: !banner.recovery.busy && confirmReload.sourceMatches
                danger: true
                onClicked: {
                    if (!confirmReload.opened || !confirmReload.sourceMatches || banner.recovery.busy) return;
                    const proof = confirmReload.copyKey;
                    confirmReload.close();
                    AppController.retryStorage(proof);
                }
            }
        ]
    }

    FileDialog {
        id: copyDialog
        fileMode: FileDialog.SaveFile
        // Existing files are always refused, including the original state file.
        // The flag is inherited from QFileDialogOptions and missing from Qt 6.9's QML type file.
        options: FileDialog.DontConfirmOverwrite // qmllint disable missing-property
        nameFilters: ["Tabless (*.json)"]
        defaultSuffix: "json"
        title: I18n.t("storage.recovery.copyTitle")
        onAccepted: AppController.saveStateCopyTo(selectedFile)
    }
}
