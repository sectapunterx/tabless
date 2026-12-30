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
    readonly property bool compact: !!parent && (parent.width < Theme.px(810) || parent.height < Theme.px(630))
    readonly property int rowHeight: Theme.px(compact ? 52 : 60)
    width: Theme.popupWidth(Theme.px(compact ? 624 : 754), parent)
    height: Theme.popupHeight(implicitHeight, parent)
    padding: Theme.inset
    modal: true
    focus: true
    title: I18n.t("settings.git.repos")
    QQC.Overlay.modal: ModalScrim {}
    PopupArrival { popup: picker }
    background: ModalSurface {}
    header: DialogHeader { text: picker.title }
    property string owner: ""
    property string message: ""
    property string lastPath: ""
    readonly property var shown: {
        if (pending) return [];
        const q = filter.text.trim().toLowerCase();
        return q ? choices.filter(r => (r.path + " " + r.branch).toLowerCase().includes(q)) : choices;
    }
    function find(reload = false) {
        if (!owner) owner = AppController.activeProfileId;
        if (pending || (!reload && choices.length && selected.length)) {
            if (!visible) open();
            return;
        }
        message = "";
        pending = true;
        if (!visible) open();
        AppController.discoverLocalRepos();
    }
    function addSelected() {
        if (pending || !selected.length || owner !== AppController.activeProfileId) return;
        const requested = selected.slice();
        const count = AppController.addDiscoveredRepos(requested);
        if (count === requested.length) {
            selected = [];
            filter.clear();
            close();
            AppController.showToast(I18n.t("first.reposFound").arg(count));
            return;
        }
        // A folder may have gone away or already have been added since
        // discovery. Keep unresolved choices available for inspection.
        const normalize = s => Qt.platform.os === "windows" ? s.replace(/\\/g, "/").toLowerCase() : s;
        const watched = new Set((AppController.appSettings.git?.watchedRepos || []).map(normalize));
        selected = requested.filter(p => !watched.has(normalize(p)));
        choices = choices.filter(c => !watched.has(normalize(c.path)));
        message = I18n.t("git.repo.partial").arg(count).arg(requested.length);
    }
    function focusChoice() {
        if (!visible) return;
        if (pending || !choices.length) cancelButton.forceActiveFocus();
        else {
            const previous = shown.findIndex(r => r.path === lastPath);
            list.currentIndex = Math.max(0, previous);
            if (previous >= 0) list.positionViewAtIndex(previous, ListView.Contain);
            if (filter.visible && previous < 0) filter.forceActiveFocus();
            else list.forceActiveFocus();
        }
    }
    onOpened: {
        if (!owner) owner = AppController.activeProfileId;
        focusChoice();
    }
    onAboutToHide: lastPath = shown[list.currentIndex]?.path || ""
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            picker.close();
            picker.owner = "";
            picker.pending = false;
            picker.selected = [];
            picker.choices = [];
            picker.lastPath = "";
            filter.clear();
        }
        function onLocalReposFound(rows) {
            if (!picker.pending || picker.owner !== AppController.activeProfileId) return;
            picker.choices = rows;
            const offered = new Set(rows.map(r => r.path));
            picker.selected = picker.selected.filter(p => offered.has(p));
            picker.pending = false;
            picker.focusChoice();
        }
    }
    contentItem: ColumnLayout {
        Text {
            Layout.fillWidth: true
            text: picker.message || I18n.t(picker.pending ? "git.repo.searching" : !picker.choices.length ? "first.reposNone" : "git.repo.choose")
            textFormat: Text.PlainText
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
        }
        QQC.TextField {
            id: filter
            objectName: "git-repo-filter"
            visible: !picker.pending && (picker.choices.length > 5 || text.length)
            Layout.fillWidth: true
            placeholderText: I18n.t("git.repo.filter")
            Accessible.name: placeholderText
            selectByMouse: true
            QQC.ContextMenu.menu: TextEditMenu { editor: filter }
            background: FieldFrame {}
            onTextChanged: {
                list.currentIndex = 0;
                list.positionViewAtBeginning();
            }
            Keys.onDownPressed: if (list.count && !inputMethodComposing) list.forceActiveFocus(Qt.TabFocusReason)
            onAccepted: if (list.count) list.forceActiveFocus(Qt.TabFocusReason)
        }
        Text {
            Layout.fillWidth: true
            visible: !picker.pending && picker.choices.length > 0 && !picker.shown.length
            text: I18n.t("git.repo.filterEmpty")
            textFormat: Text.PlainText
            color: Theme.textMuted
            wrapMode: Text.Wrap
            font.pixelSize: Theme.fsMd
        }
        ListView {
            id: list
            objectName: "git-repo-choices"
            Layout.fillWidth: true
            visible: count > 0
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: Math.min(contentHeight, picker.rowHeight * (picker.compact ? 5 : 8))
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            model: picker.shown
            currentIndex: 0
            QQC.ScrollBar.vertical: ThinScrollBar { cue: true }
            function toggleChoice(row: int): void {
                if (picker.pending || row < 0 || row >= picker.shown.length) return;
                const path = picker.shown[row].path;
                picker.message = "";
                picker.selected = picker.selected.includes(path)
                    ? picker.selected.filter(item => item !== path) : picker.selected.concat([path]);
                list.currentIndex = row;
            }
            Keys.onPressed: event => {
                if (event.modifiers || (event.key !== Qt.Key_Space && event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter)) return;
                if (!event.isAutoRepeat) list.toggleChoice(list.currentIndex);
                event.accepted = true;
            }
            delegate: QQC.CheckDelegate {
                id: choice
                required property var modelData
                required property int index
                width: list.width
                height: Math.max(picker.rowHeight, implicitContentHeight + 2 * Theme.spSm)
                Accessible.name: [modelData.path, modelData.branch].join(" · ")
                focusPolicy: Qt.NoFocus
                background: Rectangle {
                    radius: Theme.radiusSm
                    color: choice.highlighted || choice.hovered ? Theme.panel2 : "transparent"
                    border.color: list.activeFocus && choice.highlighted ? Theme.focusRing : "transparent"
                }
                highlighted: list.currentIndex === index
                checked: picker.selected.includes(modelData.path)
                onClicked: list.toggleChoice(choice.index)
                contentItem: Text {
                    textFormat: Text.PlainText
                    text: choice.modelData.path + "\n" + choice.modelData.branch
                    color: Theme.text
                    font.pixelSize: Theme.fsSm
                    font.family: Theme.fontMono
                    wrapMode: Text.Wrap
                    rightPadding: Theme.px(44)
                    verticalAlignment: Text.AlignVCenter
                }
            }
        }
    }
    footer: DialogFooter {
        topGap: picker.compact ? Theme.spXs : Theme.spMd
        PillButton {
            objectName: "git-repo-retry"
            visible: !picker.pending
            text: I18n.t("git.repo.retry")
            onClicked: picker.find(true)
        }
        PillButton { id: cancelButton; text: I18n.t("common.cancel"); onClicked: picker.close() }
        PillButton {
            objectName: "git-repo-add"
            text: I18n.t("common.add") + " (" + picker.selected.length + ")"
            enabled: !picker.pending && picker.selected.length > 0 && picker.owner === AppController.activeProfileId
            primary: true
            onClicked: {
                picker.addSelected()
            }
        }
    }
}
