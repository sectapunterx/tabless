pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "ArmGuard.js" as ArmGuard

// Shared calendars. Each external change is authorized separately in the meeting.
Rectangle {
    id: root
    objectName: "calendar-subscriptions"

    Layout.fillWidth: true
    implicitHeight: col.implicitHeight + Theme.sp2xl * 2
    radius: Theme.radiusLg
    color: Theme.panel
    border.color: Theme.border
    border.width: 1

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
    // Which of `intervals` a new calendar refreshes at; 15 minutes to start.
    property int everyIndex: 1

    // What the form adds: a link (.ics) or a CalDAV server.
    property string addKind: "link"
    onAddKindChanged: {
        addError = "";
        clearCredentials();
    }
    function clearCredentials() {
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
        width: Theme.popupWidth(440, QQC.Overlay.overlay)
        padding: Theme.inset
        modal: true
        focus: true
        QQC.Overlay.modal: ModalScrim {}
        closePolicy: QQC.Popup.CloseOnEscape
        background: ModalSurface {}
        property var source: ({})
        property bool refused: false
        function showFor(source) {
            credentials.source = Object.assign({}, source);
            credentials.refused = false;
            replacement.clear();
            credentials.open();
            replacement.forceActiveFocus();
        }
        function retry() {
            if (!replacement.text.length) return;
            const source = credentials.source;
            if (AppController.retryCalDavPassword(source.id, source.url, source.user, replacement.text))
                credentials.close();
            else credentials.refused = true;
        }
        onClosed: {
            replacement.clear();
            credentials.source = ({});
        }
        contentItem: ColumnLayout {
            spacing: Theme.spMd
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.text
                font.pixelSize: Theme.fsMd
                text: I18n.t("calsub.dav.retry") + " · " + (credentials.source.name || "")
            }
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
                text: (credentials.source.user || "") + " · "
                    + String(credentials.source.url || "").split(/[?#]/)[0] + "\n"
                    + I18n.t("calsub.dav.retryHint")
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
                    onClicked: credentials.close()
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
            root.addError = r.error || "";
        }
        return !!r.ok;
    }

    function addDesktop() {
        const r = AppController.addOutlookDesktopCalendar(root.intervals[root.everyIndex]);
        root.addError = r.ok ? "" : (r.error || "");
        return !!r.ok;
    }

    function statusOf(s) {
        if (s.busy) return I18n.t("calsub.status.busy");
        if (s.error && s.error.length > 0) return I18n.t("calsub.status.error").arg(s.error)
                    + (s.lastSync ? " · " + I18n.fmtDateTime(new Date(s.lastSync), "dayMonthYear") : "");
        if (!s.lastSync) return I18n.t("calsub.status.never");
        const when = new Date(s.lastSync);
        const line = I18n.t("calsub.status.ok").arg(s.events)
                   .arg(I18n.fmtDateTime(when, "dayMonthYear"));
        return s.live ? I18n.t("calsub.status.live").arg(line) : line;
    }

    ColumnLayout {
        id: col
        anchors.fill: parent
        anchors.margins: Theme.sp2xl
        spacing: Theme.spLg

        Text {
            textFormat: Text.PlainText
            text: I18n.t("calsub.title")
            color: Theme.text
            font.pixelSize: Theme.fsLg
            font.weight: Theme.fwTitle
        }
        Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("calsub.hint")
            color: Theme.textMuted
            font.pixelSize: Theme.fsSm
            wrapMode: Text.WordWrap
        }

        // Exchange that will not publish a link: read the Outlook on this
        // computer instead.
        RowLayout {
            objectName: "calsub-desktop"
            visible: root.canAddDesktop
            Layout.fillWidth: true
            spacing: Theme.spMd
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
                primary: true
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
                color: Theme.panel2
                border.color: Theme.border
                RowLayout {
                    id: subLine
                    anchors.fill: parent
                    anchors.leftMargin: Theme.spLg; anchors.rightMargin: Theme.spMd
                    spacing: Theme.spMd
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        Text {
                            textFormat: Text.PlainText
                            text: subRow.modelData.name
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
                            color: subRow.modelData.error && subRow.modelData.error.length > 0 ? Theme.danger : Theme.textDim
                            font.pixelSize: Theme.fsXs
                            elide: Text.ElideRight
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
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("calsub.every")
                                color: Theme.textDim
                                font.pixelSize: Theme.fsXs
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
                            Text {
                                objectName: "calsub-live-hint-" + subRow.modelData.id
                                visible: subRow.modelData.live === true
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: I18n.t("calsub.liveHint")
                                color: Theme.textDim
                                font.pixelSize: Theme.fsXs
                                elide: Text.ElideRight
                            }
                        }
                    }
                    PillButton {
                        objectName: "calsub-refresh-" + subRow.modelData.id
                        text: I18n.t("calsub.refresh")
                        enabled: !subRow.modelData.busy
                        onClicked: AppController.refreshCalendarSubscription(subRow.modelData.id)
                    }
                    PillButton {
                        id: removeBtn
                        objectName: "calsub-remove-" + subRow.modelData.id
                        enabled: !subRow.modelData.writing
                        property bool armed: false
                        property real armedAt: 0
                        danger: true
                        text: armed ? I18n.t("calsub.removeConfirm") : I18n.t("calsub.remove")
                        onClicked: {
                            if (!armed) { armed = true; armedAt = Date.now(); disarm.restart(); return; }
                            if (ArmGuard.tooSoon(armedAt)) return;  // a double-click (IDIOT-SHELL-5)
                            AppController.removeCalendarSubscription(subRow.modelData.id);
                        }
                        Timer { id: disarm; interval: 3000; onTriggered: removeBtn.armed = false }
                    }
                }
            }
        }

        // A new one: a link, or a CalDAV server with a user and password.
        Row {
            objectName: "calsub-kind"
            spacing: Theme.spXs
            PillButton {
                objectName: "calsub-kind-link"
                text: I18n.t("calsub.kind.link")
                selected: root.addKind === "link"
                onClicked: root.addKind = "link"
            }
            PillButton {
                objectName: "calsub-kind-caldav"
                text: "CalDAV"
                selected: root.addKind === "caldav"
                onClicked: root.addKind = "caldav"
            }
        }
        GridLayout {
            Layout.fillWidth: true
            columns: 3
            columnSpacing: Theme.spLg
            rowSpacing: Theme.spXs

            Text { text: I18n.t("calsub.name"); color: Theme.textMuted; font.pixelSize: Theme.fsXs }
            Text { text: root.addKind === "caldav" ? I18n.t("calsub.dav.address") : I18n.t("calsub.link"); color: Theme.textMuted; font.pixelSize: Theme.fsXs }
            Text { text: I18n.t("calsub.every"); color: Theme.textMuted; font.pixelSize: Theme.fsXs }

            QQC.TextField {
                id: nameField
                QQC.ContextMenu.menu: TextEditMenu { editor: nameField }
                objectName: "calsub-name"
                Layout.preferredWidth: Theme.px(155)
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
                Layout.minimumWidth: Theme.px(130)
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
            Row {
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
        RowLayout {
            Layout.fillWidth: true
            visible: root.addKind === "caldav"
            spacing: Theme.spLg
            QQC.TextField {
                id: userField
                QQC.ContextMenu.menu: TextEditMenu { editor: userField }
                objectName: "calsub-dav-user"
                Layout.preferredWidth: Theme.px(155)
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
                Layout.fillWidth: true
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
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spMd
            Text {
                objectName: "calsub-error"
                Layout.fillWidth: true
                visible: root.addError.length > 0
                textFormat: Text.PlainText
                text: root.addError
                color: Theme.danger
                font.pixelSize: Theme.fsXs
                wrapMode: Text.WordWrap
            }
            Item { Layout.fillWidth: true; visible: root.addError.length === 0 }
            PillButton {
                objectName: "calsub-add"
                text: I18n.t("calsub.add")
                primary: true
                enabled: linkField.text.trim().length > 0
                onClicked: root.add()
            }
        }
    }
}
