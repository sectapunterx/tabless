pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp

// A click on the sync indicator (X/N-Ntf-Toasts, R2-048): every source and
// how it is doing — "2 мин назад · 41 тикет", "вход истёк в 12:10 · войти",
// "ждёт сети · 1 изменение в очереди", a calendar link's last fetch — and
// "Синхронизировать всё" with its key. Facts only; "войти" opens Settings.
Popup {
    PopupArrival { popup: root; dialog: false }
    id: root
    objectName: "sync-popover"
    padding: Theme.spSm
    margins: Theme.spSm
    width: Theme.popupWidth(Theme.px(root.roomy ? 568 : 442), Overlay.overlay)
    background: PopupSurface {}
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

    signal signInRequested(string providerId)
    signal profileRequested(string providerId)

    property var api: AppController
    property var sources: root.api.syncSources
    property var calendars: IntegrationActivity.calendarSources
    property var paused: root.api.pausedFeatures
    readonly property bool roomy: !!Overlay.overlay && Overlay.overlay.width >= Theme.px(1140)
        && Overlay.overlay.height >= Theme.px(690)
    property Item opener: null
    property Item restoreItem: null
    property string owner: ""
    property bool restore: true
    readonly property bool canSync: root.sources.some(s => IntegrationActivity.inWorkspace(s) && !s.inFlight)
        || root.calendars.some(c => !c.busy && !c.writing)
    function openAt(anchor) {
        if (!anchor || root.visible) return;
        root.opener = anchor;
        root.restoreItem = anchor.Window.activeFocusItem;
        root.parent = anchor;
        root.open();
    }
    function place() {
        const overlay = root.Overlay.overlay;
        const a = root.opener;
        if (!root.visible || !overlay || !a) return;
        const p = a.mapToItem(overlay, 0, 0);
        const below = p.y + a.height + Theme.spXs;
        const above = p.y - root.height - Theme.spXs;
        const y = below + root.height + root.margins <= overlay.height || above < root.margins ? below : above;
        const local = a.mapFromItem(overlay,
            Math.max(root.margins, Math.min(overlay.width - root.width - root.margins, p.x)),
            Math.max(root.margins, Math.min(overlay.height - root.height - root.margins, y)));
        root.x = Math.round(local.x);
        root.y = Math.round(local.y);
        for (let i = 0; i < entries.count; ++i) {
            const row = root.entryAt(i);
            if (row && row.link.activeFocus) {
                root.follow(row.link);
                break;
            }
        }
    }
    function follow(item) {
        if (!item || !item.activeFocus || !root.visible) return;
        const y = item.mapToItem(sourceList, 0, 0).y;
        const lower = y + item.height + Theme.spXs;
        if (y < syncScroll.contentY) syncScroll.contentY = Math.max(0, y - Theme.spXs);
        else if (lower > syncScroll.contentY + syncScroll.height)
            syncScroll.contentY = Math.max(0, Math.min(syncScroll.contentHeight - syncScroll.height, lower - syncScroll.height));
    }
    function entryAt(index: int): var { return entries.itemAt(index); }
    function move(step) {
        const stops = [];
        for (let i = 0; i < entries.count; ++i) {
            const row = root.entryAt(i);
            if (row && row.link.visible) stops.push(row.link);
        }
        if (connectSources.visible) stops.push(connectSources);
        if (allSources.visible && allSources.enabled) stops.push(allSources);
        if (!stops.length) return;
        const at = stops.findIndex(item => item.activeFocus);
        if (at < 0 && syncScroll.activeFocus) {
            // An informational page may contain no action. Continue from
            // that page instead of returning to the first error.
            for (let i = step > 0 ? 0 : stops.length - 1; i >= 0 && i < stops.length; i += step) {
                const link = stops[i];
                if (link === allSources) continue;
                const y = link.mapToItem(syncScroll, 0, 0).y;
                if (step > 0 ? y + link.height < 0 : y > syncScroll.height) continue;
                link.forceActiveFocus(Qt.TabFocusReason);
                return;
            }
        }
        const next = at < 0 ? (step > 0 ? 0 : stops.length - 1) : (at + step + stops.length) % stops.length;
        stops[next].forceActiveFocus(step > 0 ? Qt.TabFocusReason : Qt.BacktabFocusReason);
    }
    function page(key) {
        const down = key === Qt.Key_End || key === Qt.Key_PageDown;
        const edge = key === Qt.Key_Home || key === Qt.Key_End;
        const limit = Math.max(0, syncScroll.contentHeight - syncScroll.height);
        const delta = syncScroll.height * (down ? 0.9 : -0.9);
        const y = edge ? (down ? limit : 0) : Math.max(0, Math.min(limit, syncScroll.contentY + delta));
        syncScroll.contentY = y;
        for (let i = down ? entries.count - 1 : 0; i >= 0 && i < entries.count; i += down ? -1 : 1) {
            const row = root.entryAt(i);
            if (!row || !row.link.visible) continue;
            const top = row.link.mapToItem(sourceList, 0, 0).y;
            if (top < y || top + row.link.height > y + syncScroll.height) continue;
            row.link.forceActiveFocus(Qt.TabFocusReason);
            return;
        }
        syncScroll.forceActiveFocus(Qt.TabFocusReason);
    }
    function act(row) {
        if (!root.opened || root.owner !== root.api.activeProfileId || !row.action
            || !root.rows.some(r => r.id === row.id && r.action === row.action && r.kind === row.kind)) return;
        root.restore = row.action !== "profile" && row.action !== "signIn" && row.action !== "enable";
        root.close();
        if (row.action === "signIn") root.signInRequested(row.id);
        else if (row.action === "profile") root.profileRequested(row.id);
        else if (row.action === "enable") root.api.trackerSettingsRequested(row.id, "int-enable-" + row.id);
        else if (row.action === "resume") root.api.retryFeature(row.kind + ":" + row.id);
        else if (row.action === "calendar") root.api.refreshCalendarSubscription(row.id);
        else if (row.action === "retry") root.api.syncProvider(row.id);
    }

    readonly property var rows: {
        const out = [];
        const paused = new Set((root.paused || []).map(p => p.id));
        for (const s of root.sources || []) {
            let state = "ok", detail = "", action = "";
            if (s.elsewhere || (s.profileId && s.profileId !== root.api.activeProfileId)) {
                state = "never";
                detail = s.profileName || I18n.t("sync.src.other");
                action = "profile";
            } else if (s.enabled === false) {
                state = "never";
                detail = I18n.t("sync.src.disabled");
                action = "enable";
            } else if (s.inFlight) {
                state = "syncing";
                detail = I18n.t("sync.src.syncing");
            } else if (s.failing && s.kind === "auth") {
                state = "error";
                detail = s.failedAt ? I18n.t("sync.src.authExpired").arg(s.failedAt) : I18n.t("sync.src.authExpiredNoTime");
                action = "signIn";
            } else if (paused.has("sync:" + s.id)) {
                state = "offline";
                detail = [I18n.t("sync.src.paused"), s.error].filter(Boolean).join(" · ");
                action = "resume";
            } else if (s.offline || s.kind === "network") {
                state = "offline";
                detail = I18n.t("sync.src.offline");
            } else if (s.failing && s.kind === "rateLimited") {
                state = "offline";
                detail = I18n.t("sync.src.rate");
                action = "retry";
            } else if (s.failing) {
                state = "error";
                detail = [s.error || I18n.t("sync.src.failed"), s.failedAt].filter(Boolean).join(" · ");
                action = "retry";
            } else if (s.lastOk) {
                detail = String(s.lastOk) + (s.items !== undefined && s.items >= 0
                    ? " · " + I18n.count(s.items, "sync.src.tickets") : "");
            } else {
                state = "never";
                detail = I18n.t("sync.src.never");
            }
            if (IntegrationActivity.inWorkspace(s)) {
                if (state !== "ok" && s.lastOk) detail += " · " + I18n.t("sync.ind.synced").arg(s.lastOk);
                if (!s.inFlight && s.waiting > 0) detail += " · " + I18n.count(s.waiting, "sync.src.queued");
            }
            out.push({id:s.id, kind:"sync", name:s.name, state, detail, action});
        }
        for (const c of root.calendars || []) {
            const kind = c.kind === "caldav" ? "CalDAV" : c.kind === "outlook" ? "Outlook" : "ICS";
            const busy = c.busy || c.writing;
            const stopped = paused.has("calendar:" + c.id);
            const last = I18n.syncStamp(c.lastSync);
            const status = busy ? I18n.t("sync.src.syncing") : stopped ? I18n.t("sync.src.paused")
                : c.error || (!last ? I18n.t("sync.src.never") : "");
            out.push({id:c.id, kind:"calendar", name:c.name || I18n.t("sync.src.calendar"),
                state: busy ? "syncing" : stopped ? "offline" : c.error ? "error" : last ? "ok" : "never",
                detail:[kind, status, last && (status || c.cached) ? I18n.t("sync.src.saved").arg(last) : last]
                    .filter(Boolean).join(" · "),
                action: busy || !c.id ? "" : stopped ? "resume" : c.error ? "calendar" : ""});
        }
        return out;
    }

    focus: true
    height: Theme.popupHeight(sourceList.implicitHeight + 2 * padding
        + (footer.visible ? footer.implicitHeight + Theme.spSm : 0), Overlay.overlay)
    onAboutToShow: {
        root.owner = root.api.activeProfileId;
        root.restore = true;
        syncScroll.contentY = 0;
    }
    onOpened: {
        root.place();
        if (AppController.keyboardNavigation) root.move(1);
    }
    onClosed: {
        const focus = root.restoreItem;
        if (root.restore && focus && focus.visible && focus.enabled && AppController.keyboardNavigation)
            focus.forceActiveFocus(Qt.BacktabFocusReason);
        root.restoreItem = null;
        root.opener = null;
    }
    onHeightChanged: if (visible) Qt.callLater(root.place)
    onWidthChanged: if (visible) Qt.callLater(root.place)
    Connections {
        target: root.api
        function onActiveProfileChanged() { root.restore = false; root.close(); }
    }
    contentItem: ColumnLayout {
        spacing: Theme.spSm
        Keys.onPressed: event => {
            if (event.modifiers !== Qt.NoModifier) return;
            if (event.key === Qt.Key_Up || event.key === Qt.Key_Down)
                root.move(event.key === Qt.Key_Down ? 1 : -1);
            else if ([Qt.Key_PageUp, Qt.Key_PageDown, Qt.Key_Home, Qt.Key_End].includes(event.key))
                root.page(event.key);
            else return;
            event.accepted = true;
        }
        Flickable {
            id: syncScroll
            objectName: "sync-popover-scroll"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: sourceList.implicitHeight
            clip: true
            contentWidth: width
            contentHeight: sourceList.implicitHeight
            onContentHeightChanged: if (root.opened) Qt.callLater(root.place)
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ThinScrollBar { cue: true }
            ColumnLayout {
                id: sourceList
                width: Math.max(0, syncScroll.width - Theme.spXs)
                spacing: 0
                Text {
                    visible: root.rows.length === 0
                    Layout.fillWidth: true
                    Layout.margins: Theme.spMd
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    text: I18n.t("sync.src.empty")
                }
                PillButton {
                    id: connectSources
                    objectName: "sync-popover-connect"
                    readonly property var host: sourceList.Window.window
                    Layout.leftMargin: Theme.spMd
                    Layout.bottomMargin: Theme.spSm
                    visible: !root.rows.length && !!host && typeof host.openSettingsItem === "function"
                    text: I18n.t("sync.src.connect")
                    primary: true
                    onClicked: {
                        if (!root.opened || root.owner !== root.api.activeProfileId || !visible) return;
                        root.restore = false;
                        const win = host;
                        root.close();
                        if (win) win.openSettingsItem({section: "integrations"});
                    }
                }
                Repeater {
                    id: entries
                    model: root.rows
                    delegate: Item {
                        id: src
                        required property var modelData
                        required property int index
                        readonly property alias link: action
                        objectName: "sync-popover-row-" + src.index
                        Layout.fillWidth: true
                        implicitHeight: Math.max(Theme.chipH + Theme.spSm, srcRow.implicitHeight + 2 * Theme.spSm)
                        Rectangle {
                            anchors.fill: parent
                            radius: Theme.radiusMd
                            color: action.keyboardFocused ? Theme.workFill : action.hovered ? Theme.rowHighlight : "transparent"
                        }
                        RowLayout {
                            id: srcRow
                            anchors.fill: parent
                            anchors.leftMargin: Theme.spSm
                            anchors.rightMargin: Theme.spMd
                            spacing: Theme.spMd
                            Icon {
                                size: Theme.px(15)
                                opacity: src.y + y >= syncScroll.contentY
                                    && src.y + y + height <= syncScroll.contentY + syncScroll.height ? 1 : 0
                                name: src.modelData.state === "offline" ? "pending"
                                    : src.modelData.state === "syncing" ? "progress"
                                    : src.modelData.state === "error" ? "info"
                                    : src.modelData.state === "ok" ? "check" : "ring"
                                color: !Style.urgency ? Theme.textMuted
                                     : src.modelData.state === "error" ? Theme.danger
                                     : src.modelData.state === "ok" ? Theme.success
                                     : src.modelData.state === "never" ? Theme.textMuted : Theme.warning
                            }
                            GridLayout {
                                id: detailGrid
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                columns: root.roomy && detailGrid.width >= Theme.px(406) ? 2 : 1
                                columnSpacing: Theme.spMd
                                rowSpacing: Theme.sp2xs
                                Text {
                                    Layout.fillWidth: true
                                    Layout.preferredWidth: detailGrid.columns > 1 ? Theme.px(144) : -1
                                    Layout.minimumWidth: detailGrid.columns > 1 ? Theme.px(144) : 0
                                    Layout.maximumWidth: detailGrid.columns > 1 ? Theme.px(144) : -1
                                    text: src.modelData.name
                                    textFormat: Text.PlainText
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsMd
                                    font.weight: Theme.fwTitle
                                    wrapMode: Text.Wrap
                                }
                                Text {
                                    objectName: "sync-popover-detail"
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: src.modelData.detail
                                    textFormat: Text.PlainText
                                    color: Style.urgency && src.modelData.state === "error" ? Theme.warning : Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                    wrapMode: Text.Wrap
                                }
                            }
                            Text {
                                id: signInT
                                visible: !!src.modelData.action
                                Layout.minimumHeight: Theme.chipH
                                verticalAlignment: Text.AlignVCenter
                                Layout.alignment: Qt.AlignVCenter
                                textFormat: Text.PlainText
                                text: src.modelData.action === "profile" ? I18n.t("settings.trk.profile")
                                    : src.modelData.action === "signIn" ? I18n.t("sync.src.signIn")
                                    : src.modelData.action === "enable" ? I18n.t("sync.src.settings") : I18n.t("sync.src.retry")
                                color: action.hovered || action.keyboardFocused ? Theme.text : Theme.link
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsMd
                                font.weight: Theme.fwTitle
                                font.underline: action.hovered || action.keyboardFocused
                                ClickArea {
                                    id: action
                                    objectName: "sync-popover-action-" + src.index
                                    anchors.margins: -Theme.spXs
                                    label: signInT.text + " · " + src.modelData.name
                                    Accessible.description: src.modelData.detail
                                    showTip: false
                                    onActiveFocusChanged: if (activeFocus) Qt.callLater(root.follow, action)
                                    onActivated: root.act(src.modelData)
                                }
                            }
                        }
                    }
                }
            }
        }
        ColumnLayout {
            id: footer
            Layout.fillWidth: true
            spacing: Theme.spXs
            visible: root.rows.length > 0
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 1
                color: Theme.border
            }
            AppMenuItem {
                id: allSources
                objectName: "sync-popover-all"
                Layout.fillWidth: true
                text: I18n.t("sync.all")
                shortcutId: "sync.all"
                enabled: root.canSync
                onTriggered: {
                    if (!root.opened || root.owner !== root.api.activeProfileId || !root.canSync) return;
                    root.close();
                    root.api.syncNow();
                }
            }
        }
    }
}
