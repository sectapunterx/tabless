import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "DiagnosticDialog"
    when: windowShown
    visible: true
    width: 800
    height: 640
    Item { id: host; anchors.fill: parent }

    function cleanup() {
        if (Diagnostics.recording) Diagnostics.stop();
        tryCompare(Diagnostics, "saving", false);
        Diagnostics.clear();
    }
    function make() {
        const d = createTemporaryQmlObject('import TodoCpp; DiagnosticDialog {}', host);
        verify(!!d);
        d.open();
        tryCompare(d, "opened", true);
        return d;
    }
    function action(dialog, name) {
        const button = findChild(dialog.contentItem, "diagnostic-" + name);
        verify(!!button, name);
        return button;
    }

    function test_timings_use_the_selected_language_even_for_submillisecond_work() {
        const lang = AppController.language;
        try {
            AppController.language = "en";
            compare(I18n.fmtMilliseconds(1.5), "1.5 ms");
            compare(I18n.fmtMilliseconds(0.002), "<0.01 ms");
            AppController.language = "ru";
            compare(I18n.fmtMilliseconds(1.5), "1,5 мс");
            compare(I18n.fmtMilliseconds(0.002), "<0,01 мс");
        } finally {
            AppController.language = lang;
        }
    }

    function test_recording_survives_escape_and_unsaved_report_requires_confirmation() {
        const panel = make();
        const primary = action(panel, "action");
        const clear = action(panel, "clear");
        verify(!Diagnostics.recording && !Diagnostics.hasData && !clear.visible);
        compare(primary.text, I18n.t("diagnostics.start"));
        tryVerify(() => primary.activeFocus);
        keyClick(Qt.Key_Return);
        tryCompare(panel, "visible", false);
        verify(Diagnostics.recording && Diagnostics.remainingSeconds > 0);
        verify(!panel.report);
        panel.open();
        tryCompare(panel, "opened", true);
        compare(primary.text, I18n.t("diagnostics.stop"));
        verify(!clear.visible && !panel.report);
        keyClick(Qt.Key_Escape);
        tryCompare(panel, "visible", false);
        verify(Diagnostics.recording);

        panel.open();
        tryCompare(panel, "opened", true);
        primary.click();
        tryVerify(() => !!panel.report);
        verify(Diagnostics.hasData && !Diagnostics.recording);
        compare(primary.text, I18n.t("diagnostics.save"));
        const count = panel.report.count;
        const duration = panel.report.durationMs;
        keyClick(Qt.Key_Escape);
        tryCompare(panel, "visible", false);
        panel.open();
        tryCompare(panel, "opened", true);
        compare(panel.report.count, count);
        compare(panel.report.durationMs, duration);

        clear.click();
        const prompt = findChild(panel, "diagnostic-confirm");
        tryCompare(prompt, "opened", true);
        compare(prompt.fact, I18n.t("diagnostics.unsaved"));
        tryVerify(() => action(prompt, "confirm-keep").activeFocus);
        keyClick(Qt.Key_Escape);
        tryCompare(prompt, "visible", false);
        verify(panel.opened && Diagnostics.hasData);
        clear.click();
        tryCompare(prompt, "opened", true);
        action(prompt, "confirm-delete").click();
        tryCompare(prompt, "visible", false);
        verify(!Diagnostics.hasData && !panel.report);
        compare(primary.text, I18n.t("diagnostics.start"));
        tryVerify(() => primary.activeFocus);
        panel.close();
    }

    function test_background_stop_offers_report_without_stealing_focus() {
        const panel = make();
        let offers = 0;
        panel.reportReady.connect(() => ++offers);
        const rail = createTemporaryQmlObject('import TodoCpp; Sidebar { height: 580; expanded: false }', host);
        verify(!findChild(rail, "sidebar-stop-diagnostics"));
        action(panel, "action").click();
        tryCompare(panel, "visible", false);
        const stop = findChild(rail, "sidebar-stop-diagnostics");
        verify(!!stop);
        tryVerify(() => stop.visible && stop.width > 0 && stop.height > 0);
        compare(stop.label, I18n.t("diagnostics.stop"));
        rail.expanded = true;
        tryVerify(() => stop.visible && stop.width > 0);
        Diagnostics.stop();
        tryVerify(() => offers === 1);
        verify(!panel.visible && !panel.report);
        tryVerify(() => !findChild(rail, "sidebar-stop-diagnostics"));
        panel.open();
        tryCompare(panel, "opened", true);
        verify(!!panel.report);
        panel.saveTo("");
        tryCompare(panel, "feedback", "diagnostics.saveFailed");
        verify(Diagnostics.hasData && !!panel.report && !panel.savedCopy);
        panel.close();
    }

    function test_a_single_timing_has_a_label_and_no_repeated_total() {
        const lang = AppController.language;
        const panel = make();
        try {
            verify(Diagnostics.start());
            Diagnostics.stop();
            tryVerify(() => !!panel.report);
            panel.report = {durationMs: 1250, count: 4, dropped: 0, operations: [
                {name: "task.open", count: 1, failures: 0, maxMs: 420, totalMs: 420},
                {name: "state.save", count: 1, failures: 1, maxMs: 25, totalMs: 25},
                {name: "http.read", count: 2, failures: 0, maxMs: 13, totalMs: 20}
            ]};
            tryVerify(() => !!findChild(panel.contentItem, "diagnostic-stats-2"));
            for (const language of ["en", "ru"]) {
                AppController.language = language;
                tryCompare(action(panel, "operation-0"), "text",
                           language === "ru" ? "Открытие задачи" : "Opening a task");
                verify(!action(panel, "stats-0").visible);
                compare(action(panel, "stats-1").text, I18n.count(1, "diagnostics.failures"));
                verify(action(panel, "stats-2").text.includes(I18n.fmtMilliseconds(20)));
            }
        } finally {
            panel.close();
            AppController.language = lang;
        }
    }

    function test_summary_preserves_recorder_order_and_can_show_all_operations() {
        const panel = make();
        verify(Diagnostics.start());
        Diagnostics.stop();
        tryVerify(() => !!panel.report);
        const rows = [6, 5, 4, 3, 2, 1].map(i => ({
            name: "operation." + i, count: i, failures: i === 6 ? 1 : 0, maxMs: Math.min(i, 5), totalMs: i * 10
        }));
        panel.report = {durationMs: 1200, count: 21, dropped: 2, operations: rows};
        tryVerify(() => findChild(panel.contentItem, "diagnostic-operation-0")?.text === "operation.6");
        compare(action(panel, "operation-1").text, "operation.5");
        verify(!findChild(panel.contentItem, "diagnostic-operation-5"));
        const expand = action(panel, "expand");
        verify(expand.visible);
        expand.click();
        compare(action(panel, "operation-5").text, "operation.1");
        panel.close();
    }
}
