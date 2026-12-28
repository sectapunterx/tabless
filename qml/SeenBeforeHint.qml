import QtQuick
import TodoCpp

// "You've seen this before" (APP-159): one quiet line under a field —
//
//   Looks like this came up before: “Login 500 after deploy” · 12 Sep
//
// — when what is in the field looks like an error or a stack trace and the
// user's own notes, docs or tasks already mention it. Clicking it opens that
// place. Looked up a moment after typing stops; nothing networked, nothing
// done beyond showing the line. Off unless Settings → Safety net turns it on.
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
    implicitWidth: line.implicitWidth
    implicitHeight: root.shown ? line.implicitHeight : 0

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

    Text {
        id: line
        objectName: "seen-before-hint"
        width: root.width
        text: {
            if (!root.shown) return "";
            const when = root._date(root.hit.date);
            const base = I18n.t("seen.hint").arg(root.hit.title);
            return [base, root.hit.profileName, root.hit.location, root.hit.line >= 0 ? "L" + (root.hit.line + 1) : "", when]
                .filter(Boolean).join(" · ");
        }
        textFormat: Text.PlainText
        color: hintArea.hovered ? Theme.accentStrong : Theme.textMuted
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        font.pixelSize: Theme.fsXs
        font.underline: hintArea.hovered
        elide: Text.ElideRight
        ClickArea {
            id: hintArea
            objectName: "seen-before-open"
            label: root.shown ? [I18n.t("seen.open"), line.text, root.hit.basis, root.hit.excerpt].filter(Boolean).join("\n")
                              : I18n.t("seen.open")
            onActivated: root.activated(root.hit)
        }
    }
}
