pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC
import QtQuick.Layouts
import TodoCpp

QQC.Dialog {
    id: picker
    objectName: "git-repo-picker"
    property bool pending: false
    property var choices: []
    property var selected: []
    parent: QQC.Overlay.overlay
    anchors.centerIn: parent
    width: Theme.popupWidth(620, parent)
    padding: Theme.inset
    modal: true
    focus: true
    title: I18n.t("settings.git.repos")
    QQC.Overlay.modal: ModalScrim {}
    PopupArrival { popup: picker }
    background: ModalSurface {}
    header: DialogHeader { text: picker.title }
    function find() {
        if (pending) {
            if (!visible) open();
            return;
        }
        choices = [];
        selected = [];
        pending = true;
        open();
        AppController.discoverLocalRepos();
    }
    onOpened: {
        if (pending || !choices.length) cancelButton.forceActiveFocus();
        else list.forceActiveFocus();
    }
    Connections {
        target: AppController
        function onLocalReposFound(rows) {
            if (!picker.pending) return;
            picker.pending = false;
            picker.choices = rows;
            if (picker.visible && rows.length) list.forceActiveFocus();
        }
    }
    contentItem: ColumnLayout {
        Text {
            Layout.fillWidth: true
            text: I18n.t(picker.pending ? "git.repo.searching" : !picker.choices.length ? "first.reposNone" : "git.repo.choose")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
        }
        ListView {
            id: list
            objectName: "git-repo-choices"
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(picker.choices.length * Theme.px(62), picker.parent.height * 0.48)
            clip: true
            model: picker.choices
            currentIndex: 0
            QQC.ScrollBar.vertical: QQC.ScrollBar {}
            function toggleChoice(row: int): void {
                if (row < 0 || row >= picker.choices.length) return;
                const path = picker.choices[row].path;
                picker.selected = picker.selected.includes(path)
                    ? picker.selected.filter(item => item !== path) : picker.selected.concat([path]);
                list.currentIndex = row;
            }
            Keys.onSpacePressed: list.toggleChoice(list.currentIndex)
            delegate: QQC.CheckDelegate {
                id: choice
                required property var modelData
                required property int index
                width: list.width
                height: Theme.px(62)
                highlighted: list.currentIndex === index
                checked: picker.selected.includes(modelData.path)
                onClicked: list.toggleChoice(choice.index)
                contentItem: Text {
                    textFormat: Text.PlainText
                    text: choice.modelData.path + "\n" + choice.modelData.branch
                    color: Theme.text
                    font.pixelSize: Theme.fsSm
                    font.family: Theme.fontMono
                    elide: Text.ElideMiddle
                    rightPadding: Theme.px(44)
                    verticalAlignment: Text.AlignVCenter
                }
            }
        }
    }
    footer: DialogFooter {
        PillButton { id: cancelButton; text: I18n.t("common.cancel"); onClicked: picker.close() }
        PillButton {
            text: I18n.t("common.add") + " (" + picker.selected.length + ")"
            enabled: picker.selected.length > 0
            primary: true
            onClicked: {
                const count = AppController.addDiscoveredRepos(picker.selected);
                picker.close();
                if (count > 0) AppController.showToast(I18n.t("first.reposFound").arg(count));
            }
        }
    }
}
