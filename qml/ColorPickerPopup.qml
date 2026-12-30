// A colour picker: saturation/value square, hue strip, alpha strip and a hex
// field. Used by the theme editor; any "#rrggbb" / "#aarrggbb" goes in and
// comes out.
//
//   ColorPickerPopup { id: cp; onPicked: (hex) => store(hex) }
//   cp.openFor("#3bccdd", anchorItem)
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import TodoCpp

Popup {
    PopupArrival { popup: root; dialog: false }
    id: root
    // Keep the preview local. A drag must not create a theme, persist every
    // pixel or change the contrast of the popup while it is being used.
    signal picked(string hex)
    property Item opener
    property string original: ""
    readonly property real squareHeight: Math.max(Theme.px(72), Math.min(Theme.px(150),
        (Overlay.overlay ? Overlay.overlay.height : Theme.px(340)) - Theme.px(180)))

    property real hue: 0
    property real sat: 0
    property real val: 1
    property real alpha: 1
    readonly property color current: Qt.hsva(hue, sat, val, alpha)
    readonly property string hex: _hex(current)

    padding: Theme.spXl
    modal: true
    dim: false
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    margins: Theme.spSm
    width: Theme.popupWidth(Theme.px(296), Overlay.overlay)
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    onOpened: {
        hexField.forceActiveFocus(Qt.TabFocusReason);
        hexField.selectAll();
    }
    onClosed: {
        if (opener && opener.visible && opener.enabled) opener.forceActiveFocus(Qt.TabFocusReason);
        opener = null;
    }

    background: PopupSurface {}

    function _hex(c) {
        const h2 = (n) => ("0" + Math.round(n * 255).toString(16)).slice(-2);
        const rgb = h2(c.r) + h2(c.g) + h2(c.b);
        return c.a < 0.999 ? "#" + h2(c.a) + rgb : "#" + rgb;
    }

    // Load a colour without emitting: opening the picker must not write.
    function setColor(s, updateField = true) {
        const c = Qt.color(s);
        // Keep the hue while the colour is grey, or the strip jumps to red.
        if (c.hsvSaturation > 0 && c.hsvHue >= 0) hue = c.hsvHue;
        sat = c.hsvSaturation;
        val = c.hsvValue;
        alpha = c.a;
        if (updateField) hexField.text = s;
    }

    function openFor(s, anchorItem) {
        original = s.toLowerCase();
        setColor(original);
        opener = anchorItem || null;
        if (anchorItem) {
            const p = anchorItem.mapToItem(parent, 0, 0);
            const below = p.y + anchorItem.height + Theme.spXs;
            x = Math.max(margins, Math.min(p.x, parent.width - width - margins));
            y = below + height + margins <= parent.height ? below
                : Math.max(margins, p.y - height - Theme.spXs);
        }
        open();
    }

    function acceptColor() {
        if (!hexField.acceptableInput) return;
        // Keep typed channels exact. An HSV round trip may change one by 1.
        const next = hexField.normalized;
        if (next !== original) picked(next);
        close();
    }

    function adjust(event, part) {
        const k = event.key;
        if (k === Qt.Key_Return || k === Qt.Key_Enter) {
            event.accepted = true;
            if (!event.isAutoRepeat) acceptColor();
            return;
        }
        const dir = k === Qt.Key_Left || k === Qt.Key_Down || k === Qt.Key_PageDown ? -1
                  : k === Qt.Key_Right || k === Qt.Key_Up || k === Qt.Key_PageUp ? 1 : 0;
        if (!dir && k !== Qt.Key_Home && k !== Qt.Key_End) return;
        event.accepted = true;
        const step = k === Qt.Key_PageUp || k === Qt.Key_PageDown || (event.modifiers & Qt.ShiftModifier) ? 0.1 : 0.01;
        const next = (v, d) => k === Qt.Key_Home ? 0 : k === Qt.Key_End ? 1 : Math.max(0, Math.min(1, v + d * step));
        if (part === alphaStrip) alpha = next(alpha, dir);
        else if (part === hueStrip) hue = Math.min(0.9999, next(hue, k === Qt.Key_Up || k === Qt.Key_Down ? -dir : dir));
        else if (k === Qt.Key_Left || k === Qt.Key_Right) sat = next(sat, dir);
        else val = next(val, dir);
        hexField.text = hex;
    }

    contentItem: ColumnLayout {
        spacing: Theme.spLg

        RowLayout {
            spacing: Theme.spLg
            Layout.fillWidth: true

            // Saturation left → right, value bottom → top, at the chosen hue.
            Rectangle {
                id: svSquare
                objectName: "cp-sv"
                Layout.fillWidth: true
                Layout.preferredHeight: root.squareHeight
                activeFocusOnTab: true
                Accessible.role: Accessible.Slider
                Accessible.name: I18n.t("settings.theme.sv").arg(Math.round(root.sat * 100)).arg(Math.round(root.val * 100))
                Accessible.onIncreaseAction: { root.val = Math.min(1, root.val + 0.01); hexField.text = root.hex; }
                Accessible.onDecreaseAction: { root.val = Math.max(0, root.val - 0.01); hexField.text = root.hex; }
                Keys.onPressed: event => root.adjust(event, svSquare)
                FocusRing {}
                radius: Theme.radiusSm
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: "#ffffff" }
                    GradientStop { position: 1; color: Qt.hsva(root.hue, 1, 1, 1) }
                }
                Rectangle {
                    anchors.fill: parent
                    radius: Theme.radiusSm
                    gradient: Gradient {
                        GradientStop { position: 0; color: "#00000000" }
                        GradientStop { position: 1; color: "#ff000000" }
                    }
                }
                Rectangle {
                    width: Theme.px(12); height: width; radius: width / 2
                    x: root.sat * svSquare.width - radius
                    y: (1 - root.val) * svSquare.height - radius
                    color: "transparent"
                    border.color: root.val > 0.5 ? "#000000" : "#ffffff"
                    border.width: 2
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.CrossCursor
                    function _at(mx, my) {
                        root.sat = Math.max(0, Math.min(1, mx / width));
                        root.val = Math.max(0, Math.min(1, 1 - my / height));
                        hexField.text = root.hex;
                    }
                    onPressed: (m) => { svSquare.forceActiveFocus(Qt.MouseFocusReason); _at(m.x, m.y); }
                    onPositionChanged: (m) => { if (pressed) _at(m.x, m.y); }
                }
            }

            // Hue, top to bottom.
            Rectangle {
                id: hueStrip
                objectName: "cp-hue"
                Layout.preferredWidth: Theme.px(22)
                Layout.preferredHeight: root.squareHeight
                activeFocusOnTab: true
                Accessible.role: Accessible.Slider
                Accessible.name: I18n.t("settings.theme.hue").arg(Math.round(root.hue * 360))
                Accessible.onIncreaseAction: { root.hue = Math.min(0.9999, root.hue + 0.01); hexField.text = root.hex; }
                Accessible.onDecreaseAction: { root.hue = Math.max(0, root.hue - 0.01); hexField.text = root.hex; }
                Keys.onPressed: event => root.adjust(event, hueStrip)
                FocusRing {}
                radius: Theme.radiusSm
                gradient: Gradient {
                    GradientStop { position: 0/6; color: "#ff0000" }
                    GradientStop { position: 1/6; color: "#ffff00" }
                    GradientStop { position: 2/6; color: "#00ff00" }
                    GradientStop { position: 3/6; color: "#00ffff" }
                    GradientStop { position: 4/6; color: "#0000ff" }
                    GradientStop { position: 5/6; color: "#ff00ff" }
                    GradientStop { position: 6/6; color: "#ff0000" }
                }
                Rectangle {
                    x: -2; width: parent.width + 4; height: 4
                    y: root.hue * hueStrip.height - 2
                    color: "transparent"
                    border.color: Theme.text; border.width: 1
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    function _at(my) {
                        root.hue = Math.max(0, Math.min(0.9999, my / height));
                        hexField.text = root.hex;
                    }
                    onPressed: (m) => { hueStrip.forceActiveFocus(Qt.MouseFocusReason); _at(m.y); }
                    onPositionChanged: (m) => { if (pressed) _at(m.y); }
                }
            }
        }

        // Alpha, over a checkerboard so transparency is visible.
        Item {
            id: alphaStrip
            objectName: "cp-alpha"
            Layout.fillWidth: true
            Layout.preferredHeight: Theme.px(20)
            activeFocusOnTab: true
            Accessible.role: Accessible.Slider
            Accessible.name: I18n.t("settings.theme.opacity").arg(Math.round(root.alpha * 100))
            Accessible.onIncreaseAction: { root.alpha = Math.min(1, root.alpha + 0.01); hexField.text = root.hex; }
            Accessible.onDecreaseAction: { root.alpha = Math.max(0, root.alpha - 0.01); hexField.text = root.hex; }
            Keys.onPressed: event => root.adjust(event, alphaStrip)
            FocusRing {}
            Grid {
                anchors.fill: parent
                clip: true
                columns: Math.ceil(alphaStrip.width / 7)
                Repeater {
                    model: Math.ceil(alphaStrip.width / 7) * Math.ceil(alphaStrip.height / 7)
                    Rectangle {
                        required property int index
                        readonly property int cols: Math.ceil(alphaStrip.width / 7)
                        width: 7; height: 7
                        color: ((index % cols) + Math.floor(index / cols)) % 2 ? "#cccccc" : "#ffffff"
                    }
                }
            }
            Rectangle {
                anchors.fill: parent
                radius: Theme.radiusXs
                border.color: Theme.border; border.width: 1
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: Qt.hsva(root.hue, root.sat, root.val, 0) }
                    GradientStop { position: 1; color: Qt.hsva(root.hue, root.sat, root.val, 1) }
                }
            }
            Rectangle {
                width: 4; height: parent.height + 4; y: -2
                x: root.alpha * alphaStrip.width - 2
                color: "transparent"
                border.color: Theme.text; border.width: 1
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                function _at(mx) {
                    root.alpha = Math.max(0, Math.min(1, mx / width));
                    hexField.text = root.hex;
                }
                onPressed: (m) => { alphaStrip.forceActiveFocus(Qt.MouseFocusReason); _at(m.x); }
                onPositionChanged: (m) => { if (pressed) _at(m.x); }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spMd
            Rectangle {
                visible: root.width > Theme.px(240)
                Layout.preferredWidth: Theme.px(30); Layout.preferredHeight: Theme.px(30)
                radius: Theme.radiusMd
                color: root.original || "transparent"
                border.color: Theme.borderStrong
                Icon {
                    anchors.centerIn: parent
                    visible: revert.enabled
                    name: "undo"
                    color: Theme.textOn(parent.color)
                    size: Theme.fsMd
                }
                ClickArea {
                    id: revert
                    objectName: "cp-revert"
                    enabled: !!root.original && hexField.normalized !== root.original
                    label: I18n.t("settings.theme.revertColor").arg(root.original)
                    onActivated: {
                        root.setColor(root.original);
                        hexField.forceActiveFocus(Qt.TabFocusReason);
                        hexField.selectAll();
                    }
                }
            }
            Rectangle {
                Layout.preferredWidth: Theme.px(30); Layout.preferredHeight: Theme.px(30)
                radius: Theme.radiusMd
                color: root.current
                border.color: Theme.borderStrong
            }
            TextField {
                id: hexField
                ContextMenu.menu: TextEditMenu { editor: hexField }
                objectName: "cp-hex"
                Accessible.name: I18n.t("settings.theme.hex")
                readonly property string normalized: (text.charAt(0) === "#" ? text : "#" + text).toLowerCase()
                Layout.fillWidth: true
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsMd
                color: acceptableInput ? Theme.text : Theme.danger
                selectByMouse: true
                validator: RegularExpressionValidator { regularExpression: /#?([0-9a-fA-F]{6}|[0-9a-fA-F]{8})/ }
                background: FieldFrame {}
                onTextEdited: if (acceptableInput) root.setColor(normalized, false)
                onAccepted: root.acceptColor()
            }
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spMd
            Item { Layout.fillWidth: true }
            PillButton {
                text: I18n.t("common.cancel")
                onClicked: root.close()
            }
            PillButton {
                objectName: "cp-save"
                primary: true
                text: I18n.t("common.save")
                enabled: hexField.acceptableInput
                onClicked: root.acceptColor()
            }
        }
    }
}
