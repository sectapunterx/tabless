pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "ArmGuard.js" as ArmGuard

// The time machine (APP-162, X-Dlg-TimeMachine): the snapshots in
// <dataDir>/history, and a way back to any of them. First what would change,
// then the restore; the current state is saved as a snapshot before it.
//
//   Снимки · 14 за 2 недели │ Вчера, 18:40
//   Сегодня                 │ ежечасный · профиль Example
//     09:12 · ежечасный 15  │ Если восстановить, по сравнению с сейчас
//   Вчера                   │ Задачи     вернутся 1 удалённая (APP-099) …
//     18:40 · …        14   │ Изменения  5 задач — статусы и сроки как тогда
//                           │ [Открыть копией в новом профиле] [Показать файл]
//                           │                     [Восстановить эту версию…]
//
// Keyboard: the list has focus on open, Up/Down picks a moment, Tab walks the
// actions, Esc closes. A deleted task's id in the diff brings back that one
// task (undoable); restoring everything asks twice and snapshots first.
Popup {
    PopupArrival { popup: root }
    id: root
    objectName: "time-machine"
    modal: true
    Overlay.modal: ModalScrim {}
    focus: true
    anchors.centerIn: Overlay.overlay
    parent: Overlay.overlay
    padding: 0
    width: Math.min(1100, (parent ? parent.width : 1100) - 2 * Theme.sp3xl)
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

    property var snapshots: []
    property var preview: ({})
    property bool detailsOpen: false
    property int previewTicket: 0
    property bool reading: false
    readonly property bool updating: reading || previewDebounce.running
    readonly property bool previewReady: !!current && preview.ok === true && (!preview.name || preview.name === current.name)
    height: Math.max(100, Math.min(Theme.px(680), (parent ? parent.height : 800) - Theme.sp2xl))
    readonly property var current: snapList.currentIndex >= 0 && snapList.currentIndex < root.snapshots.length
                                   ? root.snapshots[snapList.currentIndex] : null

    readonly property var dataSettings: {
        const s = AppController.appSettings;
        return (s && s.data) ? s.data : ({});
    }
    readonly property int keepDays: root.dataSettings.historyDays || 30
    readonly property int capMb: root.dataSettings.historyMaxMb || 200

    function showNow() {
        root.reload();
        root.open();
    }

    function _key(d) {
        const p2 = (n) => (n < 10 ? "0" : "") + n;
        return d.getFullYear() + "-" + p2(d.getMonth() + 1) + "-" + p2(d.getDate());
    }
    // "today" | "yesterday" | "earlier" — the list's sections.
    function groupOf(iso) {
        const today = new Date();
        if (iso === root._key(today)) return "today";
        if (iso === root._key(new Date(today.getFullYear(), today.getMonth(), today.getDate() - 1))) return "yesterday";
        return "earlier";
    }
    // Tasks and notes in every profile now: what each snapshot would change
    // is said on its row, and the list opens on the newest one that differs
    // (A5-12). It opened on the newest, "no changes", and finding the lost
    // tasks meant arrowing through every snapshot.
    property var _now: ({ tasks: 0, notes: 0 })
    function _nowCounts() {
        const ps = AppController.profiles;
        let result = { tasks: 0, notes: 0, people: 0, docs: 0, profiles: ps.length, events: AppController.events.rowCount() };
        for (const profile of ps) {
            for (const type of ["tasks", "notes", "people", "docs"]) result[type] += profile[type] || 0;
        }
        return result;
    }
    function _differs(s) {
        return ["tasks", "notes", "docs", "people", "events", "profiles"].some(type =>
                typeof s[type] === "number" && s[type] >= 0 && typeof root._now[type] === "number" && s[type] !== root._now[type]);
    }
    // "+15" / "−3": tasks a restore would bring back or take away.
    function deltaText(s) {
        const d = (s.tasks || 0) - root._now.tasks;
        return d === 0 ? "" : (d > 0 ? "+" : "−") + Math.abs(d);
    }
    function reload() {
        const keep = root.current ? root.current.name : "";
        root._now = root._nowCounts();
        root.snapshots = AppController.listSnapshots().map(s => Object.assign({ grp: root.groupOf(s.day) }, s));
        let idx = root.snapshots.length > 0 ? 0 : -1;
        for (let i = 0; i < root.snapshots.length; i++) {
            if (root._differs(root.snapshots[i])) {
                idx = i;
                break;
            }
        }
        for (let i = 0; i < root.snapshots.length; i++)
            if (root.snapshots[i].name === keep) idx = i;
        snapList.currentIndex = idx;
        root.loadPreview();
    }
    function loadPreview() {
        previewDebounce.stop();
        restoreAllBtn.armed = false;
        if (!root.current) {
            releasePreview();
            return;
        }
        root.previewTicket = AppController.requestSnapshotPreview(root.current.name, itemQuery.text);
        root.reading = root.previewTicket > 0;
    }
    function releasePreview() {
        previewDebounce.stop();
        if (root.previewTicket) AppController.releaseSnapshotPreview(root.previewTicket);
        root.previewTicket = 0;
        root.reading = false;
        root.preview = ({});
    }
    Connections {
        target: AppController
        function onSnapshotPreviewReady(ticket, name, data) {
            if (ticket !== root.previewTicket || !root.current || root.current.name !== name || previewDebounce.running) return;
            root.preview = data;
            root.reading = false;
        }
    }
    function setData(key, value) {
        let s = {};
        try { s = JSON.parse(AppController.appSettingsJson || "{}") || {}; } catch (e) { s = {}; }
        const d = Object.assign({}, s.data || {});
        d[key] = value;
        s.data = d;
        AppController.appSettingsJson = JSON.stringify(s);
    }

    function dayLabel(iso) {
        const g = root.groupOf(iso);
        if (g === "today") return I18n.t("tm.today");
        if (g === "yesterday") return I18n.t("tm.yesterday");
        return I18n.fmtDate(new Date(iso + "T00:00:00"), "dayMonth");
    }
    // What kind of snapshot: the hourly one, or one taken before something.
    function kindText(tag) {
        if (!tag) return I18n.t("tm.kind.hourly");
        if (tag === "pre") return I18n.t("tm.tag.pre");
        if (tag === "profile") return I18n.t("tm.tag.profile");
        return tag;
    }
    function rowText(s) {
        const lead = s.grp === "earlier" ? root.dayLabel(s.day) : s.time;
        return lead + " · " + root.kindText(s.tag);
    }
    function listHead() {
        const n = root.snapshots.length;
        if (n === 0) return I18n.t("tm.listHead.none");
        const a = new Date(root.snapshots[n - 1].day + "T00:00:00");
        const b = new Date(root.snapshots[0].day + "T00:00:00");
        const days = Math.max(1, Math.round((b - a) / 86400000) + 1);
        return I18n.t("tm.listHead").arg(n).arg(I18n.count(days, "tm.days"));
    }
    function profileLine() {
        const ps = root.preview.profiles || [];
        if (ps.length === 1) return I18n.t("tm.profileOne").arg(ps[0].name);
        return I18n.count(ps.length, "tm.profilesN");
    }

    // ── the diff, row by row ──
    readonly property var _missingTasks: (root.preview.missing || []).filter(m => m.kind === "task")
    readonly property var _totals: root.preview.totals || ({})
    function _esc(s) { return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;"); }
    function tasksText() {
        const parts = [];
        const back = root._missingTasks;
        const totalBack = root._totals.tasksRemoved || 0;
        if (totalBack > 0) {
            const ids = back.slice(0, 5).map(m => "<a href=\"" + root._esc(m.id) + "\">" + root._esc(m.id) + "</a>").join(", ");
            parts.push(I18n.count(totalBack, "tm.diff.tasksBack") + (ids ? " (" + ids + (totalBack > 5 ? ", …" : "") + ")" : ""));
        }
        const added = root._totals.tasksAdded || 0;
        if (added > 0) parts.push(I18n.count(added, "tm.diff.tasksGone"));
        return parts.length > 0 ? parts.join(", ") : I18n.t("tm.diff.same");
    }
    function changesText() {
        const n = root._totals.tasksChanged || 0;
        return n > 0 ? I18n.count(n, "tm.diff.changed") : I18n.t("tm.diff.same");
    }
    function notesText() {
        const t = root._totals;
        const parts = [];
        if ((t.notesRemoved || 0) > 0) parts.push(I18n.count(t.notesRemoved, "tm.diff.notesBack"));
        if ((t.notesAdded || 0) > 0) parts.push(I18n.count(t.notesAdded, "tm.diff.notesGone"));
        if ((t.notesChanged || 0) > 0) parts.push(I18n.count(t.notesChanged, "tm.diff.notesChanged"));
        return parts.length > 0 ? parts.join(", ") : I18n.t("tm.diff.same");
    }
    function countText(prefix) {
        const back = root._totals[prefix + "Removed"] || 0;
        const gone = root._totals[prefix + "Added"] || 0;
        const changed = root._totals[prefix + "Changed"] || 0;
        return back || gone || changed ? I18n.t("tm.diff.counts").arg(back).arg(changed).arg(gone) : I18n.t("tm.diff.same");
    }
    // Profiles made since then go with the restore (IDIOT-SHELL-5).
    function profilesGoneText() {
        return (root.preview.removedProfiles || []).map(p => I18n.t("tm.diff.profileGone").arg(p.name)
                                                            .arg(I18n.count(p.tasks, "tm.diff.profileTasks"))).join(", ");
    }
    readonly property var diffRows: ((root.preview.removedProfiles || []).length > 0
            ? [{ k: I18n.t("tm.diff.k.profiles"), v: root.profilesGoneText(), links: false }] : []).concat([
        { k: I18n.t("tm.diff.k.tasks"), v: root.tasksText(), links: true },
        { k: I18n.t("tm.diff.k.changes"), v: root.changesText(), links: false },
        { k: I18n.t("tm.diff.k.notes"), v: root.notesText(), links: false },
        { k: I18n.t("tm.diff.k.events"), v: root.countText("events"), links: false },
        { k: I18n.t("tm.diff.k.people"), v: root.countText("people"), links: false },
        { k: I18n.t("tm.diff.k.meta"), v: (root.preview.profileChanges || []).join(", ") || I18n.t("tm.diff.same"), links: false },
        { k: I18n.t("tm.diff.k.settings"), v: I18n.t("tm.diff.settings"), links: false }
    ])
    // One deleted task back, from its id in the diff.
    function restoreTask(id) {
        if (!root.previewReady || root.updating) return;
        const m = root._missingTasks.filter(x => x.id === id)[0];
        if (!m) return;
        AppController.restoreSnapshotItem(root.current.name, "task", m.profileId, m.id);
        root.loadPreview();
    }
    // The snapshot's copy of a profile, as a new profile: the active one if it
    // was there, else the first.
    function openAsCopy(profileId) {
        if (!root.previewReady || root.updating) return;
        const ps = root.preview.profiles || [];
        let pid = profileId || "";
        if (!pid) {
            pid = ps.length > 0 ? ps[0].id : "";
            for (let i = 0; i < ps.length; i++) if (ps[i].id === AppController.activeProfileId) pid = ps[i].id;
        }
        if (pid.length === 0) return;
        const id = AppController.restoreSnapshotProfile(root.current.name, pid);
        if (!id) return;
        AppController.activeProfileId = id;
        root.close();
    }

    // Arrowing through a month of snapshots must not inflate every one on the way.
    Timer {
        id: previewDebounce
        interval: 120
        onTriggered: root.loadPreview()
    }

    background: ModalSurface {}

    contentItem: RowLayout {
        spacing: 0

        // ── Left: the moments ──
        ColumnLayout {
            Layout.preferredWidth: Math.min(320, root.width * 0.30)
            Layout.maximumWidth: Math.min(320, root.width * 0.30)
            Layout.fillHeight: true
            Layout.margins: Theme.spLg
            spacing: Theme.spXs

            Text {
                objectName: "time-machine-head"
                Layout.leftMargin: Theme.spSm
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.listHead()
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            Text {
                visible: root.snapshots.length === 0
                Layout.leftMargin: Theme.spSm
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t("tm.empty")
                color: Theme.textMuted
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }

            ListView {
                id: snapList
                objectName: "time-machine-list"
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredHeight: Math.min(contentHeight, 380)
                clip: true
                focus: true
                activeFocusOnTab: true
                keyNavigationEnabled: true
                boundsBehavior: Flickable.StopAtBounds
                model: root.snapshots
                currentIndex: -1
                highlightMoveDuration: 0
                ScrollBar.vertical: ThinScrollBar {}
                onCurrentIndexChanged: {
                    if (copyMenu.visible) copyMenu.close();
                    root.preview = ({});
                    restoreAllBtn.armed = false;
                    previewDebounce.restart();
                }
                Keys.onReturnPressed: root.loadPreview()

                section.property: "grp"
                section.criteria: ViewSection.FullString
                section.delegate: Text {
                    required property string section
                    width: snapList.width
                    leftPadding: Theme.spSm
                    topPadding: Theme.spMd
                    bottomPadding: Theme.spXs
                    textFormat: Text.PlainText
                    text: section === "today" ? I18n.t("tm.today") : section === "yesterday" ? I18n.t("tm.yesterday") : I18n.t("tm.earlier")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                }

                delegate: Rectangle {
                    id: snapRow
                    required property var modelData
                    required property int index
                    readonly property bool on: snapList.currentIndex === snapRow.index
                    objectName: "time-machine-snap-" + index
                    width: snapList.width
                    implicitHeight: Theme.chipH + Theme.spXs
                    radius: Theme.radiusMd
                    color: snapRow.on ? Theme.panel3 : (snapMA.hovered ? Theme.panel2 : "transparent")
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    // The chosen version: filled; bold adds a light bar on the
                    // left (N-Dlg-TimeMachine, R3-079). No ring round the row.
                    Rectangle {
                        visible: snapRow.on && Style.fills
                        anchors.left: parent.left
                        anchors.top: parent.top; anchors.bottom: parent.bottom
                        anchors.topMargin: Theme.spXs; anchors.bottomMargin: Theme.spXs
                        width: Theme.cursorBarH
                        radius: width / 2
                        color: Theme.text
                    }
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.spSm
                        anchors.rightMargin: Theme.spSm
                        spacing: Theme.spMd
                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: root.rowText(snapRow.modelData)
                            color: snapRow.on ? Theme.text : Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            font.weight: snapRow.on ? Theme.fwTitle : Theme.fwBody
                        }
                        Text {
                            objectName: "tm-row-delta"
                            visible: text.length > 0
                            textFormat: Text.PlainText
                            text: root.deltaText(snapRow.modelData)
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.features: Theme.tabularNums
                            font.pixelSize: Theme.fsXs
                            font.weight: Theme.fwTitle
                        }
                        Text {
                            textFormat: Text.PlainText
                            text: I18n.count(snapRow.modelData.tasks, "tm.tasksN")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                    }
                    ClickArea {
                        id: snapMA
                        label: root.rowText(snapRow.modelData)
                        showTip: false
                        activeFocusOnTab: false
                        onActivated: {
                            snapList.currentIndex = snapRow.index;
                            snapList.forceActiveFocus();
                        }
                    }
                }
            }

            Item { Layout.fillHeight: true }
            // How long and how much history is kept, next to what it keeps.
            Text {
                id: keepText
                objectName: "time-machine-keep"
                Layout.leftMargin: Theme.spSm
                Layout.topMargin: Theme.spMd
                textFormat: Text.PlainText
                text: I18n.t("tm.keepLine").arg(I18n.t("tm.keep.days").arg(root.keepDays)).arg(I18n.t("tm.cap.mb").arg(root.capMb))
                color: keepMA.hovered ? Theme.text : Theme.textMuted
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                font.underline: keepMA.hovered
                ClickArea {
                    id: keepMA
                    label: keepText.text
                    onActivated: keepMenu.popup(keepText, 0, keepText.height)
                }
                AppMenu {
                    id: keepMenu
                    objectName: "time-machine-keep-menu"
                    Repeater {
                        model: [7, 30, 90]
                        delegate: AppMenuItem {
                            required property int modelData
                            objectName: "time-machine-days-" + modelData
                            text: I18n.t("tm.keep") + " " + I18n.t("tm.keep.days").arg(modelData)
                            marked: root.keepDays === modelData
                            onTriggered: root.setData("historyDays", modelData)
                        }
                    }
                    AppMenuSeparator {}
                    Repeater {
                        model: [100, 200, 500]
                        delegate: AppMenuItem {
                            required property int modelData
                            objectName: "time-machine-cap-" + modelData
                            text: I18n.t("tm.cap") + " " + I18n.t("tm.cap.mb").arg(modelData)
                            marked: root.capMb === modelData
                            onTriggered: root.setData("historyMaxMb", modelData)
                        }
                    }
                }
            }
        }

        Rectangle { Layout.fillHeight: true; implicitWidth: 1; color: Theme.border }

        // Keep the complete preview and the final actions reachable in short windows.
        ScrollView {
            id: rightScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.margins: Theme.inset
            clip: true
            contentWidth: availableWidth
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ColumnLayout {
            width: rightScroll.availableWidth - Theme.spMd
            spacing: 0

            Text {
                visible: !root.current
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t("tm.pick")
                color: Theme.textMuted
                font.pixelSize: Theme.fsSm
            }
            Text {
                visible: !!root.current && !root.reading && root.preview.ok === false
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.preview.error || ""
                color: Theme.warning
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }

            Text {
                objectName: "time-machine-reading"
                visible: root.reading && !root.previewReady
                text: I18n.t("tm.reading")
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.pixelSize: Theme.fsSm
            }
            Text {
                objectName: "time-machine-state-at"
                visible: !!root.current
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.current ? root.dayLabel(root.current.day) + ", " + root.current.time : ""
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsLg
                font.weight: Theme.fwHeading
            }
            Text {
                visible: root.previewReady
                Layout.topMargin: Theme.spXs
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.current ? root.kindText(root.current.tag) + " · " + root.profileLine() : ""
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
            }
            PillButton {
                id: detailsBtn
                objectName: "time-machine-individual"
                visible: root.previewReady && (!!root.preview.matches || root.detailsOpen)
                Layout.topMargin: Theme.spMd
                text: I18n.t(root.detailsOpen ? "tm.items.close" : "tm.items.open")
                onClicked: {
                    root.detailsOpen = !root.detailsOpen;
                    if (root.detailsOpen) Qt.callLater(() => {
                        rightScroll.contentItem.contentY = 0;
                        itemQuery.forceActiveFocus(Qt.TabFocusReason);
                    });
                    else itemQuery.clear();
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.topMargin: Theme.spSm
                visible: root.previewReady && root.detailsOpen
                spacing: Theme.spSm
                TextField {
                    id: itemQuery
                    objectName: "time-machine-item-search"
                    Layout.fillWidth: true
                    color: Theme.text
                    placeholderTextColor: Theme.textDim
                    placeholderText: I18n.t("tm.items.search")
                    Accessible.name: placeholderText
                    font.pixelSize: Theme.fsMd
                    selectByMouse: true
                    background: FieldFrame {}
                    ContextMenu.menu: TextEditMenu { editor: itemQuery }
                    onTextChanged: {
                        if (!root.visible) return;
                        restoreAllBtn.armed = false;
                        if (root.detailsOpen) previewDebounce.restart();
                        else if (root.previewReady) root.loadPreview();
                    }
                    Keys.onEscapePressed: (event) => {
                        if (text.length) clear();
                        else {
                            root.detailsOpen = false;
                            detailsBtn.forceActiveFocus(Qt.TabFocusReason);
                        }
                        event.accepted = true;
                    }
                    Keys.onDownPressed: if (restoreItems.count) restoreItems.forceActiveFocus(Qt.TabFocusReason)
                    onAccepted: if (restoreItems.count) restoreItems.forceActiveFocus(Qt.TabFocusReason)
                }
                ListView {
                    id: restoreItems
                    objectName: "time-machine-items"
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(Theme.px(210), contentHeight)
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    keyNavigationEnabled: true
                    activeFocusOnTab: count > 0
                    model: !root.detailsOpen ? [] :
                           (root.preview.missing || []).map(x => ({ row: x, state: "missing" }))
                           .concat((root.preview.changed || []).map(x => ({ row: x, state: "changed" })))
                           .concat((root.preview.nowOnly || []).map(x => ({ row: x, state: "nowOnly" })))
                    ScrollBar.vertical: ScrollBar {}
                    Keys.onReturnPressed: (event) => {
                        if (!event.isAutoRepeat) restoreItems.restoreAt(currentIndex);
                    }
                    Keys.onEnterPressed: (event) => {
                        if (!event.isAutoRepeat) restoreItems.restoreAt(currentIndex);
                    }
                    function restoreAt(i: int) {
                        if (i < 0 || i >= count || !root.previewReady || root.updating) return;
                        const entry = model[i];
                        if (!entry || entry.state === "nowOnly" || entry.row.profileExists === false) return;
                        const row = entry.row;
                        AppController.restoreSnapshotItem(root.current.name, row.kind, row.profileId || "", row.id);
                        root.loadPreview();
                    }
                    Keys.onEscapePressed: itemQuery.forceActiveFocus(Qt.TabFocusReason)
                    delegate: Rectangle {
                        id: result
                        required property var modelData
                        required property int index
                        readonly property var info: modelData.row
                        readonly property bool canRestore: modelData.state !== "nowOnly" && info.profileExists !== false
                        width: ListView.view.width - Theme.px(10)
                        height: itemBody.implicitHeight + Theme.spSm * 2
                        color: ListView.isCurrentItem && restoreItems.activeFocus ? Theme.accentSoft : "transparent"
                        radius: Theme.radius
                        RowLayout {
                            id: itemBody
                            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: Theme.spSm }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: Theme.sp2xs
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    color: Theme.text
                                    font.pixelSize: Theme.fsSm
                                    text: (result.info.kind === "task" ? result.info.id + " · " : "") + (result.info.title || result.info.id)
                                    elide: Text.ElideRight
                                    ToolTip.visible: truncated && recordHover.hovered
                                    ToolTip.text: text
                                    HoverHandler { id: recordHover }
                                }
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: [I18n.t("tm.kind." + result.info.kind), result.info.profileName, I18n.t("tm.items." + result.modelData.state)].filter(Boolean).join(" · ")
                                    color: result.modelData.state === "nowOnly" ? Theme.danger : Theme.textMuted
                                    font.pixelSize: Theme.fsXs
                                    elide: Text.ElideRight
                                }
                            }
                            PillButton {
                                visible: result.canRestore
                            enabled: !root.updating
                                text: I18n.t(result.modelData.state === "changed" ? "tm.restoreVersion" : "tm.restoreItem")
                                onClicked: restoreItems.restoreAt(result.index)
                            }
                            PillButton {
                                visible: !result.canRestore && result.info.profileExists === false
                            enabled: !root.updating
                                text: I18n.t("tm.profile.restoreCopy")
                                onClicked: root.openAsCopy(result.info.profileId)
                            }
                        }
                    }
                }
                Text {
                    Layout.fillWidth: true
                    visible: restoreItems.count === 0 || restoreItems.count < (root.preview.matches || 0)
                    textFormat: Text.PlainText
                    text: restoreItems.count ? I18n.t("tm.items.limit").arg(restoreItems.count).arg(root.preview.matches)
                                             : I18n.t("tm.items.empty")
                    color: Theme.textMuted
                    wrapMode: Text.Wrap
                    font.pixelSize: Theme.fsSm
                }
            }

            Text {
                visible: root.previewReady
                Layout.topMargin: Theme.spLg
                Layout.bottomMargin: Theme.spXs
                textFormat: Text.PlainText
                text: I18n.t("tm.diff.head")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            Repeater {
                model: root.previewReady ? root.diffRows : []
                delegate: ColumnLayout {
                    id: diffRow
                    required property var modelData
                    required property int index
                    objectName: "time-machine-diff-" + index
                    Layout.fillWidth: true
                    spacing: 0
                    Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Theme.border }
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumHeight: Theme.chipH + Theme.spXs
                        spacing: Theme.spMd
                        Text {
                            Layout.preferredWidth: Theme.px(90)
                            textFormat: Text.PlainText
                            text: diffRow.modelData.k
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                        }
                        Text {
                            objectName: "time-machine-diff-value-" + diffRow.index
                            Layout.fillWidth: true
                            text: diffRow.modelData.v
                            textFormat: diffRow.modelData.links ? Text.StyledText : Text.PlainText
                            linkColor: Theme.text
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            wrapMode: Text.Wrap
                            onLinkActivated: (link) => root.restoreTask(link)
                            HoverHandler { cursorShape: parent.hoveredLink ? Qt.PointingHandCursor : Qt.ArrowCursor }
                        }
                    }
                }
            }

            Flow {
                visible: root.previewReady
                Layout.topMargin: Theme.spLg
                Layout.fillWidth: true
                spacing: Theme.spMd
                PillButton {
                    id: copyBtn
                    objectName: "time-machine-copy"
                    enabled: !root.updating
                    text: I18n.t("tm.openCopy")
                    onClicked: (root.preview.profiles || []).length > 1 ? copyMenu.popup(copyBtn, 0, copyBtn.height) : root.openAsCopy("")
                    AppMenu {
                        id: copyMenu
                        Repeater {
                            model: root.preview.profiles || []
                            delegate: AppMenuItem {
                                required property var modelData
                                objectName: "time-machine-profile-copy-" + modelData.id
                                text: modelData.name
                                onTriggered: root.openAsCopy(modelData.id)
                            }
                        }
                    }
                }
                PillButton {
                    objectName: "time-machine-reveal"
                    text: I18n.t("tm.reveal")
                    onClicked: if (root.current) AppController.revealSnapshot(root.current.name)
                }
                PillButton {
                    id: restoreAllBtn
                    objectName: "time-machine-restore-all"
                    enabled: !root.updating
                    property bool armed: false
                    property real armedAt: 0
                    primary: true
                    // Filled in bold, as the other dialogs' main button (b-08).
                    solid: Style.fills
                    text: restoreAllBtn.armed ? I18n.t("tm.restoreAll.confirm") : I18n.t("tm.restoreAll")
                    onClicked: {
                        if (!root.previewReady || root.updating) return;
                        if (!restoreAllBtn.armed) {
                            restoreAllBtn.armed = true;
                            restoreAllBtn.armedAt = Date.now();
                            disarm.restart();
                            return;
                        }
                        if (ArmGuard.tooSoon(restoreAllBtn.armedAt)) return;  // a double-click (IDIOT-SHELL-5)
                        restoreAllBtn.armed = false;
                        if (AppController.restoreSnapshot(root.current.name)) root.close();
                        else root.loadPreview();
                    }
                    Timer { id: disarm; interval: 3500; onTriggered: restoreAllBtn.armed = false }
                }
            }
            Text {
                visible: root.previewReady
                Layout.topMargin: Theme.spLg
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t("tm.restoreAll.hint")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }
        }
    }
    }
    onClosed: {
        root.releasePreview();
        root.detailsOpen = false;
        itemQuery.clear();
    }
    onOpened: snapList.forceActiveFocus()
}
