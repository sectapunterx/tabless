pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "ArmGuard.js" as ArmGuard
import "PopupStack.js" as PopupStack

// Shared calendars. Each external change is authorized separately in the meeting.
Rectangle {
    id: root
    objectName: "calendar-subscriptions"
    property bool embedded: false
    signal closeRequested()

    Layout.fillWidth: true
    implicitHeight: col.implicitHeight + root.inset * 2
    radius: Theme.radiusLg
    color: root.embedded ? "transparent" : Theme.panel
    border.color: Theme.border
    border.width: root.embedded ? 0 : 1

    readonly property var subs: AppController.calendarSubscriptions
    // A desktop Outlook answers COM here (Windows) and is not added yet.
    readonly property bool canAddDesktop: AppController.outlookDesktopAvailable()
        && !root.subs.some((s) => s.kind === "outlook")
    readonly property var intervals: [5, 15, 30, 60]
    // The Outlook on this computer is a local read, so it may go every minute.
    readonly property var desktopIntervals: [1, 2, 5, 15, 30, 60]
    // The pills an added calendar offers: its kind's own, plus a cadence set
    // some other way (an older build, the settings file) so it still shows.
    function intervalsFor(s) {
        const base = (s.kind === "outlook" ? root.desktopIntervals : root.intervals).slice();
        if (base.indexOf(s.minutes) < 0) base.push(s.minutes);
        return base.sort((a, b) => a - b);
    }
    function minutesLabel(m) {
        return m % 60 === 0 ? I18n.t("calsub.hours").arg(m / 60) : I18n.t("calsub.minutes").arg(m);
    }
    property string addError: ""
    readonly property bool compact: width < Theme.px(770)
    readonly property int inset: embedded ? Theme.spXs : compact ? Theme.spMd : Theme.sp2xl
    readonly property bool hasInput: !!(nameField.text || linkField.text || userField.text || passwordField.text)
    function focusInput() {
        if (!root.subs.length) nameField.forceActiveFocus(Qt.TabFocusReason);
    }
    function sourceLabel(s) {
        if (!s || !s.id) return "";
        const sameName = root.subs.filter(other => other.name === s.name);
        if (sameName.length < 2) return s.name;
        const labels = [s.name, s.kind, s.user || ""];
        if (sameName.some(other => other.id !== s.id && other.kind === s.kind && other.user === s.user))
            labels.push(s.id);
        return labels.filter(Boolean).join(" · ");
    }
    function displayAddress(url) {
        return String(url || "").split(/[?#]/)[0].replace(/^(https?:\/\/)[^/]*@/i, "$1");
    }
    function confirmClose(after) {
        if (discard.visible) { discard.close(); return; }
        if (removeDialog.visible) { removeDialog.close(); return; }
        if (credentials.visible) { credentials.dismissTop(); return; }
        if (root.hasInput) discard.ask(after);
        else after();
    }
    function selectKind(kind) {
        if (root.addKind === kind) return;
        if (linkField.text || passwordField.text || userField.text)
            discard.ask(() => root.addKind = kind);
        else root.addKind = kind;
    }
    DiscardPrompt {
        id: discard
        objectName: "calendar-source-discard"
        fact: I18n.t("calsub.discardInput")
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { root.clearCredentials(); }
    }
    SmallDialog {
        id: removeDialog
        objectName: "calendar-source-remove"
        property var source: ({})
        property double reviewedAt: 0
        function ask(row) {
            source = Object.assign({}, row);
            reviewedAt = Date.now();
            open();
        }
        readonly property var current: root.subs.find(s => s.id === source.id)
        readonly property bool unchanged: !!current && current.name === source.name && current.kind === source.kind
            && current.user === source.user && current.url === source.url
        title: I18n.t("calsub.removeConfirm")
        fact: !unchanged ? I18n.t("calsub.changed") : root.sourceLabel(source)
        onOpened: keepSource.forceActiveFocus(Qt.TabFocusReason)
        onClosed: source = ({})
        buttons: [
            PillButton { id: keepSource; primary: true; text: I18n.t("common.cancel"); onClicked: removeDialog.close() },
            PillButton {
                danger: true
                enabled: removeDialog.unchanged && !removeDialog.current.writing
                text: I18n.t("calsub.remove")
                onClicked: {
                    if (!removeDialog.opened || !removeDialog.unchanged || ArmGuard.tooSoon(removeDialog.reviewedAt)) return;
                    const id = removeDialog.source.id;
                    removeDialog.close();
                    AppController.removeCalendarSubscription(id);
                }
            }
        ]
    }
    // Which of `intervals` a new calendar refreshes at; 15 minutes to start.
    property int everyIndex: 1

    // What the form adds: a link (.ics) or a CalDAV server.
    property string addKind: "link"
    onAddKindChanged: {
        const name = nameField.text;
        clearCredentials();
        nameField.text = name;
    }
    function clearCredentials() {
        discard.close();
        removeDialog.close();
        addError = "";
        nameField.clear();
        if (credentials.visible) credentials.close();
        linkField.clear();
        passwordField.clear();
        userField.clear();
    }

    QQC.Popup {
        id: credentials
        objectName: "calsub-retry-dialog"
        parent: QQC.Overlay.overlay
        anchors.centerIn: QQC.Overlay.overlay
        width: Theme.popupWidth(Theme.px(440), QQC.Overlay.overlay)
        height: Theme.popupHeight(implicitHeight, QQC.Overlay.overlay)
        padding: Theme.inset
        modal: true
        focus: true
        QQC.Overlay.modal: ModalScrim {}
        closePolicy: QQC.Popup.NoAutoClose
        QQC.Overlay.onPressed: if (PopupStack.isTopmost(credentials, QQC.Overlay.overlay)
            && PopupStack.pressedOutside(credentials, AppController.lastPressGlobalPos())) credentials.dismissTop()
        Shortcut { sequence: "Escape"; enabled: credentials.opened && !retryDiscard.visible; onActivated: credentials.dismissTop() }
        background: ModalSurface {}
        property var source: ({})
        property bool refused: false
        function showFor(source) {
            if (credentials.visible) return;
            credentials.source = Object.assign({}, source);
            sourceDetail.contentItem.contentY = 0;
            credentials.refused = false;
            replacement.clear();
            credentials.open();
            replacement.forceActiveFocus();
        }
        function retry() {
            if (!credentials.opened || !replacement.text.length) return;
            const source = credentials.source;
            if (AppController.retryCalDavPassword(source.id, source.url, source.user, replacement.text))
                credentials.close();
            else credentials.refused = true;
        }
        function dismissTop() {
            if (retryDiscard.visible) retryDiscard.close();
            else if (replacement.text.length) retryDiscard.ask(() => credentials.close());
            else credentials.close();
            return true;
        }
        DiscardPrompt {
            id: retryDiscard
            fact: I18n.t("calsub.discardPassword")
            onClosed: if (credentials.visible) replacement.forceActiveFocus()
        }
        onClosed: {
            retryDiscard.close();
            replacement.clear();
            credentials.source = ({});
        }
        contentItem: ColumnLayout {
            spacing: Theme.spMd
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: Theme.text
                font.pixelSize: Theme.fsMd
                text: I18n.t("calsub.dav.retry") + " · " + (credentials.source.name || "")
            }
            QQC.ScrollView {
                id: sourceDetail
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(detailText.implicitHeight, Theme.px(128))
                Layout.minimumHeight: Theme.px(36)
                clip: true
                contentWidth: availableWidth
                contentHeight: detailText.implicitHeight
                QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
                Text {
                    id: detailText
                    width: Math.max(0, sourceDetail.availableWidth - Theme.spMd)
                    textFormat: Text.PlainText
                    color: Theme.textMuted
                    font.pixelSize: Theme.fsSm
                    wrapMode: Text.Wrap
                    text: (credentials.source.user || "") + " · "
                        + root.displayAddress(credentials.source.url) + "\n" + I18n.t("calsub.dav.retryHint")
                }
            }
            DesktopField {
                id: replacement
                objectName: "calsub-replacement"
                Layout.fillWidth: true
                echoMode: TextInput.Password
                color: Theme.text
                background: FieldFrame {}
                placeholderText: I18n.t("calsub.dav.password")
                placeholderTextColor: Theme.textDim
                Accessible.name: placeholderText
                onAccepted: credentials.retry()
                Keys.onEscapePressed: (event) => { credentials.dismissTop(); event.accepted = true; }
                onTextChanged: credentials.refused = false
            }
            Text {
                Layout.fillWidth: true
                visible: credentials.refused
                textFormat: Text.PlainText
                color: Theme.danger
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
                text: I18n.t("calsub.dav.retryRefused")
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                PillButton {
                    text: I18n.t("common.cancel")
                    onClicked: credentials.dismissTop()
                }
                PillButton {
                    primary: true
                    enabled: replacement.text.length > 0
                    text: I18n.t("calsub.dav.retryRead")
                    onClicked: credentials.retry()
                }
            }
        }
    }

    function add() {
        const r = root.addKind === "caldav"
            ? AppController.addCalDavCalendar(nameField.text, linkField.text, userField.text, passwordField.text,
                                              root.intervals[root.everyIndex])
            : AppController.addCalendarSubscription(nameField.text, linkField.text,
                                                    root.intervals[root.everyIndex]);
        if (r.ok) {
            nameField.text = "";
            linkField.text = "";
            userField.text = "";
            passwordField.text = "";
            root.addError = "";
        } else {
            root.addError = r.error || I18n.t("calsub.failed");
        }
        return !!r.ok;
    }

    function addDesktop() {
        const r = AppController.addOutlookDesktopCalendar(root.intervals[root.everyIndex]);
        root.addError = r.ok ? "" : (r.error || I18n.t("calsub.failed"));
        return !!r.ok;
    }

    function summaryOf(s) {
        if (s.busy) return s.name + " · " + I18n.t("calsub.status.busy");
        const stamp = I18n.syncStamp(s.lastSync);
        if (!stamp) return I18n.t("calendar.notSynced").arg(s.name);
        if (s.error || s.cached) return s.name + " · " + I18n.t("calsub.stale").arg(stamp);
        return I18n.t("settings.cal.ics.item").arg(s.name).arg(stamp);
    }

    function statusOf(s) {
        if (s.busy) return I18n.t("calsub.status.busy");
        const stamp = I18n.syncStamp(s.lastSync);
        if (s.error && s.error.length > 0) return I18n.t("calsub.status.error").arg(s.error)
                    + (stamp ? " · " + I18n.t("calsub.stale").arg(stamp) : "");
        if (!stamp) return I18n.t("calsub.status.never");
        if (s.cached) return I18n.t("calsub.stale").arg(stamp);
        const line = I18n.t("calsub.status.ok").arg(s.events).arg(stamp);
        return s.live ? I18n.t("calsub.status.live").arg(line) : line;
    }

    ColumnLayout {
        id: col
        anchors.fill: parent
        anchors.margins: root.inset
        spacing: Theme.spLg

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spMd
            Icon { name: "calendar"; size: Theme.fsLg; color: Theme.accentStrong }
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t("calsub.title")
                color: Theme.text
                font.pixelSize: Theme.fsLg
                font.weight: Theme.fwHeading
                wrapMode: Text.Wrap
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }
            IconButton {
                objectName: "calsub-close"
                visible: root.embedded
                glyph: "×"
                label: I18n.t("common.close")
                onActivated: root.closeRequested()
            }
        }
        Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("calsub.hint")
            lineHeight: 1.12
            color: Theme.textMuted
            font.pixelSize: Theme.fsSm
            wrapMode: Text.WordWrap
        }

        // Exchange that will not publish a link: read the Outlook on this
        // computer instead.
        GridLayout {
            objectName: "calsub-desktop"
            visible: root.canAddDesktop
            Layout.fillWidth: true
            columns: root.compact ? 1 : 2
            columnSpacing: Theme.spMd
            rowSpacing: Theme.spSm
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t("calsub.desktopHint")
                color: Theme.textMuted
                font.pixelSize: Theme.fsSm
                wrapMode: Text.WordWrap
            }
            PillButton {
                objectName: "calsub-add-desktop"
                text: I18n.t("calsub.addDesktop")
                onClicked: root.addDesktop()
            }
        }

        // The calendars already added.
        Repeater {
            model: root.subs
            delegate: Rectangle {
                id: subRow
                required property var modelData
                objectName: "calsub-row-" + modelData.id
                Layout.fillWidth: true
                implicitHeight: subLine.implicitHeight + Theme.spMd * 2
                radius: Theme.radiusMd
                color: subRow.modelData.busy ? Theme.workFill : Theme.panel2
                border.color: subRow.modelData.error ? Theme.danger : subRow.modelData.busy ? Theme.workEdge : Theme.border
                GridLayout {
                    id: subLine
                    anchors.fill: parent
                    anchors.leftMargin: Theme.spLg; anchors.rightMargin: Theme.spMd
                    columns: root.compact ? 1 : 2
                    columnSpacing: Theme.spMd
                    rowSpacing: Theme.spSm
                    anchors.topMargin: Theme.spMd
                    anchors.bottomMargin: Theme.spMd
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: Theme.px(450)
                        spacing: Theme.sp2xs
                        Text {
                            textFormat: Text.PlainText
                            text: root.sourceLabel(subRow.modelData)
                            color: Theme.text
                            font.pixelSize: Theme.fsMd
                            font.weight: Theme.fwTitle
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                        Text {
                            objectName: "calsub-status-" + subRow.modelData.id
                            textFormat: Text.PlainText
                            text: root.statusOf(subRow.modelData)
                            color: subRow.modelData.error ? Theme.danger : subRow.modelData.cached ? Theme.warning : Theme.textMuted
                            font.pixelSize: Theme.fsSm
                            Accessible.role: subRow.modelData.error ? Accessible.AlertMessage : Accessible.StaticText
                            wrapMode: Text.Wrap
                            Layout.fillWidth: true
                        }
                        PillButton {
                            objectName: "calsub-retry-" + subRow.modelData.id
                            visible: !!subRow.modelData.canReauthenticate
                            enabled: !subRow.modelData.busy
                            small: true
                            text: I18n.t("calsub.dav.retry")
                            onClicked: credentials.showFor(subRow.modelData)
                        }
                        PillButton {
                            visible: !!subRow.modelData.writeEnabled
                            enabled: !subRow.modelData.writing
                            small: true
                            text: I18n.t("event.change.disable")
                            onClicked: AppController.setCalendarWriteEnabled(subRow.modelData.id, false)
                        }
                        // How often, changeable after adding (dogfood
                        // 2026-10-19, item 13). With Outlook live this is
                        // the safety net; the hint says so.
                        Flow {
                            Layout.minimumWidth: 0
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("calsub.every")
                                color: Theme.textDim
                                font.pixelSize: Theme.fsSm
                            }
                            Repeater {
                                model: root.intervalsFor(subRow.modelData)
                                delegate: PillButton {
                                    required property int modelData
                                    objectName: "calsub-every-" + subRow.modelData.id + "-" + modelData
                                    small: true
                                    text: root.minutesLabel(modelData)
                                    selected: subRow.modelData.auto !== false && subRow.modelData.minutes === modelData
                                    onClicked: AppController.setCalendarSubscriptionMinutes(subRow.modelData.id, modelData)
                                }
                            }
                            // Read only by hand (the problems strip's "switch
                            // off" for a link that kept failing sets this).
                            PillButton {
                                objectName: "calsub-manual-" + subRow.modelData.id
                                visible: subRow.modelData.kind !== "outlook"
                                small: true
                                text: I18n.t("calsub.manual")
                                selected: subRow.modelData.auto === false
                                onClicked: AppController.setCalendarSubscriptionAuto(subRow.modelData.id, false)
                            }
                            }
                            Text {
                                objectName: "calsub-live-hint-" + subRow.modelData.id
                                visible: subRow.modelData.live === true
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: I18n.t("calsub.liveHint")
                                color: Theme.textDim
                                font.pixelSize: Theme.fsSm
                                wrapMode: Text.Wrap
                            }
                    }
                    Flow {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: Theme.px(246)
                        spacing: Theme.spXs
                        PillButton {
                            objectName: "calsub-refresh-" + subRow.modelData.id
                            text: I18n.t("calsub.refresh")
                            enabled: !subRow.modelData.busy && !subRow.modelData.writing
                            onClicked: AppController.refreshCalendarSubscription(subRow.modelData.id)
                        }
                        PillButton {
                            objectName: "calsub-remove-" + subRow.modelData.id
                            enabled: !subRow.modelData.writing
                            danger: true
                            text: I18n.t("calsub.remove")
                            onClicked: removeDialog.ask(subRow.modelData)
                        }
                    }
                }
            }
        }

        // A new one: a link, or a CalDAV server with a user and password.
        // Qt rejects removing the currently focused item from the Tab chain.
        // Leave the outgoing tab in it until focus moves to the new selection.
        Flow {
            objectName: "calsub-kind"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: Theme.spXs
            PillButton {
                id: linkKind
                objectName: "calsub-kind-link"
                text: I18n.t("calsub.kind.link")
                selected: root.addKind === "link"
                activeFocusOnTab: selected || activeFocus
                Keys.onRightPressed: {
                    root.selectKind("caldav");
                    if (davKind.selected) davKind.forceActiveFocus(Qt.TabFocusReason);
                }
                onClicked: root.selectKind("link")
            }
            PillButton {
                id: davKind
                objectName: "calsub-kind-caldav"
                text: "CalDAV"
                selected: root.addKind === "caldav"
                activeFocusOnTab: selected || activeFocus
                Keys.onLeftPressed: {
                    root.selectKind("link");
                    if (linkKind.selected) linkKind.forceActiveFocus(Qt.TabFocusReason);
                }
                onClicked: root.selectKind("caldav")
            }
        }
        GridLayout {
            Layout.fillWidth: true
            columns: root.compact ? 1 : 3
            columnSpacing: Theme.spLg
            rowSpacing: Theme.spXs

            Text {
                Layout.row: 0; Layout.column: 0
                text: I18n.t("calsub.name"); color: Theme.textMuted; font.pixelSize: Theme.fsSm
            }
            Text {
                Layout.row: root.compact ? 2 : 0; Layout.column: root.compact ? 0 : 1
                text: root.addKind === "caldav" ? I18n.t("calsub.dav.address") : I18n.t("calsub.link")
                color: Theme.textMuted; font.pixelSize: Theme.fsSm
            }
            Text {
                Layout.row: root.compact ? 4 : 0; Layout.column: root.compact ? 0 : 2
                text: I18n.t("calsub.every"); color: Theme.textMuted; font.pixelSize: Theme.fsSm
            }

            QQC.TextField {
                id: nameField
                QQC.ContextMenu.menu: TextEditMenu { editor: nameField }
                objectName: "calsub-name"
                Layout.row: 1
                Layout.column: 0
                Layout.minimumWidth: 0
                Layout.fillWidth: root.compact
                Layout.preferredWidth: Theme.px(155)
                onTextEdited: root.addError = ""
                placeholderText: I18n.t(root.addKind === "caldav" ? "calsub.dav.name" : "calsub.defaultName")
                Accessible.name: I18n.t("calsub.name")
                onAccepted: linkField.forceActiveFocus()
                placeholderTextColor: Theme.textDim
                color: Theme.text
                font.pixelSize: Theme.fsSm
                selectByMouse: true
                background: FieldFrame {}
            }
            QQC.TextField {
                id: linkField
                Layout.row: root.compact ? 3 : 1
                Layout.column: root.compact ? 0 : 1
                Layout.minimumWidth: Theme.px(90)
                onTextEdited: root.addError = ""
                Layout.preferredWidth: Theme.px(220)
                QQC.ContextMenu.menu: TextEditMenu { editor: linkField }
                objectName: "calsub-link"
                Layout.fillWidth: true
                placeholderText: root.addKind === "caldav" ? "https://cloud.corp.local/remote.php/dav" : I18n.t("calsub.linkPh")
                placeholderTextColor: Theme.textDim
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsSm
                selectByMouse: true
                // A secret: shown as typed, but not left on screen after adding.
                background: FieldFrame { border.color: root.addError.length > 0 ? Theme.danger : (linkField.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.fieldBorder) }
                Accessible.name: I18n.t(root.addKind === "caldav" ? "calsub.dav.address" : "calsub.link")
                onAccepted: {
                    if (root.addKind === "caldav") userField.forceActiveFocus();
                    else root.add();
                }
            }
            Flow {
                Layout.row: root.compact ? 5 : 1
                Layout.column: root.compact ? 0 : 2
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredWidth: Theme.px(285)
                objectName: "calsub-every"
                spacing: Theme.spXs
                Repeater {
                    model: root.intervals
                    delegate: PillButton {
                        required property int modelData
                        required property int index
                        objectName: "calsub-every-" + modelData
                        text: root.minutesLabel(modelData)
                        selected: root.everyIndex === index
                        onClicked: root.everyIndex = index
                    }
                }
            }
        }
        // CalDAV: who signs in. The password goes to the keychain.
        GridLayout {
            Layout.fillWidth: true
            visible: root.addKind === "caldav"
            columns: root.compact ? 1 : 2
            columnSpacing: Theme.spLg
            rowSpacing: Theme.spXs
            QQC.TextField {
                id: userField
                QQC.ContextMenu.menu: TextEditMenu { editor: userField }
                objectName: "calsub-dav-user"
                Layout.preferredWidth: Theme.px(155)
                Layout.minimumWidth: 0
                Layout.fillWidth: root.compact
                onTextEdited: root.addError = ""
                placeholderText: I18n.t("calsub.dav.user")
                Accessible.name: placeholderText
                onAccepted: passwordField.forceActiveFocus()
                placeholderTextColor: Theme.textDim
                color: Theme.text
                font.pixelSize: Theme.fsSm
                selectByMouse: true
                background: FieldFrame {}
            }
            DesktopField {
                id: passwordField
                objectName: "calsub-dav-password"
                Layout.minimumWidth: 0
                Layout.fillWidth: true
                onTextEdited: root.addError = ""
                placeholderText: I18n.t("calsub.dav.password")
                Accessible.name: placeholderText
                placeholderTextColor: Theme.textDim
                color: Theme.text
                font.pixelSize: Theme.fsSm
                echoMode: TextInput.Password
                selectByMouse: true
                background: FieldFrame {}
                onAccepted: root.add()
            }
        }
        GridLayout {
            Layout.fillWidth: true
            columns: root.compact ? 1 : 2
            columnSpacing: Theme.spMd
            rowSpacing: Theme.spXs
            Text {
                objectName: "calsub-error"
                Layout.fillWidth: true
                visible: root.addError.length > 0
                textFormat: Text.PlainText
                text: root.addError
                color: Theme.danger
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
                Accessible.role: Accessible.AlertMessage
            }
            Item { Layout.fillWidth: true; visible: root.addError.length === 0 }
            PillButton {
                objectName: "calsub-add"
                text: I18n.t("calsub.add")
                primary: true
                enabled: linkField.text.trim().length > 0 && (root.addKind !== "caldav" || (userField.text.trim().length > 0 && passwordField.text.length > 0))
                onClicked: root.add()
            }
        }
    }
}
