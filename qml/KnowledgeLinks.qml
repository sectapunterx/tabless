pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import TodoCpp

// Shared by notes, Docs and task editors. A task may belong to a different
// profile. A note may have namesakes in several folders or linked vaults.
Item {
    id: router
    property bool fromNote: false
    property string documentId: ""
    readonly property string source: JSON.stringify([AppController.activeProfileId, fromNote, documentId])
    onSourceChanged: {
        if (noteTargetPicker && noteTargetPicker.visible) noteTargetPicker.close();
        if (missingLinkPopup && missingLinkPopup.visible) missingLinkPopup.close();
    }

    signal taskFound(var row)
    signal noteFound(var hit)
    signal createRequested(string address)

    function tryTask(key: string) : bool {
        const hits = AppController.noteTaskTargets([key]);
        if (!hits.length) return false;
        if (hits.length === 1 && hits[0].profileId === AppController.activeProfileId) router.taskFound(hits[0]);
        else noteTargetPicker.choose({ choices: hits });
        return true;
    }

    function follow(address: string) : void {
        const hit = AppController.resolveNoteLink(address, router.fromNote);
        if (hit.kind === "ambiguous") {
            noteTargetPicker.choose(hit);
            return;
        }
        if (hit.kind === "note" || hit.kind === "heading") {
            if (hit.sourceLine === -1) AppController.showToast(I18n.t("notes.incident.moved"));
            router.noteFound(hit);
            return;
        }
        if (address.trim().startsWith("id:")) {
            AppController.showToast(I18n.t("notes.incident.missing"));
            return;
        }
        if (router.tryTask(address.split("|")[0].trim())) return;
        if (address.trim().startsWith("#")) {
            AppController.showToast(I18n.t("notes.link.noNote").arg(address));
            return;
        }
        missingLinkPopup.openFor(address);
    }

    Popup {
        id: noteTargetPicker
        objectName: "note-target-picker"
        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Theme.popupWidth(Theme.px(580), parent)
        height: Math.min(choices.contentHeight + 2 * padding, parent ? parent.height * 0.7 : Theme.px(380))
        focus: true
        modal: true
        padding: Theme.spSm
        closePolicy: Popup.CloseOnPressOutside | Popup.CloseOnEscape
        background: PopupSurface {}
        property string heading: ""
        property string origin: ""
        function pick(row) {
            if (!noteTargetPicker.visible) return;
            noteTargetPicker.close();
            if (!row || noteTargetPicker.origin !== router.source) return;
            if (row.profileId) router.taskFound(row);
            else router.follow("id:" + row.id + (noteTargetPicker.heading ? "#" + noteTargetPicker.heading : ""));
        }
        function choose(hit) {
            noteTargetPicker.origin = router.source;
            noteTargetPicker.heading = hit.heading || "";
            choices.model = hit.choices;
            choices.currentIndex = 0;
            noteTargetPicker.open();
        }
        onOpened: choices.forceActiveFocus(Qt.TabFocusReason)
        contentItem: ListView {
            id: choices
            clip: true
            keyNavigationWraps: true
            Keys.onReturnPressed: event => { if (!event.isAutoRepeat) noteTargetPicker.pick(choices.model[choices.currentIndex]); }
            Keys.onEnterPressed: event => { if (!event.isAutoRepeat) noteTargetPicker.pick(choices.model[choices.currentIndex]); }
            ScrollBar.vertical: ThinScrollBar {}
            delegate: Rectangle {
                id: option
                required property var modelData
                required property int index
                width: choices.width
                height: Math.max(Theme.px(55), rowText.implicitHeight + 2 * Theme.spSm)
                radius: Theme.radiusSm
                color: ListView.isCurrentItem || chooseLink.hovered ? Theme.rowHighlight : "transparent"
                Column {
                    id: rowText
                    anchors.verticalCenter: parent.verticalCenter
                    x: Theme.spMd
                    width: parent.width - 2 * Theme.spMd
                    Text {
                        width: parent.width
                        textFormat: Text.PlainText
                        text: option.modelData.title + " · " + (option.modelData.key || option.modelData.id)
                        font.pixelSize: Theme.fsMd
                        color: Theme.text
                        elide: Text.ElideMiddle
                    }
                    Text {
                        width: parent.width
                        textFormat: Text.PlainText
                        text: option.modelData.folder || "/"
                        font.pixelSize: Theme.fsSm
                        color: Theme.textMuted
                        elide: Text.ElideMiddle
                    }
                }
                ClickArea {
                    id: chooseLink
                    label: option.modelData.title + " " + (option.modelData.key || option.modelData.id)
                           + " " + (option.modelData.folder || "/")
                    onActivated: noteTargetPicker.pick(option.modelData)
                }
            }
        }
    }

    Dialog {
        PopupArrival { popup: missingLinkPopup }
        id: missingLinkPopup
        objectName: "missing-link"
        property string wanted: ""
        property string origin: ""
        modal: true
        focus: true
        Overlay.modal: ModalScrim {}
        anchors.centerIn: Overlay.overlay
        parent: Overlay.overlay
        padding: Theme.inset
        margins: Theme.spSm
        width: Theme.popupWidth(Theme.px(440), Overlay.overlay)
        // A simultaneous resize and zoom changes both the footer's wrapping
        // and the label's line breaks. Measure after layout, never from the
        // dialog's height binding while Controls is resizing its children.
        property real measuredHeight: 0
        height: Theme.popupHeight(measuredHeight, parent)
        function measure() {
            measuredHeight = implicitHeaderHeight + implicitFooterHeight
                + 2 * (padding + spacing) + missingText.implicitHeight;
        }
        onAboutToShow: measure()
        onOpened: measure()
        onImplicitHeaderHeightChanged: if (visible) Qt.callLater(missingLinkPopup.measure)
        onImplicitFooterHeightChanged: if (visible) Qt.callLater(missingLinkPopup.measure)
        onPaddingChanged: if (visible) Qt.callLater(missingLinkPopup.measure)
        onSpacingChanged: if (visible) Qt.callLater(missingLinkPopup.measure)
        title: I18n.t("notes.link.missingTitle")
        header: DialogHeader { text: missingLinkPopup.title }

        function openFor(target) {
            missingLinkPopup.origin = router.source;
            missingLinkPopup.wanted = target;
            missingBody.contentY = 0;
            missingLinkPopup.open();
            missingBody.forceActiveFocus();
        }
        function create() {
            if (!missingLinkPopup.visible) return;
            missingLinkPopup.close();
            if (missingLinkPopup.origin === router.source) router.createRequested(missingLinkPopup.wanted);
        }

        background: ModalSurface {}

        // Enter writes the note, as the primary button says; it needed the
        // mouse (KNOW-9).
        contentItem: Flickable {
            id: missingBody
            focus: true
            Keys.onReturnPressed: event => { if (!event.isAutoRepeat) missingLinkPopup.create(); }
            Keys.onEnterPressed: event => { if (!event.isAutoRepeat) missingLinkPopup.create(); }
            contentHeight: missingText.implicitHeight
            contentWidth: width
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            ScrollBar.vertical: ThinScrollBar {}
            Text {
                id: missingText
                width: Math.max(0, missingLinkPopup.width - 2 * missingLinkPopup.padding - Theme.spSm)
                onImplicitHeightChanged: if (missingLinkPopup.visible) Qt.callLater(missingLinkPopup.measure)
                textFormat: Text.PlainText
                text: I18n.t("notes.link.missingBody").arg(missingLinkPopup.wanted)
                color: Theme.textMuted
                font.pixelSize: Theme.fsMd
                wrapMode: Text.Wrap
            }
        }

        footer: DialogFooter {
            topGap: Theme.spMd
            PillButton { text: I18n.t("common.cancel"); onClicked: missingLinkPopup.close() }
            PillButton {
                objectName: "missing-link-create"
                text: I18n.t("notes.link.create")
                primary: true
                onClicked: missingLinkPopup.create()
            }
        }
    }
}
