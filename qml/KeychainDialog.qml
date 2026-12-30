import QtQuick
import TodoCpp

// Retry only after closing the previous card. A fast failure can then open
// a new one without the previous close handler dismissing the new problem.
SmallDialog {
    id: root
    objectName: "keychain-card"
    property string accountName: ""
    property bool reading: false
    property bool retry: false

    preferredWidth: Theme.px(520)
    factColor: Theme.textMuted
    onOpened: retryButton.forceActiveFocus(Qt.TabFocusReason)
    eyebrow: I18n.t("keychain.eyebrow")
    title: I18n.t(reading ? "keychain.readTitle" : "keychain.title").arg(accountName)
    fact: I18n.t(reading ? "keychain.readFact" : "keychain.fact").arg(AppController.keychainName())
    function retryNow() {
        if (!root.opened || root.retry) return;
        root.retry = true;
        root.close();
    }
    onAccepted: root.retryNow()
    onClosed: {
        const again = retry;
        retry = false;
        if (again) AppController.retryKeychain();
        else AppController.dismissKeychainProblem();
    }

    buttons: [
        PillButton {
            objectName: "keychain-session"
            text: I18n.t(root.reading ? "common.close" : "keychain.session")
            onClicked: root.close()
        },
        PillButton {
            id: retryButton
            objectName: "keychain-retry"
            text: I18n.t("keychain.retry")
            primary: true
            solid: Style.fills
            onClicked: root.retryNow()
        }
    ]
}
