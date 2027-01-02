pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// A menu or dialog lives with its host. The first request builds it
// synchronously so the same click or key can open it and transfer focus.
// Looking up its state or closing a screen never constructs the popup.
QtObject {
    id: slot
    required property Item host
    required property Component factory
    property var instance: null
    readonly property bool opened: !!instance && instance.opened
    readonly property bool visible: !!instance && instance.visible

    function obtain(): var {
        if (!instance) instance = factory.createObject(slot.host);
        return instance;
    }
    function close() {
        if (instance) instance.close();
    }
    function showAt(anchor: Item) {
        const menu = slot.obtain();
        if (menu) menu.popup(anchor, 0, anchor.height + Theme.spXs);
    }
}
