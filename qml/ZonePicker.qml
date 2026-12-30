// The meeting's time zone (A6-7): a small field under the editor's "Time
// zone" row, the way s opens one under a card. Local time first, then the
// zones the user's meetings are kept in; typing searches ("new york",
// "москва", "EST", "UTC+5"). Each row says what the meeting's start is
// there. Enter sets it, Esc leaves it as it was. The meeting does not move:
// the same moment, now kept on that zone's clock.
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp

Popup {
    PopupArrival { popup: root; dialog: false }
    id: root
    objectName: "zone-picker"
    modal: false
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    padding: Theme.spLg
    margins: Theme.spSm
    width: Theme.popupWidth(Theme.px(408), Overlay.overlay)
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    Connections {
        target: AppController
        function onActiveProfileChanged() { root.close(); }
    }

    // The zone set now ("" is local), and the meeting's start on the
    // viewer's clock, for the hour each row shows.
    property string current: ""
    property var date: new Date()
    property real hour: 9
    // UTC offsets and "UTC+..." searches refer to the same instant as
    // the local meeting time. The meeting can be months away, across DST.
    readonly property date at: new Date(root.date.getFullYear(), root.date.getMonth(), root.date.getDate(),
                                        0, Math.round(root.hour * 60))
    signal picked(string tz)

    property string query: ""
    property int index: 0

    function openFor(tz, date, hour) {
        root.current = tz || "";
        root.date = date;
        root.hour = hour;
        input.text = "";
        root.query = "";
        root.index = 0;
        open();
        input.forceActiveFocus();
        // The zone set now is under the cursor, so Enter keeps it.
        for (let i = 0; i < root.rows.length; i++)
            if (root.rows[i].id === root.current) { root.index = i; break; }
        list.positionViewAtIndex(root.index, ListView.Contain);
    }

    // Local time is always offered while nothing is typed, or when what is
    // typed is its name.
    function _localMatches(q) {
        if (q.length === 0) return true;
        const words = [I18n.t("event.zone.local"), "local", "местное"];
        for (const w of words)
            if (String(w).toLowerCase().indexOf(q) === 0) return true;
        return false;
    }
    readonly property var rows: {
        if (!root.visible) return [];
        const q = root.query.trim().toLowerCase();
        const out = [];
        const here = AppController.localZoneId();
        if (root._localMatches(q))
            out.push({ id: "", city: I18n.t("event.zone.local"), region: AppController.zoneName(here),
                       offset: AppController.zoneOffsetLabel("", root.at) });
        const found = AppController.timeZoneSearch(root.query, root.at);
        for (let i = 0; i < found.length; i++) out.push(found[i]);
        // The zone set now, when it is not among them and nothing is typed.
        if (q.length === 0 && root.current.length > 0 && !out.some(r => r.id === root.current))
            out.splice(1, 0, { id: root.current, city: AppController.zoneName(root.current), region: "",
                               offset: AppController.zoneOffsetLabel(root.current, root.at) });
        return out;
    }
    onRowsChanged: if (root.index >= root.rows.length) root.index = Math.max(0, root.rows.length - 1)

    // The meeting's start in a row's zone: "10:00", "10:00 · next day".
    function hourIn(tz) {
        const tzEff = tz.length > 0 ? tz : AppController.localZoneId();
        const h = AppController.zoneHour(root.date, root.hour, tzEff);
        if (isNaN(h)) return Theme.fmtHour(root.hour);
        const shift = AppController.zoneDayShift(root.date, root.hour, tzEff);
        return Theme.fmtHour(h) + (shift > 0 ? " · " + I18n.t("event.zone.nextDay")
                                 : shift < 0 ? " · " + I18n.t("event.zone.prevDay") : "");
    }

    function accept() {
        if (root.index < 0 || root.index >= root.rows.length) return false;
        const id = root.rows[root.index].id;
        root.close();
        root.picked(id);
        return true;
    }
    function _move(d) {
        if (root.rows.length === 0) return;
        root.index = (root.index + d + root.rows.length) % root.rows.length;
        list.positionViewAtIndex(root.index, ListView.Contain);
    }

    background: PopupSurface {}

    contentItem: ColumnLayout {
        spacing: Theme.spSm
        Text {
            textFormat: Text.PlainText
            text: I18n.t("event.zone.title")
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            font.weight: Theme.fwTitle
        }
        DesktopField {
            id: input
            objectName: "zone-input"
            Layout.fillWidth: true
            color: Theme.text
            placeholderText: I18n.t("event.zone.ph")
            placeholderTextColor: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            font.weight: Theme.fwBody
            selectByMouse: true
            rightPadding: clearButton.visible ? clearButton.width + Theme.spSm : Theme.spMd
            IconButton {
                id: clearButton
                objectName: "zone-clear"
                visible: input.text.length > 0
                anchors.right: parent.right
                anchors.rightMargin: Theme.spXs
                anchors.verticalCenter: parent.verticalCenter
                glyph: "×"
                label: I18n.t("settings.search.clear")
                restColor: "transparent"
                onActivated: {
                    input.clear();
                    input.forceActiveFocus(Qt.TabFocusReason);
                }
            }
            background: FieldFrame {
                color: "transparent"
                border.color: input.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.borderStrong
            }
            Accessible.name: I18n.t("event.zone.title")
            onTextChanged: {
                root.query = text;
                root.index = root.query ? 0 : Math.max(0, root.rows.findIndex(row => row.id === root.current));
                if (!root.index) list.positionViewAtBeginning();
                else list.positionViewAtIndex(root.index, ListView.Contain);
            }
            Keys.onDownPressed: e => { e.accepted = !inputMethodComposing; if (e.accepted) root._move(1); }
            Keys.onUpPressed: e => { e.accepted = !inputMethodComposing; if (e.accepted) root._move(-1); }
            Keys.onPressed: e => {
                if (inputMethodComposing) return;
                if (e.key === Qt.Key_PageDown || e.key === Qt.Key_PageUp) {
                    e.accepted = true;
                    root._move(list.destination(e.key) - root.index);
                } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                    e.accepted = true;
                    if (!e.isAutoRepeat) root.accept();
                }
            }
        }
        Text {
            objectName: "zone-none"
            visible: root.rows.length === 0
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("event.zone.none")
            wrapMode: Text.Wrap
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        ChoiceList {
            id: list
            objectName: "zone-list"
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(contentHeight,
                Math.max(Theme.px(48), Theme.popupHeight(Theme.px(480), Overlay.overlay) - Theme.px(148)))
            Layout.minimumHeight: Theme.px(48)
            Layout.fillHeight: true
            visible: count > 0
            model: root.rows
            currentIndex: root.index
            delegate: Item {
                id: zrow
                required property var modelData
                required property int index
                readonly property bool hot: root.index === zrow.index
                readonly property bool isSet: zrow.modelData.id === root.current
                width: ListView.view ? ListView.view.width : 0
                height: Theme.px(48)
                Accessible.role: Accessible.ListItem
                Accessible.name: [modelData.city, modelData.region, modelData.offset, root.hourIn(modelData.id)].filter(Boolean).join(" · ")
                Accessible.selected: zrow.hot
                Accessible.onPressAction: { root.index = zrow.index; root.accept(); }
                Rectangle {
                    anchors.fill: parent
                    radius: Theme.radius
                    color: zrow.hot ? Theme.workFill : pointer.containsMouse ? Theme.panel2 : "transparent"
                    border.color: zrow.hot ? Theme.workEdge : "transparent"
                }
                MouseArea {
                    id: pointer
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    ToolTip.visible: containsMouse
                    ToolTip.delay: 450
                    ToolTip.text: [zrow.modelData.city, zrow.modelData.id, root.hourIn(zrow.modelData.id)].filter(Boolean).join(" · ")
                    onClicked: { root.index = zrow.index; root.accept(); }
                }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.spMd
                    anchors.rightMargin: Theme.spMd
                    spacing: Theme.spSm
                    Icon {
                        name: "check"
                        opacity: zrow.isSet ? 1 : 0
                        size: Theme.px(15)
                        color: Theme.accentStrong
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: Theme.sp2xs
                        Text {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: zrow.modelData.city
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            font.weight: zrow.isSet ? Theme.fwTitle : Theme.fwBody
                            elide: Text.ElideRight
                        }
                        Text {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: [zrow.modelData.offset, zrow.modelData.region].filter(Boolean).join(" · ")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.features: Theme.tabularNums
                            font.pixelSize: Theme.fsSm
                            elide: Text.ElideRight
                        }
                    }
                    Text {
                        objectName: "zone-row-hour"
                        textFormat: Text.PlainText
                        text: root.hourIn(zrow.modelData.id)
                        color: zrow.hot ? Theme.text : Theme.textMuted
                        font.family: Theme.fontUi
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsSm
                        elide: Text.ElideRight
                        Layout.maximumWidth: zrow.width * 0.62
                    }
                }
            }
        }
        Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("event.zone.keys")
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            elide: Text.ElideRight
        }
    }
}
