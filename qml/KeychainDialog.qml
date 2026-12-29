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

    eyebrow: I18n.t("keychain.eyebrow")
    title: I18n.t(reading ? "keychain.readTitle" : "keychain.title").arg(accountName)
    fact: I18n.t(reading ? "keychain.readFact" : "keychain.fact").arg(AppController.keychainName())
    onAccepted: { retry = true; close(); }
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
            objectName: "keychain-retry"
            text: I18n.t("keychain.retry")
            primary: true
            solid: Style.fills
            onClicked: { root.retry = true; root.close(); }
        }
    ]
}
