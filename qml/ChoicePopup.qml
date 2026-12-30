pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import TodoCpp

// One layer to combine quick filters, choose values, or switch calendar
// layers. A drill-down keeps the parent's location and keyboard focus.
Popup {
    id: root
    required property var choices
    required property var selectedIds
    property string resetLabel: ""
    property string pageTitle: ""
    property string resultText: ""
    signal picked(string id)
    signal resetRequested()
    signal backRequested()

    readonly property bool inPage: root.pageTitle.length > 0
    readonly property bool searchable: root.inPage && root.choices.length > 8
    readonly property var visibleChoices: {
        const word = search.text.trim().toLowerCase();
        if (!root.searchable || !word) return root.choices;
        return root.choices.filter(r => String(r.label).toLowerCase().includes(word));
    }
    property int _returnTo: 0

    width: Math.min(Theme.px(root.resultText || root.inPage ? 312 : 238),
                    Math.max(0, (Overlay.overlay ? Overlay.overlay.width : Theme.px(330)) - 2 * Theme.spSm))
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    y: parent ? parent.height + Theme.spXs : 0
    margins: Theme.spSm
    padding: Theme.spSm
    focus: true
    background: PopupSurface {}
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
    onOpened: root.enterPage()
    onClosed: { search.clear(); root._returnTo = 0; }
    onPageTitleChanged: if (root.opened) Qt.callLater(root.enterPage)
    function enterPage() {
        if (!root.opened) return;
        search.clear();
        if (root.inPage) root.restoreChoice();
        if (root.searchable) search.forceActiveFocus(Qt.TabFocusReason);
        else focusRow(root.inPage ? Math.max(0, values.currentIndex) : root._returnTo);
    }
    function restoreChoice() {
        const checked = search.text.trim() ? -1 : root.visibleChoices.findIndex(v => root.selectedIds.includes(v.id));
        values.currentIndex = root.visibleChoices.length ? Math.max(0, checked) : -1;
        if (values.currentIndex >= 0) values.positionViewAtIndex(values.currentIndex, ListView.Contain);
    }
    function focusRow(index) {
        const n = root.visibleChoices.length;
        if (!n) return;
        index = (index + n) % n;
        if (root.inPage) {
            values.currentIndex = index;
            values.positionViewAtIndex(index, ListView.Contain);
            values.forceActiveFocus(Qt.TabFocusReason);
            return;
        }
        const row = rows.itemAt(index) as ChoiceRow;
        if (row) row.focusControl();
    }
    function choose(index) {
        const item = root.visibleChoices[index];
        if (!item) return;
        if (item.nested) root._returnTo = index;
        root.picked(item.id);
    }

    component ChoiceRow: Rectangle {
        id: row
        required property var modelData
        required property int index
        objectName: root.objectName + (root.inPage ? "-value-" : "-") + modelData.id
        readonly property bool nested: !!row.modelData.nested
        readonly property bool on: root.selectedIds.includes(modelData.id)
        readonly property color ink: modelData.ink || Theme.accent
        implicitHeight: Math.max(Theme.chipH, label.implicitHeight + 2 * Theme.spSm)
        readonly property bool cursor: root.inPage && ListView.isCurrentItem && (values.activeFocus || search.activeFocus)
        readonly property bool focusWithin: ca.activeFocus
        color: ca.hovered || ca.keyboardFocused || row.cursor
               ? Theme.panel2 : "transparent"
        border.width: row.cursor ? 1 : 0
        border.color: values.activeFocus ? Theme.focusRing : Theme.borderStrong
        radius: Theme.radiusMd
        Keys.onShortcutOverride: e => { if (root.searchable && e.matches(StandardKey.Find)) e.accepted = true; }
        function focusControl() { ca.forceActiveFocus(Qt.TabFocusReason); }
        Rectangle {
            id: box
            visible: !row.nested
            anchors.left: parent.left
            anchors.leftMargin: Theme.spMd
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.px(15)
            height: width
            radius: Theme.radiusXs
            color: row.on ? row.ink : "transparent"
            border.color: row.on ? row.ink : Theme.borderStrong
            Icon {
                visible: row.on
                anchors.centerIn: parent
                name: "check"
                size: Theme.px(11)
                color: Theme.bg
            }
        }
        Text {
            id: label
            anchors.left: row.nested ? parent.left : box.right
            anchors.leftMargin: Theme.spMd
            anchors.right: row.nested ? arrow.left : parent.right
            anchors.rightMargin: Theme.spSm
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: row.modelData.label
            maximumLineCount: 2
            wrapMode: Text.Wrap
            elide: Text.ElideRight
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
        }
        Icon {
            id: arrow
            visible: row.nested
            anchors.right: parent.right
            anchors.rightMargin: Theme.spSm
            anchors.verticalCenter: parent.verticalCenter
            name: "chevron-right"
            size: Theme.px(14)
            color: row.on ? Theme.accent : Theme.textMuted
        }
        ClickArea {
            id: ca
            Keys.onShortcutOverride: e => { if (root.searchable && e.matches(StandardKey.Find)) e.accepted = true; }
            label: row.modelData.label
            role: row.nested ? Accessible.Button : Accessible.CheckBox
            checkable: !row.nested
            checked: !row.nested && row.on
            showTip: label.truncated
            activeFocusOnTab: !root.inPage
            onKeyboardFocusedChanged: if (ca.keyboardFocused && !root.inPage) quick.reveal(row)
            onActivated: {
                if (root.inPage) values.currentIndex = row.index;
                root.choose(row.index);
            }
            Keys.onRightPressed: e => {
                e.accepted = row.nested;
                if (e.accepted && !e.isAutoRepeat) root.choose(row.index);
            }
            Keys.onDownPressed: root.focusRow(row.index + 1)
            Keys.onUpPressed: root.focusRow(row.index - 1)
            Keys.onPressed: e => {
                if (root.inPage) return;
                const step = Math.max(1, Math.floor(quick.height / row.height) - 1);
                const last = rows.count - 1;
                const target = e.key === Qt.Key_Home ? 0 : e.key === Qt.Key_End ? last
                    : e.key === Qt.Key_PageUp ? Math.max(0, row.index - step)
                    : e.key === Qt.Key_PageDown ? Math.min(last, row.index + step) : -1;
                if (target >= 0) { e.accepted = true; root.focusRow(target); }
            }
        }
    }

    contentItem: ColumnLayout {
        spacing: Theme.sp2xs
        Keys.onEscapePressed: e => {
            if (search.activeFocus && search.inputMethodComposing) { e.accepted = false; return; }
            e.accepted = true;
            if (e.isAutoRepeat) return;
            if (root.searchable && search.text) {
                search.clear();
                search.forceActiveFocus(Qt.TabFocusReason);
            } else if (root.inPage) root.backRequested();
            else root.close();
        }

        // The small root list also keeps the calendar's Tab stops.
        Flickable {
            id: quick
            visible: !root.inPage
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: Theme.chipH
            Layout.preferredHeight: quickRows.implicitHeight
            contentHeight: quickRows.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            ScrollBar.vertical: ThinScrollBar {}
            onHeightChanged: if (visible && !moving) Qt.callLater(quick.revealFocus)
            function revealFocus() {
                if (!visible || moving) return;
                for (let i = 0; i < rows.count; ++i) {
                    const row = rows.itemAt(i) as ChoiceRow;
                    if (row && row.focusWithin) { reveal(row); break; }
                }
            }
            function reveal(row) {
                if (row.y < contentY) contentY = row.y;
                else if (row.y + row.height > contentY + height)
                    contentY = Math.max(0, row.y + row.height - height);
            }
            ColumnLayout {
                id: quickRows
                width: quick.width
                spacing: Theme.sp2xs
                Repeater {
                    id: rows
                    model: root.inPage ? [] : root.choices
                    delegate: ChoiceRow { Layout.fillWidth: true }
                }
            }
        }

        Item {
            visible: root.inPage
            Layout.fillWidth: true
            implicitHeight: Theme.chipH
            RowLayout {
                anchors.fill: parent
                spacing: Theme.spSm
                Icon {
                    name: "chevron-left"
                    size: Theme.px(15)
                    color: back.hovered ? Theme.text : Theme.textMuted
                }
                Text {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text: root.pageTitle
                    font.pixelSize: Theme.fsSm
                    font.weight: Theme.fwHeading
                    color: Theme.text
                }
            }
            ClickArea {
                id: back
                objectName: root.objectName + "-back"
                label: I18n.t("query.filters")
                onActivated: root.backRequested()
            }
        }
        DesktopField {
            id: search
            visible: root.searchable
            objectName: root.objectName + "-find"
            Layout.fillWidth: true
            Layout.bottomMargin: Theme.spSm
            placeholderText: I18n.t("common.search")
            Accessible.name: root.pageTitle
            font.pixelSize: Theme.fsMd
            color: Theme.text
            placeholderTextColor: Theme.textDim
            selectByMouse: true
            padding: Theme.spSm
            background: Rectangle {
                color: Theme.panel2
                border.color: search.activeFocus ? Theme.focusRing : Theme.border
                radius: Theme.radiusMd
            }
            Keys.onShortcutOverride: e => { if (!inputMethodComposing && e.matches(StandardKey.Find)) e.accepted = true; }
            Keys.onDownPressed: e => { e.accepted = !inputMethodComposing; if (e.accepted) root.focusRow(Math.max(0, values.currentIndex)); }
            Keys.onUpPressed: e => { e.accepted = !inputMethodComposing; if (e.accepted) root.focusRow(-1); }
            Keys.onPressed: e => {
                if (inputMethodComposing) return;
                if (e.matches(StandardKey.Find)) {
                    e.accepted = true;
                    selectAll();
                } else if (e.key === Qt.Key_PageDown || e.key === Qt.Key_PageUp) {
                    e.accepted = true;
                    root.focusRow(values.destination(e.key));
                } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                    e.accepted = true;
                    if (!e.isAutoRepeat) root.choose(values.currentIndex);
                }
            }
        }

        ChoiceList {
            id: values
            visible: root.inPage
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: Math.min(8, Math.max(1, count)) * (Theme.chipH + Theme.spSm)
            Layout.minimumHeight: Theme.chipH
            objectName: root.objectName + "-values"
            activeFocusOnTab: true
            keyNavigationWraps: true
            model: root.inPage ? root.visibleChoices : []
            onModelChanged: if (root.opened && root.inPage) root.restoreChoice()
            delegate: ChoiceRow { width: values.width - Theme.spXs }
            Keys.onShortcutOverride: e => { if (root.searchable && e.matches(StandardKey.Find)) e.accepted = true; }
            Keys.onPressed: e => {
                if (root.searchable && e.matches(StandardKey.Find)) {
                    e.accepted = true;
                    search.forceActiveFocus(Qt.ShortcutFocusReason);
                    search.selectAll();
                } else if (e.key === Qt.Key_PageUp || e.key === Qt.Key_PageDown
                        || e.key === Qt.Key_Home || e.key === Qt.Key_End) {
                    e.accepted = true;
                    if (values.count > 0) root.focusRow(values.destination(e.key));
                }
            }
            Keys.onSpacePressed: e => { if (!e.isAutoRepeat) root.choose(values.currentIndex); }
            Keys.onReturnPressed: e => { if (!e.isAutoRepeat) root.choose(values.currentIndex); }
            Keys.onEnterPressed: e => { if (!e.isAutoRepeat) root.choose(values.currentIndex); }
            Keys.onLeftPressed: root.backRequested()
            Text {
                visible: values.count === 0
                anchors.centerIn: parent
                text: I18n.t("query.noOptions")
                font.pixelSize: Theme.fsSm
                color: Theme.textMuted
            }
        }

        RowLayout {
            Layout.topMargin: Theme.spSm
            Layout.fillWidth: true
            PillButton {
                objectName: root.objectName + "-reset"
                visible: root.resetLabel.length > 0
                enabled: root.selectedIds.length > 0
                small: true
                text: root.resetLabel
                onClicked: root.resetRequested()
            }
            Text {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: root.resultText
                elide: Text.ElideRight
                font.pixelSize: Theme.fsSm
                color: Theme.textMuted
            }
            PillButton {
                objectName: root.objectName + "-done"
                small: true
                text: I18n.t("common.close")
                onClicked: root.close()
            }
        }
    }
}
