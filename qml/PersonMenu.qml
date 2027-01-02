pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "Mention.js" as Mention

// Copying a handle or reading its tooltip doesn't require a visible menu.
// Keep those actions available even before the first context click.
Loader {
    id: host
    active: false
    visible: false
    property bool viewActive: true
    onViewActiveChanged: if (!host.viewActive && host.popup) host.popup.close()
    // Off where the linked tasks are already in view (the people dialog).
    property bool showLinks: true
    // "Готово" (Del): off the list of who to write to, in the sidebar.
    property bool showDone: false

    signal editRequested(string id)
    signal linksRequested(string id)
    readonly property ContactActions popup: host.item as ContactActions
    readonly property bool showing: !!host.popup && (host.popup.visible || host.popup.confirmation.visible)

    function menuKey(e) {
        return e.key === Qt.Key_Menu || (e.key === Qt.Key_F10 && (e.modifiers & Qt.ShiftModifier));
    }
    function openFor(p, anchor) {
        // The stored person: a row's map may not carry the role.
        if (!host.viewActive || !p || !p.id || (p._profileId && p._profileId !== AppController.activeProfileId)) return;
        const person = AppController.personById(p.id);
        if (!person.id) return;
        host.active = true;
        const menu = host.popup;
        if (!menu) return;
        menu.person = person;
        // A contact row can be recycled while the menu returns focus.
        // Keep the popup parented to the view, just like a meeting menu.
        if (anchor && menu.parent) {
            const point = anchor.mapToItem(menu.parent, Theme.spMd, anchor.height);
            menu.popup(point.x, point.y);
        } else menu.popup();
    }
    function stillCurrent(p) {
        const now = p && p.id ? AppController.personById(p.id) : {};
        if (now.id && ["_profileId", "name", "state", "role", "question", "replyOwed"].every(k => p[k] === now[k])
                && String(p.stateAt || "") === String(now.stateAt || "")) return true;
        AppController.showToast(I18n.t("person.staleQuestion"));
        return false;
    }
    // Use the same profile-local identity as @ in a note. A display name,
    // duplicated login or copied reminder is not proof of a chat account.
    function mention(p) {
        if (!p || !p.id || p._profileId !== AppController.activeProfileId) return "";
        if (AppController.personIdForHandle(p.id) === p.id) return "@" + p.id;
        const token = Mention.personToken(AppController, p.name, p.id);
        return token && AppController.personIdForHandle(token) === p.id ? "@" + token : "";
    }
    function copyLabel(p) {
        const ref = host.mention(p);
        return ref ? I18n.t("people.copyMention").arg(ref) : I18n.t("people.copyName");
    }
    function copyContact(p) {
        if (!host.stillCurrent(p)) return;
        const value = host.mention(p) || p.name;
        if (!value) return;
        AppController.copyToClipboard(value);
        AppController.showToast(I18n.t("keys.copied").arg(value));
    }

    sourceComponent: ContactActions {}
    component ContactActions: AppMenu {
        id: menu
        parent: host.parent
        objectName: "person-menu"
        property var person: ({})

        Connections {
            target: AppController
            function onActiveProfileChanged() { confirm.close(); menu.close(); menu.person = {}; }
        }
        function valid() {
            return host.stillCurrent(menu.person);
        }
        readonly property SmallDialog confirmation: SmallDialog {
            id: confirm
            objectName: "person-delete-confirm"
            parent: QQC.Overlay.overlay
            preferredWidth: Theme.px(476)
            title: I18n.t("people.confirmDelete")
            factColor: Theme.textMuted
            fact: [menu.person.name, menu.person.id ? "@" + menu.person.id : "", menu.person.question].filter(Boolean).join(" · ")
            onOpened: keep.forceActiveFocus(Qt.TabFocusReason)
            buttons: [
                PillButton {
                    objectName: "person-delete-accept"
                    text: I18n.t("people.menu.delete")
                    danger: true
                    onClicked: {
                        confirm.close();
                        if (menu.valid()) AppController.deletePerson(menu.person.id);
                    }
                },
                PillButton {
                    id: keep
                    text: I18n.t("common.cancel")
                    primary: true
                    onClicked: confirm.close()
                }
            ]
        }

        AppMenuHeader {
            text: (menu.person.name || "") + ((menu.person.role || "").length ? " · " + menu.person.role : "")
        }
        // The moves from where they are (dogfood 2026-10-20): "Написал" starts
        // the wait, "Ответил" ends it, "Написать снова" goes back.
        AppMenuItem {
            objectName: "person-menu-wrote"
            visible: menu.person.state !== "pinged" && menu.person.state !== "replied"
            height: visible ? implicitHeight : 0
            text: I18n.t(menu.person.replyOwed ? "people.answered" : "people.localWrite")
            onTriggered: if (menu.valid()) AppController.setPersonState(menu.person.id, "pinged")
        }
        AppMenuItem {
            objectName: "person-menu-written"
            visible: menu.person.state === "todo" && !menu.person.replyOwed
            height: visible ? implicitHeight : 0
            text: I18n.t("people.localDone")
            onTriggered: if (menu.valid()) AppController.finishWriting(menu.person.id, menu.person._profileId)
        }
        AppMenuItem {
            objectName: "person-menu-owed"
            visible: menu.person.state === "todo"
            height: visible ? implicitHeight : 0
            text: I18n.t(menu.person.replyOwed ? "people.markQuestion" : "people.markOwed")
            onTriggered: if (menu.valid()) AppController.setReplyOwed(menu.person.id, menu.person._profileId, !menu.person.replyOwed)
        }
        AppMenuItem {
            objectName: "person-menu-replied"
            visible: menu.person.state === "pinged"
            height: visible ? implicitHeight : 0
            text: I18n.t("people.gotReply")
            onTriggered: if (menu.valid()) AppController.setPersonState(menu.person.id, "replied")
        }
        AppMenuItem {
            objectName: "person-menu-again"
            visible: menu.person.state === "pinged" || menu.person.state === "replied"
            height: visible ? implicitHeight : 0
            text: I18n.t("people.dialog.again")
            onTriggered: if (menu.valid()) AppController.setPersonState(menu.person.id, "todo")
        }
        AppMenuItem {
            objectName: "person-menu-done"
            visible: host.showDone && menu.person.state !== undefined && menu.person.state !== "idle"
            height: visible ? implicitHeight : 0
            text: I18n.t("pings.menu.done")
            keyText: "Del"
            onTriggered: if (menu.valid()) AppController.donePersonPing(menu.person.id)
        }
        AppMenuItem {
            objectName: "person-menu-defer"
            visible: !!menu.person.canDefer
            height: visible ? implicitHeight : 0
            text: I18n.t("people.remindNext")
            onTriggered: if (menu.valid()) AppController.deferPing(menu.person.id, menu.person._profileId)
        }
        AppMenuItem {
            objectName: "person-menu-edit"
            text: I18n.t("people.menu.edit")
            onTriggered: if (menu.valid()) host.editRequested(menu.person.id)
        }
        AppMenuItem {
            objectName: "person-menu-copy"
            text: host.copyLabel(menu.person)
            keyText: AppController.keyText("Ctrl+C")
            onTriggered: host.copyContact(menu.person)
        }
        AppMenuItem {
            objectName: "person-menu-links"
            visible: host.showLinks
            height: visible ? implicitHeight : 0
            text: I18n.t("people.dialog.tasks")
            onTriggered: if (menu.valid()) host.linksRequested(menu.person.id)
        }
        AppMenuSeparator {}
        AppMenuItem {
            objectName: "person-menu-delete"
            text: I18n.t("people.menu.deletePerson")
            danger: true
            onTriggered: if (menu.valid()) confirm.open()
        }
    }
}
