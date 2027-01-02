pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// "key value" chip (APP-259): a task property in the document header, a
// filter condition in the query bar, a picked option. A fixed height,
// line-height 1 and the content centred, so a row of chips lines up at any
// scale or density. Quiet keeps a thin grey outline; bold fills it
// (Theme.chipBg / chipBorder follow Style.chipFill). Activating it edits it,
// × (or Delete on it) removes it.
Item {
    id: root

    property string key: ""
    property string value: ""
    property string hint: ""
    // A value that is a signal (P0, "today"): coloured in the bold style only.
    property color valueColor: Theme.text
    property bool checkable: false
    property bool checked: false
    property bool removable: false
    // The × only while the pointer or the keyboard is on the chip, as a
    // badge over its corner (the quick capture sheet draws chips without
    // it, R3-098); Delete removes it all the same.
    property bool removeOnHover: false
    readonly property bool _inlineRemove: root.removable && !root.removeOnHover
    property bool small: false
    // Placeholder chip ("+ property"): a dashed outline, no key.
    property bool add: false
    // A status stage ("prog", "blocked"…): its ring before the value, in the
    // bold style only (H2-Task "Статус ◑ В работе"); quiet keeps the word.
    property string ring: ""
    // A signal tint (H2-Command: "статус Заблокировано" on red): a tinted
    // fill, no outline. Transparent = the plain chip.
    property color tone: "transparent"
    readonly property bool _toned: root.tone.a > 0
    // A parsed value (quick capture, sheets N/X-Oth-Capture, R4-074): a dim
    // hairline, no fill and a regular value in either style.
    property bool outlined: false
    // A glyph before the value (the estimate's clock, item 19), and the
    // value in the mono face for a number that is read as one.
    property string icon: ""
    property bool mono: false

    // The keyboard onto the chip, from outside (a popover it opened closed).
    function focusChip() { area.forceActiveFocus(); }

    signal clicked()
    signal removed()

    implicitHeight: small ? Theme.chipHSmall : Theme.chipH
    // The parent can compress a chip below its preferred width. Measure
    // without the layout, then let only the value shrink. Otherwise Row
    // centres the full caption outside a narrow filter and over its neighbour.
    readonly property int _iconSize: root.small ? Theme.iconSize - 4 : Theme.iconSize - 2
    readonly property int _ringSize: root.small ? Theme.iconSize - 2 : Theme.iconSize - 1
    readonly property real _removeSpace: root._inlineRemove ? Theme.iconSize + Theme.spXs : 0
    readonly property real _sideSpace: 2 * Theme.spMd
                + (root.ring.length && Style.fills ? root._ringSize + Theme.spXs : 0)
                + (root.icon.length ? root._iconSize + Theme.spXs : 0)
                + root._removeSpace
    readonly property real _keySpace: root.key.length ? Math.ceil(keyText.implicitWidth) + Theme.spXs : 0
    readonly property bool _showKey: root.key.length > 0 && width >= _sideSpace + _keySpace
                + Math.min(Math.ceil(valueText.implicitWidth), Theme.px(42))
    implicitWidth: Math.min(Theme.chipMaxW, _sideSpace + _keySpace + Math.ceil(valueText.implicitWidth))

    Rectangle {
        anchors.fill: parent
        radius: Theme.radiusMd
        visible: !root.add
        color: root._toned ? Theme.withAlpha(root.tone, area.hovered ? 0.24 : 0.16)
             : area.hovered ? Theme.surfaceCardHover : root.outlined ? "transparent" : Theme.chipBg
        Behavior on color { enabled: area.hovered; ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        border.width: root._toned ? 0 : 1
        border.color: root.outlined ? Theme.border : Theme.chipBorder
    }
    // "+ property": a dashed outline
    Canvas {
        id: dashed
        visible: root.add
        anchors.fill: parent
        onPaint: {
            const ctx = getContext("2d");
            ctx.reset();
            ctx.setLineDash([3, 3]);
            ctx.strokeStyle = Theme.borderStrong;
            ctx.lineWidth = 1;
            ctx.beginPath();
            ctx.roundedRect(0.5, 0.5, width - 1, height - 1, Theme.radiusMd, Theme.radiusMd);
            ctx.stroke();
        }
        Connections {
            target: Theme
            function onBorderStrongChanged() { dashed.requestPaint(); }
        }
    }

    ClickArea {
        id: area
        role: root.checkable ? Accessible.CheckBox : Accessible.Button
        checkable: root.checkable
        checked: root.checked
        Accessible.description: root.checkable ? root.hint : ""
        label: (root.key.length ? root.key + " " : "") + root.value
        showTip: valueText.truncated || root.hint.length > 0 || (root.key.length > 0 && !root._showKey)
        tip: root.hint.length > 0
            ? ((valueText.truncated || (root.key.length > 0 && !root._showKey)) && !root.hint.includes(root.value)
                ? label + "\n" + root.hint : root.hint)
            : root._showKey ? root.value : label
        onActivated: root.clicked()
        Keys.onDeletePressed: (event) => {
            if (root.removable && !event.isAutoRepeat) root.removed();
            event.accepted = true;
        }
    }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: Theme.spXs
        Text {
            id: keyText
            objectName: "property-chip-key"
            visible: root._showKey
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: root.key
            color: root._toned ? Qt.tint(Theme.textMuted, Theme.withAlpha(root.tone, 0.45)) : Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: root.small ? Theme.fsXs : Theme.fsSm
        }
        Loader {
            active: root.icon.length > 0
            visible: active
            anchors.verticalCenter: parent.verticalCenter
            sourceComponent: Icon {
                name: root.icon
                size: root._iconSize
                color: Theme.textMuted
            }
        }
        Loader {
            active: root.ring.length > 0 && Style.fills
            visible: active
            anchors.verticalCenter: parent.verticalCenter
            sourceComponent: StatusRing {
                category: root.ring
                size: root._ringSize
            }
        }
        Text {
            id: valueText
            anchors.verticalCenter: parent.verticalCenter
            objectName: "property-chip-value"
            width: Math.max(0, Math.min(Math.ceil(implicitWidth), root.width - root._sideSpace
                    - (root._showKey ? root._keySpace : 0)))
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: root.add ? "+ " + root.value : root.value
            color: root.add ? Theme.textDim : root._toned ? Qt.tint(Theme.text, Theme.withAlpha(root.tone, 0.3))
                 : root.outlined && root.valueColor === Theme.text ? Theme.textMuted : root.valueColor
            font.family: root.mono ? Theme.fontMono : Theme.fontUi
            font.pixelSize: root.small ? Theme.fsXs : Theme.fsSm
            font.weight: root.add || root.outlined ? Theme.fwBody : Theme.fwTitle
        }
        Loader {
            active: root._inlineRemove
            visible: active
            anchors.verticalCenter: parent.verticalCenter
            sourceComponent: RemoveButton { badge: false }
        }
    }

    Loader {
        active: root.removable && root.removeOnHover
        x: root.width - width / 2 - Theme.sp2xs
        y: -height / 2 + Theme.sp2xs
        z: 2
        sourceComponent: RemoveButton { badge: true }
    }

    // Only removable chips need an extra hit target. Switching between
    // inline and floating controls also resets the old target's hover.
    component RemoveButton: Rectangle {
        id: button
        required property bool badge
        objectName: button.badge ? "chip-remove-badge" : "chip-remove-inline"
        implicitWidth: Theme.iconSize
        implicitHeight: Theme.iconSize
        visible: !button.badge || area.hovered || removeArea.hovered || area.activeFocus || removeArea.activeFocus
        radius: width / 2
        color: button.badge ? Theme.panel3 : "transparent"
        border.width: button.badge ? 1 : 0
        border.color: Theme.chipBorder
        Icon {
            anchors.centerIn: parent
            name: "close"
            size: Theme.iconSize - (button.badge ? 6 : 4)
            color: removeArea.hovered ? Theme.text : Theme.textDim
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        }
        ClickArea {
            id: removeArea
            label: I18n.t("chip.remove") + " · " + area.label
            onActivated: root.removed()
        }
    }
}
