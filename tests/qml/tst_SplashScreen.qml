// SplashScreen: load-smoke against the live singletons, the version line, and
// the dismissal contract Main.qml relies on: ready ends a normal splash at
// once, a press ends it and passes through, the crash card waits.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "SplashScreen"
    when: windowShown
    visible: true
    width: 400
    height: 400

    Item { id: host; anchors.fill: parent }

    function make(qml) {
        const o = createTemporaryQmlObject(qml, host);
        verify(o !== null);
        return o;
    }

    // Smoke: instantiates against the live Brand/BrandLogo/AppController
    // singletons; a renamed property or missing type would return null.
    function test_smoke_load() {
        const s = make('import TodoCpp; SplashScreen { }');
        verify(s !== null, "failed to instantiate SplashScreen");
    }

    // The sheet shows the wordmark and which build this is, nothing else
    // (R3-017): "Stable 0.9.5", or "Feature build · abc1234 · …" (dogfood
    // 2026-10-20 #10).
    function test_default_knobs() {
        const s = make('import TodoCpp; SplashScreen { }');
        verify(!s.ready);
        compare(s.version, AppController.appVersion);
        const v = findChild(s, "splash-version");
        verify(v && v.visible);
        compare(v.text, Brand.buildLine());
        if (!Brand.channelBuild) verify(v.text.indexOf(AppController.appVersion) >= 0, v.text);
    }

    // A normal launch leaves as soon as the scene is ready, never on a timer
    // (Review 2): finished() fires once when ready flips, not before.
    function test_ready_dismisses_at_once() {
        const s = make('import TodoCpp; SplashScreen { }');
        let fired = 0;
        s.finished.connect(function() { fired++; });
        wait(100);
        compare(fired, 0, "no timer dismisses the splash on its own");
        s.ready = true;
        compare(fired, 1);
        s.dismiss();
        compare(fired, 1, "finished() fires exactly once");
    }

    // The splash never holds the keyboard on a normal launch, so the first key
    // reaches the app; a press ends it and passes through to what is under it.
    function test_press_dismisses_and_reaches_app() {
        const below = make('import QtQuick; MouseArea { property int hits: 0; anchors.fill: parent; onPressed: hits++ }');
        const s = make('import TodoCpp; SplashScreen { anchors.fill: parent }');
        verify(!s.activeFocus);
        let fired = 0;
        s.finished.connect(function() { fired++; });
        mouseClick(s, 50, 50);
        compare(fired, 1, "the first press ends the splash");
        compare(below.hits, 1, "and the press reaches the app");
    }

    // After an unclean exit the splash says so and waits for an answer
    // (R3-018): the scene being ready does not dismiss it; "Продолжить" does.
    function test_crash_card_waits_for_answer() {
        AppController.simulateUncleanExitForTest(new Date(2026, 9, 9, 15, 58));
        const s = make('import TodoCpp; SplashScreen { anchors.fill: parent }');
        let fired = 0;
        s.finished.connect(function() { fired++; });
        s.ready = true;
        mouseClick(s, 5, 5);
        compare(fired, 0, "a crashed launch is not dismissed by readiness or a stray press");
        const fact = findChild(s, "splash-crash-fact");
        verify(fact.visible);
        verify(fact.text.indexOf("15:58") >= 0, fact.text);
        compare(fact.text, I18n.t("crash.fact").arg(I18n.fmtDateTime(new Date(2026, 9, 9, 15, 58), "dayMonthYear")) + " " + I18n.t("crash.ask"));
        verify(!/Данные целы|Your data is safe/i.test(fact.text));
        verify(!findChild(s, "splash-version").visible);
        const skip = findChild(s, "splash-crash-skip");
        const report = findChild(s, "splash-crash-report");
        waitForRendering(s);
        tryVerify(() => skip.width > 0 && skip.height > 0 &&
                  (skip.x >= report.x + report.width || skip.y >= report.y + report.height));
        mouseClick(skip, skip.width / 2, skip.height / 2, Qt.LeftButton);
        compare(fired, 1);
        verify(!AppController.lastExitUnclean);
    }

    function test_crash_actions_stay_inside_a_short_window_at_maximum_scale() {
        const original = AppController.appSettingsJson;
        const language = AppController.language;
        let splash = null;
        try {
            const settings = JSON.parse(original || "{}");
            settings.appearance = Object.assign({}, settings.appearance || {}, { uiScale: 1.5 });
            AppController.appSettingsJson = JSON.stringify(settings);
            AppController.simulateUncleanExitForTest(new Date(2026, 9, 9, 15, 58));
            splash = make('import TodoCpp; SplashScreen { width: 420; height: 465 }');
            for (const lang of ["ru", "en"]) {
                AppController.language = lang;
                const report = findChild(splash, "splash-crash-report");
                const skip = findChild(splash, "splash-crash-skip");
                const fact = findChild(splash, "splash-crash-fact");
                tryVerify(() => {
                    const pos = fact.mapToItem(splash, 0, 0);
                    const a = report.mapToItem(splash, 0, 0);
                    const b = skip.mapToItem(splash, 0, 0);
                    return [report, skip].every(btn => btn.visible && btn.width > 0 && btn.height > 0)
                        && pos.y >= 0 && pos.y + fact.height <= a.y
                        && a.x >= 0 && a.x + report.width <= splash.width
                        && b.x >= 0 && b.x + skip.width <= splash.width
                        && a.y + report.height <= splash.height && b.y + skip.height <= splash.height;
                }, 1000, lang + " report actions must remain visible");
            }
        } finally {
            if (splash && splash.waiting) splash._answer(false);
            AppController.language = language;
            AppController.appSettingsJson = original;
        }
    }

    function test_crash_choices_keep_tab_inside_and_never_submit() {
        AppController.simulateUncleanExitForTest(new Date(2026, 9, 9, 15, 58));
        const s = make('import TodoCpp; SplashScreen { anchors.fill: parent }');
        const report = findChild(s, "splash-crash-report");
        const skip = findChild(s, "splash-crash-skip");
        let opened = 0;
        s.reportRequested.connect(() => opened++);
        tryVerify(() => s.activeFocus);
        keyClick(Qt.Key_Tab);
        verify(report.activeFocus);
        keyClick(Qt.Key_Tab);
        verify(skip.activeFocus);
        keyClick(Qt.Key_Tab);
        verify(report.activeFocus);
        keyClick(Qt.Key_Backtab);
        verify(skip.activeFocus);
        keyClick(Qt.Key_Escape);
        verify(!s.waiting);
        compare(opened, 0);
        report.clicked();
        compare(opened, 0);
    }

    function test_crash_enter_opens_one_report_preview() {
        AppController.simulateUncleanExitForTest(new Date(2026, 9, 9, 15, 58));
        const s = make('import TodoCpp; SplashScreen { anchors.fill: parent }');
        let opened = 0;
        s.reportRequested.connect(() => opened++);
        tryVerify(() => s.activeFocus);
        keyClick(Qt.Key_Return);
        compare(opened, 1);
        verify(!s.waiting);
        verify(!AppController.lastExitUnclean);
    }

    // Signal contract: finished() takes no arguments and is emittable.
    function test_finished_signal_contract() {
        const s = make('import TodoCpp; SplashScreen { }');
        let fired = 0;
        s.finished.connect(function() { fired++; });
        s.finished();
        compare(fired, 1);
    }
}
