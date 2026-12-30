pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp

// The one-time coach mark card every hint is drawn with (src/hints/CoachMarks.h),
// mockup 6A:
//
//   NEW · 1 OF 2                                             ×
//   Title
//   [what it did, drawn — optional]
//   Body
//   [ key ] where it works                           (optional)
//   Skip all                          [secondary] [primary]
//
// Beside its anchor, never over a modal and never while typing (CoachMarkHost
// decides when). Any way out — a button, Esc, a press outside — counts as
// read: it never comes back ("Later" may put a feature hint off one day).
// "Skip all" reads every one for good (Help → "Show hints again" undoes it).
// It explains, points, or does the thing once; it never turns a setting on.
// Enter is the primary button, Tab walks the buttons. The primary button is
// the neutral one (DG-005).
Popup {
    PopupArrival { popup: root; dialog: false }
    id: root

    // The id in src/hints/CoachMarks.h, and the item it is about.
    required property string markId
    property Item anchor: null
    // Preferred side, then its opposite, then either free perpendicular edge.
    property string side: "right"
    // Below or above: centred on the anchor rather than at its left edge.
    property bool centered: false
    property int step: 1
    property int stepCount: 1
    // "New" / "New · 1 of 2" unless a coach mark says otherwise.
    property string badgeText: root.stepCount > 1 ? I18n.t("coach.badge").arg(root.step).arg(root.stepCount) : I18n.t("coach.new")
    property string title: ""
    property string body: ""
    property string primaryText: I18n.t("coach.gotIt")
    property string secondaryText: ""
    // A key chip under the body: the key as bound now, and where it works.
    property string keys: ""
    property string keysCaption: ""
    // The real thing ringed and the rest of the window dimmed (6A); the
    // window behind still takes the pointer, a press there reads the card.
    property bool spotlight: false
    // Steals no keys: quick capture keeps its caret (captureDates).
    property bool takesFocus: true
    // What the coach mark points at, drawn between title and body.
    default property alias extra: extraBox.data
    property bool showExtra: true

    signal primaryClicked()
    signal secondaryClicked()

    objectName: "coachmark-" + root.markId
    parent: root.anchor
    readonly property bool compact: !!Overlay.overlay && (Overlay.overlay.height < Theme.px(620)
        || Overlay.overlay.width < Theme.px(760))
    width: Theme.popupWidth(Theme.px(400), Overlay.overlay)
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    padding: compact ? Theme.spLg : Theme.spXl
    margins: Theme.spSm
    focus: root.takesFocus
    background: PopupSurface {}
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    modal: false
    dim: root.spotlight
    Overlay.modeless: Item {
        id: spot
        // The anchor in window coordinates, read when the layer appears.
        property rect r: Qt.rect(0, 0, 0, 0)
        function _measure() {
            const a = root.anchor;
            if (!a) return;
            const p = a.mapToItem(null, 0, 0);
            const pad = Theme.spXs;
            const r = Qt.rect(p.x - pad, p.y - pad, a.width + 2 * pad, a.height + 2 * pad);
            if (r.x !== spot.r.x || r.y !== spot.r.y || r.width !== spot.r.width || r.height !== spot.r.height) {
                spot.r = r;
                if (root.opened) Qt.callLater(root._place);
            }
        }
        Component.onCompleted: spot._measure()
        // The anchor moves under it: a card's CI chip slid ~45 px down as
        // the card opened its details after the layer was measured, and the
        // ring stayed on the description above it (dogfood 2026-10-22). Its
        // place in the window has no signal of its own: looked at each frame
        // while the ring is up (one mapToItem).
        Timer {
            interval: 80
            repeat: true
            running: root.spotlight && root.opened && AppController.appActive
            onTriggered: spot._measure()
        }
        // A card of steps stands by another item on the next one.
        Connections {
            target: root
            function onAnchorChanged() { Qt.callLater(spot._measure); }
        }
        onWidthChanged: spot._measure()
        onHeightChanged: spot._measure()
        Behavior on opacity { NumberAnimation { duration: Theme.durPop; easing.type: Theme.easeEnter } }
        Rectangle { color: Theme.scrim; x: 0; y: 0; width: spot.width; height: Math.max(0, spot.r.y) }
        Rectangle { color: Theme.scrim; x: 0; y: spot.r.y + spot.r.height; width: spot.width; height: Math.max(0, spot.height - spot.r.y - spot.r.height) }
        Rectangle { color: Theme.scrim; x: 0; y: spot.r.y; width: Math.max(0, spot.r.x); height: spot.r.height }
        Rectangle { color: Theme.scrim; x: spot.r.x + spot.r.width; y: spot.r.y; width: Math.max(0, spot.width - spot.r.x - spot.r.width); height: spot.r.height }
        Rectangle {
            objectName: "coachmark-ring"
            x: spot.r.x; y: spot.r.y; width: spot.r.width; height: spot.r.height
            color: "transparent"
            radius: Theme.radiusLg
            border.width: Theme.spXs
            border.color: Theme.focusRing
        }
    }

    // Runs `after` (a dialog the card opens), then closes: closing reads the
    // coach mark, and its anchor lets go of it straight after.
    function finish(after) {
        if (after) after();
        root.close();
    }
    // Settings, opened on the row a coach mark names (APP-210's reveal).
    // Main.qml's window (openSettingsItem, showQuery…), or none in a test.
    readonly property var hostWindow: root.anchor ? root.anchor.Window.window : null
    function openSettings(section, objectName, provider) {
        const w = root.hostWindow;
        const entry = { section: section, objectName: objectName || "", provider: provider || "" };
        root.close();
        if (w && w.openSettingsItem)
            w.openSettingsItem(entry);
    }

    function _place() {
        const a = root.anchor;
        const layer = root.Overlay.overlay;
        if (!a || !layer || !layer.width || !layer.height) return;
        const margin = root.margins;
        const p = a.mapToItem(layer, 0, 0);
        const free = {
            left: p.x - Theme.spMd - root.width - margin,
            right: layer.width - margin - p.x - a.width - Theme.spMd - root.width,
            above: p.y - Theme.spSm - root.height - margin,
            below: layer.height - margin - p.y - a.height - Theme.spSm - root.height
        };
        const order = root.side === "above" ? ["above", "below", "right", "left"]
            : root.side === "below" ? ["below", "above", "right", "left"]
            : root.side === "left" ? ["left", "right", "below", "above"]
            : ["right", "left", "below", "above"];
        let side = order[0];
        for (const candidate of order) {
            if (free[candidate] >= 0) { side = candidate; break; }
            if (free[candidate] > free[side]) side = candidate;
        }
        const x = p.x + (side === "right" ? a.width + Theme.spMd : side === "left" ? -root.width - Theme.spMd
            : root.centered ? (a.width - root.width) / 2 : 0);
        const y = p.y + (side === "below" ? a.height + Theme.spSm : side === "above" ? -root.height - Theme.spSm : 0);
        const local = a.mapFromItem(layer,
            Math.round(Math.max(margin, Math.min(layer.width - margin - root.width, x))),
            Math.round(Math.max(margin, Math.min(layer.height - margin - root.height, y))));
        root.x = local.x;
        root.y = local.y;
    }

    onAboutToShow: { bodyScroll.contentY = 0; root._place(); }
    onStepChanged: if (root.opened) { bodyScroll.contentY = 0; Qt.callLater(root._place); }
    onAnchorChanged: if (root.opened) Qt.callLater(root._place)
    onHeightChanged: if (root.visible) Qt.callLater(root._place)
    onWidthChanged: if (root.visible) Qt.callLater(root._place)
    Connections {
        target: root.Overlay.overlay
        enabled: root.visible
        function onHeightChanged() { Qt.callLater(root._place); }
        function onWidthChanged() { Qt.callLater(root._place); }
    }

    onOpened: { root._place(); AppController.coachMarkShown(root.markId); }
    onClosed: AppController.dismissCoachMark(root.markId)

    contentItem: ColumnLayout {
        spacing: root.compact ? Theme.spMd : Theme.spLg
        // Takes the keys when the card does: Enter is the primary button;
        // Tab goes on to Skip all and the buttons.
        focus: root.takesFocus
        Keys.onReturnPressed: (event) => { if (!event.isAutoRepeat) root.primaryClicked(); }
        Keys.onEnterPressed: (event) => { if (!event.isAutoRepeat) root.primaryClicked(); }
        Keys.onPressed: event => {
            const bottom = Math.max(0, bodyScroll.contentHeight - bodyScroll.height);
            if (!bottom || event.modifiers !== Qt.NoModifier) return;
            let y = bodyScroll.contentY;
            if (event.key === Qt.Key_PageDown) y += bodyScroll.height * .9;
            else if (event.key === Qt.Key_PageUp) y -= bodyScroll.height * .9;
            else if (event.key === Qt.Key_Home) y = 0;
            else if (event.key === Qt.Key_End) y = bottom;
            else return;
            bodyScroll.contentY = Math.max(0, Math.min(bottom, y));
            event.accepted = true;
        }

        // Without the keyboard (takesFocus false) Esc still reads it — the
        // first Esc closes the card, the next one is the anchor's again. In
        // an item: a Shortcut finds its window through one.
        Shortcut {
            sequence: "Esc"
            enabled: root.opened && !root.takesFocus
            onActivated: root.close()
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spSm
            Text {
                objectName: "coachmark-badge"
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.badgeText.toUpperCase()
                elide: Text.ElideRight
                color: Theme.accentStrong
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                font.weight: Theme.fwTitle
            }
            IconButton {
                objectName: "coachmark-close"
                Layout.preferredWidth: Theme.px(24)
                Layout.preferredHeight: Theme.px(24)
                // Esc already covers this action from any focus target.
                activeFocusOnTab: false
                label: I18n.t("common.close") + " · Esc"
                glyph: "×"
                onActivated: root.close()
            }
        }
        Flickable {
            id: bodyScroll
            objectName: "coachmark-scroll"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: contentHeight
            contentHeight: bodyColumn.implicitHeight
            contentWidth: width
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ThinScrollBar {}
            ColumnLayout {
                id: bodyColumn
                width: Math.max(0, bodyScroll.width - Theme.spMd)
                spacing: root.compact ? Theme.spMd : Theme.spLg
                Text {
                    objectName: "coachmark-title"
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: root.title
                    wrapMode: Text.Wrap
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsLg
                    font.weight: Theme.fwTitle
                }
                ColumnLayout {
                    id: extraBox
                    Layout.fillWidth: true
                    // A hidden parent also hides its visibleChildren. Count
                    // the attached items independently of the popup state.
                    visible: root.showExtra && extraBox.children.length > 0
                    spacing: Theme.spSm
                }
                Text {
                    objectName: "coachmark-body"
                    Layout.fillWidth: true
                    visible: root.body.length > 0
                    text: root.body
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }

                Rectangle {
                    objectName: "coachmark-keys"
                    Layout.fillWidth: true
                    visible: root.keys.length > 0
                    implicitHeight: keysRow.implicitHeight + 2 * Theme.spMd
                    radius: Theme.radiusMd
                    color: Theme.panel2
                    RowLayout {
                        id: keysRow
                        anchors.fill: parent
                        anchors.margins: Theme.spMd
                        spacing: Theme.spSm
                        KeyHint {
                            keys: root.keys
                            always: true
                            Layout.maximumWidth: bodyColumn.width * (root.keysCaption ? .55 : .9)
                            wrapMode: Text.Wrap
                        }
                        Text {
                            objectName: "coachmark-keys-caption"
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: root.keysCaption
                            wrapMode: Text.Wrap
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                        }
                    }
                }
            }
        }

        GridLayout {
            id: actions
            Layout.fillWidth: true
            Layout.topMargin: Theme.spXs
            readonly property bool both: !!root.secondaryText.length
            readonly property real buttons: primaryButton.implicitWidth + (both ? secondaryButton.implicitWidth + columnSpacing : 0)
            readonly property bool split: skipAll.implicitWidth + columnSpacing + buttons > root.availableWidth
            columns: buttons > root.availableWidth ? 1 : (both ? 2 : 1) + (split ? 0 : 1)
            rowSpacing: Theme.spSm
            columnSpacing: Theme.spSm
            Item {
                Layout.fillWidth: true
                Layout.columnSpan: actions.split ? actions.columns : 1
                implicitWidth: skipAll.implicitWidth
                implicitHeight: Math.max(skipAll.implicitHeight, Theme.px(24))
                Text {
                    id: skipAll
                    objectName: "coachmark-skipAll"
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: I18n.t("coach.skipAll")
                    color: skipArea.hovered || skipArea.keyboardFocused ? Theme.text : Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    font.underline: true
                    function activate() {
                        AppController.skipAllCoachMarks();
                        root.close();
                    }
                    ClickArea {
                        id: skipArea
                        label: I18n.t("coach.skipAll")
                        tip: I18n.t("coach.skipAll.hint")
                        onActivated: skipAll.activate()
                    }
                }
            }
            PillButton {
                id: secondaryButton
                objectName: "coachmark-secondary"
                Layout.alignment: Qt.AlignRight
                visible: actions.both
                small: true
                text: root.secondaryText
                onClicked: root.secondaryClicked()
            }
            PillButton {
                id: primaryButton
                objectName: "coachmark-primary"
                Layout.alignment: Qt.AlignRight
                small: true
                primary: true
                text: root.primaryText
                onClicked: root.primaryClicked()
            }
        }
    }
}
