// Settings → Calendar → Calendar sources
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "CalendarSubscriptionsCard"
    when: windowShown
    visible: true
    width: 900
    height: 700

    Item { id: host; anchors.fill: parent }

    property string savedSettings: ""

    function init() {
        tc.savedSettings = AppController.appSettingsJson;
        AppController.appSettingsJson = "";
    }
    function cleanup() {
        AppController.appSettingsJson = tc.savedSettings;
    }

    function make(qml) {
        const o = createTemporaryQmlObject(qml, host);
        verify(o !== null);
        return o;
    }

    function test_calendar_source_tabs_and_close_button_preserve_the_draft() {
        const card = make('import TodoCpp; CalendarSubscriptionsCard { width: 460; embedded: true }');
        const link = findChild(card, "calsub-kind-link");
        const dav = findChild(card, "calsub-kind-caldav");
        const address = findChild(card, "calsub-link");
        const name = findChild(card, "calsub-name");
        name.text = "Team";
        link.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Right);
        tryVerify(() => dav.activeFocus && dav.selected && dav.activeFocusOnTab);
        verify(!link.activeFocusOnTab);
        keyClick(Qt.Key_Left);
        tryVerify(() => link.activeFocus && link.selected && link.activeFocusOnTab);
        verify(!dav.activeFocusOnTab);
        compare(name.text, "Team");
        address.text = "https://calendar.example.com/team.ics";
        const guard = findChild(card, "calendar-source-discard");
        keyClick(Qt.Key_Right);
        tryCompare(guard, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(guard, "visible", false);
        compare(card.addKind, "link");
        compare(address.text, "https://calendar.example.com/team.ics");
        compare(name.text, "Team");
        verify(link.activeFocusOnTab && !dav.activeFocusOnTab);
        compare(card.addError, "");
        compare(AppController.calendarSubscriptions.length, 0);
        let closed = false;
        card.closeRequested.connect(() => card.confirmClose(() => closed = true));
        const close = findChild(card, "calsub-close");
        tryVerify(() => close.visible && close.width > 0);
        mouseClick(close);
        tryCompare(guard, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(guard, "visible", false);
        compare(address.text, "https://calendar.example.com/team.ics");
        compare(name.text, "Team");
        verify(!closed);
        verify(card.hasInput);
        compare(card.addError, "");
        compare(AppController.calendarSubscriptions.length, 0);
    }

    function test_source_choices_fit_narrow_cards_at_large_scale() {
        AppController.appSettingsJson = JSON.stringify({ appearance: { uiScale: 1.5 } });
        const card = make('import TodoCpp; CalendarSubscriptionsCard { width: 340; embedded: true }');
        const choices = findChild(card, "calsub-kind");
        const link = findChild(card, "calsub-kind-link");
        const dav = findChild(card, "calsub-kind-caldav");
        const name = findChild(card, "calsub-name");
        const close = findChild(card, "calsub-close");
        function fits(item) {
            if (!item || !item.visible || item.width <= 0 || item.height <= 0) return false;
            const p = item.mapToItem(card, 0, 0);
            return p.x >= 0 && p.y >= 0 && p.x + item.width <= card.width + .5
                && p.y + item.height <= card.height + .5;
        }
        tryVerify(() => {
            if (![choices, link, dav, name, close].every(fits)) return false;
            const fieldsY = name.mapToItem(choices, 0, 0).y;
            return (dav.x >= link.x + link.width || dav.y >= link.y + link.height)
                && Math.max(link.y + link.height, dav.y + dav.height) <= choices.height + .5
                && fieldsY >= choices.height;
        }, 2000, "source buttons stay separate and above the input fields");
    }

    function test_switching_or_closing_a_draft_asks_before_discarding() {
        const card = make('import TodoCpp; CalendarSubscriptionsCard { width: 460 }');
        const address = findChild(card, "calsub-link");
        address.text = "not a URL";
        const guard = findChild(card, "calendar-source-discard");
        card.selectKind("caldav");
        tryCompare(guard, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(guard, "visible", false);
        compare(card.addKind, "link");
        compare(address.text, "not a URL");
        let dismissed = false;
        card.confirmClose(() => dismissed = true);
        tryCompare(guard, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(guard, "visible", false);
        verify(!dismissed);
        compare(address.text, "not a URL");
        card.clearCredentials();
        card.confirmClose(() => dismissed = true);
        verify(dismissed);
    }

    function test_enter_in_remove_confirmation_keeps_the_source() {
        AppController.appSettingsJson = JSON.stringify({ calendars: { subscriptions: [
                { id: "qprobe", name: "Team", minutes: 30 } ] } });
        const card = make('import TodoCpp; CalendarSubscriptionsCard { width: 460 }');
        const remove = findChild(card, "calendar-source-remove");
        findChild(card, "calsub-remove-qprobe").clicked();
        tryCompare(remove, "opened", true);
        keyClick(Qt.Key_Return);
        tryCompare(remove, "visible", false);
        verify(AppController.calendarSubscriptions.some(s => s.id === "qprobe"));
    }

    function test_enter_walks_the_caldav_fields_before_attempting_a_connection() {
        const card = make('import TodoCpp; CalendarSubscriptionsCard { width: 860 }');
        findChild(card, "calsub-kind-caldav").clicked();
        const address = findChild(card, "calsub-link");
        const user = findChild(card, "calsub-dav-user");
        const password = findChild(card, "calsub-dav-password");
        address.text = "invalid";
        address.forceActiveFocus();
        tryVerify(() => address.activeFocus);
        keyClick(Qt.Key_Return);
        tryVerify(() => user.activeFocus);
        compare(card.addError, "");
        user.text = "alice";
        keyClick(Qt.Key_Return);
        tryVerify(() => password.activeFocus);
        password.text = "example-only";
        keyClick(Qt.Key_Return);
        verify(card.addError.length > 0);
        compare(AppController.calendarSubscriptions.length, 0);
        compare(user.text, "alice");
        card.clearCredentials();
        compare(password.text, "");
        compare(user.text, "");
    }

    // A link that is not http(s)/webcal is refused on the spot, with the
    // reason under the field, and nothing is added.
    function test_a_bad_link_is_refused() {
        const card = make('import TodoCpp; CalendarSubscriptionsCard { width: 860 }');
        findChild(card, "calsub-link").text = "ftp://example.com/cal.ics";
        verify(!card.add());
        verify(findChild(card, "calsub-error").visible);
        card.addKind = "caldav";
        compare(card.addError, "");
        compare(findChild(card, "calsub-link").text, "");
        compare(AppController.calendarSubscriptions.length, 0);
    }

    function test_password_retry_is_bound_to_the_source_visible_in_the_dialog() {
        const card = make('import TodoCpp; CalendarSubscriptionsCard { width: 860 }');
        const dialog = findChild(card, "calsub-retry-dialog");
        verify(!!dialog);
        dialog.showFor({id: "removed", user: "alice", url: "https://example.invalid/cal/", name: "Team"});
        tryVerify(() => dialog.opened);
        const password = findChild(dialog, "calsub-replacement");
        password.text = "example-only";
        dialog.retry();
        verify(dialog.refused);
        compare(AppController.calendarSubscriptions.length, 0);
        card.clearCredentials();
        tryVerify(() => !dialog.visible && password.text.length === 0);
    }

    // A calendar in the settings is listed with its refresh interval and how
    // its last fetch went; this one has no link in the keychain, which it says.
    function test_failed_refresh_dates_the_last_copy_instead_of_the_error() {
        const card = make('import TodoCpp; CalendarSubscriptionsCard { width: 860 }');
        const lastSync = "2026-09-10T09:00:00Z";
        const cached = card.statusOf({ lastSync: lastSync, cached: true });
        const failed = card.statusOf({ error: "offline" });
        verify(failed.includes("offline"));
        compare(card.statusOf({ error: "offline", lastSync: lastSync }), failed + " · " + cached);
        compare(card.statusOf({ error: "offline", lastSync: "invalid" }), failed);
        const stamp = I18n.fmtDateTime(new Date(lastSync), "dayMonthYear");
        compare(card.summaryOf({ name: "Team", lastSync: lastSync }), I18n.t("settings.cal.ics.item").arg("Team").arg(stamp));
        compare(card.summaryOf({ name: "Team", lastSync: lastSync, error: "offline" }), "Team · " + cached);
        compare(card.summaryOf({ name: "Team", lastSync: lastSync, cached: true }), "Team · " + cached);
        compare(card.summaryOf({ name: "Team", lastSync: "invalid" }), I18n.t("calendar.notSynced").arg("Team"));
    }

    function test_a_subscription_is_listed_with_its_status() {
        AppController.appSettingsJson = JSON.stringify({ calendars: { subscriptions: [
            { id: "qprobe", name: "Work", minutes: 30 } ] } });
        const card = make('import TodoCpp; CalendarSubscriptionsCard { width: 860 }');
        tryVerify(() => findChild(card, "calsub-row-qprobe") !== null, 2000);
        tryVerify(() => String(findChild(card, "calsub-status-qprobe").text).length > 0, 2000);
        verify(findChild(card, "calsub-refresh-qprobe") !== null);
    }

    // The interval of a calendar already added can be changed (dogfood
    // 2026-10-19, item 13): Outlook on this computer down to a minute, a link
    // no oftener than every 5 minutes, whatever is asked for.
    function test_an_added_calendar_changes_its_interval() {
        AppController.appSettingsJson = JSON.stringify({ calendars: { subscriptions: [
            { id: "outlook", kind: "outlook", name: "Outlook", minutes: 15 },
            { id: "qlink", name: "Work", minutes: 30 } ] } });
        const card = make('import TodoCpp; CalendarSubscriptionsCard { width: 860 }');
        tryVerify(() => findChild(card, "calsub-every-outlook-1") !== null, 2000);
        verify(findChild(card, "calsub-every-outlook-15").selected);
        verify(findChild(card, "calsub-every-qlink-1") === null, "a link offers no 1-minute pill");
        findChild(card, "calsub-every-outlook-1").clicked();
        const subs = AppController.calendarSubscriptions;
        compare(subs.find((s) => s.id === "outlook").minutes, 1);
        compare(subs.find((s) => s.id === "outlook").minMinutes, 1);
        AppController.setCalendarSubscriptionMinutes("qlink", 1);
        compare(AppController.calendarSubscriptions.find((s) => s.id === "qlink").minutes, 5);
        tryVerify(() => findChild(card, "calsub-every-outlook-1").selected, 2000);
    }

    function test_the_interval_pills_pick_one() {
        const card = make('import TodoCpp; CalendarSubscriptionsCard { width: 860 }');
        compare(card.everyIndex, 1);
        findChild(card, "calsub-every-60").clicked();
        compare(card.everyIndex, 3);
        verify(findChild(card, "calsub-every-60").selected);
        verify(!findChild(card, "calsub-every-15").selected);
    }
}
