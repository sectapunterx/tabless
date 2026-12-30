pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Templates as QQT
import TodoCpp
import "KeyRules.js" as KeyRules

// The editors' drop-down field. Basic's own list was a square slab the
// width of the field with 40px rows, no outline and the current choice only
// in bold, smaller than the field's own text (VISP-2). This one opens the
// same panel an AppMenu does: rounded, outlined, compact rows, a check on
// the current choice and the focus marker on the highlighted one.
ComboBox {
    id: box
    // The field's text colour (a priority field colours its value).
    property color textColor: Theme.text
    property int textWeight: Theme.fwBody
    // A stage ring before the value (a column picked for a tracker status,
    // sheet N/X-Set-Trackers, R3-127). Empty = none.
    property string ring: ""
    // A pill as wide as its value with a small caret, not a field.
    property bool compact: false

    implicitHeight: box.compact ? Theme.chipH : Theme.px(30)
    font.family: Theme.fontUi

    // Type to find (APP-279): "гот" picks "Готово". The letters open the
    // list on the first row that starts so (or has a word that does); Enter
    // takes it, as it takes a row reached with the arrows. A pause of a
    // second starts the search over.
    property string _typed: ""
    property real _typedAt: 0
    property int typedIndex: -1
    property string _typedLabel: ""
    property var _typedValue
    function chooseTyped(i) {
        box.typedIndex = i;
        box._typedLabel = i >= 0 && i < box.count ? box.textAt(i) : "";
        box._typedValue = box.valueRole && i >= 0 && i < box.count ? box.valueAt(i) : undefined;
        if (box.popup.visible && i >= 0) choices.positionViewAtIndex(i, ListView.Contain);
    }

    onHighlightedIndexChanged: box.typedIndex = -1
    Connections {
        target: box.popup
        function onClosed() { box.typedIndex = -1; box._typed = ""; box._typedAt = 0; }
    }
    function typeAhead(text) {
        const now = Date.now();
        const labels = [];
        for (let i = 0; i < box.count; i++) labels.push(box.textAt(i));
        const cur = box.typedIndex >= 0 ? box.typedIndex : (box.popup.visible ? box.highlightedIndex : box.currentIndex);
        const match = KeyRules.typeAheadStep(labels, text, cur, box._typed, box._typedAt, now);
        box._typed = match.typed;
        box._typedAt = now;
        if (match.index < 0) return;
        if (!box.popup.visible) box.popup.open();
        box.chooseTyped(match.index);
    }
    function commitTyped(i, retry) {
        if (!box.popup.visible || box.typedIndex !== i || i < 0) return;
        if (i >= box.count || box.textAt(i) !== box._typedLabel
                || (box.valueRole && box.valueAt(i) !== box._typedValue)) {
            box.popup.close();
            return;
        }
        // Use the ordinary delegate activation. Assigning currentIndex here
        // severs the caller's binding, e.g. when switching tasks in a sheet.
        choices.positionViewAtIndex(i, ListView.Contain);
        choices.forceLayout();
        // The delegate may use another style (e.g. GitChoiceBox). The
        // template is their common base, Basic.AbstractButton is a sibling.
        const button = choices.itemAtIndex(i) as QQT.AbstractButton;
        if (button && button.enabled) button.click();
        else if (!button && retry) Qt.callLater(box.commitTyped, i, false);
    }
    Keys.onPressed: event => {
        if (box.editable || box.inputMethodComposing || (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) return;
        if (box.popup.visible && box.count > 0) {
            const key = event.key;
            if (box.typedIndex >= 0 && (key === Qt.Key_Return || key === Qt.Key_Enter || key === Qt.Key_Space)) {
                event.accepted = true;
                if (!event.isAutoRepeat) box.commitTyped(box.typedIndex, true);
                return;
            }
            const i = box.typedIndex >= 0 ? box.typedIndex : box.highlightedIndex;
            const next = key === Qt.Key_Up ? i - 1 : key === Qt.Key_Down ? i + 1
                : key === Qt.Key_Home ? 0 : key === Qt.Key_End ? box.count - 1
                : key === Qt.Key_PageUp ? i - choices.pageStep()
                : key === Qt.Key_PageDown ? i + choices.pageStep() : undefined;
            if (next !== undefined) {
                box._typed = "";
                box._typedAt = 0;
                box.chooseTyped(Math.max(0, Math.min(box.count - 1, next)));
                event.accepted = true;
                return;
            }
        }
        const t = event.text;
        if (!t || !t.trim() || /[\x00-\x1f\x7f]/.test(t)) return;
        box.typeAhead(t);
        event.accepted = true;
    }
    FontMetrics { id: metrics; font: box.font }
    // Fit complete option names, including those outside the field's own
    // width. Keep work bounded for large trackers and closed controls.
    readonly property real _listWidth: {
        let desired = Theme.px(180);
        if (!box.popup || !box.popup.visible || box.width >= Theme.px(420)) return desired;
        const inset = 2 * (Theme.spLg + Theme.spXs) + Theme.fsMd + Theme.spXl;
        // A selected project may be far beyond the first visible batch.
        if (box.currentIndex >= 64 && box.currentIndex < box.count)
            desired = Math.min(Theme.px(420), Math.max(desired, metrics.advanceWidth(box.textAt(box.currentIndex)) + inset));
        for (let i = 0; i < Math.min(64, box.count); ++i) {
            desired = Math.max(desired, metrics.advanceWidth(box.textAt(i)) + inset);
            if (desired >= Theme.px(420)) return Theme.px(420);
        }
        return Math.ceil(desired);
    }
    HoverHandler { id: fieldHover; enabled: box.enabled; cursorShape: Qt.PointingHandCursor }
    ToolTip.visible: box.enabled && !box.popup.visible && !!valueText && valueText.visible && valueText.truncated
                     && (fieldHover.hovered || box.visualFocus)
    ToolTip.delay: 500
    ToolTip.text: box.displayText

    font.pixelSize: Theme.fsMd

    background: FieldFrame { control: box }
    contentItem: Item {
        readonly property real _lead: box.compact ? Theme.spMd : Theme.spLg
        implicitWidth: valueText.x + valueText.implicitWidth + box.indicator.width + Theme.spMd
        implicitHeight: valueText.implicitHeight
        StatusRing {
            id: ringMark
            visible: box.ring.length > 0
            x: parent._lead
            anchors.verticalCenter: parent.verticalCenter
            category: box.ring.length > 0 ? box.ring : "todo"
        }
        Text {
            id: valueText
            objectName: "combo-value"
            x: ringMark.visible ? ringMark.x + ringMark.width + Theme.spSm : parent._lead
            width: Math.max(0, parent.width - x - box.indicator.width - Theme.spMd)
            height: parent.height
            text: box.displayText
            textFormat: Text.PlainText
            font.family: box.font.family
            font.pixelSize: box.font.pixelSize
            font.weight: box.textWeight
            color: box.enabled ? box.textColor : Theme.textDim
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }
    }
    indicator: Text {
        x: box.width - width - (box.compact ? Theme.spMd : Theme.spLg)
        y: (box.height - height) / 2
        textFormat: Text.PlainText
        text: "▾"
        color: box.enabled ? Theme.textMuted : Theme.textDim
        font.pixelSize: box.compact ? Theme.fsXs : Theme.fsMd
    }

    delegate: ItemDelegate {
        id: row
        required property var modelData
        required property int index
        objectName: "combo-row"
        width: ListView.view ? ListView.view.width : box.width
        implicitHeight: Math.max(Theme.px(28), implicitContentHeight + 2 * Theme.spXs)
        Accessible.name: row.label
        Accessible.selected: row.current
        ToolTip.visible: box.popup.visible && rowLabel.truncated && (row.hovered
                         || (row.highlighted && AppController.keyboardNavigation))
        ToolTip.delay: 500
        ToolTip.text: row.label
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        highlighted: (box.typedIndex >= 0 ? box.typedIndex : box.highlightedIndex) === row.index
        leftPadding: Theme.spLg
        rightPadding: Theme.spLg
        readonly property bool current: box.currentIndex === row.index
        readonly property string label: {
            const m = row.modelData;
            if (box.textRole && m && typeof m === "object") return String(m[box.textRole] ?? "");
            return String(m ?? "");
        }
        contentItem: Row {
            spacing: Theme.spMd
            Text {
                width: Theme.fsMd
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: row.current ? "✓" : ""
                color: Theme.accentStrong
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                horizontalAlignment: Text.AlignHCenter
            }
            Text {
                id: rowLabel
                objectName: "combo-row-label"
                width: Math.max(0, row.availableWidth - Theme.fsMd - Theme.spMd)
                anchors.verticalCenter: parent.verticalCenter
                text: row.label
                textFormat: Text.PlainText
                color: row.current ? Theme.accentStrong : Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                elide: Text.ElideRight
            }
        }
        background: Rectangle {
            radius: Theme.radiusSm
            color: row.highlighted || row.down ? Theme.rowHighlight : "transparent"
            Rectangle {
                visible: row.highlighted
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: 3
                height: parent.height - 2 * Theme.spXs
                radius: Theme.radiusXs
                color: Theme.focusRing
            }
        }
    }

    popup: Popup {
        objectName: "combo-popup"
        onAboutToShow: if (box.enabled && !box.activeFocus) box.forceActiveFocus(Qt.PopupFocusReason)
        y: box.height + Theme.sp2xs
        width: Theme.popupWidth(Math.max(box.width, box._listWidth), box.Overlay.overlay)
        padding: Theme.spXs
        // Kept inside the window: a long list flips or shortens instead of
        // running off its bottom edge.
        margins: Theme.spMd
        // Reading contentHeight while ListView is rebuilding its rows can
        // re-enter popup sizing. Start at the ordinary delegate size, then
        // publish the actual height of custom delegates after layout.
        implicitHeight: Theme.popupHeight(Math.min((choices.measuredHeight || box.count
            * Math.max(Theme.px(28), Math.ceil(metrics.height) + 2 * Theme.spXs))
            + topPadding + bottomPadding, Theme.px(320)), box.Overlay.overlay)
        contentItem: ChoiceList {
            id: choices
            property real measuredHeight: 0
            function measureRows() { measuredHeight = model ? Math.max(0, contentHeight) : 0; }
            onContentHeightChanged: Qt.callLater(choices.measureRows)
            onModelChanged: if (!model) measuredHeight = 0
            model: box.popup.visible ? box.delegateModel : null
            currentIndex: box.typedIndex >= 0 ? box.typedIndex : box.highlightedIndex
        }
        background: PopupSurface {}
        enter: PopEnter {}
    }
}
