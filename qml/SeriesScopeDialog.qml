pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "Reschedule.js" as Resched
import "Segments.js" as Seg

// "This event, this and following, or all events?" (X-Dlg-Event) — asked
// when one occurrence of a series is moved, re-ruled or deleted, because
// every wrong answer is a quiet data loss.
//
//   Перенести повторяющуюся встречу
//   «1:1 с Олегом», пт 11:00 → пт 14:00
//   ( ) Только эту встречу
//   ( ) Эту и следующие
//   ( ) Все в серии
//                               [Отмена Esc] [Перенести ↵]
//
// One component for the event panel and a drag or resize on the grids. The
// default is "This event" — the answer that changes least — so Return is
// always safe. Esc (or a click outside) cancels, and the caller puts a drag
// back.
//
//   SeriesScopeDialog { id: scope }
//   scope.ask("move", (answer) => AppController.moveOccurrence(occ, dh, answer),
//             () => block.reset(), "«1:1», пт 11:00 → пт 14:00")
Popup {
    PopupArrival { popup: root }
    id: root
    objectName: "series-scope"
    modal: true
    Overlay.modal: ModalScrim {}
    focus: true
    anchors.centerIn: Overlay.overlay
    parent: Overlay.overlay
    padding: 0
    margins: Theme.spSm
    width: Theme.popupWidth(Theme.px(440), Overlay.overlay)
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

    // "save" | "delete" | "move" — the title and the main button.
    property string mode: "save"
    property string fact: ""
    property string choice: "this"
    property var _onAnswer: null
    property var _onCancel: null
    property bool _answered: false
    property string _owner: ""
    Connections {
        target: AppController
        function onActiveProfileChanged() { if (root.visible) root.close(); }
        function onCalendarTimeZoneChanged() { if (root.visible) root.close(); }
    }

    readonly property string title: root.mode === "conflict" ? I18n.t("calendar.conflict.title")
         : root.mode === "delete" ? I18n.t("repeat.scope.deleteTitle")
         : root.mode === "move" ? I18n.t("repeat.scope.moveTitle")
         : I18n.t("repeat.scope.saveTitle")

    // Shared by pointer, keyboard, duration menu and the event editor.
    // The conflict check sees hidden meetings and occupied all-day events.
    function reviewMove(occ, deltaHours, cancel, done) {
        if (!occ || AppController.isSubscriptionEvent(occ.id) || !isFinite(deltaHours) || Math.abs(deltaHours) < 1e-9) {
            if (cancel) cancel();
            return false;
        }
        const at = Number(occ.start) + deltaHours;
        const days = Math.floor(at / 24);
        const day = Resched.addDays(Resched.dayOf(occ.date), days);
        const start = occ.allDay ? 0 : at - days * 24;
        const span = Resched.valid(occ.endDate) ? Resched.daysBetween(occ.date, occ.endDate) : 0;
        const duration = occ.allDay ? (span + 1) * 24 : Number(occ.end) - Number(occ.start) + 24 * span;
        const end = start + duration;
        const through = Resched.addDays(day, Math.max(0, Math.ceil(end / 24) - 1));
        const nextDay = !Resched.sameDay(day, through);
        const fact = (occ.title || "") + " · " + I18n.fmtDate(day, "dayMonthYear")
            + (occ.allDay ? "" : " " + Theme.fmtHour(start))
            + (nextDay ? " – " + I18n.fmtDate(through, "dayMonthYear") : "")
            + (occ.allDay ? " · " + I18n.t("event.allDay") : (nextDay ? " " : "–") + Theme.fmtHour(end % 24 || 24));
        let applied = false;
        const asked = root.review(occ, day, start, Math.min(24, end), "move", (scope) => {
            const id = AppController.moveOccurrence(occ, deltaHours, scope);
            if (!id) { if (cancel) cancel(); return; }
            applied = true;
            if (done) done(id, day, start);
        }, cancel, fact);
        return asked || applied;
    }

    function reviewResize(occ, start, end, cancel) {
        if (!occ || AppController.isSubscriptionEvent(occ.id) || Seg.multiDay(occ) || occ.allDay) {
            if (cancel) cancel();
            return;
        }
        root.review(occ, occ.date, start, end, "move",
            scope => AppController.resizeOccurrence(occ, start, end, scope), cancel);
    }

    function review(event, day, start, end, mode, onAnswer, onCancel, fact) {
        const impact = AppController.calendarChangePreview(event, day, start, end);
        const series = !!event.masterId;
        const names = impact.conflicts || [];
        if (!series && !names.length) {
            onAnswer("this");
            return false;
        }
        let lines = [fact || ((event.title || "") + " · " + I18n.fmtDate(day, "dayMonthYear")
                     + " " + Theme.fmtHour(start) + "–" + Theme.fmtHour(end))];
        if (impact.foreign) lines.push(impact.foreign);
        if (impact.dst) lines.push(I18n.t("calendar.change.dst").arg(impact.dst));
        if (impact.overrides || impact.excluded) {
            lines.push(I18n.t("calendar.change.exceptions").arg(impact.overrides).arg(impact.excluded)
                       + (impact.firstOverride ? " · " + impact.firstOverride : ""));
            lines.push(I18n.t(mode === "save" ? "calendar.change.rule" : "calendar.change.shift"));
        }
        if (names.length) lines.push(I18n.t("calendar.conflict.busy").arg(names.slice(0, 3).join(", "))
                                    + (names.length > 3 ? " +" + (names.length - 3) : ""));
        ask(series ? mode : "conflict", onAnswer, onCancel, lines.join("\n"));
        return true;
    }

    function ask(mode, onAnswer, onCancel, fact) {
        if (root.visible) { if (onCancel) onCancel(); return; }
        root._owner = AppController.activeProfileId;
        root.mode = mode;
        root.fact = fact || "";
        root.choice = root.mode === "save" ? "following" : "this";
        root._onAnswer = onAnswer || null;
        root._onCancel = onCancel || null;
        root._answered = false;
        reviewScroll.contentY = 0;
        root.open();
        okBtn.forceActiveFocus(Qt.TabFocusReason);
    }
    function answer(scope) {
        if (!root.visible || root._answered || root._owner !== AppController.activeProfileId) return;
        if (!["this", "following", "all"].includes(scope) || (root.mode === "save" && scope === "this")) return;
        root._answered = true;
        const cb = root._onAnswer;
        root.close();
        if (cb) cb(scope);
    }

    onClosed: {
        const cancel = root._onCancel;
        root._onAnswer = null;
        root._onCancel = null;
        if (!root._answered && cancel) cancel();
    }

    // Return belongs to the focused control, including Cancel.
    Shortcut { sequence: "Up"; enabled: root.opened && okBtn.activeFocus && root.mode !== "conflict"; onActivated: root.choice = root.choice === "all" || root.mode === "save" ? "following" : "this" }
    Shortcut { sequence: "Down"; enabled: root.opened && okBtn.activeFocus && root.mode !== "conflict"; onActivated: root.choice = root.choice === "this" ? "following" : "all" }

    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: 0
        Text {
            Layout.topMargin: Theme.inset
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: root.title
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsLg
            font.weight: Theme.fwHeading
            wrapMode: Text.Wrap
        }
        Flickable {
            id: reviewScroll
            objectName: "series-scope-review"
            visible: root.fact.length > 0
            Layout.topMargin: Theme.spXs
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            implicitHeight: reviewText.implicitHeight
            contentHeight: reviewText.implicitHeight
            contentWidth: width
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
            Text {
                id: reviewText
                width: Math.max(0, reviewScroll.width - Theme.spSm)
                textFormat: Text.PlainText
                text: root.fact
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                wrapMode: Text.Wrap
            }
        }
        ColumnLayout {
            visible: root.mode !== "conflict"
            Layout.topMargin: Theme.spLg
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            // 32px rows, no gap between them (X-Dlg-Event, R4-051).
            spacing: 0
            Repeater {
                model: root.mode === "save" ? ["following", "all"] : ["this", "following", "all"]
                delegate: Item {
                    id: opt
                    required property string modelData
                    readonly property bool on: root.choice === opt.modelData
                    objectName: "series-scope-" + opt.modelData
                    implicitWidth: optRow.implicitWidth
                    implicitHeight: Theme.px(32)
                    // Answers with this option (keyboard: pick, then Return).
                    function clicked() { root.answer(opt.modelData); }
                    RowLayout {
                        id: optRow
                        anchors.fill: parent
                        spacing: Theme.spMd
                        // A plain radio: the empty ring is drawn in
                        // the text colour so it reads on the panel.
                        Rectangle {
                            implicitWidth: Theme.px(14); implicitHeight: Theme.px(14)
                            radius: width / 2
                            color: "transparent"
                            border.width: opt.on ? 4 : 1.5
                            border.color: opt.on ? Theme.accent : Theme.textMuted
                        }
                        Text {
                            textFormat: Text.PlainText
                            text: I18n.t("repeat.scope." + opt.modelData)
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                        }
                    }
                    ClickArea {
                        label: I18n.t("repeat.scope." + opt.modelData)
                        role: Accessible.RadioButton
                        checkable: true
                        checked: opt.on
                        onActivated: root.choice = opt.modelData
                    }
                }
            }
        }
        RowLayout {
            Layout.margins: Theme.inset
            Layout.fillWidth: true
            spacing: Theme.spMd
            Item { Layout.fillWidth: true }
            PillButton {
                objectName: "series-scope-cancel"
                text: I18n.t("common.cancel")
                shortcutId: ""
                keyHint: "Esc"
                onClicked: root.close()
            }
            PillButton {
                id: okBtn
                objectName: "series-scope-ok"
                primary: true
                danger: root.mode === "delete"
                // The one filled button of the dialog in bold (R3-073).
                solid: Style.fills && root.mode !== "delete"
                text: root.mode === "conflict" ? I18n.t("calendar.conflict.apply")
                    : root.mode === "delete" ? I18n.t("common.delete")
                    : root.mode === "move" ? I18n.t("repeat.scope.moveBtn") : I18n.t("editor.btn.save")
                keyHint: "↵"
                onClicked: root.answer(root.choice)
            }
        }
    }
    // Kept for callers that look the footer up.
    readonly property Item footer: root.contentItem
}
