pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp

// Settings → Help → "All hints as a list" (dogfood 2026-10-22,
// Hints.dc.html): every one-time hint by its title, new ones first in the
// text colour, read ones checked. One opened shows its text; a named action
// goes to the view it lives in, when it has one of its own. Reading it here
// changes nothing: it stays new or read as it was.
//
//   All hints
//   Here is what waits for you
//   Moved only in Tabless                                 ✓
Popup {
    id: root
    objectName: "hints-list"
    PopupArrival { popup: root }

    parent: Overlay.overlay
    anchors.centerIn: Overlay.overlay
    readonly property bool roomy: !!Overlay.overlay && Overlay.overlay.height > Theme.px(780)
        && Overlay.overlay.width > Theme.px(1200)
    width: Theme.popupWidth(Theme.px(roomy ? 575 : 500), Overlay.overlay)
    // Keep the search and close targets in place as results disappear.
    height: Theme.popupHeight(root.current ? root.implicitHeight : Theme.px(root.roomy ? 635 : 492), Overlay.overlay)
    modal: true
    focus: true
    padding: Theme.spXl
    closePolicy: Popup.CloseOnPressOutside
    Overlay.modal: ModalScrim {}
    background: PopupSurface {}

    // The hint opened, or "" for the list.
    property string openId: ""
    signal actionRequested(string id)

    property int _rev: 0
    Connections {
        target: AppController
        function onCoachMarksReadChanged() { root._rev++; }
        function onLanguageChanged() { root._rev++; }
        function onAppSettingsJsonChanged() { if (root.visible) root._rev++; }
    }
    onAboutToShow: {
        root.openId = "";
        filter.clear();
        root._rev++;
    }
    onOpened: Qt.callLater(root._focusFirst)

    function _key(id) { return I18n.shortcut(id); }
    // id → its title, its text, and the view it lives in ("" = everywhere:
    // the sidebar, a toast, a dialog). Placeholders read as an example.
    function info(id) {
        switch (id) {
        case "reviewFold":
            return { title: I18n.t("foldhint.title"), body: I18n.t("foldhint.body2").arg("GitLab").arg(I18n.t("settings.int.review.fold")), view: "board" };
        case "trackerMove":
            return { title: I18n.t("coach.trackerMove.title"), body: I18n.t("coach.trackerMove.bodyNoStatus").arg("Jira"), view: "board" };
        case "trackerText":
            return { title: I18n.t("coach.trackerText.title").arg("Jira"),
                     body: I18n.t("coach.trackerText.body") + "\n\n" + I18n.t("coach.trackerText.body2"), view: "" };
        case "branchLink":
            return { title: I18n.t("coach.branchLink.title"),
                     body: I18n.t("coach.branchLink.body").arg("feature/TEL-1").arg("TEL-1"), view: "" };
        case "captureDates":
            return { title: I18n.t("coach.captureDates.title"), body: I18n.t("coach.captureDates.body"), view: "" };
        case "conflict":
            return { title: I18n.t("coach.conflict.title").arg("Jira"), body: I18n.t("coach.conflict.body").arg("Jira"), view: "board" };
        case "notesRegions":
            const ahead = root._key("region.next"), back = root._key("region.prev");
            return { title: I18n.t("coach.f.notesRegions.title"),
                     body: I18n.t("coach.f.notesRegions.body") + (ahead && back
                         ? "\n\n" + I18n.t("coach.f.notesRegions.keys").arg(ahead).arg(back) : ""),
                     view: "notes" };
        case "weekKeys":
            const prev = root._key("cal.prev") || root._key("cal.prev.alt");
            const next = root._key("cal.next") || root._key("cal.next.alt");
            const today = root._key("cal.today") || root._key("cal.today.alt");
            return { title: I18n.t("coach.weekKeys.title"),
                     body: prev && next && today ? I18n.t("coach.weekKeys.body").arg(prev).arg(next).arg(today)
                                                : I18n.t("coach.weekKeys.bind"),
                     view: "week" };
        case "timeMachine":
            return { title: I18n.t("coach.timeMachine.title"),
                     body: I18n.t("coach.timeMachine.body").arg(root._key("undo") || I18n.t("textmenu.undo")), view: "" };
        case "sprint":
            return { title: I18n.t("hints.list.sprint"), body: I18n.t("hints.list.sprintBody"), view: "week" };
        case "waitsIntro":
            return { title: I18n.t("coach.waits.title1"),
                     body: I18n.t("coach.waits.body1") + "\n\n" + I18n.t("coach.waits.title2") + ". " + I18n.t("coach.waits.body2")
                           + "\n\n" + I18n.t("coach.waits.title3") + ". " + I18n.t("coach.waits.body3"),
                     view: "" };
        case "ciRed":
            const key = root._key("board.ciPopover");
            return { title: I18n.t("coach.ciRed.title"),
                     body: I18n.t("coach.ciRed.body") + (key ? "\n" + key + " — " + I18n.t("coach.ciRed.caption") : ""),
                     view: "board" };
        case "sidebarWidth":
            return { title: I18n.t("coach.sidebarWidth.title"), body: I18n.t("coach.sidebarWidth.body"), view: "" };
        case "threadIgnore":
            return { title: I18n.t("coach.threadIgnore.title"), body: I18n.t("coach.threadIgnore.body"), view: "" };
        }
        // Feature hints: coach.f.<id>.*, each in the view it watches.
        const views = { ciPanel: "board", savedViews: "board", debugLog: "notes" };
        return { title: I18n.t("coach.f." + id + ".title"), body: I18n.t("coach.f." + id + ".body"), view: views[id] || "" };
    }
    // [{id, seen, title, body, view}]: the new ones first, catalogue order.
    readonly property var items: {
        if (root._rev < 0) return [];
        const all = AppController.coachMarkList().map((m) => {
            const item = Object.assign({}, m, root.info(m.id));
            if (!m.available) item.body = I18n.t("hints.list.disabled") + "\n\n" + item.body;
            return item;
        });
        return all.filter(m => !m.seen).concat(all.filter(m => m.seen));
    }
    readonly property var current: {
        for (let i = 0; i < root.items.length; i++)
            if (root.items[i].id === root.openId) return root.items[i];
        return null;
    }
    // Name the destination from the labels the user will see there. Only
    // the controller supplies commands, including the disabled-tool route.
    function destination(item) {
        if (!item) return "";
        if (!item.available) return I18n.t("hints.list.settings");
        const label = {
            "board": "siderail.board", "week": "sidebar.calendar", "notes": "notes.title",
            "settings:git": "settings.section.git.title", "quick-capture": "capture.mode.quick",
            "timeMachine.open": "tools.timeMachine.title", "people.open": "tools.people.title",
            "standup.draft": "tools.standup.title", "endOfDay.open": "tools.eod.title",
            "recap.open": "tools.recap.title", "palette.open": "keys.row.commandLine",
            "log.open": "tools.log.title", "hotkeys.open": "hotkeys.title",
            "retro.open": "tools.retro.title", "devtools.open": "tools.devtools.title"
        }[item.hintCommand || item.view];
        return label ? I18n.t(label) + " →" : I18n.t("hints.list.go");
    }
    readonly property var filtered: {
        const words = filter.text.toLowerCase().replace(/ё/g, "е").trim().split(/\s+/).filter(Boolean);
        if (!words.length) return root.items;
        return root.items.filter(item => {
            const contents = (item.title + " " + item.body).toLowerCase().replace(/ё/g, "е");
            return words.every(word => contents.includes(word));
        });
    }

    signal focusRowRequested(int index)
    function _focusRow(index) {
        if (index < 0 || index >= list.count) return;
        // The target may be outside the allocated delegates (End, Back).
        list.currentIndex = index;
        list.positionViewAtIndex(index, ListView.Contain);
        Qt.callLater(function () {
            if (!root.visible || !list.visible || list.currentIndex !== index) return;
            root.focusRowRequested(index);
            const row = list.currentItem;
            if (!row) return;
            const top = row.y - Theme.inset;
            const bottom = row.y + row.height + Theme.inset;
            if (top < list.contentY) list.contentY = top;
            else if (bottom > list.contentY + list.height) list.contentY = Math.min(top, bottom - list.height);
        });
    }
    function _focusFirst() {
        if (!root.visible) return;
        if (root.openId.length === 0) root._focusRow(0);
        else backBtn.forceActiveFocus(Qt.TabFocusReason);
    }
    function show(id) {
        root.openId = id;
        Qt.callLater(root._focusFirst);
    }
    function back() {
        const at = Math.max(0, root.filtered.findIndex(m => m.id === root.openId));
        root.openId = "";
        Qt.callLater(function () { root._focusRow(at); });
    }
    function dismissTop() {
        if (root.current) root.back();
        else if (filter.text.length) {
            filter.clear();
            filter.forceActiveFocus(Qt.TabFocusReason);
        } else root.close();
        return true;
    }
    function goTo() {
        const item = root.current;
        if (!item || !root.visible) return;
        const owner = AppController.activeProfileId;
        root.close();
        if (item.hintCommand) {
            Qt.callLater(function () {
                if (owner !== AppController.activeProfileId || root.openId !== item.id) return;
                const now = AppController.coachMarkList().find((m) => m.id === item.id);
                if (now && now.hintCommand === item.hintCommand)
                    root.actionRequested(now.hintCommand);
            });
        } else if (["board", "week", "notes"].indexOf(item.view) >= 0) {
            AppController.currentView = item.view;
        }
    }

    contentItem: ColumnLayout {
        spacing: Theme.spMd
        focus: true
        Keys.onShortcutOverride: event => {
            if (event.key === Qt.Key_Escape && !filter.inputMethodComposing) event.accepted = true;
        }
        Keys.onPressed: event => {
            if (filter.inputMethodComposing) return;
            if (event.key === Qt.Key_Escape || (root.current && event.key === Qt.Key_Left)) {
                if (!event.isAutoRepeat) root.dismissTop();
            } else if (!root.current && ((event.key === Qt.Key_F && event.modifiers & Qt.ControlModifier)
                                        || (event.text === "/" && !filter.activeFocus))) {
                filter.forceActiveFocus(Qt.TabFocusReason);
                filter.selectAll();
            } else if (!root.current && !filter.activeFocus && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
                       && event.text.length && event.text.trim().length && event.text.charCodeAt(0) >= 32) {
                // Type to find a hint while the list still owns focus.
                filter.forceActiveFocus(Qt.TabFocusReason);
                filter.insert(filter.length, event.text);
            } else if (root.current) {
                let y = details.contentY;
                const bottom = Math.max(0, details.contentHeight - details.height);
                if (event.key === Qt.Key_PageDown) y += details.height * .9;
                else if (event.key === Qt.Key_PageUp) y -= details.height * .9;
                else if (event.key === Qt.Key_End) y = bottom;
                else if (event.key === Qt.Key_Home) y = 0;
                else return;
                details.contentY = Math.max(0, Math.min(bottom, y));
            } else return;
            event.accepted = true;
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spMd
            Text {
                objectName: "hints-list-title"
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.current ? root.current.title : I18n.t("hints.list.title")
                wrapMode: Text.Wrap
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsLg
                font.weight: Theme.fwTitle
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }
            IconButton {
                objectName: "hints-list-close"
                Layout.preferredWidth: Theme.px(26)
                Layout.preferredHeight: Theme.px(26)
                label: I18n.t("common.close")
                glyph: "×"
                onActivated: root.close()
            }
        }

        DesktopField {
            id: filter
            objectName: "hints-list-filter"
            visible: !root.current
            Layout.fillWidth: true
            placeholderText: I18n.t("hints.list.search")
            Accessible.name: placeholderText
            font.pixelSize: Theme.fsMd
            color: Theme.text
            placeholderTextColor: Theme.textDim
            rightPadding: clearButton.visible ? clearButton.width + Theme.spMd : Theme.spMd
            padding: Theme.spMd
            selectByMouse: true
            background: FieldFrame {}
            onTextChanged: {
                list.currentIndex = 0;
                list.positionViewAtBeginning();
            }
            onAccepted: if (!inputMethodComposing && root.filtered.length > 0) root.show(root.filtered[0].id)
            Keys.onDownPressed: event => {
                if (filter.inputMethodComposing) { event.accepted = false; return; }
                root._focusRow(0);
            }
            IconButton {
                id: clearButton
                objectName: "hints-list-reset"
                visible: filter.text.length > 0
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: parent.right
                anchors.rightMargin: Theme.spXs
                label: I18n.t("settings.search.clear")
                glyph: "×"
                onActivated: root.dismissTop()
            }
        }
        Text {
            visible: !root.current && !root.filtered.length
            Layout.fillWidth: true
            Layout.fillHeight: true
            verticalAlignment: Text.AlignTop
            textFormat: Text.PlainText
            text: I18n.t("settings.search.empty")
            wrapMode: Text.Wrap
            font.pixelSize: Theme.fsMd
            color: Theme.textMuted
        }
        // The list.
        ListView {
            id: list
            objectName: "hints-list-view"
            visible: !root.current && !!root.filtered.length
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: Math.min(list.contentHeight, Theme.px(root.roomy ? 545 : 390))
            Layout.minimumHeight: 0
            clip: true
            topMargin: Theme.focusHaloWidth + 3
            bottomMargin: Theme.focusHaloWidth + 3
            model: root.filtered
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ThinScrollBar {}
            delegate: Item {
                id: row
                required property var modelData
                required property int index
                objectName: "hints-list-row-" + row.modelData.id
                width: Math.max(0, ListView.view.width - Theme.spMd)
                implicitHeight: Math.max(Theme.px(36), rowLine.implicitHeight + 2 * Theme.spSm)
                readonly property bool firstMatch: filter.activeFocus && filter.text.trim().length > 0 && row.index === 0
                Rectangle {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.focusHaloWidth + 3
                    anchors.rightMargin: Theme.focusHaloWidth + 3
                    radius: Theme.radiusSm
                    color: rowCA.hovered || rowCA.keyboardFocused || row.firstMatch ? Theme.workFill : "transparent"
                    border.color: rowCA.keyboardFocused || row.firstMatch ? Theme.workEdge : "transparent"
                    Connections {
                        target: root
                        function onFocusRowRequested(index) {
                            if (index === row.index) {
                                rowCA.forceActiveFocus(Qt.TabFocusReason);
                            }
                        }
                    }
                    RowLayout {
                        id: rowLine
                        anchors.left: parent.left; anchors.right: parent.right
                        anchors.leftMargin: Theme.spSm; anchors.rightMargin: Theme.spSm
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.spMd
                        Text {
                            objectName: "hints-list-row-title"
                            Layout.fillWidth: true
                            text: row.modelData.title
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                            color: row.modelData.seen ? Theme.textMuted : Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                        }
                        Icon {
                            opacity: rowCA.hovered || rowCA.keyboardFocused || row.firstMatch ? 1 : 0
                            name: "chevron-right"
                            size: Theme.fsMd
                            color: Theme.accentStrong
                            Accessible.ignored: true
                        }
                        Icon {
                            objectName: "hints-list-row-state"
                            visible: row.modelData.seen
                            name: "check"
                            size: Theme.fsMd
                            color: Theme.textDim
                            Accessible.ignored: true
                        }
                    }
                    ClickArea {
                        id: rowCA
                        objectName: "hints-list-open"
                        activeFocusOnTab: activeFocus || row.index === list.currentIndex
                        label: row.modelData.title
                        Accessible.description: I18n.t(row.modelData.seen ? "hints.list.read" : "hints.list.new")
                        showTip: false
                        onActivated: root.show(row.modelData.id)
                        Keys.onPressed: (e) => {
                            if (e.key === Qt.Key_Down && row.index + 1 < list.count) {
                                root._focusRow(row.index + 1);
                                e.accepted = true;
                            } else if (e.key === Qt.Key_Up) {
                                if (row.index > 0) root._focusRow(row.index - 1);
                                else filter.forceActiveFocus(Qt.TabFocusReason);
                                e.accepted = true;
                            } else if (e.key === Qt.Key_PageDown || e.key === Qt.Key_PageUp) {
                                const n = Math.max(1, Math.floor(list.height / row.height) - 1);
                                root._focusRow(Math.max(0, Math.min(list.count - 1, row.index + (e.key === Qt.Key_PageDown ? n : -n))));
                                e.accepted = true;
                            } else if (e.key === Qt.Key_End || e.key === Qt.Key_Home) {
                                root._focusRow(e.key === Qt.Key_End ? list.count - 1 : 0);
                                e.accepted = true;
                            }
                        }
                    }
                }
            }
        }

        // One hint: its text, and where it lives.
        Flickable {
            id: details
            visible: root.current !== null
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: details.contentHeight
            contentWidth: width
            contentHeight: bodyText.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            ScrollBar.vertical: ThinScrollBar {}
            onVisibleChanged: contentY = 0
            Text {
                id: bodyText
                objectName: "hints-list-body"
                width: Math.max(0, details.width - Theme.spMd)
                text: root.current ? root.current.body : ""
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.text
                lineHeight: 1.16
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
            }
        }
        RowLayout {
            visible: root.current !== null
            Layout.fillWidth: true
            spacing: Theme.spSm
            PillButton {
                id: backBtn
                objectName: "hints-list-back"
                small: true
                text: I18n.t("hints.list.back")
                onClicked: root.back()
            }
            Item { Layout.fillWidth: true }
            PillButton {
                objectName: "hints-list-go"
                visible: root.current !== null && (!!root.current.hintCommand || root.current.view.length > 0)
                small: true
                primary: true
                text: root.destination(root.current)
                onClicked: root.goTo()
            }
        }
    }
}
