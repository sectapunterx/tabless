pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC
import TodoCpp
import "TaskDates.js" as TaskDates

// This is an on-demand snapshot. The set of visible fields may change per
// issue, account or project, even for two issues of the same type.
ColumnLayout {
    id: root
    objectName: "jira-issue-fields"

    required property var fields
    readonly property string query: search.text.trim().toLowerCase()
    function rank(field) {
        const pos = ["reporter", "assignee", "duedate"].indexOf(field.key);
        return pos >= 0 ? pos : field.kind === "date" ? 3 : 4;
    }
    readonly property var ordered: Array.from(root.fields).sort((a, b) => Number(!a.value) - Number(!b.value) ||
        root.rank(a) - root.rank(b) || a.label.localeCompare(b.label))
    readonly property var results: root.ordered.filter(f => root.matches(f))
    function matches(field) {
        if (filled.checked && !field.value) return false;
        if (!root.query) return true;
        const values = [field.label, field.key, field.value, root.formatted(field)];
        return values.some(v => String(v || "").toLowerCase().includes(root.query));
    }
    spacing: Theme.spMd

    function formatted(field) {
        const value = String(field.value || "");
        if (!value) return "—";
        return TaskDates.fieldDate(field.key === "duedate" ? "date" : field.kind, value);
    }
    function reset() {
        search.text = "";
        filled.checked = false;
        rows.positionViewAtBeginning();
    }

    function findInPage() { search.focusField(); }
    function clearFind() {
        if (!search.text) return false;
        search.text = "";
        search.focusField();
        return true;
    }
    GridLayout {
        Layout.fillWidth: true
        columns: root.width < Theme.px(425) ? 1 : 2
        columnSpacing: Theme.spMd
        rowSpacing: Theme.spSm
        DialogField {
            id: search
            fieldName: "jira-issue-field-query"
            Layout.minimumWidth: 0
            placeholderText: I18n.t("ticketForm.findFieldValue")
            onAccepted: if (rows.count) { rows.currentIndex = 0; rows.forceActiveFocus(Qt.TabFocusReason); }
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
        pixelAligned: true
        keyNavigationEnabled: true
        highlightMoveDuration: 0
        onCountChanged: { currentIndex = count ? 0 : -1; positionViewAtBeginning(); }
        highlight: Rectangle { radius: Theme.radiusMd; color: rows.activeFocus ? Theme.rowHighlight : "transparent" }
        spacing: Theme.spLg
        QQC.ScrollBar.vertical: ThinScrollBar { cue: true }
        delegate: GridLayout {
            id: row
            required property var modelData
            width: Math.max(0, rows.width - Theme.spLg)
            columns: width < Theme.px(396) ? 1 : 2
            rowSpacing: Theme.spXs
            columnSpacing: Theme.spMd
            readonly property string value: root.formatted(row.modelData)
            readonly property bool longValue: row.value.length > 360 || row.value.split("\n", 8).length > 6
            property bool expanded: false
            Text {
                Layout.fillWidth: row.columns === 1
                Layout.minimumWidth: 0
                Layout.preferredWidth: row.columns === 1 ? -1 : row.width * 0.34
                Layout.topMargin: Theme.spXs
                Layout.alignment: Qt.AlignTop
                text: row.modelData.label
                textFormat: Text.PlainText
                font.weight: Theme.fwTitle
                HoverHandler { id: fieldHover }
                QQC.ToolTip.visible: fieldHover.hovered && !!row.modelData.key
                QQC.ToolTip.text: String(row.modelData.key || "")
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
                    font.pixelSize: Theme.fsMd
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
