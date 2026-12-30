pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "ArmGuard.js" as ArmGuard

// Browse snapshots without changing the open workspace. A link in the
// comparison reveals one matching record. Replacing an edited record and
// restoring all profiles are separate explicit actions.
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
    readonly property bool empty: !snapshots.length
    readonly property bool stacked: !empty && width < Theme.px(680)
    width: Theme.popupWidth(Theme.px(empty ? 440 : 1100), Overlay.overlay)
    readonly property bool compact: width < Theme.px(980) || height < Theme.px(560)
    closePolicy: root.restoring || replaceItem.visible ? Popup.NoAutoClose : Popup.CloseOnEscape | Popup.CloseOnPressOutside

    property var snapshots: []
    property var preview: ({})
    property bool detailsOpen: false
    property int listTicket: 0
    property int restoreTicket: 0
    readonly property bool restoring: restoreTicket > 0
    property int previewTicket: 0
    property bool reading: false
    readonly property bool updating: restoring || listTicket > 0 || reading || previewDebounce.running
    readonly property bool hasRecords: !!root.preview.matches
           || (root.preview.missing || []).length > 0 || (root.preview.changed || []).length > 0
           || (root.preview.nowOnly || []).length > 0
    readonly property bool previewReady: !!current && preview.ok === true && (!preview.name || preview.name === current.name)
    height: empty ? Theme.popupHeight(listPane.implicitHeight + 2 * Theme.spLg, Overlay.overlay)
                  : Math.max(100, Math.min(Theme.px(680), (parent ? parent.height : 800) - Theme.sp2xl))
    readonly property var current: snapList.currentIndex >= 0 && snapList.currentIndex < root.snapshots.length
                                   ? root.snapshots[snapList.currentIndex] : null

    readonly property var dataSettings: AppController.appSettings.data || ({})
    readonly property int keepDays: root.dataSettings.historyDays || 30
    readonly property int capMb: root.dataSettings.historyMaxMb || 200

    function showNow() {
        if (root.visible) return;
        root.snapshots = [];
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
        if (root.restoring) return;
        root.releasePreview();
        root.listTicket = AppController.requestSnapshotList();
    }
    function applySnapshots(rows) {
        const keep = root.current ? root.current.name : "";
        const moveFocus = root.opened && closeEmpty.activeFocus;
        root._now = root._nowCounts();
        root.snapshots = rows.map(s => Object.assign({ grp: root.groupOf(s.day) }, s));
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
        if (moveFocus && idx >= 0) snapList.forceActiveFocus(Qt.TabFocusReason);
    }
    function cancelRestore() {
        const ticket = root.restoreTicket;
        root.restoreTicket = 0;
        if (ticket) AppController.cancelSnapshotRestore(ticket);
    }
    function loadPreview() {
        previewDebounce.stop();
        replaceItem.close();
        if (root.restoring || root.listTicket) return;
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
        replaceItem.close();
        if (root.previewTicket) AppController.releaseSnapshotPreview(root.previewTicket);
        root.previewTicket = 0;
        root.reading = false;
        root.preview = ({});
    }
    Connections {
        target: AppController
        function onSnapshotListReady(ticket, rows) {
            if (ticket !== root.listTicket) return;
            root.listTicket = 0;
            root.applySnapshots(rows);
        }
        function onSnapshotRestoreFinished(ticket, ok) {
            if (ticket !== root.restoreTicket) return;
            root.restoreTicket = 0;
            if (ok) root.close();
            else root.reload();
        }
        function onSnapshotPreviewReady(ticket, name, data) {
            if (ticket !== root.previewTicket || !root.current || root.current.name !== name || previewDebounce.running) return;
            root.preview = data;
            root.reading = false;
        }
    }
    function setData(key, value) {
        let s = {};
        try {
            s = JSON.parse(AppController.appSettingsJson || "{}");
            if (!s || Array.isArray(s) || typeof s !== "object") throw Error("settings");
        } catch (e) {
            AppController.showToast(I18n.t("tm.keepFailed"));
            return;
        }
        const d = Object.assign({}, s.data || {});
        d[key] = value;
        s.data = d;
        AppController.appSettingsJson = JSON.stringify(s);
    }

    function dayLabel(iso) {
        const g = root.groupOf(iso);
        if (g === "today") return I18n.t("tm.today");
        if (g === "yesterday") return I18n.t("tm.yesterday");
        return I18n.fmtDate(new Date(iso + "T00:00:00"), "dayMonthYear");
    }
    // What kind of snapshot: the hourly one, or one taken before something.
    function kindText(tag) {
        if (!tag) return I18n.t("tm.kind.hourly");
        if (tag === "pre") return I18n.t("tm.tag.pre");
        if (tag === "profile") return I18n.t("tm.tag.profile");
        if (tag === "import") return I18n.t("tm.tag.import");
        if (tag === "update") return I18n.t("tm.tag.update");
        if (tag === "before-git-sync") return I18n.t("tm.tag.git");
        return tag;
    }
    function rowText(s) {
        const lead = root.stamp(s);
        return lead + " · " + root.kindText(s.tag);
    }
    function stamp(s) {
        return root.stacked || root.groupOf(s.day) === "earlier" ? root.dayLabel(s.day) + ", " + s.time : s.time;
    }
    function listHead() {
        if (root.listTicket) return I18n.t("tm.readingList");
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
            const ids = back.slice(0, 5).map((m, i) => {
                // Task ids are only unique inside one profile. Never use a
                // user-supplied id as an HTML attribute or as the address.
                const label = root._esc(m.id) + (back.some(o => o.id === m.id && o.profileId !== m.profileId)
                    ? " · " + root._esc(m.profileName || m.profileId) : "");
                return m.profileExists === false ? label : "<a href=\"task-" + i + "\">" + label + "</a>";
            }).join(", ");
            parts.push(I18n.count(totalBack, "tm.diff.tasksBack") + (ids ? " (" + ids + (totalBack > Math.min(back.length, 5) ? ", …" : "") + ")" : ""));
        }
        const added = root._totals.tasksAdded || 0;
        if (added > 0) parts.push(I18n.count(added, "tm.diff.tasksGone"));
        if (root._totals.tasksChanged > 0) parts.push(I18n.count(root._totals.tasksChanged, "tm.diff.changed"));
        return parts.length > 0 ? parts.join(", ") : I18n.t("tm.diff.same");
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
        const parts = [];
        if (back) parts.push(I18n.count(back, "tm.diff.restoredCount"));
        if (changed) parts.push(I18n.count(changed, "tm.diff.changedCount"));
        if (gone) parts.push(I18n.count(gone, "tm.diff.removedCount"));
        return parts.length ? parts.join(" · ") : I18n.t("tm.diff.same");
    }
    // Profiles made since then go with the restore (IDIOT-SHELL-5).
    function profilesGoneText() {
        return (root.preview.removedProfiles || []).map(p => I18n.t("tm.diff.profileGone").arg(p.name)
                                                            .arg(I18n.count(p.tasks, "tm.diff.profileTasks"))).join(", ");
    }
    readonly property var diffRows: ((root.preview.removedProfiles || []).length > 0
            ? [{ k: I18n.t("tm.diff.k.profiles"), v: root.profilesGoneText(), links: false }] : []).concat([
        { k: I18n.t("tm.diff.k.tasks"), v: root.tasksText(), links: true },
        { k: I18n.t("tm.diff.k.notes"), v: root.notesText(), links: false },
        { k: I18n.t("tm.diff.k.events"), v: root.countText("events"), links: false },
        { k: I18n.t("tm.diff.k.people"), v: root.countText("people"), links: false },
        { k: I18n.t("tm.diff.k.meta"), v: (root.preview.profileChanges || []).join(", ") || I18n.t("tm.diff.same"), links: false },
        { k: I18n.t("tm.diff.k.settings"), v: I18n.t("tm.diff.settings"), links: false }
    ])
    function taskForLink(link) {
        if (!root.previewReady || root.updating || !/^task-[0-4]$/.test(link)) return null;
        const m = root._missingTasks[Number(link.slice(5))];
        return m && m.id && m.profileId && m.profileExists !== false ? m : null;
    }
    function showTask(link) {
        const task = root.taskForLink(link);
        if (!task || !root.opened || root.restoring) return;
        restoreAllBtn.armed = false;
        root.detailsOpen = true;
        const ticket = root.previewTicket;
        Qt.callLater(() => {
            if (!root.opened || !root.detailsOpen || root.updating || root.previewTicket !== ticket) return;
            const index = restoreItems.model.findIndex(e => e.state === "missing" && e.row.kind === "task"
                  && e.row.profileId === task.profileId && e.row.id === task.id);
            if (index < 0) return;
            restoreItems.currentIndex = index;
            restoreItems.forceActiveFocus(Qt.TabFocusReason);
            restoreItems.positionViewAtIndex(index, ListView.Contain);
            Qt.callLater(rightScroll.reveal);
        });
    }

    // Undo is available after restoring a single record. An existing newer
    // version still needs a clear choice before it is replaced.
    SmallDialog {
        id: replaceItem
        objectName: "time-machine-confirm-record"
        parent: Overlay.overlay
        preferredWidth: Theme.px(476)
        property var item: ({})
        property int ticket: 0
        property string snapshot: ""
        title: I18n.t("tm.replaceTitle")
        fact: [item.profileName, item.title || item.id].filter(Boolean).join(" · ") + "\n\n"
              + I18n.t("tm.replaceScope").arg(root.current ? root.dayLabel(root.current.day) + ", " + root.current.time : "")
        factColor: Theme.textMuted
        function ask(row) {
            if (!root.previewReady || root.updating || visible) return;
            item = row;
            snapshot = root.current.name;
            ticket = root.previewTicket;
            open();
        }
        onOpened: keepCurrent.forceActiveFocus(Qt.TabFocusReason)
        onClosed: {
            item = ({});
            snapshot = "";
            if (root.opened && restoreItems.visible) restoreItems.forceActiveFocus(Qt.TabFocusReason);
        }
        buttons: [
            PillButton {
                id: keepCurrent
                objectName: "time-machine-keep-record"
                text: I18n.t("common.cancel")
                onClicked: replaceItem.close()
            },
            PillButton {
                objectName: "time-machine-replace-record"
                text: I18n.t("tm.restoreVersion")
                danger: true
                onClicked: {
                    if (!replaceItem.opened) return;
                    const entry = replaceItem.item;
                    const canRestore = root.opened && root.previewReady && !root.updating && root.current.name === replaceItem.snapshot
                        && root.previewTicket === replaceItem.ticket && (root.preview.changed || []).filter(r =>
                            r.kind === entry.kind && r.profileId === entry.profileId && r.id === entry.id).length === 1;
                    replaceItem.close();
                    if (!canRestore) return;
                    AppController.restoreSnapshotItem(root.current.name, entry.kind, entry.profileId || "", entry.id);
                    root.loadPreview();
                }
            }
        ]
    }
    // More than one profile requires an explicit choice from the copy menu.
    function openAsCopy(profileId) {
        if (!root.opened || !root.previewReady || root.updating) return;
        const ps = root.preview.profiles || [];
        const pid = profileId || (ps.length === 1 ? ps[0].id : "");
        if (!pid || ps.filter(p => p.id === pid).length !== 1) return;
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

    function seek(list, event) {
        if (event.modifiers !== Qt.NoModifier || !list.count
                || ![Qt.Key_Home, Qt.Key_End, Qt.Key_PageUp, Qt.Key_PageDown].includes(event.key)) return;
        event.accepted = true;
        list.currentIndex = list.destination(event.key);
        list.positionViewAtIndex(list.currentIndex, ListView.Contain);
    }

    contentItem: GridLayout {
        columns: root.stacked || root.empty ? 1 : 3
        columnSpacing: 0
        rowSpacing: 0
        Keys.onShortcutOverride: event => {
            if ((root.restoring && event.key === Qt.Key_Escape)
                    || (detailsBtn.visible && !root.restoring && event.matches(StandardKey.Find))) event.accepted = true;
        }
        Keys.onPressed: event => {
            if (!detailsBtn.visible || root.restoring || !event.matches(StandardKey.Find)) return;
            event.accepted = true;
            detailsBtn.showSearch();
        }
        Keys.onEscapePressed: event => {
            if (root.restoring) {
                root.cancelRestore();
                restoreAllBtn.forceActiveFocus(Qt.TabFocusReason);
            } else if (restoreAllBtn.armed) restoreAllBtn.armed = false;
            else if (root.detailsOpen) {
                root.detailsOpen = false;
                itemQuery.clear();
                detailsBtn.forceActiveFocus(Qt.TabFocusReason);
            } else event.accepted = false;
        }

        // ── Left: the moments ──
        GridLayout {
            id: listPane
            enabled: !root.restoring
            readonly property bool fullWidth: root.stacked || root.empty
            columns: root.stacked ? 2 : 1
            Layout.fillWidth: fullWidth
            Layout.preferredWidth: fullWidth ? -1 : Math.min(Theme.px(320), root.width * 0.30)
            Layout.maximumWidth: fullWidth ? Infinity : Layout.preferredWidth
            Layout.fillHeight: !root.stacked
            Layout.margins: root.compact && !root.empty ? Theme.spSm : Theme.spLg
            columnSpacing: Theme.spXs
            rowSpacing: root.empty ? Theme.spMd : Theme.spXs

            Text {
                objectName: "time-machine-head"
                Layout.row: 0
                Layout.column: 0
                Layout.leftMargin: Theme.spSm
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.listHead()
                wrapMode: Text.Wrap
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: root.stacked ? Theme.fsSm : Theme.fsMd
                font.weight: Theme.fwHeading
            }
            Text {
                visible: root.empty && !root.listTicket
                Layout.row: 1
                Layout.column: 0
                Layout.leftMargin: Theme.spSm
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t("tm.empty")
                color: Theme.textMuted
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }

            ChoiceList {
                id: snapList
                objectName: "time-machine-list"
                visible: !root.empty
                Layout.row: 1
                Layout.column: 0
                Layout.columnSpan: listPane.columns
                Layout.fillWidth: true
                Layout.fillHeight: !root.stacked
                Layout.preferredHeight: root.stacked ? Math.min(contentHeight, Theme.px(88), root.height * 0.23)
                                                     : Math.min(contentHeight, 380)
                focus: true
                activeFocusOnTab: true
                keyNavigationEnabled: true
                model: root.snapshots
                currentIndex: -1
                Keys.onPressed: event => root.seek(snapList, event)
                onCurrentIndexChanged: {
                    if (copyMenu.visible) copyMenu.close();
                    if (replaceItem.visible) replaceItem.close();
                    rightScroll.contentItem.contentY = 0;
                    root.preview = ({});
                    restoreAllBtn.armed = false;
                    previewDebounce.restart();
                }
                Keys.onReturnPressed: root.loadPreview()
                Keys.onEnterPressed: root.loadPreview()

                section.property: root.stacked ? "" : "grp"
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
                    readonly property bool twoLines: width < Theme.px(root.stacked ? 380 : 350)
                    implicitHeight: snapContent.implicitHeight + 2 * Theme.spSm
                    radius: Theme.radiusMd
                    color: snapRow.on ? Theme.workFill : (snapMA.hovered ? Theme.rowHighlight : "transparent")
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    border.color: snapRow.on && snapList.activeFocus && AppController.keyboardNavigation ? Theme.focusRing
                                 : snapRow.on ? Theme.workEdge : "transparent"
                    GridLayout {
                        id: snapContent
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: Theme.spSm
                        anchors.rightMargin: Theme.spMd
                        columns: 3
                        columnSpacing: Theme.spSm
                        rowSpacing: Theme.sp2xs
                        Text {
                            Layout.fillWidth: true
                            Layout.columnSpan: snapRow.twoLines ? 3 : 1
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: snapRow.twoLines ? root.stamp(snapRow.modelData) : root.rowText(snapRow.modelData)
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            font.weight: snapRow.on ? Theme.fwTitle : Theme.fwBody
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: snapRow.twoLines
                            textFormat: Text.PlainText
                            text: root.kindText(snapRow.modelData.tag)
                            elide: Text.ElideRight
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                        Text {
                            textFormat: Text.PlainText
                            text: I18n.count(snapRow.modelData.tasks, "tm.tasksN")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.features: Theme.tabularNums
                            font.pixelSize: Theme.fsXs
                        }
                        Text {
                            objectName: "tm-row-delta"
                            readonly property string change: root.deltaText(snapRow.modelData)
                            visible: !!change
                            textFormat: Text.PlainText
                            text: "(" + change + ")"
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.features: Theme.tabularNums
                            font.pixelSize: Theme.fsXs
                            font.weight: Theme.fwTitle
                        }
                    }
                    ClickArea {
                        id: snapMA
                        label: root.rowText(snapRow.modelData) + " · " + I18n.count(snapRow.modelData.tasks, "tm.tasksN")
                        role: Accessible.ListItem
                        Accessible.selected: snapRow.on
                        activeFocusOnTab: false
                        onActivated: {
                            snapList.currentIndex = snapRow.index;
                            snapList.forceActiveFocus();
                        }
                    }
                }
            }

            // How long and how much history is kept, next to what it keeps.
            Text {
                id: keepText
                objectName: "time-machine-keep"
                Layout.row: root.stacked ? 0 : 2
                Layout.column: root.stacked ? 1 : 0
                Layout.leftMargin: Theme.spSm
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                Layout.topMargin: listPane.fullWidth ? 0 : Theme.spMd
                textFormat: Text.PlainText
                text: I18n.t("tm.keepLine").arg(I18n.t("tm.keep.days").arg(root.keepDays)).arg(I18n.t("tm.cap.mb").arg(root.capMb))
                color: keepMA.hovered ? Theme.text : Theme.textMuted
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                font.family: Theme.fontUi
                font.pixelSize: root.stacked ? Theme.fsXs : Theme.fsSm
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
            PillButton {
                id: closeEmpty
                objectName: "time-machine-close"
                Layout.row: 3
                Layout.column: 0
                Layout.alignment: Qt.AlignRight
                visible: root.empty
                text: I18n.t("common.close")
                onClicked: root.close()
            }
        }

        Rectangle {
            visible: !root.empty
            Layout.fillWidth: root.stacked
            Layout.fillHeight: !root.stacked
            implicitWidth: 1
            implicitHeight: 1
            color: Theme.border
        }

        // Keep the complete preview and the final actions reachable in short windows.
        ScrollView {
            id: rightScroll
            visible: !root.empty
            objectName: "time-machine-preview"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.margins: root.compact ? Theme.spLg : Theme.inset
            clip: true
            contentWidth: availableWidth
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            function reveal() {
                if (!root.opened || height <= 0) return;
                const viewport = rightScroll.contentItem as Flickable;
                if (!viewport) return;
                let focusItem = rightScroll.Window.activeFocusItem;
                if (!focusItem || !focusItem.visible) return;
                let target = focusItem;
                while (focusItem && focusItem !== viewport) {
                    if (focusItem === restoreItems) target = restoreItems;
                    focusItem = focusItem.parent;
                }
                if (!focusItem) return;
                const top = target.mapToItem(viewport.contentItem, 0, 0).y;
                const y = viewport.contentY;
                const end = target === restoreAllBtn && restoreAllBtn.visualFocus
                    ? restoreHint.mapToItem(viewport.contentItem, 0, restoreHint.height).y : top + target.height;
                const bottom = Math.min(end, top + height - 2 * Theme.spSm);
                if (top < y + Theme.spSm || bottom > y + height - Theme.spSm) {
                    viewport.contentY = Math.max(0, Math.min(viewport.contentHeight - height,
                        top < y + Theme.spSm ? top - Theme.spSm : bottom - height + Theme.spSm));
                }
            }
            onHeightChanged: Qt.callLater(rightScroll.reveal)
            onContentHeightChanged: Qt.callLater(rightScroll.reveal)
            Connections {
                target: rightScroll.Window.window
                function onActiveFocusItemChanged() { if (root.opened) Qt.callLater(rightScroll.reveal); }
            }
            ColumnLayout {
            width: Math.max(0, rightScroll.availableWidth - Theme.spMd)
            spacing: 0

            Text {
                visible: !root.current && root.snapshots.length > 0
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t("tm.pick")
                wrapMode: Text.Wrap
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
            PillButton {
                objectName: "time-machine-retry"
                visible: !!root.current && !root.updating && root.preview.ok === false
                Layout.topMargin: Theme.spSm
                Layout.bottomMargin: Theme.spMd
                text: I18n.t("storage.retry")
                onClicked: { snapList.forceActiveFocus(Qt.TabFocusReason); root.loadPreview(); }
            }

            Text {
                objectName: "time-machine-reading"
                visible: root.reading && !root.previewReady
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: I18n.t("tm.reading")
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.pixelSize: Theme.fsSm
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spSm
                Text {
                    objectName: "time-machine-state-at"
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: root.current ? root.dayLabel(root.current.day) + ", " + root.current.time : ""
                    wrapMode: Text.Wrap
                    color: Theme.text
                    font.family: Theme.fontDisplay
                    font.pixelSize: root.compact ? Theme.fsLg : Theme.typeStep(2)
                    font.weight: Theme.fwHeading
                }
                PillButton {
                    objectName: "time-machine-close-preview"
                    small: true
                    enabled: !root.restoring
                    text: I18n.t("common.close")
                    onClicked: root.close()
                }
            }
            Text {
                visible: root.previewReady
                Layout.topMargin: Theme.spXs
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.current ? root.kindText(root.current.tag) + " · " + root.profileLine() : ""
                wrapMode: Text.Wrap
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
            }
            Flow {
                visible: (root.previewReady || (!!root.current && root.preview.ok === false)) && !root.restoring
                topPadding: Theme.spMd
                Layout.fillWidth: true
                spacing: Theme.spSm
                PillButton {
                    id: detailsBtn
                    enabled: !root.restoring
                    objectName: "time-machine-individual"
                    visible: root.previewReady && (root.hasRecords || root.detailsOpen)
                    small: root.compact
                    primary: !root.detailsOpen
                    selected: root.detailsOpen
                    keyHint: Style.keyHints && !root.compact && !root.detailsOpen ? AppController.keyText("Ctrl+F") : ""
                    text: I18n.t(root.detailsOpen ? "tm.items.close" : "tm.items.open")
                    function showSearch() {
                        restoreAllBtn.armed = false;
                        root.detailsOpen = true;
                        Qt.callLater(() => {
                            if (!root.opened || !root.detailsOpen || !root.previewReady) return;
                            itemQuery.forceActiveFocus(Qt.TabFocusReason);
                            itemQuery.selectAll();
                            rightScroll.reveal();
                        });
                    }
                    onClicked: {
                        if (!root.detailsOpen) showSearch();
                        else {
                            root.detailsOpen = false;
                            itemQuery.clear();
                        }
                    }
                }
                PillButton {
                    id: copyBtn
                    visible: root.previewReady && !!(root.preview.profiles || []).length
                    objectName: "time-machine-copy"
                    enabled: !root.updating
                    primary: !detailsBtn.visible
                    small: root.compact
                    text: I18n.t("tm.openCopy") + ((root.preview.profiles || []).length > 1 ? " ▾" : "")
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
                    small: root.compact
                    text: I18n.t("tm.reveal")
                    onClicked: if (root.current) AppController.revealSnapshot(root.current.name)
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.topMargin: Theme.spSm
                visible: root.previewReady && root.detailsOpen
                spacing: Theme.spSm
                DesktopField {
                    id: itemQuery
                    enabled: !root.restoring
                    objectName: "time-machine-item-search"
                    Layout.fillWidth: true
                    color: Theme.text
                    placeholderTextColor: Theme.textDim
                    placeholderText: I18n.t("tm.items.search")
                    Accessible.name: placeholderText
                    font.pixelSize: Theme.fsMd
                    selectByMouse: true
                    background: FieldFrame {}
                    implicitHeight: Theme.chipH + Theme.spSm
                    leftPadding: Theme.spMd
                    rightPadding: Theme.spMd
                    onTextChanged: {
                        if (!root.visible) return;
                        restoreAllBtn.armed = false;
                        if (root.detailsOpen) previewDebounce.restart();
                        else if (root.previewReady) root.loadPreview();
                    }
                    Keys.onEscapePressed: (event) => {
                        if (inputMethodComposing) { event.accepted = false; return; }
                        if (text.length) clear();
                        else {
                            root.detailsOpen = false;
                            detailsBtn.forceActiveFocus(Qt.TabFocusReason);
                        }
                        event.accepted = true;
                    }
                    Keys.onDownPressed: event => {
                        if (inputMethodComposing) event.accepted = false;
                        else if (restoreItems.count && !root.updating) restoreItems.forceActiveFocus(Qt.TabFocusReason);
                    }
                    onAccepted: if (restoreItems.count && !root.updating) restoreItems.forceActiveFocus(Qt.TabFocusReason)
                }
                ChoiceList {
                    id: restoreItems
                    objectName: "time-machine-items"
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(Theme.px(root.compact ? 236 : 340), root.height * 0.52, contentHeight)
                    Keys.onPressed: event => root.seek(restoreItems, event)
                    keyNavigationEnabled: true
                    activeFocusOnTab: count > 0 && !root.updating
                    model: !root.detailsOpen ? [] :
                           (root.preview.missing || []).map(x => ({ row: x, state: "missing" }))
                           .concat((root.preview.changed || []).map(x => ({ row: x, state: "changed" })))
                           .concat((root.preview.nowOnly || []).map(x => ({ row: x, state: "nowOnly" })))
                    Keys.onReturnPressed: (event) => {
                        if (!event.isAutoRepeat) restoreItems.restoreAt(currentIndex);
                    }
                    Keys.onEnterPressed: (event) => {
                        if (!event.isAutoRepeat) restoreItems.restoreAt(currentIndex);
                    }
                    function restoreAt(i: int) {
                        if (i < 0 || i >= count || !root.previewReady || root.updating) return;
                        const entry = model[i];
                        if (!entry) return;
                        if (entry.row.profileExists === false) {
                            root.openAsCopy(entry.row.profileId);
                            return;
                        }
                        if (entry.state === "nowOnly") return;
                        const row = entry.row;
                        if (entry.state === "changed") { replaceItem.ask(row); return; }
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
                        color: ListView.isCurrentItem && restoreItems.activeFocus ? Theme.workFill : "transparent"
                        border.color: !ListView.isCurrentItem || !restoreItems.activeFocus ? "transparent"
                                      : AppController.keyboardNavigation ? Theme.focusRing : Theme.workEdge
                        Accessible.role: Accessible.ListItem
                        Accessible.selected: ListView.isCurrentItem
                        Accessible.name: itemName.text + " · " + itemStatus.text
                        radius: Theme.radius
                        GridLayout {
                            id: itemBody
                            columns: width < Theme.px(450) ? 1 : 2
                            rowSpacing: Theme.spXs
                            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: Theme.spSm }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: Theme.sp2xs
                                Text {
                                    id: itemName
                                    objectName: "time-machine-name-" + result.index
                                    maximumLineCount: itemBody.columns === 1 ? 2 : 1
                                    wrapMode: Text.Wrap
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    color: Theme.text
                                    font.pixelSize: root.stacked ? Theme.fsSm : Theme.fsMd
                                    font.weight: Theme.fwHeading
                                    text: (result.info.kind === "task" ? result.info.id + " · " : "") + (result.info.title || result.info.id)
                                    elide: Text.ElideRight
                                    ToolTip.visible: truncated && recordHover.hovered
                                    ToolTip.text: text
                                    HoverHandler { id: recordHover }
                                }
                                Text {
                                    id: itemStatus
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: [I18n.t("tm.kind." + result.info.kind), result.info.profileName, I18n.t("tm.items." + result.modelData.state)].filter(Boolean).join(" · ")
                                    color: result.modelData.state === "nowOnly" ? Theme.danger : Theme.textMuted
                                    font.pixelSize: root.stacked ? Theme.fsXs : Theme.fsSm
                                    wrapMode: Text.Wrap
                                }
                            }
                            PillButton {
                                objectName: "time-machine-restore-item-" + result.index
                                visible: result.canRestore
                                small: itemBody.columns === 1
                                enabled: !root.updating
                                focusPolicy: Qt.NoFocus
                                text: I18n.t(result.modelData.state === "changed" ? "tm.restoreVersion" : "tm.restoreItem")
                                onClicked: restoreItems.restoreAt(result.index)
                            }
                            PillButton {
                                objectName: "time-machine-copy-profile-" + result.index
                                visible: !result.canRestore && result.info.profileExists === false
                                small: itemBody.columns === 1
                                enabled: !root.updating
                                focusPolicy: Qt.NoFocus
                                text: I18n.t("tm.profile.restoreCopy")
                                onClicked: root.openAsCopy(result.info.profileId)
                            }
                        }
                    }
                }
                Text {
                    Layout.fillWidth: true
                    visible: !root.restoring && (root.updating || restoreItems.count === 0 || restoreItems.count < (root.preview.matches || 0))
                    textFormat: Text.PlainText
                    text: root.updating ? I18n.t("tm.reading") :
                          restoreItems.count ? I18n.t("tm.items.limit").arg(restoreItems.count).arg(root.preview.matches)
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
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: Theme.text
                font.family: Theme.fontUi
                font.weight: Theme.fwHeading
                font.pixelSize: Theme.fsMd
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
                    GridLayout {
                        id: diffFields
                        columns: rightScroll.availableWidth < Theme.px(390) ? 1 : 2
                        Layout.fillWidth: true
                        Layout.minimumHeight: Theme.chipH
                        Layout.topMargin: Theme.spSm
                        Layout.bottomMargin: Layout.topMargin
                        columnSpacing: Theme.spMd
                        rowSpacing: Theme.sp2xs
                        Text {
                            Layout.preferredWidth: diffFields.columns === 1 ? -1 : Math.min(Theme.px(158), rightScroll.availableWidth * 0.31)
                            Layout.fillWidth: diffFields.columns === 1
                            wrapMode: Text.Wrap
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
                            linkColor: Theme.accent
                            color: diffRow.modelData.v === I18n.t("tm.diff.same") ? Theme.textMuted : Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            wrapMode: Text.Wrap
                            onLinkActivated: (link) => root.showTask(link)
                            HoverHandler { cursorShape: parent.hoveredLink ? Qt.PointingHandCursor : Qt.ArrowCursor }
                        }
                    }
                }
            }

            Rectangle {
                visible: root.previewReady
                Layout.fillWidth: true
                Layout.topMargin: Theme.spLg
                implicitHeight: 1
                color: Theme.border
            }
            Flow {
                visible: root.previewReady
                Layout.topMargin: Theme.spLg
                Layout.fillWidth: true
                spacing: root.compact ? Theme.spSm : Theme.spMd
                PillButton {
                    objectName: "time-machine-cancel-restore"
                    visible: root.restoring
                    small: root.stacked
                    text: I18n.t("common.cancel")
                    onClicked: {
                        root.cancelRestore();
                        restoreAllBtn.forceActiveFocus(Qt.TabFocusReason);
                    }
                }
                PillButton {
                    id: restoreAllBtn
                    visible: root.previewReady
                    objectName: "time-machine-restore-all"
                    enabled: !root.updating
                    property bool armed: false
                    property real armedAt: 0
                    // Finding a single item is the first action. Emphasize
                    // the all-profile replacement only after explicit review.
                    primary: !detailsBtn.visible && !copyBtn.visible
                    danger: armed
                    solid: Style.fills && primary && !armed
                    small: root.stacked
                    readonly property string restoreLabel: I18n.t("tm.restoreAll")
                    readonly property string confirmLabel: I18n.t("tm.restoreAll.confirm")
                    text: armed ? confirmLabel : restoreLabel
                    // Keep the second click under the pointer, even at a Flow line break.
                    width: Math.ceil(Math.max(restoreFont.advanceWidth(restoreLabel), restoreFont.advanceWidth(confirmLabel)))
                           + leftPadding + rightPadding
                    FontMetrics {
                        id: restoreFont
                        font.family: Theme.fontUi
                        font.pixelSize: restoreAllBtn.small ? Theme.fsSm : Theme.fsMd
                        font.weight: Theme.fwHeading
                    }
                    onClicked: {
                        if (!root.previewReady || root.updating) return;
                        if (!restoreAllBtn.armed) {
                            restoreAllBtn.forceActiveFocus(Qt.OtherFocusReason);
                            restoreAllBtn.armed = true;
                            restoreAllBtn.armedAt = Date.now();
                            disarm.restart();
                            return;
                        }
                        if (ArmGuard.tooSoon(restoreAllBtn.armedAt)) return;  // a double-click (IDIOT-SHELL-5)
                        restoreAllBtn.armed = false;
                        root.restoreTicket = AppController.requestSnapshotRestore(root.current.name, root.previewTicket);
                        if (!root.restoreTicket) root.reload();
                    }
                    onActiveFocusChanged: if (!activeFocus) armed = false
                    Timer { id: disarm; interval: 8000; onTriggered: restoreAllBtn.armed = false }
                }
            }
            Text {
                id: restoreHint
                visible: root.previewReady
                Layout.topMargin: Theme.spSm
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.restoring ? I18n.t("tm.restoring") : restoreAllBtn.armed && root.current
                       ? I18n.t("tm.restoreAll.warning").arg(root.dayLabel(root.current.day) + ", " + root.current.time)
                       : I18n.t("tm.restoreAll.hint")
                color: restoreAllBtn.armed ? Theme.warning : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }
        }
    }
    }
    onAboutToHide: {
        root.listTicket = 0;
        root.cancelRestore();
        root.releasePreview();
    }
    onClosed: {
        root.detailsOpen = false;
        itemQuery.clear();
    }
    onOpened: {
        rightScroll.contentItem.contentY = 0;
        if (root.empty) closeEmpty.forceActiveFocus();
        else snapList.forceActiveFocus();
    }
}
