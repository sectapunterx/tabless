pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp

// An edit of a ticket's content that met a change made in the tracker
// meanwhile. Sending mine opens TaskDocument's write confirmation. Taking
// theirs can remove a local draft, so it has its own check. A checklist
// has no overwrite: the card already shows the tracker's list.
Rectangle {
    id: root
    objectName: "tracker-edit-conflict"

    // What was edited, in words ("Описание", "Заголовок", "Чек-лист").
    property string fieldLabel: ""
    property string taskId: ""
    property string field: ""
    property string trackerName: ""
    property string mine: ""
    property string theirs: ""
    property bool canOverwrite: true
    readonly property bool narrow: root.width < Theme.px(480)

    signal keepMine()
    signal takeTheirs()
    signal dismissed()

    function focusFirst() {
        if (viewBtn.visible) viewBtn.forceActiveFocus(Qt.TabFocusReason);
        else if (root.canOverwrite) keepBtn.forceActiveFocus(Qt.TabFocusReason);
        else okBtn.forceActiveFocus(Qt.TabFocusReason);
    }

    function stamp() {
        const preview = root.taskId && root.field ? AppController.trackerEditPreview(root.taskId, root.field) : {};
        return JSON.stringify([AppController.activeProfileId, root.taskId, root.field, String(preview.key || ""),
                               root.trackerName, root.fieldLabel, root.mine, root.theirs, root.canOverwrite]);
    }
    function show(drop) {
        if (!root.visible || compareDialog.visible || (drop && !root.canOverwrite)) return;
        compareDialog.discard = drop;
        compareDialog.reviewed = root.stamp();
        compareDialog.open();
    }
    onVisibleChanged: if (!visible) compareDialog.close()
    onTaskIdChanged: if (compareDialog.visible) compareDialog.close()
    onFieldChanged: if (compareDialog.visible) compareDialog.close()
    onMineChanged: if (compareDialog.visible) compareDialog.close()
    onTheirsChanged: if (compareDialog.visible) compareDialog.close()
    Keys.onShortcutOverride: event => { if (event.key === Qt.Key_Escape) event.accepted = true; }
    Keys.onEscapePressed: event => { if (!event.isAutoRepeat) root.dismissed(); }

    SmallDialog {
        id: compareDialog
        objectName: "tracker-edit-compare"
        property string reviewed: ""
        property bool discard: false
        preferredWidth: Theme.px(950)
        eyebrow: root.fieldLabel
        title: I18n.t(discard ? "taskdoc.edit.discardMine" : "taskdoc.edit.both").arg(root.trackerName)
        GridLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.topMargin: Theme.spMd
            columns: compareDialog.width < Theme.px(680) ? 1 : 2
            columnSpacing: Theme.spXl
            rowSpacing: Theme.spLg
            Version {
                objectName: "tracker-edit-full-mine"
                full: true
                title: local.title
                body: compareDialog.visible ? local.body : ""
            }
            Version {
                objectName: "tracker-edit-full-theirs"
                full: true
                title: remote.title
                body: compareDialog.visible ? remote.body : ""
            }
        }
        onOpened: back.forceActiveFocus(Qt.TabFocusReason)
        onAccepted: compareDialog.close()
        onClosed: reviewed = ""
        Connections {
            target: AppController
            enabled: compareDialog.visible
            function onActiveProfileChanged() { compareDialog.close(); }
            function onMrRevisionChanged() { if (compareDialog.reviewed !== root.stamp()) compareDialog.close(); }
        }
        buttons: [
            PillButton {
                id: back
                text: I18n.t(compareDialog.discard ? "common.cancel" : "review.close")
                onClicked: compareDialog.close()
            },
            PillButton {
                objectName: "tracker-edit-confirm-take"
                visible: compareDialog.discard && root.canOverwrite
                text: I18n.t("taskdoc.edit.acceptTheirs").arg(root.trackerName)
                danger: true
                onClicked: {
                    if (!visible || !compareDialog.opened) return;
                    const matches = compareDialog.reviewed === root.stamp();
                    compareDialog.close();
                    if (matches) root.takeTheirs();
                }
            }
        ]
    }

    implicitHeight: col.implicitHeight + 2 * Theme.spMd
    radius: Theme.radiusMd
    color: Theme.panel2
    border.width: 1
    border.color: Theme.withAlpha(Theme.warning, 0.5)
    Accessible.role: Accessible.Grouping
    Accessible.name: head.text

    ColumnLayout {
        id: col
        anchors.fill: parent
        anchors.margins: Theme.spMd
        spacing: Theme.spSm
        Text {
            id: head
            objectName: "tracker-edit-conflict-head"
            Layout.fillWidth: true
            text: I18n.t("taskdoc.edit.conflict").arg(root.fieldLabel).arg(root.trackerName)
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.warning
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.weight: Theme.fwTitle
        }
        GridLayout {
            Layout.fillWidth: true
            columns: root.narrow ? 1 : 2
            columnSpacing: Theme.spMd
            rowSpacing: Theme.spMd
            Version {
                id: local
                objectName: "tracker-edit-conflict-mine"
                title: I18n.t("taskdoc.edit.mine")
                body: root.mine
            }
            Version {
                id: remote
                objectName: "tracker-edit-conflict-theirs"
                title: I18n.t("taskdoc.edit.theirs").arg(root.trackerName)
                body: root.theirs
            }
        }
        Text {
            Layout.fillWidth: true
            visible: !root.canOverwrite
            textFormat: Text.PlainText
            text: I18n.t("taskdoc.edit.checklistAgain")
            wrapMode: Text.Wrap
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        Flow {
            Layout.fillWidth: true
            spacing: Theme.spSm
            PillButton {
                id: viewBtn
                objectName: "tracker-edit-full"
                visible: local.clipped || remote.clipped
                small: true
                text: I18n.t("taskdoc.edit.full")
                onClicked: root.show(false)
            }
            PillButton {
                id: keepBtn
                objectName: "tracker-edit-conflict-keep"
                visible: root.canOverwrite
                small: true
                text: I18n.t("taskdoc.edit.keepMine")
                onClicked: root.keepMine()
            }
            PillButton {
                objectName: "tracker-edit-conflict-take"
                visible: root.canOverwrite
                small: true
                text: I18n.t("taskdoc.edit.takeTheirs").arg(root.trackerName)
                onClicked: root.show(true)
            }
            PillButton {
                id: okBtn
                objectName: "tracker-edit-conflict-ok"
                visible: !root.canOverwrite
                small: true
                text: I18n.t("taskdoc.edit.understood")
                onClicked: root.dismissed()
            }
        }
    }

    component Version: ColumnLayout {
        id: v
        property string title: ""
        property string body: ""
        property bool full: false
        readonly property bool clipped: !v.full && preview.truncated
        Layout.minimumWidth: 0
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.alignment: Qt.AlignTop
        spacing: Theme.spXs
        Text {
            Layout.fillWidth: true
            text: v.title
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.weight: Theme.fwTitle
        }
        Text {
            id: preview
            visible: !v.full
            objectName: v.objectName + "-text"
            Layout.fillWidth: true
            text: v.full ? "" : v.body.length > 0 ? v.body : "—"
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: root.narrow ? 5 : 9
            elide: Text.ElideRight
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
        }
        SelectableText {
            visible: v.full
            objectName: v.objectName + "-value"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Accessible.name: v.title
            text: v.full ? v.body || "—" : ""
            textFormat: TextEdit.PlainText
            wrapMode: TextEdit.Wrap
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
        }
    }
}
