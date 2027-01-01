pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp

// The same pipeline reader in a small, anchored surface. The request
// belongs to a task in one workspace, even if another has the same id.
QQC.Popup {
    id: root
    objectName: "ci-popover"
    padding: Theme.spLg
    margins: Theme.spSm
    width: Theme.popupWidth(Theme.px(496), QQC.Overlay.overlay)
    height: Math.min(scroll.implicitHeight + topPadding + bottomPadding,
                     Math.max(0, (root.hostWindow ? root.hostWindow.height : Theme.px(500)) - Theme.spXl * 2))
    focus: true
    background: PopupSurface {}
    closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutside
    PopupArrival { popup: root; dialog: false }

    property string taskId: ""
    property string owner: ""
    readonly property var ci: panel.ci
    readonly property string ciState: panel.ciState
    readonly property string runKey: panel.runKey
    readonly property var hostWindow: root._anchor ? root._anchor.Window.window : null

    // Where it opens, relative to the card `a` ({x, y, w, h} in the window)
    // for a popover `pw` × `ph` in a window `ww` × `wh`, `m` kept clear at
    // the edges: under the card; with no room at the right (the last
    // column), beside the card on its left, not over the card below it;
    // with no room under it, above it. Whatever still does not fit is moved
    // inside the window (dogfood 2026-10-22: it ran past the right edge).
    function place(a, pw, ph, ww, wh, m) {
        let x = Theme.spXl;
        let y = a.h + Theme.spXs;
        if (a.x + x + pw > ww - m) {
            const beside = -pw - Theme.spXs;
            if (a.x + beside >= m) {
                x = beside;
                y = 0;
            } else {
                x = a.w - pw;
            }
        }
        if (y > 0 && a.y + y + ph > wh - m && a.y - ph - Theme.spXs >= m)
            y = -ph - Theme.spXs;
        x = Math.max(m - a.x, Math.min(x, ww - m - pw - a.x));
        y = Math.max(m - a.y, Math.min(y, wh - m - ph - a.y));
        return Qt.point(x, y);
    }
    property Item _anchor: null
    function _placeNow() {
        const a = root._anchor;
        if (!a || !a.Window.window) return;
        const at = a.mapToItem(null, 0, 0);
        const p = root.place({ x: at.x, y: at.y, w: a.width, h: a.height }, root.width, root.height,
                             a.Window.width, a.Window.height, Theme.spMd);
        root.x = p.x;
        root.y = p.y;
    }
    onVisibleChanged: if (visible) root._placeNow()
    onHeightChanged: if (visible) root._placeNow()
    onWidthChanged: if (visible) root._placeNow()
    onClosed: {
        root._anchor = null;
        root.taskId = "";
        scroll.contentY = 0;
    }
    Connections {
        target: root.hostWindow
        enabled: root.visible
        function onWidthChanged() { root._placeNow(); }
        function onHeightChanged() { root._placeNow(); }
    }
    Connections {
        target: AppController
        enabled: root.visible
        function onActiveProfileChanged() {
            if (root.owner !== AppController.activeProfileId) root.close();
        }
    }

    function openAt(anchor, id) {
        if (!anchor || !id) return;
        root.parent = anchor;
        root._anchor = anchor;
        root.owner = AppController.activeProfileId;
        root.taskId = id;
        root._placeNow();
        root.open();
    }

    contentItem: DialogScrollBody {
        id: scroll
        objectName: "ci-pop-scroll"
        focus: true
        Keys.onShortcutOverride: event => {
            if (panel.canFindLog && event.matches(StandardKey.Find)) event.accepted = true;
        }
        Keys.onPressed: event => {
            if (panel.canFindLog && event.matches(StandardKey.Find)) {
                event.accepted = true;
                panel.searchLog();
            }
        }
        RowLayout {
            Layout.fillWidth: true
            visible: !!request.text
            Text {
                id: request
                objectName: "ci-pop-request"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: [panel.target.project, panel.target.ref || panel.ci.ref].filter(Boolean).join(" ")
                textFormat: Text.PlainText
                elide: Text.ElideLeft
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: Theme.fwTitle
                color: Theme.textMuted
                QQC.ToolTip.visible: fullPath.hovered && truncated
                QQC.ToolTip.text: text
                HoverHandler { id: fullPath }
            }
            IconButton {
                objectName: "ci-pop-close"
                restColor: "transparent"
                border.width: 0
                label: I18n.t("review.close") + "  Esc"
                onActivated: root.close()
                Icon { anchors.centerIn: parent; name: "close"; size: Theme.fsMd; color: Theme.text }
            }
        }
        TaskCiPanel {
            id: panel
            Layout.fillWidth: true
            onAccessRequested: row => {
                const provider = panel.target.provider;
                if (!provider || root.owner !== AppController.activeProfileId) return;
                root.close();
                AppController.trackerSettingsRequested(provider, row);
            }
            inspectFailure: true
            taskId: root.visible && root.owner === AppController.activeProfileId ? root.taskId : ""
        }
        Text {
            visible: !panel.visible
            Layout.fillWidth: true
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            text: I18n.t("ci.state.unknown")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
    }
}
