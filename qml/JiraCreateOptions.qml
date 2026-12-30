pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import "PopupStack.js" as PopupStack
import TodoCpp
import "TaskDates.js" as TaskDates

// One local preset per Jira account, project and issue type. Nothing leaves
// this dialog until Save, and saving never submits a ticket.
SmallDialog {
    id: root
    objectName: "jira-form-options"
    preferredWidth: Theme.px(730)
    title: I18n.t("ticketForm.customize")
    property var fieldRows: []
    property var values: ({})
    property var original: ({})
    property var entries: ({})
    property var directory: ({})
    property string error: ""
    property bool saving: false
    property string scopeLabel: ""
    signal saveRequested(var result)
    eyebrow: root.scopeLabel
    fact: I18n.t("ticketForm.customizeHint")
    factColor: Theme.textMuted
    readonly property bool dirty: JSON.stringify(root.original) !== JSON.stringify(root.entries)
    readonly property string query: search.text.trim().toLowerCase()
    property bool adjustedOnly: false
    function matches(field) {
        return (!root.adjustedOnly || !!root.entries[field.key])
            && (!root.query || [field.label, field.key].join(" ").toLowerCase().includes(root.query));
    }

    // Settings take effect only on Save. Back and click-away must not
    // silently discard a long set of defaults, or interrupt a save.
    readonly property bool topLayer: root.opened && PopupStack.isTopmost(root, QQC.Overlay.overlay)
    closePolicy: QQC.Popup.NoAutoClose
    QQC.Overlay.onPressed: if (root.topLayer
        && PopupStack.pressedOutside(root, AppController.lastPressGlobalPos())) root.dismissTop()
    function dismissTop() {
        if (root.saving || discard.visible) return;
        if (search.text) { search.text = ""; search.focusField(); return; }
        if (root.dirty) discard.open();
        else root.close();
    }
    Shortcut {
        sequence: "Esc"
        autoRepeat: false
        enabled: root.opened && !discard.visible && root.topLayer
        onActivated: root.dismissTop()
    }
    Shortcut {
        sequences: [StandardKey.Find]
        autoRepeat: false
        enabled: root.opened && !discard.visible && search.visible && root.topLayer
        onActivated: search.focusField()
    }
    SmallDialog {
        id: discard
        objectName: "jira-options-discard"
        title: I18n.t("ticketForm.discardTitle")
        fact: I18n.t("ticketForm.discardFact")
        onOpened: keep.forceActiveFocus(Qt.TabFocusReason)
        onAccepted: discard.close()
        buttons: [
            PillButton {
                id: keep
                text: I18n.t("ticketForm.keepEditing")
                onClicked: discard.close()
            },
            PillButton {
                objectName: "jira-options-confirm-discard"
                text: I18n.t("ticketForm.discard")
                danger: true
                onClicked: if (discard.opened) { discard.close(); root.close(); }
            }
        ]
    }

    function start(schema, values, names, previous, label) {
        if (root.visible) return;
        root.fieldRows = schema;
        root.values = values;
        root.directory = names;
        root.original = previous || {};
        root.entries = Object.assign({}, root.original);
        root.scopeLabel = label;
        root.error = "";
        root.saving = false;
        root.adjustedOnly = false;
        search.text = "";
        root.open();
    }
    function change(f, hide, remember) {
        const next = Object.assign({}, root.entries);
        const v = String(remember || "");
        const entry = { kind: f.kind, schemaType: f.schemaType || "", label: f.label };
        if (hide && !f.required && !f.mandatory) entry.hidden = true;
        if (v.trim() && f.kind) {
            entry.value = v;
            if (f.kind === "user" || f.kind === "users") {
                const names = {};
                for (const id of v.split(",")) {
                    const key = "." + id.trim();
                    const value = root.directory[key] || ((next[f.key] || {}).people || {})[key];
                    if (value) names[key] = value;
                }
                entry.people = names;
            }
        }
        if (entry.hidden || entry.value) next[f.key] = entry;
        else delete next[f.key];
        root.entries = next;
    }
    function describe(f, v) {
        if (!v) return "";
        if (f.kind === "choice" || f.kind === "many") {
            return v.split(",").map(key => (f.options || []).find(o => o.id === key)?.label || key).join(", ");
        }
        if (f.kind === "user" || f.kind === "users") {
            return v.split(",").map(id => root.directory["." + id] || ((root.entries[f.key] || {}).people || {})["." + id] || id).join(", ");
        }
        if (f.kind === "date" || f.kind === "datetime") return TaskDates.fieldDate(f.kind, v);
        return v.replace(/\s+/g, " ").trim();
    }
    onClosed: {
        if (discard.visible) discard.close();
        root.saving = false;
        root.values = ({});
        root.entries = ({});
        root.directory = ({});
        root.original = ({});
        root.fieldRows = [];
    }
    GridLayout {
        Layout.fillWidth: true
        visible: root.fieldRows.length > 6
        columns: root.availableWidth < Theme.px(440) ? 1 : 2
        columnSpacing: Theme.spMd
        rowSpacing: Theme.spSm
        DialogField {
            id: search
            Layout.minimumWidth: 0
            fieldName: "jira-options-search"
            placeholderText: I18n.t("ticketForm.findField")
        }
        AppSwitch {
            objectName: "jira-options-adjusted"
            checked: root.adjustedOnly
            text: I18n.t("ticketForm.onlyAdjusted")
            onToggled: root.adjustedOnly = checked
        }
    }
    Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: I18n.t("ticketForm.noResults")
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        visible: (root.adjustedOnly || !!root.query) && !root.fieldRows.some(f => root.matches(f))
    }
    Repeater {
        model: root.fieldRows
        delegate: Loader {
            id: slot
            required property int index
            required property var modelData
            visible: root.matches(slot.modelData)
            enabled: !root.saving
            asynchronous: root.fieldRows.length > 24 && slot.index >= 10
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredHeight: status === Loader.Loading ? Theme.chipH + Theme.spSm : -1
            sourceComponent: SettingRow { field: slot.modelData }
        }
    }
    component SettingRow: GridLayout {
        id: row
        required property var field
        readonly property string current: String(root.values[field.key] || "")
        readonly property var entry: root.entries[field.key] || ({})
        readonly property string saved: String(row.entry.value || "")
        readonly property bool mandatory: !!field.required || !!field.mandatory
        readonly property bool narrow: root.availableWidth < Theme.px(600)
        Layout.fillWidth: true
        columns: row.narrow ? 1 : 2
        columnSpacing: Theme.spMd
        rowSpacing: Theme.spXs
        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: Theme.sp2xs
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                color: Theme.text
                wrapMode: Text.Wrap
                text: row.field.label + (row.mandatory ? " *" : "")
                font.weight: Theme.fwTitle
            }
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                visible: !!text
                color: row.saved ? Theme.link : Theme.textMuted
                HoverHandler { id: valueHover }
                QQC.ToolTip.visible: valueHover.hovered && truncated
                QQC.ToolTip.text: text
                text: row.saved ? I18n.t("ticketForm.remembered").arg(root.describe(row.field, row.saved))
                                : root.describe(row.field, row.current)
            }
        }
        GridLayout {
            columns: root.availableWidth < Theme.px(406) ? 2 : 3
            columnSpacing: Theme.spSm
            rowSpacing: Theme.spXs
            PillButton {
                objectName: "jira-remember-" + row.field.key
                small: true
                visible: !!row.current.trim() && !!row.field.kind && row.current !== row.saved
                text: I18n.t(row.saved ? "ticketForm.overwriteDefault" : "ticketForm.remember")
                actionHint: root.describe(row.field, row.current)
                Accessible.name: text + " · " + row.field.label
                onClicked: root.change(row.field, !!row.entry.hidden, row.current)
            }
            PillButton {
                objectName: "jira-forget-" + row.field.key
                small: true
                visible: !!row.saved
                text: I18n.t("ticketForm.forget")
                Accessible.name: text + " · " + row.field.label
                onClicked: root.change(row.field, !!row.entry.hidden, "")
            }
            AppSwitch {
                objectName: "jira-show-" + row.field.key
                enabled: !row.mandatory
                checked: row.mandatory || !row.entry.hidden
                text: I18n.t("ticketForm.showField")
                Accessible.name: text + " · " + row.field.label
                onToggled: root.change(row.field, !checked, row.saved)
            }
        }
    }
    Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        color: Theme.warning
        text: root.error
        visible: !!text
        wrapMode: Text.Wrap
    }

    buttons: [
        PillButton {
            objectName: "jira-options-reset"
            visible: Object.keys(root.entries).length > 0
            text: I18n.t("ticketForm.reset")
            small: true
            enabled: !root.saving
            onClicked: { root.entries = ({}); root.adjustedOnly = false; }
        },
        PillButton {
            text: I18n.t("common.cancel")
            enabled: !root.saving
            onClicked: root.dirty ? discard.open() : root.close()
        },
        PillButton {
            objectName: "jira-options-save"
            text: I18n.t("ticketForm.saveOptions")
            enabled: root.dirty && !root.saving
            primary: true
            onClicked: {
                root.saving = true;
                root.saveRequested(root.entries);
            }
        }
    ]
}
