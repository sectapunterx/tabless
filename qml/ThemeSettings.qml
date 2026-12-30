// Settings → Appearance → Theme: pick a theme for each slot, make your own,
// and edit every colour token of it.
//
// Two slots, dark and light; AppController.theme says which is
// showing, settings.appearance.darkPreset / lightPreset say what sits in
// each. Built-in themes are read-only: editing a token of one makes a copy
// and edits that, so a built-in can always be gone back to.
//
// Writes go through setKey(key, value) into settings.appearance; SettingsView
// persists them and Theme repaints from the blob, so every edit is live.
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import TodoCpp
import "ThemePresets.js" as Presets
import "ArmGuard.js" as ArmGuard

ColumnLayout {
    id: ts
    objectName: "theme-settings"

    property var appearance: ({})
    signal setKey(string key, var value)

    spacing: Theme.spXl
    Layout.minimumWidth: 0
    Layout.fillWidth: true

    readonly property var customs: Presets.list(appearance.customThemes)
    readonly property string slot: Theme.slot
    readonly property string slotKey: slot === "light" ? "lightPreset" : "darkPreset"
    readonly property string currentId: Theme.activePresetId
    readonly property var current: Theme.active
    readonly property bool currentIsBuiltin: !!Presets.builtin(currentId)
    // Themes of the slot's base first, the rest after: any theme may sit in
    // either slot, but the matching ones are what you are looking for.
    readonly property var themes: {
        const list = Presets.all(customs);
        const mine = list.filter((t) => (t.base === "light" ? "light" : "dark") === slot);
        const other = list.filter((t) => (t.base === "light" ? "light" : "dark") !== slot);
        return mine.concat(other);
    }

    readonly property string filter: tokenFilterField.text.trim().toLowerCase().replace(/ё/g, "е")
    readonly property var matchingTokens: {
        if (!filter.length) return Presets.TOKENS;
        const terms = filter.split(/\s+/);
        return Presets.TOKENS.filter(t => {
            const key = "theme.token." + t.key;
            const haystack = (t.key + " " + I18n.tLang("ru", key) + " " + I18n.tLang("en", key)).toLowerCase().replace(/ё/g, "е");
            return terms.every(s => haystack.indexOf(s) >= 0);
        });
    }
    property string importError: ""
    property bool copied: false
    // Whether the colour editor is unfolded. Not saved: it opens folded.
    property bool colorsOpen: false
    onCurrentIdChanged: {
        if (delBtn) delBtn.armed = false;
        if (picker && picker.opened && picker.sourceId !== currentId) picker.close();
        copied = false;
    }

    function pick(id) {
        if (nameField.activeFocus) nameField.finish();
        setKey(slotKey, id);
    }

    function cancelSettingsEdit() {
        if (!colorsOpen) return false;
        if (tokenFilterField.text.length) {
            tokenFilterField.clear();
            tokenFilterField.forceActiveFocus(Qt.TabFocusReason);
        } else {
            colorsOpen = false;
            colorsMA.forceActiveFocus(Qt.TabFocusReason);
        }
        return true;
    }

    function _saveCustoms(list) { setKey("customThemes", list); }

    function _custom(id) {
        for (let i = 0; i < customs.length; i++)
            if (customs[i].id === id) return customs[i];
        return null;
    }

    // Adds `theme` as a new custom theme and puts it in the current slot. A
    // name already in the picker gets " (2)", " (3)"… (APP-127).
    function _add(name, base, colors, from) {
        const id = Presets.newId(customs);
        const t = { id: id, name: Presets.uniqueName(name, customs), base: base, from: from || "", colors: colors };
        _saveCustoms(customs.concat([t]));
        pick(id);
        return id;
    }

    // A built-in may name itself in the UI language ("Синяя"); custom themes
    // keep the name they were given.
    function nameOf(t) {
        return !t ? "" : (t.nameKey ? I18n.t(t.nameKey) : t.name);
    }

    function duplicate(id) {
        const t = Presets.resolve(id, customs, slot);
        return _add(I18n.t("settings.theme.copyName").arg(ts.nameOf(t)), t.base,
                    Object.assign({}, t.colors), Presets.builtin(id) ? id : (_custom(id) && _custom(id).from) || "");
    }

    function _updateCustom(id, fn) {
        const next = customs.map((t) => {
            if (t.id !== id) return t;
            const copy = Object.assign({}, t);
            copy.colors = Object.assign({}, t.colors);
            fn(copy);
            return copy;
        });
        _saveCustoms(next);
    }

    function setToken(key, hex) {
        if (!Presets.isHex(hex) || !Presets.isToken(key)
            || String(current.colors[key]).toLowerCase() === hex.toLowerCase()) return;
        if (currentIsBuiltin) {
            const t = current;
            const colors = Object.assign({}, t.colors);
            colors[key] = hex;
            _add(I18n.t("settings.theme.copyName").arg(ts.nameOf(t)), t.base, colors, t.id);
            return;
        }
        _updateCustom(currentId, (t) => { t.colors[key] = hex; });
    }

    // The value `key` had in the theme this one was copied from.
    function origin(key) {
        const c = _custom(currentId);
        const from = c && c.from ? c.from : (current.base === "light" ? Presets.DEFAULT_LIGHT : Presets.DEFAULT_DARK);
        return Presets.resolve(from, customs, slot).colors[key];
    }

    function resetToken(key) {
        if (currentIsBuiltin) return;
        const v = origin(key);
        _updateCustom(currentId, (t) => { t.colors[key] = v; });
    }

    function rename(name) {
        const n = String(name || "").trim();
        if (!n.length || currentIsBuiltin || n === current.name) return;
        const unique = Presets.uniqueName(n.slice(0, 60), customs.filter(t => t.id !== currentId));
        _updateCustom(currentId, (t) => { t.name = unique; });
    }

    function setBase(base) {
        if (currentIsBuiltin) return;
        _updateCustom(currentId, (t) => { t.base = base; });
    }

    // Where a slot showing theme `id` lands once `id` is gone: the theme it was
    // copied from, followed back past other deleted copies, as long as that
    // one belongs in the slot; otherwise the slot's default. It used to be the
    // default every time, so deleting a copy of Crimson landed on heap. dark.
    function fallbackFor(id: string, slotName: string, remaining: var): string {
        const seen = {};
        let cur = _custom(id);
        while (cur && cur.from && !seen[cur.from]) {
            seen[cur.from] = true;
            const b = Presets.builtin(cur.from) || Presets.builtin(Presets.RETIRED[cur.from]);
            if (b) return b.id;
            const next = remaining.filter((t) => t.id === cur.from)[0];
            if (next) return next.id;
            cur = _custom(cur.from);
        }
        return slotName === "light" ? Presets.DEFAULT_LIGHT : Presets.DEFAULT_DARK;
    }

    function remove(id) {
        if (Presets.builtin(id)) return;
        const remaining = customs.filter((t) => t.id !== id);
        const darkNext = fallbackFor(id, "dark", remaining);
        const lightNext = fallbackFor(id, "light", remaining);
        _saveCustoms(remaining);
        if (appearance.darkPreset === id) setKey("darkPreset", darkNext);
        if (appearance.lightPreset === id) setKey("lightPreset", lightNext);
    }

    function exportCurrent() {
        AppController.copyToClipboard(Presets.exportJson(currentId, customs, slot));
        copied = true;
        copiedTimer.restart();
    }

    function importText(text) {
        let obj = null;
        try { obj = JSON.parse(text); } catch (e) { obj = null; }
        const v = Presets.validateTheme(obj);
        if (!v) {
            importError = I18n.t("settings.theme.importInvalid");
            return false;
        }
        importError = "";
        // Tokens the file does not name come from the built-in of its base.
        const base = Presets.resolve(v.base === "light" ? Presets.DEFAULT_LIGHT : Presets.DEFAULT_DARK, [], v.base);
        const colors = Object.assign({}, v.colors);
        // Only required tokens inherit defaults. If an optional surface
        // is absent it is derived from the imported theme's other colours.
        for (const token of Presets.TOKENS)
            if (colors[token.key] === undefined) colors[token.key] = base.colors[token.key];
        _add(v.name.length ? v.name : I18n.t("settings.theme.imported"), v.base, colors, "");
        return true;
    }

    Timer { id: copiedTimer; interval: 1600; onTriggered: ts.copied = false }

    // Only the active theme enters the tab order. Arrow keys move by the
    // number of columns that actually fit after a resize or font change.
    Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: I18n.t(ts.slot === "dark" ? "settings.theme.editDark" : "settings.theme.editLight")
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsMd
        wrapMode: Text.WordWrap
    }

    component ThemeTile: Rectangle {
        required property int index
        required property var modelData
        required property Item button
        readonly property bool selected: modelData.id === ts.currentId
    }
    function focusSelected() {
        for (let i = 0; i < cards.count; i++) {
            const c = cards.itemAt(i) as ThemeTile;
            if (c && c.selected) {
                c.button.forceActiveFocus(Qt.TabFocusReason);
                break;
            }
        }
    }

    function pickAt(index) {
        if (index < 0 || index >= themes.length) return;
        pick(themes[index].id);
        Qt.callLater(ts.focusSelected);
    }

    GridLayout {
        id: gallery
        objectName: "theme-gallery"
        Layout.fillWidth: true
        columnSpacing: Theme.spMd
        rowSpacing: Theme.spMd
        columns: Math.max(1, Math.min(width >= Theme.px(800) ? 4 : 3,
            Math.floor((width + columnSpacing) / (Theme.px(144) + columnSpacing))))
        Repeater {
            id: cards
            model: ts.themes
            delegate: ThemeTile {
                id: card
                readonly property var t: Presets.resolve(card.modelData.id, ts.customs, ts.slot)
                button: cardMA
                objectName: "theme-card-" + modelData.id
                Layout.fillWidth: true
                Layout.preferredWidth: 160
                implicitHeight: sample.implicitHeight + name.implicitHeight + Theme.spSm + Theme.spMd * 2
                radius: Theme.radius
                color: t.colors.bg
                border.width: selected ? 2 : 1
                border.color: selected ? Theme.accent : (cardMA.hovered ? Theme.borderStrong : Theme.border)
                Behavior on border.color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                RowLayout {
                    id: sample
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.spMd }
                    spacing: Theme.spXs
                    Rectangle {
                        Layout.preferredWidth: Theme.px(28)
                        Layout.preferredHeight: Theme.px(48)
                        radius: Theme.px(4)
                        color: card.t.colors.nav || card.t.colors.bg2
                        border.color: card.t.colors.border
                        Column {
                            anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.px(6) }
                            spacing: Theme.px(5)
                            Repeater {
                                model: 4
                                Rectangle {
                                    required property int index
                                    width: parent ? parent.width * (index === 2 ? 0.65 : 1) : 0
                                    height: Theme.px(3)
                                    radius: height / 2
                                    color: index === 1 ? card.t.colors.accent : card.t.colors.borderStrong
                                }
                            }
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Theme.px(4)
                        Repeater {
                            model: ["accent", "success"]
                            Rectangle {
                                id: mini
                                required property string modelData
                                Layout.fillWidth: true
                                Layout.preferredHeight: Theme.px(22)
                                color: card.t.colors.card || card.t.colors.panel
                                radius: Theme.px(4)
                                border.color: card.t.colors.border
                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.leftMargin: Theme.px(7)
                                    anchors.verticalCenter: parent.verticalCenter
                                    height: Theme.px(6)
                                    width: height
                                    radius: height / 2
                                    color: card.t.colors[mini.modelData]
                                }
                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.leftMargin: Theme.px(19)
                                    anchors.verticalCenter: parent.verticalCenter
                                    height: Theme.px(3)
                                    width: Math.max(0, parent.width - Theme.px(32)) * (mini.modelData === "accent" ? 0.9 : 0.65)
                                    radius: height / 2
                                    color: mini.modelData === "accent" ? card.t.colors.text : card.t.colors.textDim
                                }
                            }
                        }
                    }
                }
                RowLayout {
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: Theme.spMd }
                    spacing: Theme.spXs
                    Text {
                        id: name
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: ts.nameOf(card.t)
                        color: card.t.colors.text
                        elide: Text.ElideRight
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        font.weight: Theme.fwTitle
                    }
                    Rectangle {
                        visible: card.selected
                        implicitWidth: Theme.px(14)
                        implicitHeight: implicitWidth
                        radius: width / 2
                        color: card.t.colors.accent
                        Icon {
                            anchors.centerIn: parent
                            name: "check"
                            size: Theme.px(10)
                            color: card.t.colors.textOnAccent
                        }
                    }
                }
                ClickArea {
                    id: cardMA
                    activeFocusOnTab: cardMA.activeFocus || card.selected
                    objectName: "theme-card-area-" + card.modelData.id
                    label: ts.nameOf(card.t) + " · " + I18n.t(card.t.base === "light" ? "settings.appearance.theme.light" : "settings.appearance.theme.dark")
                           + " · " + I18n.t("settings.theme.cat." + Presets.category(card.modelData, ts.customs))
                    showTip: name.truncated
                    role: Accessible.RadioButton
                    checkable: true
                    checked: card.selected
                    Keys.onLeftPressed: ts.pickAt(card.index - 1)
                    Keys.onRightPressed: ts.pickAt(card.index + 1)
                    Keys.onUpPressed: ts.pickAt(card.index - gallery.columns)
                    Keys.onDownPressed: ts.pickAt(card.index + gallery.columns)
                    Keys.onPressed: (event) => {
                        if (event.key === Qt.Key_Home || event.key === Qt.Key_End) {
                            ts.pickAt(event.key === Qt.Key_Home ? 0 : cards.count - 1);
                            event.accepted = true;
                        }
                    }
                    onActivated: ts.pick(card.modelData.id)
                }
            }
        }
    }

    // ── Actions on the selected theme ───────────────────────────────
    GridLayout {
        Layout.fillWidth: true
        columns: width < Theme.px(650) ? 1 : 2
        columnSpacing: Theme.spMd
        rowSpacing: Theme.spMd

        TextField {
            id: nameField
            ContextMenu.menu: TextEditMenu { editor: nameField }
            objectName: "theme-name"
            Layout.preferredWidth: Theme.px(170)
            Layout.fillWidth: true
            visible: !ts.currentIsBuiltin
            text: ts.nameOf(ts.current)
            Accessible.name: I18n.t("settings.theme.name")
            placeholderText: Accessible.name
            placeholderTextColor: Theme.textDim
            color: text.trim().length ? Theme.text : Theme.danger
            property string editingId: ""
            function reset() { text = Qt.binding(() => ts.nameOf(ts.current)); }
            function cancelSettingsEdit() {
                if (text === ts.nameOf(ts.current)) return false;
                reset();
                return true;
            }
            function finish() {
                if (editingId === ts.currentId) ts.rename(text);
                reset();
            }
            font.pixelSize: Theme.fsMd
            selectByMouse: true
            background: FieldFrame { border.color: !nameField.text.trim().length ? Theme.danger : (focused ? Theme.focusRing : Theme.fieldBorder) }
            onAccepted: finish()
            onActiveFocusChanged: {
                if (activeFocus) editingId = ts.currentId;
                else finish();
            }
        }
        Flow {
            Layout.fillWidth: true
            Layout.preferredWidth: Theme.px(458)
            spacing: Theme.spMd
            PillButton {
                objectName: "theme-duplicate"
                text: I18n.t("settings.theme.duplicate")
                onClicked: {
                    if (nameField.activeFocus) nameField.finish();
                    ts.duplicate(ts.currentId);
                    nameField.forceActiveFocus(Qt.TabFocusReason);
                    nameField.selectAll();
                }
            }
            PillButton {
                objectName: "theme-export"
                text: ts.copied ? I18n.t("settings.theme.copied") : I18n.t("settings.theme.export")
                onClicked: {
                    if (nameField.activeFocus) nameField.finish();
                    ts.exportCurrent();
                }
            }
            PillButton {
                id: delBtn
                objectName: "theme-delete"
                property bool armed: false
                property real armedAt: 0
                visible: !ts.currentIsBuiltin
                danger: true
                text: armed ? I18n.t("settings.theme.deleteConfirm") : I18n.t("common.delete")
                function cancelSettingsEdit() {
                    if (!armed) return false;
                    armed = false;
                    disarm.stop();
                    return true;
                }
                onActiveFocusChanged: if (!activeFocus) cancelSettingsEdit()
                onClicked: {
                    if (!armed) {
                        forceActiveFocus(Qt.TabFocusReason);
                        armed = true;
                        armedAt = Date.now();
                        disarm.restart();
                        return;
                    }
                    if (ArmGuard.tooSoon(armedAt)) return;
                    cancelSettingsEdit();
                    ts.remove(ts.currentId);
                    Qt.callLater(ts.focusSelected);
                }
                Timer { id: disarm; interval: 3000; onTriggered: delBtn.armed = false }
            }
        }
    }

    // Base of a custom theme: which built-in fills tokens it lacks and how
    // high contrast pushes it.
    GridLayout {
        id: baseRow
        visible: !ts.currentIsBuiltin
        columns: ts.width < Theme.px(232) ? 2 : 3
        columnSpacing: Theme.spMd
        rowSpacing: Theme.spXs
        Text {
            Layout.columnSpan: baseRow.columns === 2 ? 2 : 1
            text: I18n.t("settings.theme.base")
            color: Theme.textMuted
            font.pixelSize: Theme.fsSm
        }
        Repeater {
            model: ["dark", "light"]
            PillButton {
                required property string modelData
                selected: ts.current.base === modelData
                text: I18n.t(modelData === "light" ? "settings.appearance.theme.light" : "settings.appearance.theme.dark")
                onClicked: ts.setBase(modelData)
            }
        }
    }

    // ── Import ──────────────────────────────────────────────────────
    ColumnLayout {
        Layout.fillWidth: true
        spacing: Theme.spXs
        GridLayout {
            Layout.fillWidth: true
            columns: width < Theme.px(300) ? 1 : 2
            rowSpacing: Theme.spMd
            columnSpacing: Theme.spMd
            TextField {
                id: importField
                ContextMenu.menu: TextEditMenu { editor: importField }
                objectName: "theme-import-field"
                Accessible.name: placeholderText
                Layout.fillWidth: true
                placeholderText: I18n.t("settings.theme.importPh")
                placeholderTextColor: Theme.textDim
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsSm
                selectByMouse: true
                background: FieldFrame { border.color: ts.importError.length ? Theme.danger : (focused ? Theme.focusRing : Theme.fieldBorder) }
                onTextEdited: ts.importError = ""
                function cancelSettingsEdit() {
                    if (!text.length && !ts.importError.length) return false;
                    ts.importError = "";
                    clear();
                    return true;
                }
                onAccepted: if (ts.importText(text)) clear()
            }
            PillButton {
                objectName: "theme-import"
                text: I18n.t("settings.theme.import")
                enabled: importField.text.trim().length > 0
                onClicked: {
                    if (ts.importText(importField.text)) importField.clear();
                    else importField.forceActiveFocus(Qt.TabFocusReason);
                }
            }
        }
        Text {
            visible: ts.importError.length > 0
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: ts.importError
            color: Theme.danger
            font.pixelSize: Theme.fsXs
        }
    }

    // ── Token editor ────────────────────────────────────────────────
    // Folded by default: sixty-odd colour rows buried the theme picker and
    // the switches below it, and most people only ever pick a theme.
    Rectangle {
        id: colorsHeader
        objectName: "theme-colors-header"
        Layout.fillWidth: true
        Layout.topMargin: Theme.spSm
        implicitHeight: colorsRow.implicitHeight + Theme.spMd * 2
        radius: Theme.radiusMd
        color: colorsMA.hovered ? Theme.panel3 : ts.colorsOpen ? Theme.workFill : Theme.panel2
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        border.color: ts.colorsOpen ? Theme.workEdge : Theme.border
        RowLayout {
            id: colorsRow
            anchors.fill: parent
            anchors.leftMargin: Theme.spLg; anchors.rightMargin: Theme.spLg
            spacing: Theme.spMd
            Icon {
                name: ts.colorsOpen ? "chevron-down" : "chevron-right"
                color: Theme.textDim
                size: Theme.iconSize
            }
            Text {
                textFormat: Text.PlainText
                Layout.maximumWidth: Math.max(0, colorsHeader.width - Theme.px(62))
                wrapMode: Text.Wrap
                text: I18n.t("settings.theme.colors")
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd; font.weight: Theme.fwTitle
            }
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                visible: colorsHeader.width >= Theme.px(285)
                font.family: Theme.fontUi
                text: I18n.t("settings.theme.colorsHint").arg(Presets.TOKENS.length)
                color: Theme.textDim
                font.pixelSize: Theme.fsXs
                wrapMode: Text.Wrap
            }
        }
        ClickArea {
            id: colorsMA
            objectName: "theme-colors-toggle"
            label: I18n.t("settings.theme.colors")
            showTip: false
            role: Accessible.CheckBox
            checkable: true
            checked: ts.colorsOpen
            function setExpanded(expand) {
                ts.colorsOpen = expand;
                (expand ? tokenFilterField : colorsMA).forceActiveFocus(Qt.TabFocusReason);
            }
            Keys.onLeftPressed: setExpanded(false)
            Keys.onRightPressed: setExpanded(true)
            onActivated: setExpanded(!ts.colorsOpen)
        }
    }
    TextField {
        id: tokenFilterField
        ContextMenu.menu: TextEditMenu { editor: tokenFilterField }
        objectName: "theme-token-filter"
        readonly property int settingsPreviewHeight: Theme.px(165)
        visible: ts.colorsOpen
        Layout.minimumWidth: 0
        Layout.fillWidth: true
        Layout.maximumWidth: Theme.px(280)
        Accessible.name: placeholderText
        placeholderText: I18n.t("settings.theme.filter")
        placeholderTextColor: Theme.textDim
        color: Theme.text
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsMd
        rightPadding: clearFilter.visible ? clearFilter.width + Theme.spSm : Theme.spMd
        IconButton {
            id: clearFilter
            objectName: "theme-filter-clear"
            visible: tokenFilterField.text.length > 0
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.rightMargin: Theme.spXs
            glyph: "×"
            label: I18n.t("settings.search.clear")
            restColor: "transparent"
            onActivated: {
                tokenFilterField.clear();
                tokenFilterField.forceActiveFocus(Qt.TabFocusReason);
            }
        }
        selectByMouse: true
        background: FieldFrame {}
    }
    Text {
        visible: ts.colorsOpen && !ts.matchingTokens.length
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: I18n.t("settings.theme.noMatches")
        color: Theme.textMuted
        font.pixelSize: Theme.fsMd
        wrapMode: Text.Wrap
    }
    Text {
        visible: ts.colorsOpen && ts.currentIsBuiltin && ts.matchingTokens.length > 0
        textFormat: Text.PlainText
        text: I18n.t("settings.theme.builtinHint")
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        wrapMode: Text.WordWrap
        Layout.fillWidth: true
    }

    Repeater {
        model: Presets.GROUPS
        delegate: ColumnLayout {
            id: grp
            required property string modelData
            readonly property var tokens: ts.matchingTokens.filter(t => t.group === grp.modelData)
            visible: ts.colorsOpen && grp.tokens.length > 0
            Layout.fillWidth: true
            spacing: Theme.spXs

            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                text: I18n.t("theme.group." + grp.modelData)
                Accessible.role: Accessible.Heading
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd; font.weight: Theme.fwTitle
                Layout.topMargin: Theme.spSm
            }
            GridLayout {
                id: grid
                Layout.fillWidth: true
                // Sized off the section, not the grid: the grid's own width
                // follows its cells, so deriving the cells from it collapses
                // to one column.
                columns: Math.max(1, Math.floor(ts.width / Theme.px(286)))
                // Equal cells, so the swatches line up from group to group.
                readonly property real cellW: Math.floor((ts.width - columnSpacing * (columns - 1)) / columns)
                columnSpacing: Theme.spXl
                rowSpacing: Theme.spXs
                Repeater {
                    model: grp.tokens
                    delegate: GridLayout {
                        id: tokRow
                        readonly property bool stacked: grid.cellW < Theme.px(236)
                        columns: stacked ? 3 : 4
                        required property var modelData
                        readonly property string key: modelData.key
                        readonly property string value: String(ts.current.colors[key] || "")
                        readonly property bool changed: !ts.currentIsBuiltin
                                                        && value.toLowerCase() !== String(ts.origin(key)).toLowerCase()
                        objectName: "theme-token-" + key
                        Layout.preferredWidth: grid.cellW
                        Layout.maximumWidth: grid.cellW
                        Layout.minimumWidth: 0
                        columnSpacing: Theme.spMd
                        rowSpacing: Theme.spXs

                        Rectangle {
                            id: sw
                            Layout.row: tokRow.stacked ? 1 : 0
                            Layout.column: 0
                            objectName: "theme-swatch-" + tokRow.key
                            Layout.preferredWidth: Theme.px(26); Layout.preferredHeight: Theme.px(24)
                            radius: Theme.radiusSm
                            color: tokRow.value
                            border.color: Theme.borderStrong; border.width: 1
                            ClickArea {
                                id: swatchButton
                                objectName: "theme-swatch-area-" + tokRow.key
                                label: I18n.t("settings.theme.pickColor").arg(I18n.t("theme.token." + tokRow.key))
                                onActivated: {
                                    picker.sourceId = ts.currentId;
                                    picker.sourceSlot = ts.slot;
                                    picker.token = tokRow.key;
                                    picker.openFor(tokRow.value, swatchButton);
                                }
                            }
                        }
                        Text {
                            objectName: "theme-label-" + tokRow.key
                            Layout.row: 0
                            Layout.column: tokRow.stacked ? 0 : 1
                            Layout.columnSpan: tokRow.stacked ? 3 : 1
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            textFormat: Text.PlainText
                            text: I18n.t("theme.token." + tokRow.key)
                            color: Theme.text
                            font.pixelSize: Theme.fsSm
                            wrapMode: Text.Wrap
                        }
                        TextField {
                            id: tokenHexField
                            Layout.row: tokRow.stacked ? 1 : 0
                            Layout.column: tokRow.stacked ? 1 : 2
                            Layout.fillWidth: tokRow.stacked
                            Layout.minimumWidth: 0
                            ContextMenu.menu: TextEditMenu { editor: tokenHexField }
                            objectName: "theme-hex-" + tokRow.key
                            Layout.preferredWidth: Theme.px(92)
                            Accessible.name: I18n.t("theme.token." + tokRow.key) + " · " + I18n.t("settings.theme.hex")
                            text: tokRow.value
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsSm
                            color: acceptableInput ? Theme.text : Theme.danger
                            selectByMouse: true
                            validator: RegularExpressionValidator { regularExpression: /#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})/ }
                            background: FieldFrame { radius: Theme.radiusSm }
                            property string editingId: ""
                            function reset() { text = Qt.binding(() => tokRow.value); }
                            function cancelSettingsEdit() {
                                if (text === tokRow.value) return false;
                                reset();
                                return true;
                            }
                            function finish() {
                                if (acceptableInput && (!editingId || editingId === ts.currentId))
                                    ts.setToken(tokRow.key, text.toLowerCase());
                                editingId = ts.currentId;
                                reset();
                            }
                            onAccepted: finish()
                            onActiveFocusChanged: {
                                if (activeFocus) editingId = ts.currentId;
                                else finish();
                            }
                        }
                        Text {
                            objectName: "theme-reset-" + tokRow.key
                            Layout.row: tokRow.stacked ? 1 : 0
                            Layout.column: tokRow.stacked ? 2 : 3
                            Layout.preferredHeight: Theme.px(24)
                            verticalAlignment: Text.AlignVCenter
                            textFormat: Text.PlainText
                            text: "↺"
                            opacity: tokRow.changed ? 1 : 0
                            color: resetMA.hovered ? Theme.accentStrong : Theme.textMuted
                            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                            font.pixelSize: Theme.fsMd
                            Layout.preferredWidth: Theme.px(20)
                            ClickArea {
                                id: resetMA
                                objectName: "theme-reset-area-" + tokRow.key
                                enabled: tokRow.changed
                                label: I18n.t("settings.theme.resetToken").arg(I18n.t("theme.token." + tokRow.key))
                                onActivated: ts.resetToken(tokRow.key)
                            }
                        }
                    }
                }
            }
        }
    }

    ColorPickerPopup {
        id: picker
        objectName: "theme-picker"
        property string sourceId: ""
        property string sourceSlot: ""
        property string token: ""
        parent: Overlay.overlay
        onPicked: (hex) => {
            if (sourceId === ts.currentId && sourceSlot === ts.slot
                && picker.original === String(ts.current.colors[token]).toLowerCase()) ts.setToken(token, hex);
        }
    }
}
