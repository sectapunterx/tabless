pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import TodoCpp

// Settings → Appearance → Cursor colour (APP-174): the theme's accent first,
// then the ten swatches. `value` is the stored pick, "" for the accent;
// `selected` hands back the new one.
SettingsRow {
    id: ccRow
    property string value: ""
    signal selected(string color)
    readonly property var options: [""].concat(Theme.swatches)
    readonly property int selectedIndex: options.findIndex(opt => opt.toLowerCase() === value.toLowerCase())
    function choose(index: int) {
        const next = (index + ccRow.options.length) % ccRow.options.length;
        const dot = dots.itemAt(next) as CursorDot;
        if (!dot) return;
        ccRow.selected(dot.modelData);
        dot.focusDot();
    }
    GridLayout {
        id: swatches
        columnSpacing: Theme.spSm
        rowSpacing: Theme.spSm
        columns: Math.max(1, Math.min(ccRow.options.length,
            Math.floor((ccRow.width + columnSpacing) / (Theme.px(24) + columnSpacing))))
        Repeater {
            id: dots
            model: ccRow.options
            delegate: CursorDot {}
            component CursorDot: Rectangle {
                id: ccDot
                required property string modelData
                required property int index
                readonly property bool picked: ccDot.index === ccRow.selectedIndex
                function focusDot() { dotAction.forceActiveFocus(Qt.TabFocusReason); }
                objectName: "cursor-color-" + (ccDot.index === 0 ? "accent" : ccDot.index)
                implicitWidth: Theme.px(24); implicitHeight: implicitWidth; radius: width / 2
                color: ccDot.modelData.length ? ccDot.modelData : Theme.accent
                border.color: ccDot.picked ? Theme.text : Theme.border
                border.width: ccDot.picked ? 2 : 1
                Icon {
                    anchors.centerIn: parent
                    visible: ccDot.picked
                    name: "check"
                    size: Theme.fsSm
                    color: Theme.textOn(ccDot.color)
                }
                ClickArea {
                    id: dotAction
                    objectName: ccDot.objectName + "-click"
                    label: ccDot.index === 0 ? I18n.t("settings.appearance.cursorColor.accent")
                                             : I18n.t("swatch.name").arg(ccDot.index)
                    role: Accessible.RadioButton
                    tip: label + " · " + String(ccDot.color)
                    checkable: true
                    checked: ccDot.picked
                    activeFocusOnTab: checked || activeFocus || (ccRow.selectedIndex < 0 && ccDot.index === 0)
                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Home || event.key === Qt.Key_End) {
                            ccRow.choose(event.key === Qt.Key_Home ? 0 : ccRow.options.length - 1);
                            event.accepted = true;
                        }
                    }
                    Keys.onLeftPressed: ccRow.choose(ccDot.index - 1)
                    Keys.onRightPressed: ccRow.choose(ccDot.index + 1)
                    Keys.onUpPressed: if (ccDot.index >= swatches.columns) ccRow.choose(ccDot.index - swatches.columns)
                    Keys.onDownPressed: if (ccDot.index + swatches.columns < dots.count) ccRow.choose(ccDot.index + swatches.columns)
                    onActivated: ccRow.selected(ccDot.modelData)
                }
            }
        }
    }
}
