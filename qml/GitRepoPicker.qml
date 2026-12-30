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
    readonly property var checkedPaths: new Set(picker.selected)
    readonly property bool allShownSelected: picker.shown.length > 0
            && picker.shown.every(item => picker.checkedPaths.has(item.path))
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
    function selectShown(select) {
        if (picker.pending || !picker.shown.length) return;
        const paths = new Set(picker.selected);
        for (const item of picker.shown) {
            if (select) paths.add(item.path);
            else paths.delete(item.path);
        }
        picker.selected = Array.from(paths);
        picker.message = "";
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
        spacing: Theme.spMd
        Keys.onShortcutOverride: event => {
            if (filter.visible && event.matches(StandardKey.Find)) event.accepted = true;
        }
        Keys.onPressed: event => {
            if (filter.visible && event.matches(StandardKey.Find)) {
                event.accepted = true;
                filter.forceActiveFocus(Qt.ShortcutFocusReason);
                filter.selectAll();
            }
        }
        Text {
            Layout.fillWidth: true
            text: picker.message || I18n.t(picker.pending ? "git.repo.searching" : !picker.choices.length ? "first.reposNone" : "git.repo.choose")
            textFormat: Text.PlainText
            color: picker.message ? Theme.warning : Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
        }
        DesktopField {
            id: filter
            objectName: "git-repo-filter"
            visible: !picker.pending && (picker.choices.length > 5 || text.length)
            Layout.fillWidth: true
            placeholderText: I18n.t("git.repo.filter")
            Accessible.name: placeholderText
            Layout.minimumWidth: 0
            implicitHeight: Math.max(Theme.px(36), contentHeight + 2 * Theme.spSm)
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            color: Theme.text
            placeholderTextColor: Theme.textMuted
            leftPadding: filterIcon.width + Theme.spMd * 2
            rightPadding: clearFilter.visible ? clearFilter.width + Theme.spMd : Theme.spMd
            background: FieldFrame {}
            Icon {
                id: filterIcon
                anchors.left: parent.left
                anchors.leftMargin: Theme.spMd
                anchors.verticalCenter: parent.verticalCenter
                name: "search"
                size: Theme.fsMd
                color: Theme.textMuted
            }
            IconButton {
                id: clearFilter
                objectName: "git-repo-clear"
                visible: !!filter.text
                anchors.right: parent.right
                anchors.rightMargin: Theme.spSm
                anchors.verticalCenter: parent.verticalCenter
                glyph: "×"
                label: I18n.t("docs.a11y.clearSearch")
                onActivated: { filter.clear(); filter.forceActiveFocus(); }
            }
            Keys.onEscapePressed: event => {
                event.accepted = !filter.inputMethodComposing && !!filter.text;
                if (event.accepted) filter.clear();
            }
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
        RowLayout {
            visible: !picker.pending && picker.choices.length > 1
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: I18n.t("git.repo.found").arg(picker.shown.length).arg(picker.choices.length)
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.features: Theme.tabularNums
                color: Theme.textMuted
                elide: Text.ElideRight
            }
            PillButton {
                objectName: "git-repo-select-shown"
                small: true
                visible: picker.shown.length > 0
                text: I18n.t(picker.allShownSelected ? "git.repo.clearShown" : "git.repo.selectShown")
                onClicked: picker.selectShown(!picker.allShownSelected)
            }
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
            Keys.onUpPressed: event => {
                if (currentIndex <= 0 && filter.visible) filter.forceActiveFocus(Qt.BacktabFocusReason);
                else event.accepted = false;
            }
            Keys.onPressed: event => {
                if (event.matches(StandardKey.SelectAll)) {
                    event.accepted = true;
                    picker.selectShown(true);
                    return;
                }
                if (event.modifiers || (event.key !== Qt.Key_Space && event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter)) return;
                if (!event.isAutoRepeat) list.toggleChoice(list.currentIndex);
                event.accepted = true;
            }
            delegate: QQC.CheckDelegate {
                id: choice
                required property var modelData
                required property int index
                width: Math.max(0, list.width - Theme.spSm)
                height: Math.max(picker.rowHeight, implicitContentHeight + 2 * Theme.spMd)
                Accessible.name: [modelData.path, modelData.branch].join(" · ")
                focusPolicy: Qt.NoFocus
                leftPadding: Theme.spMd
                rightPadding: tick.width + Theme.spXl
                HoverHandler { cursorShape: Qt.PointingHandCursor }
                background: Rectangle {
                    radius: Theme.radiusMd
                    color: choice.checked ? Theme.workFill : choice.highlighted || choice.hovered ? Theme.panel2 : "transparent"
                    border.color: list.activeFocus && choice.highlighted && AppController.keyboardNavigation ? Theme.focusRing
                                  : choice.checked ? Theme.workEdge : "transparent"
                }
                highlighted: list.currentIndex === index
                checked: picker.checkedPaths.has(modelData.path)
                onClicked: list.toggleChoice(choice.index)
                indicator: Rectangle {
                    id: tick
                    x: Math.max(0, choice.width - width - Theme.spMd)
                    y: (choice.height - height) / 2
                    implicitWidth: Theme.px(19)
                    implicitHeight: implicitWidth
                    radius: Theme.radiusSm
                    border.color: choice.checked ? Theme.accent : Theme.textMuted
                    color: choice.checked ? Theme.accent : "transparent"
                    Icon {
                        anchors.centerIn: parent
                        visible: choice.checked
                        name: "check"
                        size: Theme.fsSm
                        color: Theme.textOnAccent
                    }
                }
                contentItem: Column {
                    spacing: Theme.spXs
                    Text {
                        width: parent.width
                        textFormat: Text.PlainText
                        text: choice.modelData.path
                        color: Theme.textStrong
                        font.pixelSize: Theme.fsMd
                        font.weight: Theme.fwTitle
                        font.family: Theme.fontUi
                        wrapMode: Text.Wrap
                    }
                    Row {
                        visible: !!choice.modelData.branch
                        spacing: Theme.spSm
                        width: parent.width
                        Icon {
                            id: branch
                            anchors.verticalCenter: parent.verticalCenter
                            name: "branch"
                            size: Theme.fsSm
                            color: Theme.textMuted
                        }
                        Text {
                            width: Math.max(0, parent.width - branch.width - parent.spacing)
                            text: choice.modelData.branch || ""
                            textFormat: Text.PlainText
                            font.pixelSize: Theme.fsSm
                            font.family: Theme.fontMono
                            color: Theme.textMuted
                            elide: Text.ElideMiddle
                        }
                    }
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
            text: I18n.t("git.repo.add") + (picker.selected.length ? " · " + picker.selected.length : "")
            enabled: !picker.pending && picker.selected.length > 0 && picker.owner === AppController.activeProfileId
            primary: true
            onClicked: {
                picker.addSelected()
            }
        }
    }
}
