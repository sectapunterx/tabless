import QtQuick
import TodoCpp

// A local match under the field, shown only when the user opted in.
// Keep the address and line separate from a potentially very long title.
Item {
    id: root
    // The text to look at, and the task being edited (which would otherwise
    // find itself).
    property string text: ""
    property string excludeTaskId: ""
    property var hit: ({})
    property string request: ""
    readonly property bool shown: !!(root.hit && root.hit.id)
    readonly property bool enabledInSettings: !!(AppController.safety && AppController.safety.seenBefore)

    signal activated(var hit)

    visible: root.shown
    readonly property bool interacting: hintArea.pressed || hintArea.activeFocus
    function focusHit() { if (root.shown) hintArea.forceActiveFocus(Qt.TabFocusReason); }
    implicitWidth: Math.max(line.implicitWidth, address.implicitWidth + Theme.spSm + position.implicitWidth)
    implicitHeight: root.shown ? details.implicitHeight : 0

    onTextChanged: root.queueLookup()
    onExcludeTaskIdChanged: root.queueLookup()
    onEnabledInSettingsChanged: root.queueLookup()
    Component.onDestruction: root.cancel()
    Connections {
        target: AppController
        function onActiveProfileChanged() { root.cancel(); }
        function onErrorMemoryReady(token: string, page: var) {
            if (token !== root.request) return;
            root.request = "";
            root.hit = root.enabledInSettings && page.rows && page.rows.length ? page.rows[0] : ({});
        }
    }

    Timer {
        id: lookup
        interval: 400
        onTriggered: root.refresh()
    }

    function cancel() {
        lookup.stop();
        if (root.request) AppController.cancelErrorMemory(root.request);
        root.request = "";
        root.hit = ({});
    }
    function queueLookup() {
        root.cancel();
        if (root.enabledInSettings && root.text.length >= 8) lookup.restart();
    }
    function refresh() {
        root.cancel();
        if (root.enabledInSettings && root.text.length >= 8)
            root.request = AppController.requestErrorMemory(root.text, root.excludeTaskId, 0, 1, false, true);
    }

    function _date(d) {
        return I18n.fmtDate(d, "dayMonth");
    }

    Column {
        id: details
        width: root.width
        spacing: Theme.spXs
        Text {
            id: line
            objectName: "seen-before-hint"
            width: parent.width
            text: root.shown ? I18n.t("seen.hint").arg(root.hit.title) : ""
            textFormat: Text.PlainText
            color: hintArea.hovered ? Theme.accentStrong : Theme.text
            font.pixelSize: Theme.fsSm
            font.family: Theme.fontUi
            font.underline: hintArea.hovered
            elide: Text.ElideRight
        }
        Item {
            width: parent.width
            height: Math.max(address.implicitHeight, position.implicitHeight)
            Text {
                id: address
                objectName: "seen-before-address"
                anchors.left: parent.left
                anchors.right: position.left
                anchors.rightMargin: position.text ? Theme.spSm : 0
                text: root.shown ? [root.hit.profileName, root.hit.location].filter(Boolean).join(" · ") : ""
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.pixelSize: Theme.fsXs
                font.family: Theme.fontUi
                elide: Text.ElideMiddle
            }
            Text {
                id: position
                objectName: "seen-before-position"
                anchors.right: parent.right
                width: Math.min(implicitWidth, parent.width * 0.45)
                text: root.shown ? [root.hit.line >= 0 ? "L" + (root.hit.line + 1) : "", root._date(root.hit.date)]
                                    .filter(Boolean).join(" · ") : ""
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.pixelSize: Theme.fsXs
                font.family: Theme.fontUi
                elide: Text.ElideRight
            }
        }
    }
    ClickArea {
        id: hintArea
        objectName: "seen-before-open"
        label: root.shown ? [I18n.t("seen.open"), line.text, address.text, position.text, root.hit.basis, root.hit.excerpt]
                            .filter(Boolean).join("\n") : I18n.t("seen.open")
        onActivated: if (root.shown) root.activated(root.hit)
    }
}
