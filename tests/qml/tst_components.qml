// Component load-smoke for the real UI (HEAP-49).
//
// Instantiates each top-level QML component from the TodoCpp module against a
// live AppController (linked via heap_core). A component that references a
// removed property, a renamed signal, or a missing type fails to instantiate
// and createTemporaryQmlObject returns null — so this catches whole classes of
// UI regressions the pure-logic tests can't see.
//
// Delegates that declare `required property` (TaskCard, …) are intentionally
// omitted: they cannot be instantiated standalone without their row context.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "ComponentsLoad"
    when: windowShown
    visible: true
    width: 400
    height: 400

    Item { id: host; anchors.fill: parent }

    function load(typeName) {
        const o = createTemporaryQmlObject('import TodoCpp; ' + typeName + ' { }', host);
        verify(o !== null, "failed to instantiate " + typeName);
        return o;
    }

    function test_sidebar()     { load("Sidebar"); }
    function test_todayview()   { load("TodayView"); }
    function test_kanbanboard() { load("KanbanBoard"); }
    function test_weekview()    { load("WeekView"); }
    function test_notesview()   { load("NotesView"); }
    function test_settingsview(){ load("SettingsView"); }
    function test_toast()       { load("Toast"); }
    function test_topbar()      { load("TopBar"); }
    function test_selectionbar(){ load("SelectionBar"); }
    function test_commandpalette() { load("CommandPalette"); }

    // TopBar saved-view signal contract: leaveViewRequested fires cleanly.
    function test_topbar_saved_view_signal() {
        const tb = load("TopBar");
        let left = 0;
        tb.leaveViewRequested.connect(function() { left++; });
        tb.leaveViewRequested();
        compare(left, 1);
    }

    // Integrations settings: the catalogue is C++-driven, and switching to the
    // section must instantiate the card delegates (integrationCatalog(), the
    // auto-sync selector, I18n descKey bindings) without a QML error.
    function test_settingsview_integrations() {
        const sv = load("SettingsView");
        const cat = AppController.integrationCatalog();
        verify(cat.length >= 12, "catalog should list all providers");
        compare(cat[0].id, "github");
        // fields is a QVariantList → indexable sequence in QML (Array.isArray is
        // false for these, but the card Repeater consumes it as a model).
        verify(cat[0].fields.length > 0, "provider must expose fields");
        // A secret field is flagged so QML routes it to the keychain.
        let hasSecret = false;
        for (let i = 0; i < cat[0].fields.length; ++i) if (cat[0].fields[i].secret) hasSecret = true;
        verify(hasSecret, "github must have a secret field");
        // Render the integrations section — exercises the card delegate tree.
        sv.activeSection = "integrations";
        wait(50);
        compare(sv.activeSection, "integrations");
    }

    // Find the TextField inside a TextRow (children[0] is the label).
    function findTextField(row) {
        for (let i = 0; i < row.children.length; ++i) {
            if (row.children[i].echoMode !== undefined) return row.children[i];
        }
        return null;
    }

    // A pending edit must be flushable without Enter or focus loss: every action
    // on the Integrations card is a MouseArea, which never takes focus from the
    // field, so a freshly pasted token would otherwise still be unsaved when
    // Connect / Test connection / Sync now fires.
    function test_settings_textrow_commit_pending() {
        const row = createTemporaryQmlObject('import TodoCpp; SettingsTextRow { value: "old" }', host);
        verify(row !== null, "failed to instantiate SettingsTextRow");
        let committed = "";
        row.committed.connect(function(t) { committed = t; });

        const field = findTextField(row);
        verify(field !== null, "TextRow must contain a TextField");
        field.text = "pasted-token";
        compare(committed, "", "typing alone must not write settings");
        row.commitPending();
        compare(committed, "pasted-token");

        // Idempotent: value catches up, so a second flush is a no-op.
        row.value = "pasted-token";
        committed = "";
        row.commitPending();
        compare(committed, "");

        // Secret rows stay masked while unfocused.
        row.secret = true;
        compare(field.echoMode, TextInput.Password);
    }

    // Secrets are read through a Q_INVOKABLE rather than a property, so a field
    // binding cannot notice the keychain changing on its own — it pins itself to
    // a revision counter bumped by integrationSecretsChanged. Before that the
    // token field rendered empty for a connected provider, because the keychain
    // load finishes after the panel is built.
    function test_integration_secret_binding_refreshes() {
        // A provider id no descriptor uses: SecretStore writes to the real OS
        // keychain, so a test must never touch a slot a user could have a live
        // token in.
        const id = "qmltest-not-a-provider";
        const o = createTemporaryQmlObject(
            'import QtQuick; import TodoCpp; QtObject {' +
            '  property int rev: 0;' +
            '  property string shown: (rev, AppController.integrationSecret("' + id + '", "token"));' +
            '  property var conn: Connections {' +
            '    target: AppController;' +
            '    function onIntegrationSecretsChanged() { rev++ }' +
            '  }' +
            '}', host);
        verify(o !== null);
        compare(o.shown, "");

        AppController.setIntegrationSecret(id, "token", "tok-from-test");
        compare(o.shown, "tok-from-test", "the field must follow the keychain");

        // Setting empty removes the entry — leave nothing behind.
        AppController.setIntegrationSecret(id, "token", "");
        compare(o.shown, "");
    }

}
