import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// "Open the link in the browser?" (X-Dlg-Small, R3-076).
//
// Links in a note, a doc page or a task description are written by someone
// else. A web link asks once, with its address shown in full, so a link that
// reads "status" but points elsewhere is seen before the browser opens it;
// mailto opens straight away (heap:// is the view's own). Anything else (file:, ms-settings:, a
// program path) can start a program: the same dialog, with the warning and a
// red "Open anyway". One dialog for every surface.
QQC.Dialog {
    PopupArrival { popup: root }
    id: root
    objectName: "mdLinkConfirm"
    property string link: ""
    readonly property bool web: /^https?:\/\//i.test(root.link)
    property string reviewed: ""
    focus: true
    onAboutToShow: {
        root.reviewed = root.link;
        addressPane.contentY = 0;
        address.cursorPosition = 0;
    }
    onOpened: (root.web ? openBtn : cancel).forceActiveFocus(Qt.TabFocusReason)
    onClosed: root.reviewed = ""


    // Opens mailto directly, asks about the rest.
    function openLink(url) {
        if (!url || root.visible) return;
        if (/^tabless:\/\//i.test(url)) {
            if (!AppController.handleDeepLink(String(url))) AppController.showToast(I18n.t("deepLink.invalid"));
            return;
        }
        // heap:// is followed by the view before it gets here; mail opens
        // straight away, through the app's one external opener.
        if (/^mailto:/i.test(url)) {
            AppController.openExternalLink(url);
            return;
        }
        if (/^heap:\/\//i.test(url)) return;
        root.link = url;
        root.open();
    }
    // The one place a link opens without AppController.openExternalLink: the
    // user has read the full address and, for anything but the web, the
    // warning, and chose to open it.
    function go() {
        if (!root.opened || !root.reviewed || root.link !== root.reviewed) return;
        const destination = root.reviewed;
        const webLink = root.web;
        root.close();
        if (webLink) AppController.openExternalLink(destination);
        else if (!Qt.openUrlExternally(destination)) AppController.showToast(I18n.t("link.openFailed"));
    }

    modal: true
    QQC.Overlay.modal: ModalScrim {}
    parent: QQC.Overlay.overlay
    anchors.centerIn: parent
    // On the small-dialog template (X-Dlg-Small, R4-062): its width, the
    // fact right under the title, the buttons right under the field.
    width: Theme.popupWidth(Theme.px(492), parent)
    height: Theme.popupHeight(implicitHeight, parent)
    padding: Theme.inset
    topPadding: Theme.spXs
    bottomPadding: 0
    title: root.web ? I18n.t("md.link.web.title") : I18n.t("md.link.confirm.title")
    header: DialogHeader { text: root.title }
    background: ModalSurface {}
    contentItem: ColumnLayout {
        spacing: Theme.spXl
        Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            visible: !root.web
            text: I18n.t("md.link.confirm.body")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            lineHeightMode: Text.FixedHeight
            lineHeight: Math.round(Theme.fsMd * 1.45)
            wrapMode: Text.Wrap
        }
        Flickable {
            id: addressPane
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: Math.min(address.implicitHeight, Theme.px(160))
            contentWidth: width
            contentHeight: address.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            QQC.ScrollBar.vertical: ThinScrollBar { cue: true }
            SelectableText {
                id: address
                objectName: "mdLinkAddress"
                width: Math.max(0, addressPane.width - Theme.spLg)
                textFormat: TextEdit.PlainText
                text: root.link
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsSm
                color: Theme.text
                activeFocusOnTab: true
                Accessible.name: I18n.t("md.link.address")
                wrapMode: TextEdit.WrapAnywhere
                onCursorRectangleChanged: {
                    if (!activeFocus || cursorRectangle.height <= 0) return;
                    const bottom = cursorRectangle.y + cursorRectangle.height;
                    if (cursorRectangle.y < addressPane.contentY) addressPane.contentY = cursorRectangle.y;
                    else if (bottom > addressPane.contentY + addressPane.height)
                        addressPane.contentY = Math.max(0, bottom - addressPane.height);
                }
                FocusRing { anchors.margins: 0; haloInside: true }
            }
        }
    }
    footer: DialogFooter {
        topGap: Theme.sp2xl
        PillButton {
            objectName: "mdLinkConfirmCopy"
            text: I18n.t("md.link.copy")
            onClicked: {
                AppController.copyToClipboard(root.link);
                AppController.toast(I18n.t("md.link.copied"));
                root.close();
            }
        }
        PillButton {
            id: cancel
            objectName: "mdLinkConfirmCancel"
            text: I18n.t("common.cancel")
            onClicked: root.close()
        }
        PillButton {
            id: openBtn
            objectName: "mdLinkConfirmOpen"
            text: root.web ? I18n.t("md.link.web.open") : I18n.t("md.link.confirm.open")
            primary: root.web
            danger: !root.web
            enabled: !!root.link && root.link === root.reviewed
            onClicked: root.go()
        }
    }
}
