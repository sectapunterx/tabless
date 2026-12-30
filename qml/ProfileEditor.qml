// A profile owns the local workspace. Creating or duplicating a profile also activates it.
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "PopupStack.js" as PopupStack

SmallDialog {
    id: root
    objectName: "profile-editor"

    // Not `palette`: that is QQuickPopup's own property, which every
    // Control inside this dialog resolves its colours through.
    // Imported profiles can use colours outside the built-in eight. Keep
    // that colour visible and selected when only the name is being edited.
    readonly property var swatches: {
        const colors = Theme.profileSwatches;
        if (!presetColor || colors.some(c => String(c).toLowerCase() === presetColor.toLowerCase())) return colors;
        return [presetColor].concat(colors);
    }

    property string mode: "create"      // "create" | "rename" | "duplicate"
    property string profileId: ""       // for rename / duplicate
    property string presetName: ""
    property string presetColor: ""
    property var profileRoute: null
    property string ownerId: ""
    property string originalColor: ""
    property string originalCreatedAt: ""
    property string originalName: ""
    property int originalIndex: 0
    property int selectedIndex: 0
    readonly property bool dirty: nameField.text !== originalName || selectedIndex !== originalIndex
    preferredWidth: Theme.px(484)
    closePolicy: Popup.NoAutoClose
    property Item restoreFocus: null
    function dismissTop() {
        if (discard.visible) { discard.close(); return; }
        if (!root.opened) return;
        if (!root.dirty) { root.close(); return; }
        root.restoreFocus = root.contentItem.Window.activeFocusItem;
        discard.ask(() => root.close());
    }
    Overlay.onPressed: {
        if (!root.opened || discard.visible || !PopupStack.isTopmost(root, Overlay.overlay)
                || !PopupStack.pressedOutside(root, AppController.lastPressGlobalPos())) return;
        const id = root.profileId, owner = root.ownerId;
        Qt.callLater(() => {
            if (root.opened && !discard.visible && owner === root.ownerId && id === root.profileId)
                root.dismissTop();
        });
    }
    Shortcut {
        sequence: "Escape"
        autoRepeat: false
        enabled: root.opened && !discard.visible && !nameField.input.inputMethodComposing
                 && PopupStack.isTopmost(root, root.Overlay.overlay)
        onActivated: root.dismissTop()
    }
    DiscardPrompt {
        id: discard
        fact: I18n.t("profile.discard")
        onClosed: if (root.opened && root.restoreFocus) root.restoreFocus.forceActiveFocus()
    }
    onClosed: { discard.close(); root.restoreFocus = null; }
    // Why Enter did not close it: a taken or empty name, said under the field
    // with the name still there (IDIOT-SHELL-12).
    property string nameError: ""
    readonly property int nameLimit: 64  // AppController.kMaxProfileName
    readonly property bool keepName: mode === "rename" && nameField.text === originalName
    readonly property int nameLength: nameField.text.trim().length
    readonly property bool tooLong: !keepName && nameLength > nameLimit

    // Make room for the localized suffix only in the generated suggestion.
    // User input and longer names from existing profiles must stay intact.
    function copyName(name: string): string {
        const format = I18n.t("profile.copyName");
        const proposed = format.arg(name);
        if (proposed.length <= nameLimit) return proposed;
        const end = nameLimit - format.arg("").length - 1;
        const prefix = name.slice(0, end).replace(/[\uD800-\uDBFF]$/, "").trim();
        return format.arg(prefix + "…");
    }

    title: root.mode === "create" ? I18n.t("editor.profile.new")
         : root.mode === "rename" ? I18n.t("editor.profile.rename")
         : I18n.t("editor.profile.dup")
    fact: root.mode === "duplicate" ? I18n.t("profile.copyScope").arg(root.presetName)
          : root.mode === "create" ? I18n.t("profile.fact") : ""
    factColor: Theme.textMuted

    function _indexOf(color) {
        const cur = String(color || root.swatches[0]).toLowerCase();
        for (let k = 0; k < root.swatches.length; k++)
            if (String(root.swatches[k]).toLowerCase() === cur) return k;
        return 0;
    }
    // Both creation and duplication activate the new workspace. Settle the
    // outgoing one first so cancelling that prompt never creates a profile.
    function _prepare(modeName, id, sourceName, sourceColor) {
        const owner = AppController.activeProfileId;
        const source = id ? AppController.profiles.find(p => p.id === id) : null;
        const show = function () {
            if (owner !== AppController.activeProfileId) return;
            root.ownerId = owner;
            root.mode = modeName;
            root.profileId = id;
            root.presetName = sourceName;
            root.presetColor = sourceColor;
            root.originalColor = source ? String(source.color || "") : "";
            root.originalCreatedAt = source ? String(source.createdAt || "") : "";
            nameField.text = modeName === "duplicate" ? root.copyName(sourceName) : sourceName;
            root.originalName = nameField.text;
            root.nameError = "";
            root.selectedIndex = root._indexOf(sourceColor);
            root.originalIndex = root.selectedIndex;
            root.open();
            nameField.focusField();
        };
        const route = root.profileRoute;
        if (modeName !== "rename" && typeof route === "function") route(owner, show);
        else show();
    }
    function showCreate() {
        root._prepare("create", "", "", "");
    }
    function showRename(id, name, color) {
        root._prepare("rename", id, name, color);
    }
    function showDuplicate(id, sourceName, sourceColor) {
        root._prepare("duplicate", id, sourceName, sourceColor);
    }

    function activate() {
        if (!root.opened || discard.visible) return;
        const current = AppController.profiles.find(p => p.id === root.profileId);
        if (root.ownerId !== AppController.activeProfileId
                || (root.mode !== "create" && (!current || current.name !== root.presetName
                    || String(current.createdAt || "") !== root.originalCreatedAt
                    || String(current.color || "") !== root.originalColor))) {
            root.nameError = I18n.t("profile.err.changed");
            return;
        }
        if (root.tooLong) {
            nameField.input.forceActiveFocus(Qt.TabFocusReason);
            return;
        }
        const name = nameField.text.trim();
        if (name.length === 0) {
            root.nameError = I18n.t("profile.err.empty");
            nameField.input.forceActiveFocus(Qt.TabFocusReason);
            return;
        }
        // A duplicate gets "(2)" on its own; a create or rename with a taken
        // name closed the dialog and did nothing (IDIOT-SHELL-12).
        if (!root.keepName && root.mode !== "duplicate"
                && AppController.profileNameTaken(name, root.mode === "rename" ? root.profileId : "")) {
            root.nameError = I18n.t("profile.err.taken");
            nameField.focusField();
            return;
        }
        const color = root.swatches[root.selectedIndex];
        if (root.mode === "create") {
            if (!AppController.createProfile(name, color)) {
                root.nameError = I18n.t("profile.err.changed");
                return;
            }
        } else if (root.mode === "rename") {
            if (!root.keepName) AppController.renameProfile(root.profileId, name);
            if (root.selectedIndex !== root.originalIndex) AppController.setProfileColor(root.profileId, color);
        } else if (root.mode === "duplicate") {
            const copy = AppController.duplicateProfile(root.profileId, name);
            if (!copy) {
                root.nameError = I18n.t("profile.err.changed");
                return;
            }
            if (root.selectedIndex !== root.originalIndex) AppController.setProfileColor(copy, color);
        }
        root.close();
    }

    DialogField {
        id: nameField
        fieldName: "profile-name-field"
        label: I18n.t("common.title")
        placeholderText: I18n.t("profile.ph.name")
        onAccepted: root.activate()
        onTextChanged: root.nameError = ""
    }
    Text {
        objectName: "profile-name-error"
        Layout.fillWidth: true
        visible: text.length > 0
        textFormat: Text.PlainText
        text: root.nameError || (root.tooLong ? I18n.t("profile.err.long").arg(root.nameLimit).arg(root.nameLength) : "")
        color: Theme.warning
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        wrapMode: Text.Wrap
    }
    ColumnLayout {
        Layout.fillWidth: true
        spacing: Theme.spXs
        Text {
            textFormat: Text.PlainText
            text: I18n.t("profile.color")
            color: Theme.textMuted
            font.pixelSize: Theme.fsXs
            font.family: Theme.fontUi
        }
        Flow {
            id: colorSwatch
            objectName: "profile-swatches"
            Layout.fillWidth: true
            spacing: Theme.spSm
            function step(delta: int) {
                const idx = (root.selectedIndex + delta + colors.count) % colors.count;
                root.selectedIndex = idx;
                const choice = colors.itemAt(idx) as ProfileSwatch;
                if (choice) choice.focusChoice();
            }
            Repeater {
                id: colors
                model: root.swatches
                delegate: ProfileSwatch {}
                component ProfileSwatch: Item {
                    id: swatch
                    required property string modelData
                    required property int index
                    readonly property bool picked: root.selectedIndex === swatch.index
                    function focusChoice() { swatchAction.forceActiveFocus(Qt.TabFocusReason); }
                    width: Theme.chipH; height: Theme.chipH
                    // The picked one: a ring with the surface between.
                    Rectangle {
                        anchors.fill: parent
                        radius: width / 2
                        color: "transparent"
                        border.width: 1.5
                        border.color: swatch.picked ? Theme.text : "transparent"
                    }
                    Rectangle {
                        anchors.centerIn: parent
                        width: parent.width - 2 * Theme.sp2xs - 2; height: width
                        radius: width / 2
                        color: swatch.modelData
                        Icon {
                            anchors.centerIn: parent
                            visible: swatch.picked
                            name: "check"
                            size: Theme.fsSm
                            color: Theme.textOn(parent.color)
                        }
                    }
                    ClickArea {
                        id: swatchAction
                        objectName: "profile-swatch-" + swatch.index
                        label: I18n.t("swatch.name").arg(swatch.index + 1) + " · " + swatch.modelData
                        role: Accessible.RadioButton
                        checkable: true
                        checked: swatch.picked
                        activeFocusOnTab: activeFocus || checked
                        Keys.onLeftPressed: colorSwatch.step(-1)
                        Keys.onRightPressed: colorSwatch.step(1)
                        Keys.onPressed: event => {
                            if (event.modifiers || (event.key !== Qt.Key_Home && event.key !== Qt.Key_End)) return;
                            event.accepted = true;
                            colorSwatch.step((event.key === Qt.Key_Home ? 0 : colors.count - 1) - root.selectedIndex);
                        }
                        onActivated: root.selectedIndex = swatch.index
                    }
                }
            }
        }
    }

    buttons: [
        PillButton {
            text: I18n.t("common.cancel")
            onClicked: root.dismissTop()
        },
        PillButton {
            id: saveBtn
            objectName: "profile-save"
            primary: true
            solid: Style.fills
            text: root.mode === "rename" ? I18n.t("editor.btn.save")
                : root.mode === "duplicate" ? I18n.t("profile.createCopy") : I18n.t("profile.createAndOpen")
            onClicked: root.activate()
        }
    ]
}
