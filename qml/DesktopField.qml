import QtQuick
import QtQuick.Controls.Basic as QQC
import TodoCpp

// The attached menu is deferred until the first request. The shared menu
// also protects passwords and honours read-only fields.
QQC.TextField {
    id: field
    selectByMouse: true
    property bool _menuActive: false
    persistentSelection: _menuActive
    QQC.ContextMenu.menu: TextEditMenu {
        editor: field
        onAboutToShow: field._menuActive = true
        onClosed: field._menuActive = false
    }
}
