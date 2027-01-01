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
        onOpened: {
            choices.positionViewAtBeginning();
            choices.forceActiveFocus(Qt.TabFocusReason);
        }
        contentItem: ListView {
            id: choices
            objectName: "note-target-choices"
            clip: true
            keyNavigationWraps: true
            boundsBehavior: Flickable.StopAtBounds
            Accessible.role: Accessible.List
            Accessible.name: I18n.t(choices.model?.[0]?.profileId ? "notes.link.chooseTask" : "notes.link.chooseNote")
            header: Text {
                width: choices.width
                text: choices.Accessible.name
                padding: Theme.spMd
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: Theme.fwTitle
                color: Theme.textMuted
                wrapMode: Text.Wrap
            }
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Home) {
                    choices.currentIndex = 0;
                    choices.positionViewAtBeginning();
                } else if (event.key === Qt.Key_End) choices.currentIndex = choices.count - 1;
                else return;
                event.accepted = true;
            }
            Keys.onReturnPressed: event => { if (!event.isAutoRepeat) noteTargetPicker.pick(choices.model[choices.currentIndex]); }
            Keys.onEnterPressed: event => { if (!event.isAutoRepeat) noteTargetPicker.pick(choices.model[choices.currentIndex]); }
            ScrollBar.vertical: ThinScrollBar { cue: true }
            delegate: Rectangle {
                id: option
                required property var modelData
                required property int index
                readonly property bool task: !!modelData.profileId
                readonly property bool current: ListView.isCurrentItem
                // The profile and path, or a note preview, distinguish
                // namesakes. The stable ID remains available in the tooltip.
                readonly property string preview: {
                    if (task || !modelData.id) return "";
                    const notes = AppController.notes;
                    const at = notes.indexOfId(modelData.id);
                    return at < 0 ? "" : notes.data(notes.index(at, 0), notes.roleOf("excerpt")) || "";
                }
                width: choices.width
                height: Math.max(Theme.px(55), rowText.implicitHeight + 2 * Theme.spMd)
                radius: Theme.radiusMd
                color: current ? Theme.workFill : chooseLink.hovered ? Theme.rowHighlight : "transparent"
                border.color: current ? Theme.workEdge : "transparent"
                Icon {
                    id: marker
                    x: Theme.spMd
                    anchors.verticalCenter: parent.verticalCenter
                    name: option.task ? "type-task" : "notebook"
                    color: option.current ? Theme.accent : Theme.textMuted
                    size: Theme.fsLg
                }
                Column {
                    id: rowText
                    anchors.verticalCenter: parent.verticalCenter
                    x: marker.x + marker.width + Theme.spMd
                    width: Math.max(1, parent.width - x - 2 * Theme.spMd)
                    spacing: Theme.sp2xs
                    Text {
                        id: choiceTitle
                        objectName: "note-target-title-" + option.index
                        width: parent.width
                        textFormat: Text.PlainText
                        text: (option.task ? (option.modelData.displayKey || option.modelData.key || option.modelData.id) + "  " : "")
                            + (option.modelData.title || option.modelData.id)
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        font.weight: Theme.fwTitle
                        color: Theme.textStrong
                        elide: Text.ElideRight
                    }
                    Text {
                        id: location
                        objectName: "note-target-location-" + option.index
                        width: parent.width
                        textFormat: Text.PlainText
                        text: option.modelData.folder || (option.task ? option.modelData.profileName : I18n.t("notes.noFolder"))
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        color: Theme.textMuted
                        elide: Text.ElideMiddle
                    }
                    Text {
                        visible: !!text && text !== choiceTitle.text
                        width: parent.width
                        textFormat: Text.PlainText
                        text: option.preview
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        color: Theme.text
                        elide: Text.ElideRight
                    }
                }
                ClickArea {
                    id: chooseLink
                    activeFocusOnTab: false
                    role: Accessible.ListItem
                    Accessible.selected: option.current
                    label: [choiceTitle.text, location.text, option.preview].filter(Boolean).join(" · ")
                    tip: [choiceTitle.text, location.text, option.modelData.id].filter(Boolean).join("\n")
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
