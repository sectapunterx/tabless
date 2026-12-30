pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC
import TodoCpp

// This is an on-demand snapshot. The set of visible fields may change per
// issue, account or project, even for two issues of the same type.
ColumnLayout {
    id: root
    objectName: "jira-issue-fields"

    required property var fields
    readonly property string query: search.text.trim().toLowerCase()
    readonly property var ordered: {
        const first = ["reporter", "assignee", "duedate"];
        function rank(f) {
            const pos = first.indexOf(f.key);
            return pos >= 0 ? pos : f.kind === "date" ? 3 : 4;
        }
        return Array.from(root.fields).sort((a, b) => Number(!a.value) - Number(!b.value) ||
            rank(a) - rank(b) || a.label.localeCompare(b.label));
    }
    readonly property var results: root.ordered.filter(f =>
        (!filled.checked || f.value) && (!root.query ||
        [f.label, f.key, f.value].some(v => String(v || "").toLowerCase().includes(root.query))))
    spacing: Theme.spMd

    function formatted(field) {
        const value = String(field.value || "");
        if (!value) return "—";
        if (field.kind === "date" || field.key === "duedate") {
            const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
            if (m) return I18n.fmtDate(new Date(+m[1], +m[2] - 1, +m[3]), "dayMonthYear");
        }
        if (field.kind === "datetime") {
            const when = new Date(value);
            if (!isNaN(when.getTime())) return I18n.fmtDateTime(when, "dayMonthYear");
        }
        return value;
    }
    function reset() {
        search.text = "";
        filled.checked = false;
        rows.positionViewAtBeginning();
    }

    RowLayout {
        Layout.fillWidth: true
        DialogField {
            id: search
            fieldName: "jira-issue-field-query"
            Layout.minimumWidth: 0
            placeholderText: I18n.t("ticketForm.findField")
        }
        AppSwitch {
            id: filled
            objectName: "jira-only-filled"
            text: I18n.t("ticketForm.onlyFilled")
        }
    }

    Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        color: Theme.textMuted
        wrapMode: Text.Wrap
        visible: root.results.length === 0
        text: I18n.t("ticketForm.noResults")
    }
    ListView {
        id: rows
        objectName: "jira-issue-values"
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(Theme.px(350), (QQC.Overlay.overlay ? QQC.Overlay.overlay.height : Theme.px(720)) * 0.41,
                                         Math.max(Theme.chipH, contentHeight))
        clip: true
        visible: root.results.length > 0
        boundsBehavior: Flickable.StopAtBounds
        model: root.visible ? root.results : []
        spacing: Theme.spLg
        QQC.ScrollBar.vertical: ThinScrollBar { cue: true }
        delegate: GridLayout {
            id: row
            required property var modelData
            width: rows.width - Theme.spLg
            columns: width < Theme.px(396) ? 1 : 2
            rowSpacing: Theme.spXs
            columnSpacing: Theme.spMd
            readonly property string value: root.formatted(row.modelData)
            readonly property bool longValue: row.value.length > 360 || row.value.split("\n", 8).length > 6
            property bool expanded: false
            Text {
                Layout.fillWidth: row.columns === 1
                Layout.preferredWidth: row.columns === 1 ? -1 : row.width * 0.34
                Layout.alignment: Qt.AlignTop
                text: row.modelData.label
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Theme.spXs
                SelectableText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    color: row.modelData.value ? Theme.text : Theme.textDim
                    textFormat: TextEdit.PlainText
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    wrapMode: TextEdit.Wrap
                    text: row.longValue && !row.expanded ? row.value.slice(0, 360).split("\n", 6).join("\n") + "…" : row.value
                    Accessible.name: row.modelData.label + " · " + text
                }
                PillButton {
                    visible: row.longValue
                    text: I18n.t(row.expanded ? "editor.desc.collapse" : "review.showMessage")
                    small: true
                    onClicked: row.expanded = !row.expanded
                }
            }
        }
    }
}
