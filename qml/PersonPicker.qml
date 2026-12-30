// The People rail's "+": pick who to ping.
//
// The rail is a to-do list, not a directory, so adding someone to it starts by
// finding them among the people already known — the profile's Docs contacts and
// its People, which AppController.pingCandidates() folds into one row per
// human. Anyone not there yet is created from the same box: the query doubles
// as the new contact's name, so a miss costs one keystroke instead of a
// detour through Docs.
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp

Popup {
    PopupArrival { popup: root }
    id: root
    objectName: "person-picker"
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    padding: 0
    margins: Theme.spSm
    readonly property bool compact: !!parent && (parent.width < Theme.px(780) || parent.height < Theme.px(620))
    readonly property int rowHeight: Math.max(Theme.px(root.compact ? 50 : 58), Math.ceil((Theme.fsMd + Theme.fsSm) * 1.4) + Theme.spSm)
    width: Theme.popupWidth(Theme.px(root.compact ? 540 : 636), Overlay.overlay)
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    parent: Overlay.overlay
    anchors.centerIn: Overlay.overlay

    Overlay.modal: ModalScrim {}

    // Emitted with a PersonEditor draft — Main hands it straight to the editor.
    signal draftRequested(var draft)
    // Pick mode (APP-158, "waiting on…"): choosing someone answers with their
    // Person id instead of opening the editor. A contact with no Person yet,
    // or a new name, becomes one first.
    property bool pickOnly: false
    property string title: I18n.t("people.pick.title")
    signal personPicked(string personId)

    // Every candidate, as pingCandidates() returned it. Re-read on each open:
    // a Mattermost sync or an edit in Docs may have changed the list since.
    property string _owner: ""
    property var candidates: []
    property string query: ""

    readonly property var matches: {
        const q = root.query.toLowerCase().trim().replace(/^@+/, "");
        const out = [];
        for (let i = 0; i < root.candidates.length; i++) {
            const c = root.candidates[i];
            // Name and handle the way @-mentions find them: a login made of
            // the name ("r.losev"), the words in either script.
            const handle = String(c.handle || "").replace(/^@+/, "");
            let r = q.length === 0 ? 1 : AppController.personMatchRank(q, c.name || "", handle);
            if (q.length > 0 && c.personId && c.personId !== handle)
                r = Math.max(r, AppController.personMatchRank(q, c.name || "", c.personId));
            if (r === 0 && ((c.role || "").toLowerCase().indexOf(q) >= 0
                            || (c.server || "").toLowerCase().indexOf(q) >= 0
                            || (c.channel || "").toLowerCase().indexOf(q) >= 0))
                r = 1;
            if (r > 0) out.push(Object.assign({}, c, { _rank: r }));
        }
        // Exact handles beat weak substrings, even for an active question.
        out.sort((a, b) => {
            if (a._rank !== b._rank) return b._rank - a._rank;
            if (!!a.active !== !!b.active) return a.active ? 1 : -1;
            return String(a.name || "").localeCompare(String(b.name || ""))
                || String(a.server || a.personId || "").localeCompare(String(b.server || b.personId || ""));
        });
        return out;
    }

    // "Create «query»" is a row of its own at the end of the list, so Down/Up
    // reach it and Enter on an empty list does the obvious thing.
    readonly property bool canCreate: root.query.trim().length > 0
    readonly property int rowCount: root.matches.length + (root.canCreate ? 1 : 0)
    property int current: 0

    Connections {
        target: AppController
        function onActiveProfileChanged() { root.close(); root.candidates = []; root._owner = ""; }
    }
    function open_() {
        if (root.opened) { searchField.forceActiveFocus(); return; }
        root._owner = AppController.activeProfileId;
        candidates = AppController.pingCandidates();
        query = "";
        current = 0;
        open();
        searchField.text = "";
        searchField.forceActiveFocus();
    }

    function _accept(openCard = false) {
        if (!root.visible || root._owner !== AppController.activeProfileId || root.current < 0 || !root.rowCount) return;
        let candidate = root.matches[root.current];
        if (candidate) {
            // A directory refresh while the picker is open must never turn a
            // deleted person's row into a new contact or bind a different chat.
            const listNow = AppController.pingCandidates();
            const same = listNow.filter(c => candidate.contactKey
                ? c.contactKey === candidate.contactKey
                : !c.contactKey && !!candidate.personId && c.personId === candidate.personId);
            if (same.length !== 1 || ["personId", "name", "source", "server", "handle"].some(k => same[0][k] !== candidate[k])) {
                root.candidates = listNow;
                root.current = 0;
                AppController.showToast(I18n.t("person.staleQuestion"));
                searchField.forceActiveFocus();
                return;
            }
            candidate = same[0];
        } else if (!root.canCreate || root.current !== root.matches.length || openCard) return;
        if ((root.pickOnly || openCard) && candidate && candidate.personId) {
            const id = candidate.personId;
            root.close();
            root.personPicked(id);
            return;
        }
        const draft = candidate ? AppController.pingDraftFor(candidate) : AppController.newContactDraft(root.query.trim());
        if (!root.pickOnly && !openCard) {
            root.close();
            root.draftRequested(draft);
            return;
        }
        if (draft._isNew) draft.state = openCard ? "idle" : "pinged";
        if (AppController.savePerson(draft)) {
            root.close();
            root.personPicked(draft.id);
        } else {
            root.candidates = AppController.pingCandidates();
            root.current = 0;
            AppController.showToast(I18n.t("editor.err.refused"));
            searchField.forceActiveFocus();
        }
    }
    function acceptKey(event) {
        if (searchField.inputMethodComposing) { event.accepted = false; return; }
        event.accepted = true;
        if (event.isAutoRepeat) return;
        const candidate = root.matches[root.current];
        const card = !root.pickOnly && candidate && candidate.source === "mattermost"
            && !!(event.modifiers & Qt.ControlModifier);
        root._accept(!!card);
    }

    function _move(delta) {
        if (root.rowCount === 0) return;
        current = (current + delta + root.rowCount) % root.rowCount;
        if (current < list.count) list.positionViewAtIndex(current, ListView.Contain);
    }

    // A shorter query can leave `current` past the end of the list.
    onMatchesChanged: if (current >= rowCount) current = Math.max(0, rowCount - 1)

    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: 0

        Text {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset; Layout.topMargin: Theme.sp2xl
            textFormat: Text.PlainText
            text: root.title
            color: Theme.text
            font.pixelSize: Theme.typeStep(2)
            font.weight: Theme.fwHeading
            font.family: Theme.fontDisplay
        }

        DesktopField {
            id: searchField
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset; Layout.topMargin: Theme.spXl
            Layout.fillWidth: true
            Accessible.name: root.title
            placeholderText: I18n.t("people.pick.ph")
            font.pixelSize: Theme.fsMd
            background: FieldFrame {}
            color: Theme.text
            placeholderTextColor: Theme.textDim
            onTextChanged: {
                root.query = text;
                root.current = 0;
                list.positionViewAtBeginning();
            }
            Keys.onUpPressed: event => { if (!inputMethodComposing) root._move(-1); else event.accepted = false; }
            // Keyboard-first: the field keeps focus and drives the list, the
            // way CommandPalette does.
            Keys.onDownPressed: event => { if (!inputMethodComposing) root._move(1); else event.accepted = false; }
            Keys.onPressed: event => {
                if (!inputMethodComposing && (event.key === Qt.Key_PageUp || event.key === Qt.Key_PageDown)) {
                    event.accepted = true;
                    if (root.rowCount) root._move(list.destination(event.key, root.rowCount) - root.current);
                }
            }
            objectName: "person-picker-search"
            Keys.onReturnPressed: event => root.acceptKey(event)
            Keys.onEnterPressed: event => root.acceptKey(event)
        }

        Text {
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset; Layout.topMargin: Theme.sp2xl
            visible: root.rowCount === 0
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: I18n.t("people.pick.none")
            color: Theme.textDim
            font.pixelSize: Theme.fsMd
        }

        ChoiceList {
            objectName: "person-picker-choices"
            id: list
            Layout.leftMargin: Theme.spLg; Layout.rightMargin: Theme.spLg; Layout.topMargin: Theme.spLg
            Layout.fillWidth: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: Math.min(contentHeight, root.rowHeight * (root.compact ? 5 : 8))
            visible: count > 0
            model: root.matches
            currentIndex: root.current

            delegate: Item {
                id: crow
                required property var modelData
                required property int index
                width: ListView.view ? ListView.view.width : 0
                height: root.rowHeight
                Accessible.role: Accessible.ListItem
                Accessible.name: [crow.modelData.name, identity.text].filter(Boolean).join(" · ")
                Accessible.selected: root.current === crow.index
                Accessible.onPressAction: { root.current = crow.index; root._accept(); }

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: Theme.sp2xs
                    radius: Theme.radius
                    color: root.current === crow.index ? Theme.workFill : hover.containsMouse ? Theme.rowHighlight : "transparent"
                    border.color: root.current === crow.index ? Theme.workEdge : "transparent"
                }

                ToolTip.visible: hover.containsMouse && (identity.truncated || fullName.truncated)
                ToolTip.text: crow.Accessible.name
                ToolTip.delay: 450

                MouseArea {
                    id: hover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { root.current = crow.index; root._accept(); }
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.spLg; anchors.rightMargin: Theme.spLg
                    spacing: root.compact ? Theme.spSm : Theme.spLg

                    AuthorAvatar {
                        visible: crow.width >= Theme.px(340)
                        Layout.preferredWidth: Theme.px(34)
                        Layout.preferredHeight: Theme.px(34)
                        personName: crow.modelData.name || crow.modelData.handle || ""
                        surface: Theme.panel
                        fill: root.current === crow.index ? Theme.workEdge : Theme.panel3
                        ink: Theme.text
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Text {
                            id: fullName
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            textFormat: Text.PlainText
                            text: crow.modelData.name || crow.modelData.handle || ""
                            color: Theme.text
                            font.pixelSize: Theme.fsMd
                            font.weight: Theme.fwTitle
                            elide: Text.ElideRight
                        }
                        Text {
                            id: identity
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            visible: text.length > 0
                            textFormat: Text.PlainText
                            text: {
                                const c = crow.modelData, bits = [];
                                if (c.handle || c.personId) bits.push(c.handle || "@" + c.personId);
                                if (c.server) bits.push(String(c.server).replace(/^https?:\/\//i, ""));
                                if (c.role) bits.push(c.role);
                                if (c.channel) bits.push(c.channel);
                                if (c.active && (conversation.visible || crow.width < Theme.px(410))) bits.push(I18n.t("people.pick.inrail"));
                                return bits.join(" · ");
                            }
                            color: Theme.textMuted
                            font.pixelSize: Theme.fsSm
                            elide: Text.ElideRight
                        }
                    }

                    PillButton {
                        id: conversation
                        objectName: "person-picker-conversation"
                        visible: !root.pickOnly && crow.modelData.source === "mattermost"
                        small: true
                        text: "Mattermost"
                        keyHint: root.current === crow.index && crow.width >= Theme.px(530) && Style.keyHints ? AppController.keyText("Ctrl+Enter") : ""
                        actionHint: I18n.t("people.pick.chat").arg(crow.modelData.name)
                        onClicked: {
                            root.current = crow.index;
                            root._accept(true);
                        }
                    }

                    // Someone already on the rail is still pickable — it just
                    // reopens their row rather than adding a second one.
                    Rectangle {
                        Layout.alignment: Qt.AlignVCenter
                        visible: !!crow.modelData.active && !conversation.visible && crow.width >= Theme.px(410)
                        radius: Theme.radiusPill
                        color: Theme.bg2
                        border.color: Theme.border
                        border.width: 1
                        implicitWidth: inRail.implicitWidth + 2 * Theme.spSm
                        implicitHeight: inRail.implicitHeight + 2 * Theme.sp2xs
                        Text {
                            id: inRail
                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: I18n.t("people.pick.inrail")
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.features: Theme.tabularNums
                            font.pixelSize: Theme.fsXs
                        }
                    }
                }
            }
        }

        Item {
            Layout.leftMargin: Theme.spLg; Layout.rightMargin: Theme.spLg; Layout.topMargin: Theme.sp2xs
            Layout.fillWidth: true
            Layout.preferredHeight: Theme.px(40)
            visible: root.canCreate

            readonly property bool selected: root.current === root.matches.length
            Accessible.role: Accessible.Button
            Accessible.name: I18n.t("people.pick.create").arg(root.query.trim())
            Accessible.onPressAction: { root.current = root.matches.length; root._accept(); }

            Rectangle {
                anchors.fill: parent
                anchors.margins: Theme.sp2xs
                radius: Theme.radius
                color: parent.selected ? Theme.workFill : addHover.containsMouse ? Theme.rowHighlight : "transparent"
                border.color: parent.selected ? Theme.workEdge : "transparent"
            }
            MouseArea {
                id: addHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { root.current = root.matches.length; root._accept(); }
            }
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.spLg; anchors.rightMargin: Theme.spLg
                spacing: Theme.spLg
                Rectangle {
                    implicitWidth: Theme.px(26); implicitHeight: implicitWidth; radius: width / 2
                    color: "transparent"
                    border.color: Theme.border
                    border.width: 1
                    Text {
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: "+"
                        color: Theme.textMuted
                        font.pixelSize: Theme.fsMd
                    }
                }
                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: I18n.t("people.pick.create").arg(root.query.trim())
                    color: Theme.text
                    font.pixelSize: Theme.fsMd
                    elide: Text.ElideRight
                }
            }
        }

        Item { Layout.preferredHeight: Theme.spLg }
    }
}
