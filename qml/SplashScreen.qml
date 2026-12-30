// Tabless launch splash (N/X-Ntf-Focus "Запуск", R3-017): the wordmark and
// the version on the window background, nothing else. After an unclean exit
// (R3-018, "Запуск после сбоя") it says so under the wordmark and waits for
// an answer: "Подготовить отчёт" opens the report form the person sends
// themselves, "Продолжить" goes on. Nothing is ever sent from here.
import QtQuick
import QtQuick.Layouts
import TodoCpp

FocusScope {
    id: root

    // The window has drawn its first frame (Main.qml): a normal launch leaves
    // at once, never on a timer (Review 2, R3-017).
    property bool ready: false
    readonly property string version: AppController.appVersion
    readonly property bool crashed: AppController.lastExitUnclean
    // finished() was sent; the splash is on its way out.
    property bool _done: false
    // The crash card is up and not answered yet: it is the only layer. Main
    // turns every global key off while this holds (A7-2: Ctrl+2 switched the
    // hidden view, Ctrl+N opened a task over the card).
    readonly property bool waiting: root.crashed && !root._done

    // The splash is done and may fade out.
    signal finished()
    // Open a draft. No diagnostic information is shared here.
    signal reportRequested()

    // Asked to leave: after a crash it stays until the card is answered.
    function dismiss() {
        if (!root.crashed) root._finish();
    }
    function _finish() {
        if (root._done) return;
        root._done = true;
        root.finished();
    }
    function _answer(report) {
        if (!root.waiting) return;
        AppController.dismissUncleanExit();
        root._finish();
        if (report) root.reportRequested();
    }
    onReadyChanged: if (root.ready) root.dismiss()
    Component.onCompleted: {
        if (root.crashed) root.forceActiveFocus();
        else if (root.ready) root.dismiss();
    }

    // A press ends a normal splash and still reaches the app under it; only
    // the crash card takes the press (it waits for an answer).
    MouseArea {
        anchors.fill: parent
        z: -1
        acceptedButtons: root.waiting ? Qt.AllButtons : Qt.LeftButton
        onWheel: wheel => { wheel.accepted = root.waiting; }
        onPressed: (mouse) => {
            if (root.waiting) {
                if (mouse.button === Qt.BackButton) root._answer(false);
                return;
            }
            mouse.accepted = false;
            root.dismiss();
        }
    }

    Rectangle { anchors.fill: parent; color: Theme.bg }

    Column {
        id: splashContent
        anchors.centerIn: parent
        width: Math.max(1, Math.min(parent.width - 2 * Theme.spLg, Theme.px(466)))
        spacing: root.crashed && root.height > Theme.px(380) ? Theme.spLg : Theme.spMd

        BrandLogo {
            visible: !root.crashed || root.height >= Theme.px(340)
            anchors.horizontalCenter: parent.horizontalCenter
            variant: "wordmark"
            theme: Theme.dark ? "dark" : "light"
            height: Theme.px(32)
        }
        Text {
            objectName: "splash-version"
            visible: !root.crashed
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            // "Стабильная 0.9.5" / "Feature-сборка · abc1234 · 20 окт. 2026".
            textFormat: Text.PlainText
            text: Brand.buildLine()
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        Text {
            objectName: "splash-crash-title"
            visible: root.crashed
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: I18n.t("crash.title")
            Accessible.role: Accessible.Heading
            Accessible.name: text
            color: Theme.text
            font.family: Theme.fontUi
            font.weight: Theme.fwHeading
            font.pixelSize: Theme.fsLg
        }
        Text {
            objectName: "splash-crash-fact"
            visible: root.crashed
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            lineHeight: root.height < Theme.px(340) ? 1.12 : 1.28
            textFormat: Text.PlainText
            text: {
                const t = AppController.lastSaveTime;
                const when = I18n.fmtDateTime(t, "dayMonthYear");
                return (when ? I18n.t("crash.fact").arg(when) : I18n.t("crash.factNoTime")) + " " + I18n.t("crash.ask");
            }
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        GridLayout {
            visible: root.crashed
            anchors.horizontalCenter: parent.horizontalCenter
            columns: viewCA.implicitWidth + skipCA.implicitWidth + columnSpacing <= parent.width ? 2 : 1
            columnSpacing: Theme.spMd
            rowSpacing: Theme.spSm
            PillButton {
                id: viewCA
                objectName: "splash-crash-report"
                Layout.alignment: Qt.AlignHCenter
                text: I18n.t("crash.view")
                Layout.maximumWidth: splashContent.width
                primary: true
                KeyNavigation.tab: skipCA
                KeyNavigation.backtab: skipCA
                onClicked: root._answer(true)
            }
            PillButton {
                id: skipCA
                objectName: "splash-crash-skip"
                Layout.alignment: Qt.AlignHCenter
                text: I18n.t("crash.skip")
                Layout.maximumWidth: splashContent.width
                KeyNavigation.tab: viewCA
                KeyNavigation.backtab: viewCA
                onClicked: root._answer(false)
            }
        }
    }

    // Enter opens a preview. Esc proceeds with no report.
    // A normal splash never holds the focus, so the first key goes to the app.
    focus: root.waiting && root.visible
    onCrashedChanged: if (root.waiting && root.visible) root.forceActiveFocus()
    // The view built under the card took the keyboard, and Esc / Enter no
    // longer reached it (A7-2): while it waits, the card takes it back.
    onActiveFocusChanged: {
        if (root.activeFocus || !root.waiting) return;
        Qt.callLater(function () {
            if (root.waiting && root.visible && !root.activeFocus) root.forceActiveFocus();
        });
    }
    Keys.onShortcutOverride: event => { if (root.waiting) event.accepted = true; }
    Keys.onEscapePressed: event => { if (!event.isAutoRepeat) root._answer(false); }
    Keys.onReturnPressed: event => { if (!event.isAutoRepeat) root._answer(true); }
    Keys.onEnterPressed: event => { if (!event.isAutoRepeat) root._answer(true); }
    // Tab walks the card's two answers, not the hidden app under it.
    Keys.onTabPressed: (event) => root._cycle(event)
    Keys.onBacktabPressed: (event) => root._cycle(event)
    function _cycle(event) {
        if (!root.waiting) { event.accepted = false; return; }
        event.accepted = true;
        if (viewCA.activeFocus || (!skipCA.activeFocus && event.key === Qt.Key_Backtab))
            skipCA.forceActiveFocus(Qt.TabFocusReason);
        else viewCA.forceActiveFocus(Qt.TabFocusReason);
    }
    // Any other key is the card's too: nothing behind it moves.
    Keys.onPressed: (event) => { if (root.waiting) event.accepted = true; }
}
