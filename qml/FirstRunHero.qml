pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp
import "TaskDates.js" as TaskDates

// Today doubles as the first task editor. Use the same parser as quick
// capture, including literal text and review of another profile's task.
Item {
    id: root
    objectName: "first-run"

    signal created(string taskId)
    signal reviewRequested(string raw, var rejected)
    signal connectRequested()
    signal importRequested()
    signal keysRequested()
    signal exampleRequested()

    readonly property bool quiet: !Style.fills

    implicitHeight: col.implicitHeight

    function focusInput() { input.forceActiveFocus(); }
    // Hidden (the example opened, the first task made), the input lets go of
    // the keyboard: its FocusScope handed it straight back, and what was typed
    // went into an invisible field, Return making a hidden task (VERIFY-B-1).
    onVisibleChanged: {
        if (visible) return;
        input.focus = false;
        if (sources.visible) sources.close();
    }

    // One profile may be empty while another already has work. A partially
    // typed task must survive trying the sample or restarting the application.
    property string _owner: ""
    property bool _restoring: true
    property bool _literal: false
    property var _rejected: []
    property string _error: ""
    property var _preview: ({})
    property var _reminder: ({})
    property string _shown: ""
    readonly property bool _anotherProfile: !!_preview.profileAmbiguous
        || (!!_preview.profileId && _preview.profileId !== _owner)
    readonly property bool _needsTitle: !!_shown && !String(_preview.title || "").trim() && !_anotherProfile
    readonly property bool _hasDate: _valid(_preview.when) || _valid(_preview.due) || _valid(_preview.remind)
    readonly property string _details: [
        _preview.ticketKey && !_preview.keyOnly && !_preview.ticketTaken ? _preview.ticketKey : "",
        _preview.priority || "", (_preview.labels || []).map(x => "#" + x).join(" "),
        _preview.recurrence ? TaskDates.recurrenceText(_preview.recurrence) : ""
    ].filter(Boolean).join(" · ")
    readonly property bool _canKeepText: _literal || (!_anotherProfile && !!_shown &&
        (_needsTitle || _hasDate || !!_details || !!_reminder.found || !!_preview.ticketTaken
         || !!(_preview.spans || []).length))
    function _saveDraft() {
        if (_restoring || !_owner || _owner !== AppController.activeProfileId) return;
        AppController.saveCaptureDraft(_owner, { text: input.text, rejected: _rejected, literal: _literal }, "first");
    }
    function _switchDraft() {
        const next = AppController.activeProfileId;
        if (_owner === next) return;
        _restoring = true;
        _owner = next;
        const saved = AppController.captureDraftFor(next, "first");
        input.text = saved.text || "";
        _rejected = saved.rejected || [];
        _literal = !!saved.literal;
        _error = "";
        _restoring = false;
        _refresh();
    }
    Component.onCompleted: root._switchDraft()
    Connections {
        target: AppController
        function onActiveProfileChanged() { root._switchDraft(); }
    }
    Timer { id: readLine; interval: 90; onTriggered: root._refresh() }
    function _refresh(at) {
        readLine.stop();
        root._shown = input.text.trim();
        const now = at || new Date();
        root._preview = root._shown ? AppController.captureParse(root._shown, now, root._rejected, root._owner, root._literal) : {};
        root._reminder = root._shown && !root._literal ? AppController.reminderCapture(root._shown, now, root._rejected) : {};
    }
    function _valid(d) { return !!d && !!d.getTime && !isNaN(d.getTime()); }
    function _date(d, clock) {
        if (!root._valid(d)) return "";
        const style = d.getFullYear() === AppController.today.getFullYear() ? "weekdayDay" : "weekdayDayYear";
        return I18n.fmtDate(d, style) + (clock ? " · " + I18n.fmtTime(d) : "");
    }
    function _dateChanged(a: var, b: var, withClock: var, nextWithClock: var): bool {
        if (!root._valid(a) || !root._valid(b)) return root._valid(a) !== root._valid(b);
        return !!withClock !== !!nextWithClock || a.getFullYear() !== b.getFullYear()
                || a.getMonth() !== b.getMonth() || a.getDate() !== b.getDate()
                || (withClock && (a.getHours() !== b.getHours() || a.getMinutes() !== b.getMinutes()));
    }
    function _reject(kind) {
        const span = (root._preview.spans || []).find(s => s.kind === kind);
        if (!span) return;
        root._rejected = root._rejected.concat([span.text]);
        root._saveDraft();
        root._error = "";
        root._refresh();
        root.focusInput();
    }

    function toggleLiteral() {
        if (input.inputMethodComposing || !input.text.trim()) return;
        _literal = !_literal;
        _error = "";
        _saveDraft();
        _refresh();
        focusInput();
    }

    function _refuse(reason) {
        root._error = I18n.t(reason);
        root.focusInput();
        return "";
    }

    function submit() {
        if (input.inputMethodComposing || AppController.activeProfileId !== root._owner) return "";
        const shown = root._shown;
        const before = root._preview;
        const now = new Date();
        root._refresh(now);
        const raw = root._shown;
        const parsed = root._preview;
        if (!raw) return root._refuse("quick.hint.empty");
        // A reminder's time is not a work plan. Quick Capture already
        // handles reminder options and existing tickets, including matches
        // across accounts. Always carry the original words there for review.
        if (root._anotherProfile || parsed.ticketTaken || root._reminder.found) {
            root.reviewRequested(raw, root._rejected);
            return "";
        }
        if (raw === shown && (before.profileId !== parsed.profileId
                || root._dateChanged(before.when, parsed.when, before.whenHasTime, parsed.whenHasTime)
                || root._dateChanged(before.remind, parsed.remind, true, true)
                || root._dateChanged(before.due, parsed.due, before.dueHasTime, parsed.dueHasTime))) {
            return root._refuse("capture.reviewChanges");
        }
        if (root._needsTitle) return root._refuse(root._hasDate ? "first.dateOnly" : "first.titleMissing");
        const draft = AppController.quickTaskDraft(raw, now, root._rejected, root._literal);
        if (!String(draft.title || "").trim()) return root._refuse("first.titleMissing");
        draft._profileId = root._owner;
        if (!AppController.saveCapturedTask(draft, {})) return root._refuse("first.notSaved");
        AppController.markWelcomeSeen();
        input.text = "";
        const on = root._valid(draft.scheduledAt) ? draft.scheduledAt : draft.dueAt;
        AppController.selectedDate = root._valid(on) ? new Date(on.getFullYear(), on.getMonth(), on.getDate()) : AppController.today;
        root.created(draft.id);
        return draft.id;
    }

    ColumnLayout {
        id: col
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(parent.width, Theme.px(root.quiet ? 600 : 680))
        spacing: 0

        Text {
            objectName: "first-run-title"
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("first.title")
            color: Theme.text
            font.family: Theme.fontDisplay
            font.pixelSize: root.quiet || col.width < Theme.px(450) ? Theme.fsXl : Theme.fsDayTitleSmall
            font.weight: root.quiet ? Theme.fwBody : Theme.fwHeading
            wrapMode: Text.WordWrap
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }
        Text {
            objectName: "first-run-sub"
            visible: !root._error
            Layout.fillWidth: true
            Layout.topMargin: Theme.spSm
            text: root._reminder.found ? I18n.t("first.reminderReview")
                : root._preview.keyOnly && !root._preview.ticketTaken && !root._anotherProfile
                ? I18n.t("first.localKey") : I18n.t("first.subNoKey")
            textFormat: Text.PlainText
            color: root.quiet ? Theme.textDim : Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            wrapMode: Text.WordWrap
        }

        // The input, on the page: an emphasized box in bold, a line under
        // the words in quiet.
        Rectangle {
            Layout.fillWidth: true
            Layout.topMargin: root.quiet ? Theme.spLg : Theme.spXl
            implicitHeight: root.quiet ? Theme.px(44) : Theme.px(50)
            radius: root.quiet ? 0 : Theme.radiusXl
            color: root.quiet ? "transparent" : input.activeFocus ? Theme.workFill : Theme.surfaceCard
            border.width: root.quiet ? 0 : 1
            // Only real focus looks active: the brightest edge at rest read
            // as a caret that was not there (PERSONA-2).
            border.color: input.activeFocus ? (AppController.keyboardNavigation ? Theme.focusRing : Theme.workEdge) : Theme.borderStrong
            Rectangle {
                visible: root.quiet
                anchors.bottom: parent.bottom
                width: parent.width
                height: 1
                color: input.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.borderStrong
            }
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: root.quiet ? 0 : Theme.spXl
                anchors.rightMargin: root.quiet ? 0 : Theme.spXl
                spacing: Theme.spMd
                DesktopField {
                    id: input
                    objectName: "first-run-input"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    leftPadding: root.quiet ? Theme.spXs : 0
                    background: Item {}
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: root.quiet ? Theme.fsXl : Theme.px(16)
                    placeholderText: I18n.t("first.placeholder")
                    placeholderTextColor: Theme.textDim
                    selectByMouse: true
                    Accessible.name: I18n.t("first.title")
                    onTextChanged: {
                        root._error = "";
                        // Keep a dismissed date literal while the surrounding title is edited.
                        root._rejected = root._rejected.filter((part) => input.text.indexOf(part) >= 0);
                        if (!input.text.length) root._literal = false;
                        root._saveDraft();
                        if (!input.text.trim()) root._refresh();
                        else readLine.restart();
                    }
                    Keys.onPressed: event => {
                        if (event.isAutoRepeat && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter))
                            event.accepted = true;
                    }
                    onAccepted: root.submit()
                    // Esc leaves the field for page shortcuts after composition.
                    Keys.onEscapePressed: (e) => {
                        if (input.inputMethodComposing) { e.accepted = false; return; }
                        e.accepted = true;
                        root.forceActiveFocus();
                    }
                }
                PillButton {
                    objectName: "first-run-add"
                    enabled: !!input.text.trim() && !input.inputMethodComposing
                    text: root._anotherProfile ? I18n.t("first.review")
                        : root._reminder.found ? I18n.t("first.reviewTime")
                        : root._preview.ticketTaken ? I18n.t("first.reviewTicket") : I18n.t("common.add")
                    primary: true
                    keyHint: !root.quiet && enabled && col.width >= Theme.px(540) ? "Enter" : ""
                    small: root.quiet || col.width < Theme.px(490)
                    onClicked: root.submit()
                }
            }
        }
        Text {
            objectName: "first-run-error"
            Layout.fillWidth: true
            Layout.topMargin: Theme.spSm
            visible: root._error.length > 0
            text: root._error
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            Accessible.role: Accessible.AlertMessage
            Accessible.name: text
        }
        Flow {
            Layout.fillWidth: true
            Layout.topMargin: Theme.spSm
            spacing: Theme.spXs
            visible: root._canKeepText || root._anotherProfile
            PropertyChip {
                objectName: "first-run-when"
                visible: !root._reminder.found && root._valid(root._preview.when)
                removable: true
                key: I18n.t("capture.when")
                value: root._date(root._preview.when, root._preview.whenHasTime)
                    + (root._preview.whenPast ? " · " + I18n.t("capture.past") : "")
                onClicked: root._reject("when")
                onRemoved: root._reject("when")
            }
            PropertyChip {
                objectName: "first-run-due"
                visible: !root._reminder.found && root._valid(root._preview.due)
                removable: true
                key: I18n.t("capture.due")
                value: root._date(root._preview.due, root._preview.dueHasTime)
                    + (root._preview.duePast ? " · " + I18n.t("capture.past") : "")
                onClicked: root._reject("due")
                onRemoved: root._reject("due")
            }
            PropertyChip {
                objectName: "first-run-remind"
                visible: root._reminder.found ? !!root._reminder.timed : root._valid(root._preview.remind)
                removable: !root._reminder.found
                key: I18n.t("capture.remind")
                value: root._date(root._reminder.found ? root._reminder.at : root._preview.remind, true)
                onClicked: root._reminder.found ? root.submit() : root._reject("remind")
                onRemoved: root._reject("remind")
            }
            PropertyChip {
                objectName: "first-run-estimate"
                visible: !root._reminder.found && root._preview.estimateMinutes > 0
                removable: true
                key: I18n.t("capture.estimate")
                value: I18n.fmtMinutes(root._preview.estimateMinutes)
                onClicked: root._reject("estimate")
                onRemoved: root._reject("estimate")
            }
            Text {
                objectName: "first-run-details"
                visible: !root._reminder.found && !!root._details
                width: Math.min(implicitWidth, parent.width)
                height: Math.max(implicitHeight, Theme.chipH)
                verticalAlignment: Text.AlignVCenter
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                text: root._details
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
            PropertyChip {
                visible: !!root._preview.profileName && root._preview.profileId !== root._owner
                value: String(root._preview.profileName || "")
                onClicked: root.submit()
            }
            ActionLink {
                objectName: "first-run-literal"
                visible: root._canKeepText
                text: I18n.t(root._literal ? "capture.parseText" : "capture.keepText")
                onActivated: root.toggleLiteral()
            }
        }

        Flow {
            Layout.fillWidth: true
            Layout.topMargin: Theme.spLg
            spacing: Theme.spXl
            ActionLink {
                id: sourceLink
                objectName: "first-run-sources"
                text: I18n.t("first.elsewhere")
                dropdown: true
                onActivated: {
                    sourceLink.takeFocus();
                    sources.popup(sourceLink, 0, sourceLink.height);
                    sources.currentIndex = 0;
                }
            }
            ActionLink {
                objectName: "first-run-keys"
                readonly property string binding: I18n.shortcut("hotkeys.open")
                text: I18n.t("first.key.keys") + (binding ? "  " + binding : "")
                onActivated: root.keysRequested()
            }
        }
    }

    AppMenu {
        id: sources
        objectName: "first-run-source-menu"
        AppMenuItem {
            objectName: "first-run-connect"
            text: I18n.t("first.connect")
            onTriggered: root.connectRequested()
        }
        AppMenuItem {
            objectName: "first-run-import"
            text: I18n.t("first.import")
            onTriggered: root.importRequested()
        }
        AppMenuItem {
            objectName: "first-run-find-repos"
            text: I18n.t("first.findRepos")
            onTriggered: repoPicker.find()
        }
        AppMenuSeparator {}
        AppMenuItem {
            objectName: "first-run-example"
            text: I18n.t("first.example")
            onTriggered: root.exampleRequested()
        }
    }
    GitRepoPicker { id: repoPicker }

    component ActionLink: Item {
        id: link
        signal activated()
        required property string text
        property bool dropdown: false
        function takeFocus() { area.forceActiveFocus(Qt.TabFocusReason); }
        implicitHeight: Math.max(label.implicitHeight, Theme.px(28))
        implicitWidth: label.implicitWidth + (dropdown ? Theme.spXs + Theme.fsSm : 0)
        Text {
            id: label
            anchors.verticalCenter: parent.verticalCenter
            text: link.text
            textFormat: Text.PlainText
            color: area.hovered || area.keyboardFocused ? Theme.text : Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.underline: root.quiet || area.hovered || area.keyboardFocused
        }
        Icon {
            visible: link.dropdown
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            name: "chevron-down"
            color: label.color
            size: Theme.fsSm
        }
        ClickArea {
            id: area
            objectName: link.objectName + "-click"
            label: link.text
            showTip: false
            role: link.dropdown ? Accessible.Button : Accessible.Link
            onActivated: link.activated()
        }
    }
}
