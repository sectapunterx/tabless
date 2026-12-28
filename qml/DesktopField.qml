import QtQuick
import QtQuick.Controls.Basic as QQC
import TodoCpp

// The attached menu is deferred until the first request. The shared menu
// also protects passwords and honours read-only fields.
QQC.TextField {
    id: field
    QQC.ContextMenu.menu: TextEditMenu { editor: field }
}
