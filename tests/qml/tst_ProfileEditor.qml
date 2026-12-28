// ProfileEditor popup: smoke-load, the showCreate/showRename/showDuplicate
// mode contract, and the AppController profile wiring its Save button relies
// on (createProfile activates the new profile; duplicateProfile activates the
// copy so setProfileColor(activeProfileId) recolors the right one).
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "ProfileEditor"
    when: windowShown
    visible: true
    width: 500
    height: 500

    Item { id: host; anchors.fill: parent }

    function make(qml) {
        const o = createTemporaryQmlObject(qml, host);
        verify(o !== null);
        return o;
    }

    // The qttest profile persists between runs and is shared by all tst files,
    // so drop any probe profiles a previous (possibly failed) run left behind.
    function cleanupProbes() {
        const profs = AppController.profiles;
        for (let i = 0; i < profs.length; i++) {
            if (String(profs[i].name).indexOf("pe-probe") === 0
                    && AppController.profiles.length > 1)
                AppController.deleteProfile(String(profs[i].id));
        }
    }

    // Smoke: the popup instantiates standalone and exposes its defaults.
    function test_smoke_load() {
        const pe = make('import TodoCpp; ProfileEditor { }');
        compare(pe.mode, "create");
        compare(pe.profileId, "");
        compare(pe.presetName, "");
        compare(pe.presetColor, "");
        verify(!pe.visible, "popup must start closed");
        // Save picks colors out of this array — pin its shape.
        compare(pe.swatches.length, 8, "the sheet offers eight");
        compare(String(pe.swatches[0]).toLowerCase(), "#8aa4c2");
    }

    // showCreate() resets stale rename state back to create mode and opens.
    function test_show_create_resets_mode() {
        const pe = make('import TodoCpp; ProfileEditor { }');
        pe.mode = "rename";
        pe.profileId = "prof-stale";
        pe.showCreate();
        compare(pe.mode, "create");
        compare(pe.profileId, "");
        tryCompare(pe, "opened", true);
        pe.close();
        tryCompare(pe, "opened", false);
    }

    // IDIOT-SHELL-12: a taken name keeps the dialog open with the name and a
    // line saying why; an empty one says so too.
    function test_taken_name_stays_open_with_an_error() {
        const pe = make('import TodoCpp; ProfileEditor { }');
        const taken = String(AppController.profiles[0].name);
        const before = AppController.profiles.length;
        pe.showCreate();
        tryCompare(pe, "opened", true);
        const field = findChild(pe.contentItem, "profile-name-field");
        field.text = taken.toUpperCase();
        pe.activate();
        verify(pe.opened, "the dialog closed on a taken name");
        compare(AppController.profiles.length, before);
        compare(field.text, taken.toUpperCase());
        verify(pe.nameError.length > 0);
        field.text = "   ";
        compare(pe.nameError, "", "typing clears the line");
        pe.activate();
        verify(pe.opened);
        verify(pe.nameError.length > 0, "an empty name said nothing");
        pe.close();
        tryCompare(pe, "opened", false);
    }

    // The host may defer the switch until a layout, document or task is settled.
    function test_changing_profiles_waits_for_the_host_and_never_uses_an_old_confirmation() {
        const editor = make('import TodoCpp; ProfileEditor { }');
        const picker = make('import TodoCpp; ProfileSwitcher { width: 240; height: 40 }');
        const owner = AppController.activeProfileId;
        const target = AppController.createProfile("pe-probe-guard");
        let proceed = null;
        const route = function (id, after) { compare(id, target); proceed = after; };
        editor.profileRoute = route;
        picker.profileRoute = route;
        try {
            editor.showCreate();
            verify(!editor.visible);
            verify(!!proceed);
            proceed();
            tryCompare(editor, "opened", true);
            editor.close();
            tryCompare(editor, "visible", false);
            proceed = null;
            editor.showDuplicate(target, "pe-probe-guard", "");
            verify(!editor.visible);
            verify(!!proceed);
            proceed = null; // user cancelled the exit question
            picker.requestDeletion(target);
            const dialog = findChild(picker, "profile-delete-dialog");
            verify(dialog !== null && !dialog.visible);
            verify(!!proceed);
            proceed();
            tryCompare(dialog, "opened", true);
            const field = findChild(dialog.contentItem, "profile-delete-confirm");
            field.text = dialog.profileName;
            verify(dialog.confirmed);
            AppController.renameProfile(target, "pe-probe-revised");
            dialog.submit();
            tryCompare(dialog, "visible", false);
            compare(AppController.profileById(target).name, "pe-probe-revised");
        } finally {
            AppController.activeProfileId = owner;
            AppController.deleteProfile(target);
        }
    }

    // showRename(id, name, color) arms rename mode for the given profile.
    function test_show_rename_presets() {
        const pe = make('import TodoCpp; ProfileEditor { }');
        pe.showRename("prof-abc", "My profile", pe.swatches[3]);
        compare(pe.mode, "rename");
        compare(pe.profileId, "prof-abc");
        tryCompare(pe, "opened", true);
        pe.close();
        tryCompare(pe, "opened", false);
    }

    // showDuplicate(id, sourceName, sourceColor) arms duplicate mode.
    function test_show_duplicate_presets() {
        const pe = make('import TodoCpp; ProfileEditor { }');
        pe.showDuplicate("prof-src", "Alpha", "");
        compare(pe.mode, "duplicate");
        compare(pe.profileId, "prof-src");
        tryCompare(pe, "opened", true);
        pe.close();
        tryCompare(pe, "opened", false);
    }

    // The create/rename branch of saveBtn.activate(): createProfile must
    // return the new id and activate it (the dialog closes into the new
    // profile), and renameProfile/setProfileColor must land on that profile.
    function test_save_wiring_create_rename_recolor() {
        cleanupProbes();
        const prevActive = AppController.activeProfileId;
        const before = AppController.profiles.length;

        const id = AppController.createProfile("pe-probe-create", "#5cc2dd");
        verify(id !== "", "createProfile must return the new profile id");
        compare(AppController.profiles.length, before + 1);
        compare(AppController.activeProfileId, id,
                "createProfile must activate the new profile");

        AppController.renameProfile(id, "pe-probe-renamed");
        AppController.setProfileColor(id, "#6cc4b8");
        const m = AppController.profileById(id);
        compare(String(m.name), "pe-probe-renamed");
        compare(String(m.color).toLowerCase(), "#6cc4b8");

        // Restore shared state: drop the probe, reactivate the old profile.
        AppController.deleteProfile(id);
        compare(AppController.profiles.length, before);
        AppController.activeProfileId = prevActive;
        compare(AppController.activeProfileId, prevActive);
    }

    // The duplicate branch of saveBtn.activate() recolors via
    // AppController.activeProfileId right after duplicateProfile — this only
    // works if duplicateProfile activates the copy. Pin that assumption.
    function test_save_wiring_duplicate_activates_copy() {
        cleanupProbes();
        const prevActive = AppController.activeProfileId;
        const before = AppController.profiles.length;

        const srcId = AppController.createProfile("pe-probe-src", "#7cc492");
        verify(srcId !== "");
        const dupId = AppController.duplicateProfile(srcId, "pe-probe-dup");
        verify(dupId !== "", "duplicateProfile must return the copy's id");
        verify(dupId !== srcId, "the copy must get a fresh id");
        compare(AppController.activeProfileId, dupId,
                "duplicateProfile must activate the copy");

        // Recolor through activeProfileId exactly like the editor does:
        // the copy changes, the source keeps its color.
        AppController.setProfileColor(AppController.activeProfileId, "#e6984c");
        compare(String(AppController.profileById(dupId).color).toLowerCase(), "#e6984c");
        compare(String(AppController.profileById(srcId).color).toLowerCase(), "#7cc492");

        // Restore shared state.
        AppController.deleteProfile(dupId);
        AppController.deleteProfile(srcId);
        compare(AppController.profiles.length, before);
        AppController.activeProfileId = prevActive;
        compare(AppController.activeProfileId, prevActive);
    }
}
