import QtQuick
import QtQuick.Controls.Basic
import TodoCpp

Button {
    id: root
    property bool primary: false
    property bool danger: false
    // A toggle that is on. Not `primary`: a filled accent pill is the one
    // action a screen offers, and a toggle painted the same way competed
    // with "+ Task" for it.
    property bool selected: false
    // A catalogue shortcut that does what this pill does. A third click with
    // the mouse suggests the key once (APP-166).
    property string shortcutId: ""
    // A key drawn after the label, in mono and muted ("Готово d", "Пауза t").
    property string keyHint: ""
    // Smaller padding and type (the meta column's "Пауза t").
    property bool small: false
    // The one filled button of a screen: neutral fill, dark label
    // (H2-Task "Готово d"). Never the accent (DG-005).
    property bool solid: false
    // A Button's clicked() is the same for Space and the mouse; a pill only
    // takes focus from Tab, so the pointer over it means it was clicked.
    onClicked: if (root.shortcutId.length > 0 && root.hovered && !root.visualFocus) AppController.noteMouseAction(root.shortcutId)

    padding: root.small ? Theme.spXs : Theme.spMd
    leftPadding: root.small ? Theme.spLg : Theme.spXl

    // Reachable with Tab and named for screen readers; the focus ring below
    // is the only sign of where the keyboard is.
    // Tab focus only: a pill clicked with the mouse must not keep the keyboard
    // (the board cursor keys stand down while a tabbed-to control has it).
    focusPolicy: Qt.TabFocus
    // A Controls Button presses on Space only; every other button in the app
    // (ClickArea, ActionButton) also takes Return and the keypad Enter, and a
    // dialog that opens with a pill focused promised Enter would answer it
    // (A1-9, A7-1, A5-16).
    Keys.onReturnPressed: (event) => root._pressByKey(event)
    Keys.onEnterPressed: (event) => root._pressByKey(event)
    function _pressByKey(event) {
        event.accepted = true;
        if (!root.enabled || event.isAutoRepeat) return;
        root._tipDismissed = true;
        if (root.checkable) root.toggle();
        root.clicked();
    }
    Accessible.role: Accessible.Button
    property string actionHint: ""
    readonly property string shortcutHint: root.keyHint || (root.shortcutId ? I18n.shortcut(root.shortcutId) : "")
    Accessible.name: root.actionHint || root.text
    property bool _tipDismissed: false
    readonly property bool _tipTarget: root.visible && root.enabled && (root.hovered || root.visualFocus)
    on_TipTargetChanged: _tipDismissed = false
    onPressedChanged: if (pressed) _tipDismissed = true
    ToolTip.visible: root._tipTarget && !root._tipDismissed
                     && (root.actionHint.length > 0 || (root.shortcutId.length > 0 && root.shortcutHint.length > 0))
    ToolTip.delay: 500
    ToolTip.text: (root.actionHint || root.text) + (root.shortcutHint ? "  " + root.shortcutHint : "")
    rightPadding: root.small ? Theme.spLg : Theme.spXl

    // Every hand-rolled button in the app switches the cursor; this one is a
    // Controls Button, which doesn't, so pills were the only clickable things
    // that kept an arrow cursor. A HoverHandler adds it without touching clicks.
    HoverHandler {
        cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ForbiddenCursor
    }
    // A disabled pill (e.g. "Create" before quick-capture has a title) used to
    // look exactly like an enabled one.
    opacity: enabled ? 1 : 0.45
    scale: root.down && !Theme.reducedMotion ? 0.97 : 1.0
    Behavior on scale { NumberAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }

    background: Rectangle {
        radius: Theme.radiusMd
        // Outlined, never filled (DG-005, X/N-Dlg-Small): the primary
        // action has the brighter line, a selected one the segment's look.
        color: root.solid ? (root.hovered ? Theme.textMuted : Theme.text)
              : root.selected ? Theme.segmentSelected
              : root.hovered ? Theme.withAlpha(Theme.text, 0.05) : "transparent"
        Behavior on color { enabled: root.hovered; ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        border.color: root.solid ? "transparent"
                   : root.danger  ? Theme.withAlpha(Theme.danger, root.hovered ? 0.7 : 0.45)
                   : root.primary ? (root.hovered ? Theme.textDim : Theme.buttonLinePrimary)
                   : root.selected ? (Style.fills ? "transparent" : Theme.segmentSelectedLine)
                   : (root.hovered ? Theme.buttonLinePrimary : Theme.buttonLine)
        Behavior on border.color { enabled: root.hovered; ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        border.width: 1
        // The cursor sits outside the pill, on the surface around it: a
        // border on a primary button's accent fill was 1.1–1.4:1 and could
        // not be seen. Theme.focusRing holds 3:1 on every surface.
        FocusRing {
            objectName: "pill-focus-ring"
            visible: root.visualFocus
        }
    }
    contentItem: Text {
        text: root.keyHint.length === 0 ? root.text
            : root.text + "&nbsp;&nbsp;<font face=\"" + Theme.fontMono + "\" color=\""
              + (root.solid ? Theme.withAlpha(Theme.bg, 0.6) : Theme.textMuted) + "\">" + root.keyHint + "</font>"
        textFormat: root.keyHint.length === 0 ? Text.PlainText : Text.StyledText
        font.family: Theme.fontUi
        font.pixelSize: root.small ? Theme.fsSm : Theme.fsMd
        font.weight: root.solid ? Theme.fwHeading : root.selected ? Theme.segmentSelectedWeight : Theme.fwBody
        color: root.solid ? Theme.bg
             : root.danger ? Theme.danger
             : root.primary || root.selected || root.hovered ? Theme.buttonTextPrimary : Theme.buttonText
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
    }
}
