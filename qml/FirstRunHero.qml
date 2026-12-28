pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp

// The first run (APP-271): instead of a tour, an empty Today with the one
// input right on the page — one line, one task, the date, time and priority
// read from it the way Ctrl N reads them — the keys to know, and where tasks
// that already exist elsewhere come from. The example is a profile of its
// own; nothing here touches the person's tasks.
//
// Bold (H2-First): a heading, an emphasized box, three key cards, buttons.
// Quiet (Q-First, DG-111): a label, an underline input, two hint lines and
// three text links.
Item {
    id: root
    objectName: "first-run"

    signal created(string taskId)
    signal reviewRequested(string raw, var rejected)
    signal connectRequested()
    signal importRequested()
    signal exampleRequested()

    readonly property bool quiet: !Style.fills

    implicitHeight: col.implicitHeight

    function focusInput() { input.forceActiveFocus(); }
    // Hidden (the example opened, the first task made), the input lets go of
    // the keyboard: its FocusScope handed it straight back, and what was typed
    // went into an invisible field, Return making a hidden task (VERIFY-B-1).
    onVisibleChanged: if (!visible) input.focus = false

    function _keys(id) {
        return AppController.shortcuts.length >= 0 ? AppController.shortcutText(id) : "";
    }
    readonly property string helpKey: root._keys("hotkeys.open.alt") || root._keys("hotkeys.open")
    readonly property string paletteKey: root._keys("palette.open")
    readonly property var keyCards: ([
        { keys: root.paletteKey, text: I18n.t("first.key.palette") },
        { keys: root._keys("task.done"), text: I18n.t("first.key.done") },
        { keys: root.helpKey, text: I18n.t("first.key.keys") }
    ].filter(k => k.keys.length > 0))
    function _keyHtml(text) {
        const safe = text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
        return "<font face=\"" + Theme.fontMono + "\" color=\"" + Theme.textMuted + "\">" + safe + "</font>";
    }

    // Keep an unfinished line with its owner on a trip to the sample or
    // another empty workspace. Never let a new profile submit the old text.
    property string _owner: ""
    property var _drafts: ({})
    property var _rejected: []
    property string _error: ""
    property var _preview: ({})
    property string _shown: ""
    function _switchDraft() {
        const next = AppController.activeProfileId;
        if (root._owner === next) return;
        if (root._owner) root._drafts["p:" + root._owner] = { text: input.text, rejected: root._rejected };
        root._owner = next;
        const saved = root._drafts["p:" + next] || {};
        input.text = saved.text || "";
        root._rejected = saved.rejected || [];
        root._error = "";
        root._refresh();
    }
    Component.onCompleted: root._switchDraft()
    Connections {
        target: AppController
        function onActiveProfileChanged() { root._switchDraft(); }
    }
    Timer { id: readLine; interval: 90; onTriggered: root._refresh() }
    function _refresh(at) {
        readLine.stop();
        root._shown = root._withoutLead(input.text.trim());
        root._preview = root._shown ? AppController.captureParse(root._shown, at || new Date(), root._rejected) : {};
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
        root._error = "";
        root._refresh();
        root.focusInput();
    }

    // The placeholder's lead word ("например:"), when the example was typed
    // out as shown: it is not part of the task (A5-9).
    function _withoutLead(raw) {
        for (const key of ["first.placeholder", "first.q.placeholder"]) {
            const ph = I18n.t(key);
            const cut = ph.indexOf(":");
            if (cut <= 0) continue;
            const lead = ph.slice(0, cut + 1).toLowerCase();
            if (raw.toLowerCase() === ph.toLowerCase()) return raw.slice(lead.length).trim();
        }
        return raw;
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
        if (raw === shown && (before.profileId !== parsed.profileId
                || root._dateChanged(before.when, parsed.when, before.whenHasTime, parsed.whenHasTime)
                || root._dateChanged(before.due, parsed.due, before.dueHasTime, parsed.dueHasTime))) {
            return root._refuse("capture.reviewChanges");
        }
        // The global capture has a profile selector and validates a named
        // destination. saveTask alone would strip the +Name and write here.
        if (parsed.profileAmbiguous || (parsed.profileId && parsed.profileId !== root._owner)) {
            root.reviewRequested(raw, root._rejected);
            return "";
        }
        const draft = AppController.quickTaskDraft(raw, now, root._rejected);
        if (!String(draft.title || "").trim()) return root._refuse("quick.hint.empty");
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
        width: Math.min(parent.width, Theme.px(root.quiet ? 560 : 640))
        spacing: 0

        Text {
            objectName: "first-run-title"
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("first.title")
            color: root.quiet ? Theme.textMuted : Theme.text
            font.family: Theme.fontDisplay
            font.pixelSize: root.quiet ? Theme.fsLg : Theme.fsXl
            font.weight: root.quiet ? Theme.fwBody : Theme.fwHeading
            wrapMode: Text.WordWrap
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }
        // The one thing to start with: the global capture key, read from
        // the keymap (Settings → Hotkeys can rebind or clear it).
        Text {
            objectName: "first-run-sub"
            readonly property string captureKey: AppController.shortcuts.length >= 0
                                                 ? AppController.shortcutText("quick-capture") : ""
            Layout.fillWidth: true
            Layout.topMargin: Theme.spSm
            text: captureKey.length > 0 ? I18n.t("first.sub").arg(captureKey) : I18n.t("first.subNoKey")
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
            color: root.quiet ? "transparent" : Theme.bg2
            border.width: root.quiet ? 0 : 1
            // Only real focus looks active: the brightest edge at rest read
            // as a caret that was not there (PERSONA-2).
            border.color: input.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.borderStrong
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
                    placeholderText: I18n.t(root.quiet ? "first.q.placeholder" : "first.placeholder")
                    // Bold draws its own two-tone placeholder below (R4-007).
                    placeholderTextColor: root.quiet ? Theme.textDim : "transparent"
                    selectByMouse: true
                    Accessible.name: I18n.t("first.title")
                    onTextChanged: {
                        root._error = "";
                        // Keep a dismissed date literal while the surrounding title is edited.
                        root._rejected = root._rejected.filter((part) => input.text.indexOf(part) >= 0);
                        readLine.restart();
                    }
                    onAccepted: root.submit()
                    // Esc leaves the field for page shortcuts after composition.
                    Keys.onEscapePressed: (e) => {
                        if (input.inputMethodComposing) { e.accepted = false; return; }
                        e.accepted = true;
                        root.forceActiveFocus();
                    }
                    // H2-First: "например:" muted, the example brighter.
                    Text {
                        objectName: "first-run-placeholder"
                        visible: !root.quiet && input.text.length === 0 && !input.preeditText
                        anchors.left: parent.left
                        anchors.leftMargin: input.leftPadding
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        readonly property string _all: I18n.t("first.placeholder")
                        readonly property int _cut: _all.indexOf(":") + 1
                        text: "<font color=\"" + Theme.textDim + "\">" + _all.slice(0, _cut) + "</font>" + _all.slice(_cut)
                        textFormat: Text.StyledText
                        elide: Text.ElideRight
                        color: Theme.textMuted
                        font: input.font
                        Accessible.ignored: true
                    }
                }
                PillButton {
                    objectName: "first-run-add"
                    text: root._preview.profileAmbiguous || (root._preview.profileId && root._preview.profileId !== root._owner)
                          ? I18n.t("first.review") : I18n.t("common.add")
                    small: true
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
            visible: root._valid(root._preview.when) || root._valid(root._preview.due)
                     || (!!root._preview.profileName && root._preview.profileId !== root._owner)
            PropertyChip {
                objectName: "first-run-when"
                visible: root._valid(root._preview.when)
                removable: true
                key: I18n.t("capture.when")
                value: root._date(root._preview.when, root._preview.whenHasTime)
                onRemoved: root._reject("when")
            }
            PropertyChip {
                objectName: "first-run-due"
                visible: root._valid(root._preview.due)
                removable: true
                key: I18n.t("capture.due")
                value: root._date(root._preview.due, root._preview.dueHasTime)
                onRemoved: root._reject("due")
            }
            PropertyChip {
                visible: !!root._preview.profileName && root._preview.profileId !== root._owner
                value: String(root._preview.profileName || "")
                onClicked: root.submit()
            }
        }

        // Quiet: two lines of hints instead of the cards.
        Text {
            visible: root.quiet
            Layout.fillWidth: true
            Layout.topMargin: Theme.spLg
            textFormat: Text.PlainText
            text: I18n.t("first.q.hintSave")
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            lineHeight: 1.5
            wrapMode: Text.WordWrap
        }
        // "? — все клавиши" (a-17, Q-First, DG-110): the cheat sheet's page
        // key, the one the bold cards name too, not Ctrl /.
        Text {
            objectName: "first-run-q-keys"
            visible: root.quiet && root.paletteKey.length > 0 && root.helpKey.length > 0
            Layout.fillWidth: true
            text: I18n.t("first.q.hintKeys").arg(root._keyHtml(root.paletteKey)).arg(root._keyHtml(root.helpKey))
            textFormat: Text.StyledText
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            lineHeight: 1.5
            wrapMode: Text.WordWrap
        }

        // Show only commands that still have a binding in the current preset.
        Text {
            objectName: "first-run-keys-where"
            visible: !root.quiet && root.keyCards.length > 0
            Layout.fillWidth: true
            Layout.topMargin: Theme.sp2xl
            textFormat: Text.PlainText
            text: I18n.t("first.keys.outside")
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            wrapMode: Text.WordWrap
        }
        GridLayout {
            visible: !root.quiet && root.keyCards.length > 0
            Layout.fillWidth: true
            Layout.topMargin: Theme.spMd
            columns: width < Theme.px(450) ? 1 : 3
            rowSpacing: Theme.spMd
            columnSpacing: Theme.spLg
            Repeater {
                model: root.keyCards
                delegate: Rectangle {
                    id: keyCard
                    required property var modelData
                    objectName: "first-run-key"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 1
                    implicitHeight: keyCol.implicitHeight + 2 * (Theme.spLg + Theme.spXs)
                    radius: Theme.radiusLg
                    color: Theme.surfaceCard
                    ColumnLayout {
                        id: keyCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: Theme.spLg + Theme.spXs
                        spacing: Theme.spSm
                        Text {
                            textFormat: Text.PlainText
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            text: keyCard.modelData.keys
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsMd
                        }
                        Text {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: keyCard.modelData.text
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            lineHeight: 1.2
                            wrapMode: Text.WordWrap
                        }
                    }
                }
            }
        }

        Rectangle {
            visible: !root.quiet
            Layout.fillWidth: true
            Layout.topMargin: Theme.sp2xl
            implicitHeight: 1
            color: Theme.border
        }

        Text {
            Layout.fillWidth: true
            Layout.topMargin: Theme.spXl
            textFormat: Text.PlainText
            text: I18n.t("first.elsewhere")
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: root.quiet ? Theme.fsMd : Theme.fsSm
            wrapMode: Text.WordWrap
        }
        Flow {
            Layout.fillWidth: true
            Layout.topMargin: Theme.spMd
            spacing: Theme.spMd
            PillButton {
                objectName: "first-run-connect"
                visible: !root.quiet
                text: I18n.t("first.connect")
                onClicked: root.connectRequested()
            }
            PillButton {
                objectName: "first-run-import"
                visible: !root.quiet
                text: I18n.t("first.import")
                onClicked: root.importRequested()
            }
            QuietLink { visible: root.quiet; text: I18n.t("first.q.connect"); onActivated: root.connectRequested() }
            QuietLink { visible: root.quiet; text: I18n.t("first.q.import"); onActivated: root.importRequested() }
            QuietLink { visible: root.quiet; text: I18n.t("first.q.example"); onActivated: root.exampleRequested() }
        }
        Flow {
            Layout.fillWidth: true
            visible: !root.quiet
            Layout.topMargin: Theme.spLg
            spacing: Theme.spXl
            QuietLink {
                objectName: "first-run-example"
                text: I18n.t("first.example")
                color: Theme.textMuted
                onActivated: root.exampleRequested()
            }
            QuietLink {
                objectName: "first-run-find-repos"
                text: I18n.t("first.findRepos")
                color: Theme.textMuted
                onActivated: repoPicker.find()
            }
        }
    }

    GitRepoPicker { id: repoPicker }

    component QuietLink: Text {
        id: ql
        signal activated()
        color: Theme.textDim
        font.family: Theme.fontUi
        font.pixelSize: root.quiet ? Theme.fsMd : Theme.fsSm
        font.underline: true
        ClickArea {
            label: ql.text
            role: Accessible.Link
            onActivated: ql.activated()
        }
    }
}
