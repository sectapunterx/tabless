pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// Above the Tasks view (X/N-Err-Tracker, R2-035/036): one line per tracker
// problem that is not solved yet — what happened, what it means, one action,
// and × to put the line away until the problem changes. A toast says it
// once when it happens; this line stays. Below the lines, a tracker's first
// pull, while it runs: "загружаем ваши тикеты" alongside the board.
//
// Retrying a paused edit permits the user's next attempt. It never submits
// the previous edit. Other retries ask the existing service to read again.
//
// A feature paused after failing again and again (net/FeatureGate.h,
// 2026-10-21) gets a line too: what fails and since when, "requests
// stopped", and two answers — switch the feature off (its own setting, the
// connection stays) or try once now. × hides the line until the state
// changes; the feature stays paused.
Flickable {
    id: root
    objectName: "tracker-strip"

    signal signInRequested(string providerId)
    signal logRequested()
    // A paused feature's answers, after the controller has them.
    signal featureRetried(string featureId)
    signal featureSwitchedOff(string featureId)

    // Bound to the controller; a test can set it by hand.
    property var sources: AppController.syncSources
    property var paused: AppController.pausedFeatures
    // "<id>:<failedAtMs>" put away with ×; a new failure shows again.
    property var hidden: ({})

    // One sentence for a paused feature: what, who answers how, since when.
    function pausedFact(p) {
        const pattern = I18n.t("pause.name." + p.feature);
        const name = pattern.includes("%1") ? pattern.arg(p.nameArg || "") : pattern;
        const times = I18n.count(p.count || 0, "pause.times");
        const host = p.host && p.host.length > 0 ? p.host : I18n.t("pause.server");
        if (p.kind === "noAccess")
            return I18n.t("pause.noAccess").arg(name).arg(host).arg(p.status).arg(p.since).arg(times);
        if (p.status < 0)
            return I18n.t("pause.cli").arg(name).arg(p.since).arg(times);
        if (p.status === 0)
            return I18n.t("pause.noAnswer").arg(name).arg(host).arg(p.since).arg(times);
        return I18n.t("pause.errorStatus").arg(name).arg(host).arg(p.status).arg(p.since).arg(times);
    }

    readonly property var rows: {
        const out = [];
        const src = root.sources || [];
        const paused = root.paused || [];
        const pausedIds = {};
        for (let j = 0; j < paused.length; j++) {
            const p = paused[j];
            const provider = String(p.id).split(":")[1];
            if (["sync", "live", "ci", "edit"].includes(p.feature)
                && src.some(s => s.id === provider && !IntegrationActivity.inWorkspace(s))) continue;
            pausedIds[p.id] = true;
            if (p.hidden) continue;
            out.push({ key: "pause:" + p.id, id: p.id, icon: "pending", action: "featureRetry",
                       fact: root.pausedFact(p),
                       more: I18n.t(p.kind === "noAccess" ? "pause.stoppedNoAccess" : "pause.stopped"),
                       actionText: I18n.t(p.feature === "edit" ? "pause.allowEdit" : "pause.retry"),
                       action2: "featureOff", actionText2: I18n.t(p.feature === "live" ? "pause.offLive"
                           : p.feature === "sync" || p.feature === "calendar" ? "pause.offAutomatic" : "pause.off") });
        }
        let offline = false, waiting = 0, offlineKey = "";
        for (let i = 0; i < src.length; i++) {
            const s = src[i];
            if (!IntegrationActivity.inWorkspace(s) || s.inFlight) continue;
            // Its paused line says it already.
            if (pausedIds["sync:" + s.id]) continue;
            if (s.offline || s.kind === "network") {
                offline = true;
                waiting += s.waiting || 0;
                offlineKey += s.id + ":" + (s.failedAtMs || 0) + ",";
                continue;
            }
            if (!s.failing) continue;
            const key = s.id + ":" + (s.failedAtMs || 0);
            if (root.hidden[key]) continue;
            if (s.kind === "auth") {
                out.push({ key: key, id: s.id, icon: "info", action: "signIn",
                           fact: s.failedAt ? I18n.t("trk.strip.auth").arg(s.name).arg(s.failedAt)
                                            : I18n.t("trk.strip.authNoTime").arg(s.name),
                           more: I18n.t("trk.strip.stale").arg(s.name),
                           actionText: I18n.t("trk.strip.signIn") });
            } else if (s.kind === "rateLimited") {
                out.push({ key: key, id: s.id, icon: "pending", action: "retry",
                           fact: I18n.t("trk.strip.rate").arg(s.name),
                           more: I18n.t("trk.strip.rateNext"),
                           actionText: I18n.t("trk.strip.retryNow") });
            } else {
                const e = String(s.error || I18n.t("sync.src.failed"));
                out.push({ key: key, id: s.id, icon: "info", action: "retry",
                           fact: I18n.t("trk.strip.failed").arg(s.name)
                                 .arg(e.replace(/\.$/, "")),
                           more: I18n.t("trk.strip.stale").arg(s.name),
                           actionText: I18n.t("trk.strip.retry") });
            }
        }
        if (offline && !root.hidden["offline:" + offlineKey + waiting]) {
            out.push({ key: "offline:" + offlineKey + waiting, id: "", icon: "pending", action: "log",
                       fact: I18n.t("trk.strip.offline"),
                       more: waiting > 0 ? I18n.count(waiting, "trk.strip.offlineWaiting") : I18n.t("trk.strip.offlineSaved"),
                       actionText: I18n.t("trk.strip.log") });
        }
        return out;
    }
    // A tracker that has never answered and is pulling now (R2-036).
    readonly property var firstLoads: {
        const out = [];
        const src = root.sources || [];
        for (let i = 0; i < src.length; i++)
            if (IntegrationActivity.inWorkspace(src[i]) && src[i].inFlight && !src[i].everOk && !src[i].failing) out.push(src[i]);
        return out;
    }

    // `row` is a row or its key.
    function hide(row) {
        const key = typeof row === "string" ? row : row.key;
        if (!root.rows.some(r => r.key === key)) return;
        // A paused feature's line stays hidden across restarts, until its
        // state changes (the controller keeps that).
        if (key.indexOf("pause:") === 0) {
            AppController.hidePausedFeature(key.slice(6));
            return;
        }
        const h = {};
        for (const id of Object.keys(root.hidden)) {
            if (id.startsWith("offline:") && !key.startsWith("offline:")) h[id] = true;
            else if (root.sources.some(s => s.failing && id === s.id + ":" + (s.failedAtMs || 0))) h[id] = true;
        }
        h[key] = true;
        root.hidden = h;
    }
    function act(row, which) {
        const action = which || row.action;
        if (!root.rows.some(r => r.key === row.key && (r.action === action || r.action2 === action))) return;
        if (action === "signIn") root.signInRequested(row.id);
        else if (action === "retry") AppController.syncProvider(row.id);
        else if (action === "log") root.logRequested();
        else if (action === "featureRetry") {
            AppController.retryFeature(row.id);
            root.featureRetried(row.id);
        } else if (action === "featureOff") {
            AppController.disableFeature(row.id);
            root.featureSwitchedOff(row.id);
        }
    }

    visible: rows.length > 0 || firstLoads.length > 0
    readonly property bool compact: width < Theme.px(704)
        || (!!root.Window.window && root.Window.window.height < Theme.px(640))
    readonly property real heightLimit: root.Window.window && root.Window.window.height
        ? Math.max(Theme.chipH * 2, Math.floor(root.Window.window.height * (root.compact ? 0.21 : 0.24)))
        : Theme.px(152)
    // At rest, leave the last visible action on a complete line when the
    // next one would be sliced in half. A very tall item can still scroll.
    implicitHeight: {
        if (stack.implicitHeight <= root.heightLimit) return stack.implicitHeight;
        let used = 0;
        for (let i = 0; i < lines.count; ++i) {
            const row = lines.itemAt(i);
            if (!row) break;
            const next = used + (i ? stack.spacing : 0) + row.implicitHeight;
            if (next > root.heightLimit) break;
            used = next;
        }
        return used >= root.heightLimit * 0.65 ? used : root.heightLimit;
    }
    Layout.minimumHeight: 0
    Layout.maximumHeight: implicitHeight
    Layout.maximumWidth: Theme.px(1120) + Theme.spMd
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    contentWidth: width
    contentHeight: stack.implicitHeight
    QQC.ScrollBar.vertical: ThinScrollBar { cue: true }
    // The software scene graph can paint a Shape outside a clipped
    // Flickable. Keep its layout slot while it is off screen.
    function inView(top, size) {
        return top >= root.contentY && top + size <= root.contentY + root.height;
    }
    function follow(item) {
        if (!item || !item.activeFocus || root.height <= 0) return;
        const top = item.mapToItem(stack, 0, 0).y;
        const bottom = top + item.height + Theme.spSm;
        if (top < root.contentY + Theme.spXs) root.contentY = Math.max(0, top - Theme.spXs);
        else if (bottom > root.contentY + root.height)
            root.contentY = Math.max(0, Math.min(root.contentHeight - root.height, bottom - root.height));
    }
    function revealFocusedAction() {
        const focus = root.Window.activeFocusItem;
        if (!root.visible || !focus || !focus.visible) return;
        for (let item = focus; item && item !== root; item = item.parent) {
            if (item === stack) {
                root.follow(focus);
                break;
            }
        }
    }
    onHeightChanged: if (visible) Qt.callLater(root.revealFocusedAction)
    onContentHeightChanged: if (visible) Qt.callLater(root.revealFocusedAction)
    function returnFocus(index) {
        if (!root.visible || !lines.count) return;
        const row = lines.itemAt(Math.min(index, lines.count - 1)) as Problem;
        if (row) row.firstAction.forceActiveFocus(Qt.TabFocusReason);
    }
    Keys.onPressed: event => {
        if (event.modifiers !== Qt.NoModifier || (event.key !== Qt.Key_PageUp && event.key !== Qt.Key_PageDown)) return;
        const y = root.contentY + (event.key === Qt.Key_PageDown ? 1 : -1) * root.height * 0.85;
        root.contentY = Math.max(0, Math.min(root.contentHeight - root.height, y));
        root.forceActiveFocus(Qt.TabFocusReason);
        event.accepted = true;
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            root.hidden = ({});
            root.contentY = 0;
        }
    }

    ColumnLayout {
        id: stack
        width: Math.max(1, root.width - Theme.spMd)
        spacing: root.compact ? Theme.spXs : Theme.spSm
        Repeater {
            id: lines
            model: root.rows
            delegate: Problem {}
        }

        // The spinner and affected sources are enough. Keep the work surface
        // visible even while several providers answer their first request.
        RowLayout {
            id: firstLine
            visible: root.firstLoads.length > 0
            Layout.fillWidth: true
            Layout.margins: Theme.spXs
            spacing: Theme.spMd
            objectName: "tracker-first-load"
            Icon {
                name: "progress"
                color: Style.urgency ? Theme.warning : Theme.text
                opacity: root.inView(firstLine.y + y, height) ? 1 : 0
            }
            Text {
                objectName: "tracker-first-load-title"
                Layout.fillWidth: true
                text: I18n.t("trk.first.title").arg(root.firstLoads.map(s => s.name).join(", "))
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: Theme.fwTitle
            }
            Text {
                visible: !root.compact
                text: I18n.t("trk.first.note")
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
        }
    }
    component Problem: Rectangle {
        id: line
        required property var modelData
        required property int index
        readonly property alias firstAction: primary.ca
        readonly property bool stacked: line.width < Theme.px(line.modelData.action2 ? 760 : 530)
        objectName: "tracker-strip-row-" + line.index
        Layout.fillWidth: true
        Layout.maximumWidth: Theme.px(1120)
        implicitHeight: content.implicitHeight + 2 * (root.compact ? Theme.spSm : Theme.spMd)
        radius: Theme.radiusMd
        color: firstAction && firstAction.keyboardFocused ? Theme.workFill : "transparent"
        border.width: 1
        border.color: firstAction && firstAction.keyboardFocused ? Theme.workEdge : Theme.border
        RowLayout {
            id: content
            anchors.fill: parent
            anchors.leftMargin: Theme.spMd
            anchors.rightMargin: Theme.spSm
            spacing: Theme.spSm
            Icon {
                name: line.modelData.icon
                opacity: root.inView(line.y + y, height) ? 1 : 0
                Layout.alignment: line.stacked ? Qt.AlignTop : Qt.AlignVCenter
                Layout.topMargin: line.stacked ? Theme.spXs : 0
                color: !Style.urgency ? Theme.textMuted : line.modelData.icon === "info" ? Theme.danger : Theme.warning
            }
            GridLayout {
                id: body
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: line.stacked ? 1 : 2
                columnSpacing: Theme.spLg
                rowSpacing: Theme.spXs
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: Theme.sp2xs
                    Text {
                        objectName: "tracker-strip-fact"
                        Layout.fillWidth: true
                        text: line.modelData.fact
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        font.weight: Theme.fwTitle
                    }
                    Text {
                        objectName: "tracker-strip-more"
                        Layout.fillWidth: true
                        text: line.modelData.more
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                    }
                }
                GridLayout {
                    columns: line.width < primary.implicitWidth + off.implicitWidth + Theme.px(112) ? 1 : 2
                    columnSpacing: Theme.spXl
                    rowSpacing: Theme.spSm
                    Link {
                        id: primary
                        objectName: "tracker-strip-action"
                        text: line.modelData.actionText
                        detail: line.modelData.fact
                        onRun: root.act(line.modelData, line.modelData.action)
                    }
                    Link {
                        id: off
                        objectName: "tracker-strip-action2"
                        visible: !!line.modelData.action2
                        text: line.modelData.actionText2 || ""
                        detail: line.modelData.fact
                        onRun: root.act(line.modelData, line.modelData.action2)
                    }
                }
            }
            Item {
                implicitWidth: Theme.chipH
                implicitHeight: Theme.chipH
                Layout.alignment: line.stacked ? Qt.AlignTop : Qt.AlignVCenter
                Icon {
                    anchors.centerIn: parent
                    name: "close"
                    opacity: root.inView(line.y + parent.y + y, height) ? 1 : 0
                    size: Theme.px(12)
                    color: hideCA.hovered ? Theme.text : Theme.textMuted
                }
                ClickArea {
                    id: hideCA
                    objectName: "tracker-strip-hide"
                    label: I18n.t("trk.strip.dismiss")
                    Accessible.description: line.modelData.fact
                    onActiveFocusChanged: if (activeFocus) Qt.callLater(root.follow, hideCA)
                    onActivated: {
                        const keyboard = hideCA.activeFocus && AppController.keyboardNavigation;
                        const at = line.index;
                        root.hide(line.modelData);
                        if (keyboard) Qt.callLater(root.returnFocus, at);
                    }
                }
            }
        }
    }
    component Link: Text {
        id: link
        property string detail: ""
        readonly property alias ca: click
        signal run()
        Layout.minimumHeight: Theme.chipH
        verticalAlignment: Text.AlignVCenter
        textFormat: Text.PlainText
        color: click.hovered || click.keyboardFocused ? Theme.text : Theme.link
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsMd
        font.weight: Theme.fwTitle
        font.underline: click.hovered || click.keyboardFocused
        ClickArea {
            id: click
            objectName: link.objectName + "-open"
            anchors.margins: -Theme.sp2xs
            label: link.text
            Accessible.description: link.detail
            showTip: false
            onActiveFocusChanged: if (activeFocus) Qt.callLater(root.follow, click)
            onActivated: link.run()
        }
    }
}
