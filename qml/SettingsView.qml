// Settings (APP-270), drawn after the sheets H2-Settings / Q-Settings and the
// X·N-Set-* sheets (0.8.1, DG-090…103): on the left the title, the search and
// the sections; on the right the one section picked, in a reading column
// (dogfood 2026-10-21: all of them in one scroll read as a wall of text). A
// section page is its title, one line under it, then two to four groups —
// each a card of rows separated by hairlines — and last the folded
// "Тонкая настройка" card. The bold style puts the options
// of a row in a filled segmented control; the quiet one writes them as
// lowercase text with an outline pill on the picked one.
//
// What a sheet does not show but a user may have set lives under a section's
// "more" row, folded (docs/DESIGN-DECISIONS.md, DG-090). App-wide settings
// persist as JSON in AppController.appSettingsJson.
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Controls.Basic
import QtQuick.Dialogs as Native
import TodoCpp
import "SettingsIndex.js" as Idx
import "KeyRules.js" as KeyRules
import "ArmGuard.js" as ArmGuard
import "NotesWidth.js" as NotesWidth
import "SettingsPlace.js" as Place
import "PopupStack.js" as PopupStack

Item {
    id: root
    property var settingsBus: null

    // ── Sections (left nav) ───────────────────────────────────────────
    readonly property var allSections: Idx.SECTIONS.map((s) => ({
        id: s.id,
        icon: s.icon,
        title: I18n.t("settings.section." + s.id + ".title"),
        sub: I18n.t("settings.section." + s.id + ".sub"),
        titleEn: I18n.tLang("en", "settings.section." + s.id + ".title"),
        subEn: I18n.tLang("en", "settings.section." + s.id + ".sub")
    }))
    readonly property var sections: allSections
    // Help and About sit as two quiet links under the list (mockup 5A); the
    // list holds the rest.
    readonly property var navSections: sections.filter((s) => s.id !== "help" && s.id !== "about")
    function _sectionMeta(id) {
        for (let i = 0; i < allSections.length; ++i)
            if (allSections[i].id === id) return allSections[i];
        return null;
    }
    // How many trackers are connected: the quiet "2 подключено" in the list.
    readonly property int connectedTrackers: {
        const all = root.settings.integrations || {};
        let n = 0;
        for (const k in all)
            if (all[k] && typeof all[k] === "object" && all[k].connected === true) n++;
        return n;
    }

    property string activeSection: "general"
    // The tracker open in Трекеры; "" = the first connected one.
    property string pickedTracker: ""
    property int _secretsRev: 0
    readonly property bool _hasArchivedAccess: {
        const c = (root.settings.integrations || {}).bitbucket || {};
        return c.connected === true || !!(c.heldSecrets || []).length
            || (root._secretsRev >= 0 && AppController.hasIntegrationSecret("bitbucket", "token"));
    }
    readonly property var visibleProviders: Idx.visibleProviders(AppController.integrationCatalog(), _hasArchivedAccess)
    Connections {
        target: AppController
        function onIntegrationSecretsChanged() { root._secretsRev++ }
    }

    // ── Page metrics ──────────────────────────────────────────────────
    // The quiet style (no fills) draws the page with more air and lighter
    // type, like Q-Settings; the bold one is H2-Settings.
    readonly property bool quiet: !Style.chipFill
    // Both dimensions are in logical pixels. Match the user's text scale
    // before compacting the gaps, never the type or keyboard targets.
    readonly property bool shortPage: height > 0 && height < Theme.px(625)
    // At the minimum window width the sidebar has already taken some
    // space. Keep the search, then give the list or page the full width.
    readonly property bool singlePane: width > 0 && width < Theme.px(495)
    property bool sectionsOpen: false
    onSinglePaneChanged: {
        if (!singlePane) sectionsOpen = false;
        if (singlePane && (_isInside(root.Window.activeFocusItem, navScroll)
                || _isInside(root.Window.activeFocusItem, navFooter))) sectionsOpen = true;
        Qt.callLater(root._revealFocus);
    }
    // Let long forms and theme tiles use the extra columns on a desktop.
    // Never force compact rows on a large display just because it is wide.
    readonly property bool roomy: bodyScroll.width >= Theme.px(1040) && height >= Theme.px(760)
    readonly property int pageWidth: Theme.px(roomy ? 960 : 720)
    readonly property int pageTop: shortPage ? Theme.spXl : Theme.px(quiet ? 40 : 26)
    readonly property int pageBottom: shortPage ? Theme.sp2xl : Theme.sp3xl * 2
    // Between the groups of a page.
    readonly property int groupGap: shortPage ? Theme.spXl : Theme.px(22)

    // Lowercase options in the quiet style ("тёмная", not "Тёмная"); a name
    // (English, GitHub, stable) keeps its case.
    function opt(text, keepCase) {
        const s = String(text);
        if (!root.quiet || keepCase || s.length === 0) return s;
        // "+ Подписка" → "+ подписка": the first letter, past a leading sign.
        const i = s.search(/[A-Za-zА-Яа-яЁё]/);
        return i < 0 ? s : s.slice(0, i) + s.charAt(i).toLowerCase() + s.slice(i + 1);
    }

    // A SegRow's options that are only "on" and "off" (Вкл / Выкл,
    // Включено / Выключено): the value that means on, else "".
    function _onOffValue(options) {
        if (!options || options.length !== 2) return "";
        const plain = [I18n.t("settings.on"), I18n.t("settings.trk.liveOn"), I18n.t("settings.trk.writeOn")];
        let on = "", off = "";
        for (let i = 0; i < 2; i++) {
            const o = options[i];
            if (!o || typeof o !== "object") return "";
            const v = String(o.value);
            if (v === "on" || v === "yes") {
                if (plain.indexOf(String(o.label)) < 0) return "";
                on = v;
            } else if (v === "off" || v === "no") {
                off = v;
            }
        }
        return on.length > 0 && off.length > 0 && (on === "on") === (off === "off") ? on : "";
    }

    // Monochrome provider marks from the brand icon set, by catalogue id.
    readonly property var providerLogos: ({
        "github": "heap-23-github", "gitlab": "heap-24-gitlab",
        "gitea": "heap-25-gitea", "forgejo": "heap-26-forgejo",
        "redmine": "heap-27-redmine", "todoist": "heap-28-todoist",
        "asana": "heap-29-asana", "clickup": "heap-30-clickup",
        "sentry": "heap-31-sentry", "bitbucket": "heap-32-bitbucket",
        "jira": "heap-33-jira", "trello": "heap-34-trello",
        "mattermost": "heap-35-mattermost"
    })
    property string searchText: ""
    // Every setting a search can find (APP-207): qml/SettingsIndex.js.
    // The hotkey rows too, both ways: an action by its name, a key by itself.
    // Built on the first keystroke (or reveal), not on open (dogfood
    // 2026-10-20: opening Settings was slow); kept up to date from then on.
    property bool _indexWanted: false
    readonly property string _statusProviders: _indexWanted || searching ? Idx.statusProviders(root.settings.integrations) : ""
    readonly property var searchIndex: _indexWanted || searching
        ? Idx.build(I18n, I18n.lang, root.visibleProviders, AppController.shortcuts, root._statusProviders,
                    AppController.trayAvailable()) : []
    readonly property var searchMatches: Idx.groupedSearch(searchIndex, searchText, sections)
    readonly property var searchCounts: Idx.counts(searchMatches)
    readonly property bool searching: Idx.norm(searchText).length > 0
    property string resultScope: ""
    property bool searchDetail: false
    readonly property bool showResults: searching && !searchDetail
    readonly property var resultRows: {
        const rows = resultScope.length && searchCounts[resultScope]
            ? searchMatches.filter(hit => hit.section === resultScope) : searchMatches;
        return rows.map(hit => root._trackerDestination(hit));
    }
    readonly property bool searchEmpty: searching && !resultRows.length
    readonly property string navSelection: showResults ? resultScope : activeSection

    // ── Settings state — single source of truth, persisted via JSON blob ──
    property var settings: ({})
    property bool _loadedOnce: false
    property bool _persisting: false
    property bool _reloading:  false

    readonly property var defaults: ({
        appearance: {
            // No accent / theme defaults here: an absent darkPreset /
            // lightPreset means the built-in themes (Theme.qml).
            fontUI: Brand.fontSans,
            fontMono: Brand.fontMono,
            reducedMotion: false,
            highContrast: false
        },
        notifications: {
            deadlineReminders: true, deadlineLeadHours: 24,
            standupReminder: true, meetingLead: 5, meetingReminders: true,
            blockedDailyDigest: false,
            taskBlockReminders: false, taskBlockLead: 0,
            soundOnPing: false, desktopNotif: true,
            quietHours: true, quietFrom: "19:00", quietTo: "09:00"
        },
        calendar: {
            weekStart: "mon", timeFormat: "24h",
            snapMinutes: 15, showWeekends: true,
            autoFocusBlock: false, focusBlockDuration: 90,
            standupTime: "10:00", todayScope: "profile",
            deadlineHorizon: 7, deadlinesTab: "upcoming"
        },
        tasks: {
            idPrefix: "TASK", defaultPriority: "P2", defaultStatus: "todo",
            archiveDoneAfterDays: 7, autoMoveBlockedAfterDays: 3,
            // Off by default: a user without git could not move anything to
            // Code Review.
            requireBranchOnReview: false
        },
        integrations: {
            // Tokens/keys are NOT stored here — they live in the OS keychain via
            // AppController.setIntegrationSecret. Only non-secret config persists.
            autoSyncMinutes: 0,
            // Live updates (dogfood 2026-10-19): reads only, so on by default.
            liveUpdates: true,
            jira:   ({ connected: false, baseUrl: "", email: "", jql: "" }),
            github: ({ connected: false, repo: "", branchTemplate: "{type}/{id}-{slug}" }),
            gitlab: ({ connected: false, host: "", projectId: "" })
        },
        data: { autoBackup: true, backupInterval: "daily" },
        // Off until switched on (APP-177); the volume is 0–100. The meeting
        // chimes (APP-178) ring at these minutes before, latest first.
        sound: { enabled: false, volume: 55, meetingChimes: true, meetingChimeMinutes: [15, 10, 5] },
        updates: { autoCheck: true },
        git: {
            watchedRepos: [],
            autoMoveToInProgress: true,
            autoCreateFocusBlock: false,
            watchPrState: true
        }
    })

    // A stored number, or `fallback` when there is none. `v || fallback` was
    // the old shape and turned a stored 0 into the default.
    function _num(v, fallback) {
        return (v === undefined || v === null || v === false) ? fallback : v;
    }
    // The line under Updates: what is happening now, else when it checks.
    function updatesHint(status, autoCheck, manualOnly = false, store = false) {
        if (store) return I18n.t("settings.about.updates.store");
        if (status !== "") return status;
        if (manualOnly) return I18n.t("settings.about.updates.manualOnly");
        // A channel build checks its own channel's builds, never stable's.
        if (Brand.channelBuild)
            return I18n.t(autoCheck ? "settings.about.updates.hint.channel" : "settings.about.updates.hint.channelManual").arg(Brand.channel);
        return I18n.t(autoCheck ? "settings.about.updates.hint" : "settings.about.updates.hint.manual");
    }
    function _get(group, key, fallback) {
        const g = root.settings[group];
        return g && g[key] !== undefined && g[key] !== null ? g[key] : fallback;
    }

    function _mergeDefaults(src) {
        // Deep-merge user-stored settings on top of defaults; missing
        // keys/sections fall back to defaults so the UI never sees undefined.
        const out = JSON.parse(JSON.stringify(defaults));
        if (src && typeof src === "object") {
            for (const k in src) {
                if (out[k] && typeof out[k] === "object" && !Array.isArray(out[k])) {
                    out[k] = Object.assign({}, out[k], src[k]);
                } else {
                    out[k] = src[k];
                }
            }
        }
        return out;
    }

    function _loadFromController() {
        _reloading = true;
        const raw = AppController.appSettingsJson || "";
        let parsed = {};
        if (raw.length > 0) {
            try { parsed = JSON.parse(raw); } catch (e) { parsed = {}; }
        }
        settings = _mergeDefaults(parsed);
        _reloading = false;
    }
    function _persistNow() {
        if (!_loadedOnce || _reloading) return;
        _persisting = true;
        const proposed = JSON.stringify(settings);
        AppController.appSettingsJson = proposed;
        _persisting = false;
        // A server or project change also revokes grants. Do not write a
        // stale copy of them back with the next unrelated preference.
        if (AppController.appSettingsJson !== proposed) root._loadFromController();
    }
    function hasWriteAccess(conf) {
        return Object.keys(conf || {}).some(k => k.startsWith("write") && conf[k] === true);
    }
    function setGroup(group, changes) {
        const next = Object.assign({}, settings);
        next[group] = Object.assign({}, settings[group], changes);
        settings = next;
        _persistNow();
    }
    function set(group, key, value) {
        const changes = {};
        changes[key] = value;
        setGroup(group, changes);
    }
    function setNested(group, subgroup, key, value) {
        const sg = Object.assign({}, (settings[group] && settings[group][subgroup]) || {});
        sg[key] = value;
        set(group, subgroup, sg);
    }
    function resetAll() {
        // Preferences only, onto a new install's look; connections, repos,
        // own themes and layout stay, and the toast offers Undo (UX-5).
        AppController.resetSettingsToDefaults();
        _loadFromController();
    }

    Component.onCompleted: {
        _loadFromController();
        _loadedOnce = true;
        _loadThrough(activeSection);
    }

    // Materialize a section on its first visit. Search uses the catalog and
    // needs no forms. Keep visited editors alive until Settings closes.
    // Incubating a Loader on close could corrupt the heap on Qt 6.9.
    function _loadThrough(id) {
        const b = _blockFor(id);
        if (b) b.load();
    }
    // Shown again after the first open (the view is kept): what may have
    // moved while away is read again, and a stale search does not greet.
    signal shownAgain()
    // Esc on the list (or in an empty search): leave Settings for where the
    // person came from (dogfood 2026-10-22 #4). Main does the going back.
    signal leaveRequested()
    signal actionRequested(string id)
    signal diagnosticsRequested()
    onVisibleChanged: {
        if (visible) root.returnToPlace();
        else root.rememberPlace();
    }

    // ── The place kept for a minute (dogfood 2026-10-22 #4) ────────────
    // Left and opened again within SettingsPlace.KEEP_MS: the same section,
    // scroll, focused row and search. Later: fresh, on the first section,
    // the caret in the search. In memory only.
    property var clock: null            // tests: a function giving epoch ms
    function _now() {
        const now = root.clock;
        return typeof now === "function" ? now() : Date.now();
    }
    property var _place: null
    property var _restoring: null
    // A deep link (a palette "Settings: …", a setting found, the guide)
    // opens where it points, not where Settings were left: Main sets this
    // just before it shows them.
    property bool skipPlaceOnce: false
    // The last thing in Settings that had the keyboard: leaving by the
    // sidebar takes the focus away before Settings hide.
    property Item _lastFocus: null
    Connections {
        target: root.Window.window
        function onActiveFocusItemChanged() {
            const f = root.Window.activeFocusItem;
            if (!f || !root.visible || !root._isInside(f, root)) return;
            root._lastFocus = f;
            root._revealFocus();
            // A newly opened section or fold may not have laid out yet.
            Qt.callLater(root._revealFocus);
        }
    }
    // Reveal the label with a focused switch, field or help button. Keep
    // the user's scroll position when the whole row is already on screen.
    function _revealFocus() {
        const f = root.Window.activeFocusItem;
        if (!f || !root.visible || !f.visible || !f.enabled) return;
        if (root._isInside(f, navScroll.contentItem)) {
            root._keepVisible(navScroll, f);
            return;
        }
        if (!root._isInside(f, bodyScroll.contentItem)) return;
        let target = f;
        for (let p = f; p && p !== bodyCol; p = p.parent) {
            if (!root._isRow(p) && p.objectName !== "status-map-row") continue;
            if (p.height <= bodyScroll.height - 2 * Theme.spMd) target = p;
            break;
        }
        root._keepVisible(bodyScroll, target);
    }
    function _keepVisible(view: Flickable, target: Item) {
        if (!target || !target.visible || view.height <= 0) return;
        const top = target.mapToItem(view.contentItem, 0, 0).y;
        const pad = Theme.spMd;
        // A filter at the bottom edge is only useful if there is room for
        // its matches or empty state. Ordinary fields keep the nearest edge.
        const preview = Math.min(view.height * 0.4, root._previewHeight(target));
        const bottom = top + Math.min(target.height + preview, Math.max(0, view.height - 2 * pad));
        let y = view.contentY;
        if (top < y + pad) y = top - pad;
        else if (bottom > y + view.height - pad) y = bottom - view.height + pad;
        else return;
        if (view === bodyScroll) scrollAnim.stop();
        view.cancelFlick();
        view.contentY = Math.max(0, Math.min(Math.ceil(y), view.contentHeight - view.height));
    }
    // The row that had the keyboard, kept apart from _place: an Item property
    // turns null when its row is destroyed (the keys list filtered, a section
    // rebuilt). Inside the place object it was a bare pointer - this file is
    // compiled, the object a QVariantMap - and coming back to Settings read
    // the destroyed row: a crash on Qt 6.9.1, the Linux and macOS builds.
    property Item _placeFocus: null
    function rememberPlace() {
        _cancelReveal();
        root._restoring = null;
        root._placeFocus = root._lastFocus;
        root._place = {
            at: root._now(),
            section: root.activeSection,
            scroll: bodyScroll.contentY,
            navScroll: navScroll.contentY,
            search: root.searchText
        };
    }
    function returnToPlace() {
        const p = root._place;
        root._place = null;
        const deepLink = root.skipPlaceOnce;
        root.skipPlaceOnce = false;
        if (!deepLink && p && Place.keepsPlace(p.at, root._now())) {
            root._restoring = p;
            root.searchText = p.search;
            root.activeSection = p.section;
            root._applyScroll(p);
        } else {
            root._restoring = null;
            root._lastFocus = null;
            root._placeFocus = null;
            root.searchText = "";
            root.activeSection = "general";
            scrollAnim.stop();
            bodyScroll.contentY = 0;
            navScroll.contentY = 0;
        }
        root.shownAgain();
    }
    function _applyScroll(p) {
        Qt.callLater(() => {
            if (!root.visible || root.activeSection !== p.section || root._reveal) return;
            scrollAnim.stop();
            bodyScroll.contentY = Math.max(0, Math.min(p.scroll, bodyScroll.contentHeight - bodyScroll.height));
            navScroll.contentY = Math.max(0, Math.min(p.navScroll, navScroll.contentHeight - navScroll.height));
            root._revealFocus();
        });
    }
    // The shell sends Back here after popups. Use the same inner-to-outer
    // sequence for Escape, including an editor nested in the current page.
    function handleBack() {
        if (!root.visible) return false;
        if (root.sectionsOpen) {
            root.sectionsOpen = false;
            sectionButton.forceActiveFocus(Qt.TabFocusReason);
            return true;
        }
        for (let p = root.Window.activeFocusItem; p && p !== root; p = p.parent) {
            if (!root._isInside(p, root)) break;
            if (root._cancelEdit(p)) return true;
            const row = p as SettingsRow;
            if (row && row.tipOpen) { row.tipOpen = false; return true; }
        }
        if (root.searchDetail) {
            root.backToResults();
            return true;
        }
        if (root.searchText.length > 0) {
            root.searchText = "";
            settingsSearch.forceActiveFocus();
            return true;
        }
        if (root._isInside(root.Window.activeFocusItem, bodyScroll.contentItem) || root._reveal) {
            _cancelReveal();
            root.focusNavActive();
            return true;
        }
        return false;
    }
    function escapeOut() {
        if (!root.handleBack()) root.leaveRequested();
    }
    Keys.onShortcutOverride: (event) => {
        if (event.key === Qt.Key_Escape && event.modifiers === Qt.NoModifier) event.accepted = true;
    }
    Keys.onEscapePressed: (event) => {
        if (!event.isAutoRepeat) root.escapeOut();
        event.accepted = true;
    }
    Connections {
        target: AppController
        function onAppSettingsJsonChanged() {
            if (!root._loadedOnce || root._persisting) return;
            root._loadFromController();
        }
    }

    // ── Layout ────────────────────────────────────────────────────────
    Rectangle { anchors.fill: parent; color: Theme.bg }

    GridLayout {
        anchors.fill: parent
        columns: root.singlePane ? 1 : 2
        columnSpacing: 0
        rowSpacing: 0

        // The page's contents, on the left (sheet H2-Settings): the title,
        // the search, the sections. As wide as the longest section name.
        FontMetrics {
            id: navFont
            font.pixelSize: Theme.fsMd
            font.weight: Theme.fwHeading
        }
        Item {
            id: navPane
            readonly property real _widestTitle: {
                let w = 0;
                for (let i = 0; i < root.sections.length; i++)
                    w = Math.max(w, navFont.advanceWidth(String(root.sections[i].title)));
                return w;
            }
            // The column: 220 px (bold), 200 (quiet) — the search's
            // "Найти настройку или клавишу" fits (mockup 5A) — wider only for
            // a longer name (a bigger scale, another language).
            readonly property int colWidth: Math.min(Theme.px(260), Math.max(Theme.px(root.quiet ? 200 : 220) + Theme.spMd,
                                                                              Math.ceil(_widestTitle) + 2 * Theme.spMd + Theme.spLg))
            Layout.preferredWidth: root.singlePane ? root.width : Math.min(colWidth + 2 * Theme.spLg,
                                            Math.max(Theme.px(160), root.width * 0.32))
            Layout.fillWidth: root.singlePane
            Layout.fillHeight: !root.singlePane || root.sectionsOpen
            Layout.preferredHeight: root.singlePane && !root.sectionsOpen ? Theme.px(32) + 2 * Theme.spMd : 0

            // The list's own column (mockup 5A): the nav surface, a hairline
            // at its right edge.
            Rectangle {
                objectName: "settings-nav-pane"
                anchors.fill: parent
                color: Theme.surfaceNav
                Rectangle {
                    anchors.right: parent.right
                    width: 1
                    height: parent.height
                    color: Theme.border
                }
            }

            Rectangle {
                visible: root.singlePane
                x: Theme.spLg
                y: Theme.spMd
                width: Theme.px(32)
                height: width
                radius: Theme.radiusMd
                color: root.sectionsOpen ? Theme.panel3 : sectionButton.hovered ? Theme.panel2 : "transparent"
                Icon {
                    anchors.centerIn: parent
                    name: root.sectionsOpen ? "arrow-left" : "list"
                    size: Theme.iconSize
                    color: Theme.text
                }
                ClickArea {
                    id: sectionButton
                    objectName: "settings-sections-toggle"
                    label: I18n.t(root.sectionsOpen ? "common.close" : "settings.search.all")
                    onActivated: {
                        if (root.sectionsOpen) root.handleBack();
                        else {
                            root._cancelReveal();
                            root.sectionsOpen = true;
                            root._focusNav(root.searching && !root.resultScope ? -1 : root._navTabIndex);
                        }
                    }
                }
            }
            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.spLg
                anchors.rightMargin: Theme.spLg
                anchors.topMargin: root.singlePane ? Theme.spMd : root.pageTop
                anchors.bottomMargin: root.shortPage || root.singlePane ? Theme.spMd : Theme.sp2xl
                spacing: 0

                Text {
                    objectName: "settings-title"
                    visible: !root.singlePane
                    Layout.leftMargin: Theme.spMd
                    textFormat: Text.PlainText
                    text: I18n.t("settings.title")
                    color: Theme.text
                    // Mockup 5A: the list's own title, a step under the
                    // page's heading.
                    font.weight: Theme.fwHeading
                    font.family: Theme.fontDisplay
                    font.pixelSize: Theme.fsXl
                }

                // A framed field with the magnifier at its left and the "/"
                // key at its right (mockup 5A), in both styles.
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Theme.px(root.shortPage ? 32 : 36)
                    Layout.topMargin: root.singlePane ? 0 : Theme.spLg
                    Layout.leftMargin: root.singlePane ? Theme.px(32) + Theme.spMd : 0
                    radius: Theme.radiusMd
                    color: Theme.panel2
                    border.color: settingsSearch.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.borderStrong
                    border.width: settingsSearch.activeFocus ? 2 : 1
                    Icon {
                        id: searchGlyph
                        objectName: "settings-search-icon"
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.spLg
                        anchors.verticalCenter: parent.verticalCenter
                        name: "search"
                        size: Theme.iconSize - 2
                        color: Theme.textDim
                    }
                    TextField {
                        id: settingsSearch
                        ContextMenu.menu: TextEditMenu { editor: settingsSearch }
                        objectName: "settings-search"
                        anchors.fill: parent
                        leftPadding: searchGlyph.x + searchGlyph.width + Theme.spSm
                        rightPadding: Theme.spMd + (clearSearchBtn.visible ? clearSearchBtn.width + Theme.spSm : 0)
                                      + (slashCap.visible ? slashCap.width + Theme.spSm : 0)
                        verticalAlignment: TextInput.AlignVCenter
                        Accessible.name: I18n.t("settings.search")
                        placeholderText: I18n.t(root.quiet || width - leftPadding - rightPadding < Theme.px(184)
                                                ? "settings.searchShort" : "settings.search")
                        color: Theme.text
                        placeholderTextColor: Theme.textDim
                        background: Item {}
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        selectByMouse: true
                        text: root.searchText
                        onTextChanged: root.searchText = text
                        // Enter goes straight to the first result.
                        onAccepted: root._openFirstMatch()
                        Keys.onPressed: event => {
                            if (event.isAutoRepeat && (event.key === Qt.Key_Enter || event.key === Qt.Key_Return))
                                event.accepted = true;
                        }
                        Keys.onDownPressed: event => {
                            if ((root.singlePane || (event.modifiers & Qt.ControlModifier))
                                    && root.showResults && root.resultRows.length && !root.sectionsOpen) {
                                resultsList.currentIndex = 0;
                                resultsList.forceActiveFocus(Qt.TabFocusReason);
                            } else root._focusNav(root.searching ? -1 : 0);
                        }
                        // Esc clears the search; on an empty box it goes on
                        // to whatever Esc does around it.
                        Keys.onEscapePressed: (event) => {
                            if (text.length > 0) {
                                if (!event.isAutoRepeat) root.escapeOut();
                                event.accepted = true;
                            } else {
                                event.accepted = false;
                            }
                        }
                    }
                    Item {
                        id: clearSearchBtn
                        objectName: "settings-search-clear"
                        visible: root.searchText.length > 0
                        width: Theme.px(24)
                        height: width
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.spXs
                        anchors.verticalCenter: parent.verticalCenter
                        Rectangle {
                            anchors.fill: parent
                            radius: Theme.radiusSm
                            color: clearSearchCA.hovered ? Theme.panel3 : "transparent"
                            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                        }
                        Icon {
                            anchors.centerIn: parent
                            name: "close"
                            size: Theme.px(11)
                            color: clearSearchCA.hovered ? Theme.text : Theme.textDim
                        }
                        ClickArea {
                            id: clearSearchCA
                            label: I18n.t("settings.search.clear")
                            showTip: false
                            onActivated: {
                                root.searchText = "";
                                settingsSearch.forceActiveFocus();
                            }
                        }
                    }
                    // "/" is the key that lands here (the app's "search" key).
                    KeyHint {
                        id: slashCap
                        objectName: "settings-search-slash"
                        always: true
                        keys: "/"
                        visible: !settingsSearch.activeFocus && settingsSearch.text.length === 0
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.spMd
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }

                Flickable {
                    id: navScroll
                    visible: !root.singlePane || root.sectionsOpen
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.topMargin: root.shortPage ? Theme.spSm : Theme.spXl
                    clip: true
                    contentWidth: width
                    contentHeight: navCol.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    objectName: "settings-nav-scroll"
                    ScrollBar.vertical: ThinScrollBar { objectName: "settings-nav-scrollbar"; cue: true }
                    onHeightChanged: Qt.callLater(root._revealNavActive)

                    ColumnLayout {
                        id: navCol
                        width: navScroll.width
                        spacing: root.shortPage ? 0 : Theme.sp2xs
                        Rectangle {
                            id: allResults
                            objectName: "settings-nav-all"
                            visible: root.searching
                            Layout.fillWidth: true
                            Layout.preferredHeight: Theme.px(32)
                            radius: Theme.radiusMd
                            color: allAction.checked ? Theme.panel3 : allAction.hovered ? Theme.panel2 : "transparent"
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: Theme.spMd
                                anchors.rightMargin: Theme.spMd
                                Text {
                                    id: allTitle
                                    Layout.fillWidth: true
                                    text: I18n.t("settings.search.all")
                                    font.pixelSize: Theme.fsMd
                                    font.weight: allAction.checked ? Theme.fwTitle : Theme.fwBody
                                    color: allAction.checked || allAction.hovered ? Theme.text : Theme.textMuted
                                    elide: Text.ElideRight
                                }
                                Text {
                                    objectName: "settings-search-count"
                                    text: String(root.searchMatches.length)
                                    color: Theme.textDim
                                    font.features: Theme.tabularNums
                                    font.pixelSize: Theme.fsXs
                                }
                            }
                            ClickArea {
                                id: allAction
                                objectName: "settings-nav-all-click"
                                label: allTitle.text
                                showTip: false
                                role: Accessible.PageTab
                                checkable: true
                                checked: root.navSelection === ""
                                activeFocusOnTab: activeFocus || checked
                                Keys.onDownPressed: root._focusNav(0)
                                Keys.onUpPressed: settingsSearch.forceActiveFocus()
                                Keys.onRightPressed: root._selectSection("", true)
                                onActiveFocusChanged: if (activeFocus && !root.singlePane) root._selectSection("", false)
                                onActivated: root._selectSection("", activeFocus || root.singlePane)
                            }
                        }
                        Repeater {
                            id: navRep
                            model: root.navSections
                            // One tab stop for the list (SHELL-11).
                            onItemAdded: (idx, item) => {
                                item.activeFocusOnTab = Qt.binding(() => item.activeFocus || (!allAction.checked && idx === root._navTabIndex));
                                item.searchCount = Qt.binding(() => root.searching ? (root.searchCounts[item.modelData.id] || 0) : 0);
                            }
                            delegate: Rectangle {
                                id: navRow
                                required property var modelData
                                required property int index
                                objectName: "settings-nav-" + modelData.id
                                visible: root._sectionMatches(modelData)
                                property int searchCount: 0
                                readonly property bool current: root.navSelection === navRow.modelData.id
                                readonly property string groupHeading: {
                                    const sid = String(navRow.modelData.id || "");
                                    if (sid === "general") return I18n.t("settings.group.workspace");
                                    if (sid === "integrations") return I18n.t("settings.group.integrations");
                                    if (sid === "network") return I18n.t("settings.group.system");
                                    return "";
                                }
                                readonly property bool showGroup: !root.searching && navRow.groupHeading.length > 0
                                Layout.topMargin: !navRow.showGroup ? 0
                                    : Theme.px(navRow.index === 0 ? 20 : root.shortPage ? 21 : 26)

                                Text {
                                    visible: navRow.showGroup
                                    anchors.bottom: parent.top
                                    anchors.bottomMargin: Theme.spXs
                                    anchors.left: parent.left
                                    anchors.leftMargin: Theme.spMd
                                    anchors.right: parent.right
                                    textFormat: Text.PlainText
                                    text: navRow.groupHeading
                                    color: Theme.textDim
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                    font.weight: Theme.fwTitle
                                    elide: Text.ElideRight
                                }
                                Accessible.role: Accessible.PageTab
                                Accessible.name: modelData.title
                                Accessible.checkable: true
                                Accessible.checked: navRow.current
                                Accessible.onPressAction: root._selectSection(modelData.id, true)
                                Keys.onUpPressed: root._focusNav(index - 1, -1)
                                Keys.onDownPressed: root._focusNav(index + 1, 1)
                                // Into the page on screen: Enter, Space or →.
                                Keys.onSpacePressed: root._selectSection(modelData.id, true)
                                Keys.onReturnPressed: root._selectSection(modelData.id, true)
                                Keys.onEnterPressed: root._selectSection(modelData.id, true)
                                Keys.onRightPressed: root._selectSection(modelData.id, true)
                                onActiveFocusChanged: if (activeFocus && !root.singlePane) root._selectSection(modelData.id, false)
                                FocusRing {}
                                Layout.fillWidth: true
                                Layout.preferredHeight: Theme.px(root.shortPage ? 30 : 34)
                                radius: Theme.radiusMd
                                color: navRow.current ? Theme.navSelection : navMA.containsMouse ? Theme.panel2 : "transparent"
                                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: Theme.spMd; anchors.rightMargin: Theme.spMd
                                    spacing: Theme.spMd
                                    Text {
                                        id: navTitle
                                        objectName: "settings-nav-title-" + navRow.modelData.id
                                        Layout.fillWidth: true
                                        textFormat: Text.PlainText
                                        text: navRow.modelData.title
                                        font.family: Theme.fontUi
                                        color: navRow.current ? Theme.text : (navMA.containsMouse ? Theme.text : Theme.textMuted)
                                        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                        font.pixelSize: Theme.fsMd
                                        font.weight: navRow.current ? Theme.fwTitle : Theme.fwBody
                                        elide: Text.ElideRight
                                    }
                                    // How many of the section's settings the
                                    // search found (APP-207).
                                    Text {
                                        objectName: "settings-nav-count-" + navRow.modelData.id
                                        visible: navRow.searchCount > 0
                                        textFormat: Text.PlainText
                                        text: String(navRow.searchCount)
                                        color: Theme.textDim
                                        font.family: Theme.fontUi
                                        font.features: Theme.tabularNums
                                        font.pixelSize: Theme.fsXs
                                    }
                                    // Trackers: how many are connected, quietly.
                                    Text {
                                        id: connectionCount
                                        objectName: "settings-nav-connected-" + navRow.modelData.id
                                        visible: navRow.modelData.id === "integrations" && root.connectedTrackers > 0
                                                 && navRow.searchCount === 0
                                        textFormat: Text.PlainText
                                        TextMetrics {
                                            id: fullCount
                                            font: connectionCount.font
                                            text: I18n.count(root.connectedTrackers, "settings.nav.connected")
                                        }
                                        text: navRow.width >= navTitle.implicitWidth + fullCount.advanceWidth + 4 * Theme.spMd
                                            ? fullCount.text : String(root.connectedTrackers)
                                        Accessible.name: fullCount.text
                                        color: Theme.textDim
                                        font.family: Theme.fontUi
                                        font.features: Theme.tabularNums
                                        font.pixelSize: Theme.fsXs
                                    }
                                }
                                MouseArea {
                                    id: navMA
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root._selectSection(navRow.modelData.id, root.singlePane)
                                }
                            }
                        }
                    }
                }
                // Help · About, small, under the list (mockup 5A).
                Grid {
                    id: navFooter
                    objectName: "settings-nav-footer"
                    visible: navScroll.visible
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 0
                    Layout.leftMargin: Theme.spMd
                    Layout.topMargin: Theme.spMd
                    spacing: Theme.spSm
                    columns: width >= helpLink.implicitWidth + aboutLink.implicitWidth + divider.implicitWidth
                        + 2 * spacing ? 3 : 1
                    NavLink { id: helpLink; sectionId: "help" }
                    AboutDot { id: divider; visible: navFooter.columns === 3 && helpLink.visible && aboutLink.visible }
                    NavLink { id: aboutLink; sectionId: "about" }
                }
            }
        }

        // The page.
        Item {
            visible: !root.sectionsOpen
            Layout.fillWidth: true
            Layout.fillHeight: true

            ColumnLayout {
                objectName: "settings-search-results"
                visible: root.showResults
                anchors.fill: parent
                anchors.leftMargin: bodyCol.x
                anchors.topMargin: root.pageTop
                spacing: Theme.spMd
                RowLayout {
                    Layout.preferredWidth: bodyCol.width
                    spacing: Theme.spMd
                    Text {
                        Layout.maximumWidth: Math.max(0, bodyCol.width - countText.implicitWidth - Theme.spMd)
                        text: I18n.t("settings.search.heading")
                        color: Theme.text
                        font.family: Theme.fontDisplay
                        font.pixelSize: bodyCol.width < Theme.px(290) ? Theme.fsXl : Theme.fsScreenTitle
                        font.weight: Theme.fwHeading
                        wrapMode: Text.Wrap
                    }
                    Text {
                        id: countText
                        text: String(root.resultRows.length)
                        color: Theme.textDim
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsMd
                    }
                    Item { Layout.fillWidth: true }
                }
                EmptyState {
                    objectName: "settings-search-empty"
                    visible: root.searchEmpty
                    Layout.preferredWidth: bodyCol.width
                    Layout.topMargin: Theme.sp2xl
                    compact: true
                    title: I18n.t("settings.search.empty")
                    line: I18n.t("settings.search.emptyLine")
                }
                ListView {
                    id: resultsList
                    objectName: "settings-result-list"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    model: root.resultRows
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ThinScrollBar { cue: true }
                    activeFocusOnTab: activeFocus || count > 0
                    Accessible.name: I18n.t("settings.search.heading")
                    Keys.onReturnPressed: event => { if (!event.isAutoRepeat) root._openResult(currentIndex); }
                    Keys.onEnterPressed: event => { if (!event.isAutoRepeat) root._openResult(currentIndex); }
                    Keys.onSpacePressed: event => { if (!event.isAutoRepeat) root._openResult(currentIndex); }
                    Keys.onLeftPressed: {
                        if (root.singlePane) root.focusSearch();
                        else root._focusNav(root.resultScope ? root._navTabIndex : -1);
                    }
                    Keys.onUpPressed: event => {
                        if (currentIndex <= 0) root.focusSearch();
                        else event.accepted = false;
                    }
                    delegate: Column {
                        id: hit
                        required property var modelData
                        required property int index
                        width: bodyCol.width
                        readonly property bool firstInGroup: index === 0 || !root.resultRows[index - 1]
                            || root.resultRows[index - 1].section !== modelData.section
                        // Enter in the search field always opens the first row.
                        readonly property bool current: resultsList.activeFocus
                            ? ListView.isCurrentItem : settingsSearch.activeFocus && index === 0
                        Text {
                            visible: hit.firstInGroup
                            width: parent.width
                            topPadding: hit.index ? Theme.spXl : Theme.spSm
                            bottomPadding: Theme.spSm
                            text: (root._sectionMeta(hit.modelData.section) || {}).title || ""
                            textFormat: Text.PlainText
                            Accessible.role: Accessible.Heading
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            font.weight: Theme.fwTitle
                            elide: Text.ElideRight
                        }
                        Rectangle {
                            objectName: "settings-result-" + hit.modelData.id
                            width: parent.width
                            height: hitContent.implicitHeight + 2 * Theme.spMd
                            radius: Theme.radiusMd
                            color: hit.current ? Theme.workFill : hitAction.hovered ? Theme.panel2 : Theme.surfaceCard
                            border.color: hit.current ? (resultsList.activeFocus ? Theme.focusRing : Theme.workEdge)
                                : Theme.cardBorder
                            RowLayout {
                                id: hitContent
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.margins: Theme.spMd
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: Theme.spMd
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: Theme.sp2xs
                                    Text {
                                        id: resultTitle
                                        objectName: "settings-result-title-" + hit.modelData.id
                                        Layout.fillWidth: true
                                        text: hit.modelData.addressedTitle || hit.modelData.title
                                        font.family: Theme.fontUi
                                        textFormat: Text.PlainText
                                        color: Theme.text
                                        font.pixelSize: Theme.fsMd
                                        font.weight: Theme.fwTitle
                                        wrapMode: Text.Wrap
                                    }
                                    Text {
                                        id: resultHint
                                        Layout.fillWidth: true
                                        visible: text.length > 0
                                        text: hit.modelData.hint || ""
                                        textFormat: Text.PlainText
                                        color: Theme.textMuted
                                        font.family: Theme.fontUi
                                        maximumLineCount: 2
                                        wrapMode: Text.Wrap
                                        font.pixelSize: Theme.fsSm
                                        elide: Text.ElideRight
                                    }
                                }
                                KeyHint {
                                    visible: hit.modelData.kind === "key" && keys.length > 0
                                    always: true
                                    keys: hit.modelData.keys && hit.modelData.keys.length
                                        ? AppController.keyText(String(hit.modelData.keys[0])) : ""
                                }
                                Text {
                                    Layout.maximumWidth: hit.width * 0.3
                                    visible: text.length > 0
                                    text: root._resultValue(hit.modelData)
                                    textFormat: Text.PlainText
                                    color: Theme.textMuted
                                    font.pixelSize: Theme.fsSm
                                    elide: Text.ElideRight
                                }
                                KeyHint {
                                    id: returnKey
                                    visible: hit.current && hit.width > Theme.px(505) && hit.modelData.kind !== "key"
                                    keys: "Enter"
                                    always: true
                                }
                                Icon { visible: !returnKey.visible; name: "chevron-right"; size: Theme.iconSize - 2; color: Theme.textMuted }
                            }
                            ClickArea {
                                id: hitAction
                                label: resultTitle.text
                                activeFocusOnTab: false
                                tip: resultHint.text
                                showTip: resultHint.visible && resultHint.truncated
                                onActivated: root._openResult(hit.index)
                            }
                        }
                        Item { width: 1; height: Theme.spXs }
                    }
                }
            }

            Rectangle {
                id: resultsBack
                objectName: "settings-back-to-results"
                visible: root.searching && root.searchDetail
                x: bodyCol.x
                y: Theme.spMd
                width: backLabel.implicitWidth + 2 * Theme.spSm
                height: Theme.px(32)
                radius: Theme.radiusMd
                color: backAction.hovered ? Theme.panel2 : "transparent"
                RowLayout {
                    id: backLabel
                    anchors.centerIn: parent
                    spacing: Theme.spSm
                    Icon { name: "arrow-left"; size: Theme.iconSize - 2; color: Theme.textMuted }
                    Text {
                        text: I18n.t("settings.search.back")
                        color: Theme.textMuted
                        font.pixelSize: Theme.fsSm
                    }
                }
                ClickArea {
                    id: backAction
                    label: I18n.t("settings.search.back")
                    showTip: false
                    onActivated: root.backToResults()
                }
            }

            Flickable {
                id: bodyScroll
                objectName: "settings-body-scroll"
                visible: !root.showResults
                anchors.fill: parent
                anchors.topMargin: resultsBack.visible ? resultsBack.y + resultsBack.height : 0
                clip: true
                contentWidth: width
                contentHeight: bodyCol.implicitHeight + root.pageTop + root.pageBottom
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ThinScrollBar { cue: true }

                Item {
                    id: bodySpotlight
                    objectName: "settings-body-spotlight"
                    z: 50
                    SpotlightPulse {
                        id: bodySpot
                        radius: Theme.radiusMd
                        showBar: true
                    }
                }
                Rectangle {
                    z: 40
                    x: 0
                    y: bodyScroll.contentY
                    width: bodyScroll.width
                    height: 1
                    visible: bodyScroll.contentY > 2
                    color: Theme.border
                }

                NumberAnimation {
                    id: scrollAnim
                    target: bodyScroll
                    property: "contentY"
                    duration: Theme.durMove
                    easing.type: Theme.easeEnter
                }
                // The wheel is ScrollFeel's, as in every view (it moved 3x
                // the notch here, dogfood 2026-10-20).

                ColumnLayout {
                    id: bodyCol
                    // A reading column: lines stop at `pageWidth` however
                    // wide the window is.
                    x: root.singlePane ? Theme.spLg
                        : bodyScroll.width < Theme.px(600) ? Theme.sp2xl : Theme.px(root.quiet ? 48 : 40)
                    y: root.pageTop + (root.quiet ? Theme.spSm : 0)
                    width: Math.max(0, Math.min(bodyScroll.width - x - (root.singlePane ? Theme.spLg : Theme.sp3xl), root.pageWidth))
                    spacing: 0

                    // Results occupy a separate view above this page in the item tree.

                    // Every section, one on screen at a time (the picked
                    // one), in the order of SettingsIndex.SECTIONS
                    // (tst_SettingsPage checks).
                    // Declared one by one, not by a Repeater: a delegate is no
                    // QObject child of the page, and the dialogs inside the
                    // sections could not be found from it.
                    PageBlock { sectionId: "general" }
                    PageBlock { sectionId: "appearance" }
                    PageBlock { sectionId: "tasks" }
                    PageBlock { sectionId: "calendar" }
                    PageBlock { sectionId: "notifications" }
                    PageBlock { sectionId: "safety" }
                    PageBlock { sectionId: "shortcuts" }
                    PageBlock { sectionId: "integrations" }
                    PageBlock { sectionId: "git" }
                    PageBlock { sectionId: "network" }
                    PageBlock { sectionId: "data" }
                    PageBlock { sectionId: "language" }
                    PageBlock { sectionId: "help" }
                    PageBlock { sectionId: "about" }
                }
            }
        }
    }

    // The page of a section, by id.
    function _pageFor(id) {
        if (id === "general")       return sectionGeneral;
        if (id === "appearance")    return sectionAppearance;
        if (id === "language")      return sectionLanguage;
        if (id === "notifications") return sectionNotifications;
        if (id === "safety")        return sectionSafety;
        if (id === "calendar")      return sectionCalendar;
        if (id === "tasks")         return sectionTasks;
        if (id === "shortcuts")     return sectionShortcuts;
        if (id === "integrations")  return sectionIntegrations;
        if (id === "git")           return sectionGit;
        if (id === "network")       return sectionNetwork;
        if (id === "data")          return sectionData;
        if (id === "help")          return sectionHelp;
        if (id === "about")         return sectionAbout;
        return null;
    }
    function _blocks() {
        const out = [];
        for (let i = 0; i < bodyCol.children.length; i++) {
            const it = bodyCol.children[i];
            if (it && it.sectionId !== undefined) out.push(it);
        }
        return out;
    }
    function _blockFor(id) {
        const list = _blocks();
        for (let i = 0; i < list.length; i++)
            if (list[i].sectionId === id) return list[i];
        return null;
    }

    // ── One section on screen ─────────────────────────────────────────
    // The nav picks the page; a new page starts at its top.
    onActiveSectionChanged: {
        Qt.callLater(root._revealNavActive);
        _scrollToSection(activeSection);
        if (searching || _markedSection) Qt.callLater(root._applySearchMarks);
    }
    function _scrollToSection(id) {
        if (!_blockFor(id)) return;
        _loadThrough(id);
        scrollAnim.stop();
        bodyScroll.contentY = 0;
    }
    // The page of the section in the list: its first control takes the
    // keyboard (Enter or → on the list).
    function enterPage() {
        const b = _blockFor(activeSection);
        if (!b) return false;
        b.load();
        const f = b.nextItemInFocusChain(true);
        if (!f || !_isInside(f, b)) return false;
        f.forceActiveFocus(Qt.TabFocusReason);
        return true;
    }
    // Back on the list, on the section in view (Esc in the page).
    function focusNavActive() {
        if (root.singlePane && !root.sectionsOpen) {
            sectionButton.forceActiveFocus(Qt.TabFocusReason);
            return true;
        }
        for (let i = 0; i < navRep.count; i++) {
            const it = navRep.itemAt(i);
            if (it && it.visible && it.objectName === "settings-nav-" + root.activeSection) {
                it.forceActiveFocus(Qt.TabFocusReason);
                return true;
            }
        }
        const link = _navLinkClick("settings-nav-" + activeSection + "-click");
        if (link && link.visible) {
            link.forceActiveFocus(Qt.TabFocusReason);
            return true;
        }
        settingsSearch.forceActiveFocus();
        return true;
    }
    function _selectSection(id, enter) {
        _cancelReveal();
        if (enter) sectionsOpen = false;
        if (searching) {
            resultScope = id;
            searchDetail = false;
            if (enter && resultRows.length) resultsList.forceActiveFocus(Qt.TabFocusReason);
        } else {
            activeSection = id;
            if (enter) enterPage();
        }
    }

    function backToResults() {
        _cancelReveal();
        searchDetail = false;
        if (resultRows.length) resultsList.forceActiveFocus(Qt.TabFocusReason);
        else settingsSearch.forceActiveFocus();
    }

    function _cancelReveal() {
        _reveal = null;
        revealSettle.stop();
        scrollAnim.stop();
    }

    // The meeting chimes' moments (APP-178): up to three whole minutes from 1
    // to 120, latest first — the order the C++ side reads them in.
    function parseChimeMinutes(text) {
        const out = [];
        for (const part of String(text).split(",")) {
            const m = parseInt(part.trim(), 10);
            if (m >= 1 && m <= 120 && out.indexOf(m) < 0) out.push(m);
        }
        out.sort((a, b) => b - a);
        return out.slice(0, 3);
    }
    function chimeMinutesText(list) {
        return (Array.isArray(list) && list.length > 0 ? list : [15, 10, 5]).join(", ");
    }

    // Quiet hours are stored as HH:mm, which is all the C++ side parses.
    readonly property var _hhmmRe: /^([01]?[0-9]|2[0-3]):[0-5][0-9]$/
    function _hhmm(t) {
        const m = /^(\d{1,2}):(\d{2})$/.exec(String(t).trim());
        return m ? m[1].padStart(2, "0") + ":" + m[2] : t;
    }

    // ── Settings search + keyboard nav ─────────────────────────────────
    function _sectionMatches(sec) {
        return !searching || (searchCounts[sec.id] || 0) > 0;
    }
    function _openFirstMatch() {
        return searching ? _openResult(0) : enterPage();
    }
    function _openResult(index) {
        if (!resultRows[index]) return false;
        resultsList.currentIndex = index;
        return revealItem(resultRows[index]);
    }
    // Only show values from switches, pickers and sliders. Text fields
    // (including credentials and personal information) stay on their page.
    function _resultValue(entry) {
        if (entry.kind !== "row") return "";
        if (entry.key === "settings.cal.workHours")
            return AppController.eventHourLabel(AppController.workdayStart) + " – "
                 + AppController.eventHourLabel(AppController.workdayEnd);
        const section = _blockFor(entry.section);
        if (!section || !section.loaded) return "";
        const row = _findSettingItem(entry, true);
        if (!row || !_isRow(row)) return "";
        if (entry.provider && !root._get("integrations", entry.provider, {}).connected) return "";
        if (row.options) {
            const opt = row.options.find(o => String(o.value) === String(row.value));
            return opt ? opt.label : "";
        }
        if (typeof row.checked === "boolean") return I18n.t(row.checked ? "settings.on" : "settings.off");
        if (typeof row.unit === "string") return Math.round(row.value) + row.unit;
        return "";
    }

    function revealItem(item) {
        if (!item) return false;
        if (item.kind === "action") {
            if (["profile.open", "workspace.customize", "app.report"].indexOf(item.command) < 0) return false;
            _cancelReveal();
            root.actionRequested(item.command);
            return true;
        }
        _indexWanted = true;
        const entry = _trackerDestination(_indexEntry(item));
        // Select the provider before constructing the section. Otherwise a
        // deep link to GitLab also opens the first configured account.
        if (item.section === "integrations") {
            if (entry.provider) pickedTracker = entry.provider;
            else if (entry.objectName && entry.objectName.startsWith("int-card-"))
                pickedTracker = entry.objectName.slice("int-card-".length);
        }
        if (entry.kind === "key") {
            const filter = _findChildByName(_blockFor("shortcuts"), "settings-keys-search");
            if (filter && filter.text.length) filter.clear();
        }
        if (!openSection(item.section)) return false;
        if (item.kind === "section") {
            enterPage();
            return true;
        }
        const target = item.focusName ? { section: item.section, objectName: item.focusName,
                                          provider: item.section === "integrations" ? pickedTracker : "" } : entry;
        _reveal = { entry: target, lastY: -1, steady: 0, ticks: 0 };
        revealSettle.restart();
        return true;
    }
    // The page lays out over the next frames; the target is measured each
    // frame and the scroll redone until its position has stopped moving.
    property var _reveal: null
    Timer {
        id: revealSettle
        interval: 16
        repeat: true
        onTriggered: root._revealStep()
    }
    function _revealStep() {
        const r = _reveal;
        if (!r) { revealSettle.stop(); return; }
        r.ticks++;
        const target = r.block ? _blockFor(r.block) : _revealTarget(r.entry);
        if (!target) {
            if (r.ticks > 120) {
                _cancelReveal();
                if (root.visible && r.entry && r.entry.section === activeSection) {
                    focusNavActive();
                    AppController.showToast(I18n.t("settings.jump.unavailable"));
                }
            }
            return;
        }
        const y = _scrollYFor(target);
        if (y !== r.lastY) {
            r.lastY = y;
            r.steady = 0;
            _scrollToItem(target);
        } else {
            r.steady++;
        }
        if ((r.ticks >= 10 && r.steady >= 3) || r.ticks > 120) {
            _reveal = null;
            revealSettle.stop();
            if (!r.block) _revealNow(r.entry);
        }
    }
    function _indexEntry(item) {
        for (let i = 0; i < searchIndex.length; i++) {
            const e = searchIndex[i];
            if (e.section !== item.section) continue;
            if (item.provider && e.provider && e.provider !== item.provider) continue;
            if ((item.id && e.id === item.id) || (!item.id && item.key && e.key === item.key))
                return item.provider && !e.provider ? Object.assign({}, e, {provider: item.provider}) : e;
        }
        return item;
    }
    // The label in the result and the row we reveal must refer to the
    // same provider. A search for CI from Jira, for example, must not
    // focus an unrelated control in Jira's sync group.
    function _trackerDestination(entry) {
        if (entry.section !== "integrations" || !entry.key) return entry;
        const options = root.visibleProviders.filter(p => entry.provider ? p.id === entry.provider
            : entry.key === "settings.trk.writeContent" ? AppController.trackerCanEditContent(p.id)
            : Idx.supportsSetting(p, entry.key));
        if (!options.length) return entry;
        const connected = options.filter(p => root._get("integrations", p.id, {}).connected === true);
        const available = connected.length ? connected : options;
        const tracker = available.find(p => p.id === root.pickedTracker) || available[0];
        return Object.assign({}, entry, {provider: tracker.id,
            addressedTitle: Idx.settingTitle(I18n, entry.key, entry.title, tracker.name)});
    }
    // The page item that shows `entry`: a SettingsRow by its label, a
    // SettingsGroup by its title, a card by its objectName or title text.
    function _findSettingItem(entry, rowsOnly = false) {
        let scope = _blockFor(entry.section) || bodyCol;
        if (entry.provider && entry.kind !== "card") {
            scope = _findChildByName(scope, "int-card-" + entry.provider);
            if (!scope) return null;
            if (entry.key === "settings.integrations.writeStatus")
                return _findChildByName(scope, "int-write-status-" + entry.provider);
        }
        if (entry.objectName && entry.objectName.length > 0)
            return _findChildByName(scope, entry.objectName);
        const text = entry.title || (entry.key ? I18n.t(entry.key) : "");
        if (!text) return null;
        let textHit = null;
        const walk = (it) => {
            const kids = it ? it.children : [];
            for (let i = 0; i < kids.length; i++) {
                const k = kids[i];
                if (!k) continue;
                if (k.objectName.startsWith("int-slot-") && !k.chosen) continue;
                if (_isRow(k) && k.label === text) return k;
                if (_isGroup(k) && k.title === text) return k;
                // Reading the search result's own text while resolving its
                // value can re-enter this binding during a section change.
                if (!rowsOnly && !textHit && k.text === text && k.visible) textHit = k;
                const sub = walk(k);
                if (sub) return sub;
            }
            return null;
        };
        return walk(scope) || textHit;
    }
    // Loaded sections expose these optional capabilities on different
    // controls, including text inputs, buttons and whole editor groups.
    function _previewHeight(control) { return control.settingsPreviewHeight || 0; }
    function _cancelEdit(control) {
        return typeof control.cancelSettingsEdit === "function" && control.cancelSettingsEdit();
    }
    function _isRow(it) { return it.hasLabel !== undefined && it.stackBelow !== undefined; }
    function _isGroup(it) { return it.framed !== undefined && it.danger !== undefined && it.rows !== undefined; }
    function _isFold(it) { return it.foldCount !== undefined && it.forced !== undefined; }

    // Reveal the switch that makes a conditional setting available.
    // Navigation must never change notification, proxy, or write policy.
    readonly property var _prerequisite: ({
        "settings.cal.lunchStart": "settings-lunch",
        "settings.cal.lunchEnd": "settings-lunch",
        "settings.notif.leadHours": "settings-notif-deadlines",
        "settings.notif.taskBlockLead": "settings-task-block-reminders",
        "settings.sound.volume": "settings-sound-enabled",
        "settings.notif.soundOnPing": "settings-sound-enabled",
        "settings.sound.meeting": "settings-sound-enabled",
        "settings.safety.immersionPassMeetings": "settings-safety-immersion",
        "settings.safety.endOfDayTime": "settings-safety-endOfDay",
        "settings.safety.staleDays": "settings-safety-endOfDay",
        "settings.safety.waitingDays": "settings-safety-waiting",
        "settings.net.proxyType": "settings-net-proxy-mode",
        "settings.net.proxyHost": "settings-net-proxy-mode",
        "settings.net.proxyPort": "settings-net-proxy-mode",
        "settings.net.proxyUser": "settings-net-proxy-mode",
        "settings.net.proxyPassword": "settings-net-proxy-mode",
        "settings.net.noProxy": "settings-net-proxy-mode",
        "settings.net.clientCertPassword": "settings-net-client-cert",
        "settings.sync.status": "settings-sync-remote",
        "settings.sync.files": "settings-sync-remote",
        "settings.sync.auto": "settings-sync-remote"
    })
    function _revealTarget(entry) {
        let target = _findSettingItem(entry);
        // A collapsed group can hide an otherwise available control.
        // Open the group before deciding whether the control needs a switch.
        for (let p = target; p; p = p.parent)
            if (_isFold(p)) p.forced = true;
        if (target && entry.key && (!target.visible || !target.enabled)) {
            const block = _blockFor(entry.section);
            let name = root._prerequisite[entry.key];
            if (entry.key === "settings.system.startMinimized")
                name = "settings-general-start-at-login";
            if (entry.key === "settings.sound.meetingMinutes") {
                const chime = _findChildByName(block, "settings-sound-meeting");
                name = chime && chime.visible ? chime.objectName : "settings-sound-enabled";
            }
            const prerequisite = name ? _findChildByName(block, name) : null;
            if (prerequisite && prerequisite.visible && prerequisite.enabled) target = prerequisite;
        }
        if (entry.section === "integrations" && entry.provider
                && (entry.kind !== "card" || String(entry.objectName || "").startsWith("status-map-"))) {
            const card = _findChildByName(_blockFor("integrations"), "int-card-" + entry.provider);
            if (!card || !card.visible) return null;
            if (!card.isConn) return card.searchField("") || card;
            if (target && !target.visible && entry.key && entry.key.startsWith("settings.int.review.") && !card.reviewsOn)
                return _findChildByName(card, "int-review-pull-" + entry.provider);
            if (target && target.objectName.startsWith("status-map-")) {
                if (!target.visible) return _findChildByName(card, "int-sync-" + entry.provider);
                target.userOpen = true;
                return _findChildByName(card, "status-map-toggle-" + entry.provider);
            }
            if (target && !target.visible && target.objectName.startsWith("int-connection-")) {
                const add = _findChildByName(card, "int-account-add-" + entry.provider);
                return add && add.visible ? add : card;
            }
        }
        // Restore a provider's form before measuring it. The field can be
        // inside manual settings even if OAuth is available in this build.
        if (target && entry.provider && typeof target.searchField === "function") {
            if (!target.visible) return null;
            target = target.searchField(entry.fieldKey || "") || target;
        }
        // A row shown only in some state: its nearest visible parent.
        while (target && !target.visible && target !== bodyCol) target = target.parent;
        return target && target !== bodyCol ? target : null;
    }
    function _revealNow(entry) {
        const target = _revealTarget(entry);
        if (!target) return;
        // A provider card's first button may start OAuth, change accounts
        // or forget a connection. A hidden row can likewise resolve to a
        // group containing unrelated actions. Focus the container instead.
        const neutral = _isGroup(target) || target.objectName.startsWith("int-card-")
            || ["settings.data.wipe", "settings.keys.resetAll", "att.cleanup.title"].indexOf(entry.key) >= 0;
        let f = neutral || target.activeFocusOnTab ? target : target.nextItemInFocusChain(true);
        if (f && f !== target && !_isInside(f, target)) f = null;
        if (f && f.visible && f.enabled) f.forceActiveFocus(Qt.TabFocusReason);
        else target.forceActiveFocus(Qt.TabFocusReason);
        _arrivedRow = searching && _isRow(target) ? target : null;
        _applySearchMarks();
        // Search already marks the row. A second pulse over the keyboard
        // focus ring and this mark makes the active control hard to read.
        if (target === _arrivedRow && target.searchMark > 0) return;
        if (typeof target.pulseArrival === "function") {
            target.pulseArrival();
        } else {
            const spot = target.objectName.startsWith("int-card-")
                ? _findChildByName(target, "int-card-header") || target : target;
            const p = spot.mapToItem(bodyScroll.contentItem, 0, 0);
            const pad = spot !== target ? Theme.spSm : 0;
            bodySpotlight.x = p.x - pad;
            bodySpotlight.y = p.y - pad;
            bodySpotlight.width = spot.width + 2 * pad;
            bodySpotlight.height = spot.height + 2 * pad;
            bodySpot.trigger();
        }
    }
    function _isInside(item, ancestor) {
        for (let p = item; p; p = p.parent)
            if (p === ancestor) return true;
        return false;
    }

    // Highlight the matching rows and dim the others while a search is on.
    property string _markedSection: ""
    property Item _arrivedRow: null
    function _applySearchMarks() {
        const q = Idx.norm(root.searchText);
        const current = q ? activeSection : "";
        if (!current && !_markedSection) return;
        const list = [];
        if (_markedSection && _markedSection !== current) list.push(_blockFor(_markedSection));
        if (current) list.push(_blockFor(current));
        _markedSection = current;
        for (let b = 0; b < list.length; b++) {
            const block = list[b];
            if (!block || !block.loaded) continue;
            const titles = {};
            let any = false;
            for (let i = 0; i < searchMatches.length; i++) {
                if (block.sectionId !== current || searchMatches[i].section !== current) continue;
                titles[searchMatches[i].title] = true;
                any = true;
            }
            const visit = (it, inMatchedGroup) => {
                const kids = it ? it.children : [];
                for (let i = 0; i < kids.length; i++) {
                    const k = kids[i];
                    if (!k) continue;
                    let grp = inMatchedGroup;
                    if (_isGroup(k)) grp = any && titles[k.title] === true;
                    if (_isRow(k)) {
                        const hit = any && (k === root._arrivedRow || titles[k.label] === true
                                            || Idx.textMatches(q, k.label, "") || Idx.textMatches(q, k.hint, ""));
                        k.searchMark = !any ? 0 : (hit ? 1 : (grp ? 0 : -1));
                    }
                    visit(k, grp);
                }
            };
            visit(block, false);
        }
    }
    onSearchTextChanged: {
        _cancelReveal();
        _arrivedRow = null;
        sectionsOpen = false;
        searchDetail = false;
        resultScope = "";
        if (settingsSearch.activeFocus && root.showResults) {
            resultsList.currentIndex = root.resultRows.length ? 0 : -1;
            resultsList.positionViewAtBeginning();
        }
        Qt.callLater(root._applySearchMarks);
    }
    onNavSelectionChanged: Qt.callLater(root._revealNavActive)
    onSearchingChanged: if (searching) _indexWanted = true
    readonly property int _navTabIndex: {
        let first = -1;
        // Over every section: the list's rows, then Help and About under it
        // (the same order, so a row's index is its section's).
        for (let i = 0; i < sections.length; i++) {
            if (!_sectionMatches(sections[i])) continue;
            if (sections[i].id === navSelection) return i;
            if (first < 0) first = i;
        }
        return first;
    }
    function _revealNavActive() {
        if (root.showResults && !root.navSelection) {
            navScroll.contentY = 0;
            return;
        }
        for (let i = 0; i < navRep.count; i++) {
            const it = navRep.itemAt(i);
            if (!it || it.objectName !== "settings-nav-" + root.navSelection) continue;
            root._keepVisible(navScroll, it);
            return;
        }
    }
    // Index `from` in the list, then Help (count) and About (count + 1)
    // under it; -2 means Help from About.
    function _focusNav(from, dir) {
        if (root.singlePane) root.sectionsOpen = true;
        const step = dir === -1 ? -1 : 1;
        const links = [_navLinkClick("settings-nav-help-click"), _navLinkClick("settings-nav-about-click")];
        if (from === -2) from = navRep.count;
        for (let i = from; i >= 0 && i < navRep.count + 2; i += step) {
            const it = i < navRep.count ? navRep.itemAt(i) : links[i - navRep.count];
            if (it && it.visible && (i < navRep.count || it.parent.visible)) {
                it.forceActiveFocus(Qt.TabFocusReason);
                return;
            }
        }
        if (root.searching && (step < 0 || from === -1)) {
            navScroll.contentY = 0;
            allAction.forceActiveFocus(Qt.TabFocusReason);
        } else if (step < 0) settingsSearch.forceActiveFocus(Qt.TabFocusReason);
    }
    function _navLinkClick(name) { return _findChildByName(navFooter, name); }

    // Opening Settings puts the caret in the search box, so typing finds a
    // setting right away; ↓ still walks the section list, Esc on an empty
    // box goes on to whatever Esc does around it.
    // Back within a minute: the row that had it (dogfood 2026-10-22 #4).
    function takeFocus() {
        const p = root._restoring;
        root._restoring = null;
        const f = p ? root._placeFocus : null;
        root._placeFocus = null;
        if (f && f.visible && root._isInside(f, root)) {
            f.forceActiveFocus(Qt.OtherFocusReason);
            root._applyScroll(p);
            return;
        }
        settingsSearch.forceActiveFocus();
    }
    // "/" or Ctrl+F from the list or a page: back to the search (a field
    // keeps its "/" as text).
    Keys.onPressed: (event) => {
        const focusItem = root.Window.activeFocusItem;
        const typing = !!(focusItem as TextInput) || !!(focusItem as TextEdit);
        if ((event.key === Qt.Key_F && (event.modifiers & Qt.ControlModifier))
                || (!typing && event.text === "/" && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier)))) {
            root.focusSearch();
            event.accepted = true;
        }
    }
    function focusSearch() {
        sectionsOpen = false;
        settingsSearch.forceActiveFocus();
        settingsSearch.selectAll();
    }

    // Deep link from the command palette ("Settings: Appearance").
    function openSection(id) {
        _cancelReveal();
        sectionsOpen = false;
        // The profile section is gone (DG-101); its old deep link opens the top.
        if (id === "profile") id = "appearance";
        for (let i = 0; i < sections.length; i++) {
            if (sections[i].id === id) {
                if (searching) searchDetail = true;
                if (activeSection === id) _scrollToSection(id);
                else activeSection = id;
                return true;
            }
        }
        return false;
    }

    // The guide ("С чего начать", also Ctrl K "welcome.replay"): the help
    // document in a reader over the page, scrolled to `anchor`.
    function openHelp(anchor) {
        helpReader.openAt(anchor || "");
    }

    function _scrollYFor(target) {
        const p = target.mapToItem(bodyCol, 0, 0);
        const maxY = Math.max(0, bodyScroll.contentHeight - bodyScroll.height);
        return Math.max(0, Math.min(Math.round(bodyCol.y + p.y - Theme.spMd), maxY));
    }
    function _scrollToItem(target) {
        const newY = _scrollYFor(target);
        scrollAnim.from = bodyScroll.contentY;
        scrollAnim.to = newY;
        scrollAnim.restart();
    }

    function _findChildByName(parentItem, name) {
        if (!parentItem) return null;
        const kids = parentItem.children;
        for (let i = 0; i < kids.length; i++) {
            const k = kids[i];
            if (k && k.objectName === name) return k;
            const sub = _findChildByName(k, name);
            if (sub) return sub;
        }
        return null;
    }

    // ── Reusable controls ─────────────────────────────────────────────

    // One section's page: its title, one line under it, the groups. Only
    // the picked section's is on screen (dogfood 2026-10-21).
    component PageBlock: ColumnLayout {
        id: block
        property string sectionId: ""
        readonly property var meta: root._sectionMeta(block.sectionId) || ({ title: "", sub: "" })
        readonly property string profileName: {
            if (block.sectionId !== "tasks") return "";
            const profile = AppController.profiles.find(p => p.id === AppController.activeProfileId);
            return profile ? String(profile.name || "") : "";
        }
        readonly property bool compactTasks: block.sectionId === "tasks" && block.width < Theme.px(480)
        // A heading of its own where the sheet names the block differently
        // from the nav ("Слежение за Git"), or adds to it (the profile).
        readonly property string heading: {
            const key = "settings.section." + block.sectionId + ".heading";
            if (I18n.tLang("en", key) === key) return block.meta.title;
            return I18n.t(key).replace("%1", block.profileName);
        }
        readonly property bool current: root.activeSection === block.sectionId
        objectName: "settings-block-" + block.sectionId
        visible: block.current
        onCurrentChanged: {
            if (current && !Theme.reducedMotion) {
                blockEnter.restart();
            } else {
                blockEnter.stop();
                block.opacity = 1;
                blockShift.y = 0;
            }
        }
        transform: Translate { id: blockShift }
        ParallelAnimation {
            id: blockEnter
            NumberAnimation { target: block; property: "opacity"; from: 0; to: 1; duration: Theme.durPop; easing.type: Theme.easeEnter }
            NumberAnimation { target: blockShift; property: "y"; from: Theme.spXs; to: 0; duration: Theme.durPop; easing.type: Theme.easeEnter }
        }
        Layout.fillWidth: true
        spacing: 0

        // Esc in the page goes back to the list, on this section. Claimed
        // before the window's own Esc (a control reached with Tab hands the
        // keyboard to the view), which sent it to the search box; a control
        // that has a use for Esc (an open tip, a key being recorded) still
        // takes it first.
        Keys.onShortcutOverride: (event) => {
            if (event.key === Qt.Key_Escape && event.modifiers === Qt.NoModifier) event.accepted = true;
        }
        Keys.onEscapePressed: (event) => {
            if (!event.isAutoRepeat) root.escapeOut();
            event.accepted = true;
        }

        Text {
            objectName: "settings-page-heading-" + block.sectionId
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: block.compactTasks ? block.meta.title : block.heading
            color: Theme.text
            Accessible.role: Accessible.Heading
            font.family: Theme.fontDisplay
            font.pixelSize: root.shortPage ? Theme.fsDayTitleSmall : Theme.fsScreenTitle
            font.weight: Theme.fwHeading
            wrapMode: Text.Wrap
        }
        Text {
            Layout.fillWidth: true
            Layout.topMargin: Theme.spXs
            visible: text.length > 0
            // About: which build this is — "Стабильная 0.9.5" or
            // "Feature-сборка · abc1234 · 20 окт. 2026" (it said "stable" always).
            objectName: "settings-section-sub-" + block.sectionId
            textFormat: Text.PlainText
            text: block.compactTasks && block.profileName.length ? I18n.t("settings.trk.profile") + " · " + block.profileName
                : String(block.meta.sub).replace("%1", block.sectionId === "about" ? Brand.buildLine() : AppController.appVersion)
            color: Theme.textDim
            font.pixelSize: Theme.fsMd
            wrapMode: Text.Wrap
        }
        Item { Layout.preferredHeight: root.groupGap }

        Item {
            Layout.fillWidth: true
            // Not built yet: about a section's height, so the page below
            // does not jump much when it arrives.
            implicitHeight: blockLoader.item ? blockLoader.implicitHeight : Theme.px(420)
            Loader {
                id: blockLoader
                objectName: "settings-block-loader-" + block.sectionId
                anchors.fill: parent
                active: false
                // Built in one go (see _loadThrough), never incubated.
                asynchronous: false
                sourceComponent: root._pageFor(block.sectionId)
            }
        }
        readonly property bool loaded: blockLoader.status === Loader.Ready
        // Built before this returns (see _loadThrough).
        function load() {
            blockLoader.active = true;
        }
    }

    // The options of a row. Bold: a filled tray, the picked option on a
    // neutral fill in bold type. Quiet: lowercase words, the picked one in an
    // outline pill. With `actions`, nothing is picked: each option is a
    // button (Изменить, Подключить, открыть).
    component SegControl: Item {
        id: seg
        property var options: []        // [{value,label,keepCase?}] or [string]
        property string value: ""
        property bool actions: false
        // Основное's cards (mockup 5A): equal outlined pills across the
        // card; the picked one filled, in an accent outline.
        property bool pills: false
        property bool equalWidth: false
        property string name: ""        // objectName prefix of the options
        property string accessibleName: ""
        signal picked(string value)
        function _valueAt(i) {
            const o = seg.options[i];
            return typeof o === "string" ? o : o.value;
        }
        function _step(dir) {
            const n = seg.options.length;
            if (n === 0) return;
            let cur = 0;
            for (let i = 0; i < n; i++) if (seg._valueAt(i) === seg.value) cur = i;
            seg.picked(seg._valueAt(Math.max(0, Math.min(n - 1, cur + dir))));
        }
        // Measure the actual labels again on zoom and language changes.
        // The layout's own implicit size depends on its column count.
        readonly property int inset: root.quiet || seg.pills ? 0 : Theme.sp2xs
        readonly property int gap: seg.pills ? Theme.spSm : root.quiet ? Theme.spXs : Theme.sp2xs
        readonly property int optionPad: seg.pills ? Theme.spMd : Theme.px(root.quiet ? 10 : 12)
        readonly property var labelWidths: {
            const widths = [];
            for (let i = 0; i < segChoices.count; ++i) {
                const button = segChoices.itemAt(i);
                if (button) widths.push(button.implicitWidth - 2 * optionPad);
            }
            return widths;
        }
        readonly property real natural: {
            const widths = equalWidth && labelWidths.length
                ? Math.max(...labelWidths) * labelWidths.length : labelWidths.reduce((total, w) => total + w, 0);
            return widths + labelWidths.length * 2 * optionPad + Math.max(0, options.length - 1) * gap + 2 * inset;
        }
        readonly property bool vertical: options.length > 1 && width > 0 && width + 1 < natural
        readonly property bool wrap: width > 0 && labelWidths.some(w => w + 2 * (Theme.spSm + inset) > width)
        implicitWidth: natural
        implicitHeight: (vertical ? options.length : 1) * Theme.px(wrap ? 46 : seg.pills ? 34 : root.quiet ? 28 : 30)
            + (vertical ? (options.length - 1) * gap : 0)
        // A picker is one tab stop that ←/→ move through, like a radio
        // group; a row of buttons gives each its own.
        activeFocusOnTab: !seg.actions
        Accessible.role: Accessible.RadioButton
        Accessible.name: seg.accessibleName
        Keys.onLeftPressed: if (!seg.actions) seg._step(-1)
        Keys.onRightPressed: if (!seg.actions) seg._step(1)
        Keys.onUpPressed: event => { if (seg.vertical && !seg.actions) seg._step(-1); else event.accepted = false; }
        Keys.onDownPressed: event => { if (seg.vertical && !seg.actions) seg._step(1); else event.accepted = false; }
        Rectangle {
            anchors.fill: parent
            visible: !root.quiet && !seg.pills
            radius: Theme.radiusMd
            color: Theme.panel
        }
        FocusRing { visible: seg.activeFocus }
        GridLayout {
            id: segInner
            uniformCellWidths: seg.equalWidth
            anchors.fill: parent
            anchors.margins: seg.inset
            columns: seg.vertical ? 1 : Math.max(1, seg.options.length)
            columnSpacing: seg.gap
            rowSpacing: seg.gap
            Repeater {
                id: segChoices
                model: seg.options
                delegate: Rectangle {
                    id: segOpt
                    required property var modelData
                    readonly property string v: typeof modelData === "string" ? modelData : modelData.value
                    readonly property string l: root.opt(typeof modelData === "string" ? modelData : modelData.label,
                                                         typeof modelData !== "string" && modelData.keepCase === true)
                    readonly property bool sel: !seg.actions && segOpt.v === seg.value
                    objectName: seg.name.length > 0 ? seg.name + "-" + segOpt.v : ""
                    Layout.fillHeight: true
                    // Allow a longer label such as "Как в системе" its
                    // natural share before distributing spare space.
                    Layout.fillWidth: seg.pills || seg.vertical
                    implicitWidth: Math.ceil(segTxt.implicitWidth) + 2 * seg.optionPad
                    radius: Theme.radiusMd
                    color: seg.pills ? (segOpt.sel ? Theme.panel3 : segMA.hovered ? Theme.panel2 : "transparent")
                         : root.quiet ? "transparent"
                         : segOpt.sel ? Theme.borderStrong
                         : segMA.hovered ? Theme.panel2 : "transparent"
                    border.width: root.quiet || seg.pills ? 1 : 0
                    border.color: seg.pills ? (segOpt.sel ? Theme.accentStrong : Theme.borderStrong)
                                : segOpt.sel ? Theme.fieldBorder : "transparent"
                    Text {
                        id: segTxt
                        anchors.centerIn: parent
                        width: Math.min(Math.ceil(implicitWidth), Math.max(1, segOpt.width - 2 * Theme.spSm))
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: segOpt.l
                        color: segOpt.sel || segMA.hovered ? Theme.text
                             : seg.pills ? Theme.textMuted
                             : root.quiet ? Theme.textDim : Theme.textMuted
                        font.pixelSize: root.quiet || seg.pills ? Theme.fsMd : Theme.fsSm
                        font.weight: segOpt.sel && !root.quiet && !seg.pills ? Theme.fwHeading : Theme.fwBody
                    }
                    ClickArea {
                        id: segMA
                        objectName: segOpt.objectName.length > 0 ? segOpt.objectName + "-click" : ""
                        // A lone button says what it is for ("Экспорт"), not
                        // only "Открыть".
                        label: seg.actions && seg.options.length === 1 && seg.accessibleName.length > 0
                               ? seg.accessibleName + ": " + segOpt.l : segOpt.l
                        showTip: segTxt.truncated
                        activeFocusOnTab: seg.actions
                        role: seg.actions ? Accessible.Button : Accessible.RadioButton
                        checkable: !seg.actions
                        checked: segOpt.sel
                        onActivated: seg.picked(segOpt.v)
                    }
                }
            }
        }
    }

    // What a setting is set to, quietly at the row's right with a small dim
    // chevron (mockup 21, dogfood 2026-10-22): a click, Enter or Space opens
    // the options in an AppMenu with the current one checked; Up / Down move,
    // Enter picks, Esc closes and gives the keyboard back to the row. A
    // single option (the working hours) is run at once, without a menu.
    component ValueItem: AppMenuItem {
        required property int index
    }
    component ValueMenu: Item {
        id: vm
        property var options: []        // [{value,label,keepCase?}] or [string]
        property var value: ""
        property string name: ""        // objectName prefix: <name>-value, <name>-<option>
        property string accessibleName: ""
        // A time or a number in the code face ("09:00 – 19:00").
        property bool mono: false
        // What the value reads as, when not the picked option's own label.
        property string display: ""
        signal picked(var value)
        function _valueAt(i) {
            const o = vm.options[i];
            // During a list shrink a delegate can outlive its option for a binding pass.
            if (o === undefined || o === null) return undefined;
            return typeof o === "string" ? o : o.value;
        }
        function _labelAt(i) {
            const o = vm.options[i];
            if (o === undefined || o === null) return "";
            return root.opt(typeof o === "string" ? o : o.label, typeof o !== "string" && o.keepCase === true);
        }
        readonly property int current: {
            for (let i = 0; i < vm.options.length; i++)
                if (String(vm._valueAt(i)) === String(vm.value)) return i;
            return -1;
        }
        readonly property string text: vm.display.length > 0 ? vm.display
                                       : vm.current >= 0 ? vm._labelAt(vm.current) : ""
        readonly property alias menu: vmMenu
        function open() {
            if (vm.options.length === 0) return;
            if (vm.options.length === 1) { vm.picked(vm._valueAt(0)); return; }
            vmMenu.popup(vm, vm.width - vmMenu.width, vm.height + Theme.spXs);
        }
        objectName: vm.name.length > 0 ? vm.name + "-value" : ""
        readonly property real caretWidth: vmArrow.visible ? vmArrow.width + Theme.spXs : 0
        implicitWidth: Math.ceil(vmText.implicitWidth) + caretWidth
        implicitHeight: Math.max(Theme.px(22), vmRow.implicitHeight)
        activeFocusOnTab: true
        Accessible.role: Accessible.ComboBox
        Accessible.name: vm.accessibleName.length > 0 ? vm.accessibleName + ": " + vm.text : vm.text
        Accessible.onPressAction: vm.open()
        Keys.onReturnPressed: event => { if (!event.isAutoRepeat) vm.open(); }
        Keys.onEnterPressed: event => { if (!event.isAutoRepeat) vm.open(); }
        Keys.onSpacePressed: event => { if (!event.isAutoRepeat) vm.open(); }
        FocusRing { radius: Theme.radiusSm + 3 }
        Row {
            id: vmRow
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.spXs
            Text {
                id: vmText
                objectName: vm.name.length > 0 ? vm.name + "-text" : ""
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(Math.ceil(implicitWidth), Math.max(1, vm.width - vm.caretWidth))
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                text: vm.text
                color: vmMA.containsMouse || vmMenu.visible ? Theme.text : Theme.textMuted
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                font.family: vm.mono ? Theme.fontMono : Theme.fontUi
                font.features: Theme.tabularNums
                font.pixelSize: vm.mono ? Theme.fsSm : Theme.fsMd
            }
            Icon {
                id: vmArrow
                visible: vm.options.length > 1
                anchors.verticalCenter: parent.verticalCenter
                name: "chevron-down"
                size: Theme.iconSize - 4
                color: Theme.textDim
            }
        }
        MouseArea {
            id: vmMA
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: vm.open()
        }
        AppMenu {
            id: vmMenu
            objectName: vm.name.length > 0 ? vm.name + "-menu" : ""
            // Esc hands the keyboard back to the row; a press on something
            // else leaves it where that press put it.
            onClosed: Qt.callLater(vm._refocus)
            // The cursor starts on the current value, with the keyboard.
            onOpened: {
                vmMenu.currentIndex = Math.max(0, vm.current);
                const it = vmMenu.itemAt(vmMenu.currentIndex);
                if (it) it.forceActiveFocus(Qt.TabFocusReason);
            }
            // By count, not by the options: a list rebuilt with the same
            // length (a setting written elsewhere) keeps its rows and their
            // order; each row reads its option by index.
            Instantiator {
                model: vm.options.length
                delegate: ValueItem {
                    id: vmItem
                    readonly property var choice: vm._valueAt(vmItem.index)
                    objectName: vm.name.length > 0 && vmItem.choice !== undefined ? vm.name + "-" + String(vmItem.choice) : ""
                    text: vm._labelAt(vmItem.index)
                    checkable: true
                    checked: vmItem.index === vm.current
                    onTriggered: if (vmItem.choice !== undefined) vm.picked(vmItem.choice)
                }
                // In index order whatever order they arrive in.
                onObjectAdded: (index, object) => {
                    let at = 0;
                    for (let i = 0; i < vmMenu.count; i++) {
                        const it = vmMenu.itemAt(i) as ValueItem;
                        if (it && it.index < index) at = i + 1;
                    }
                    vmMenu.insertItem(at, object);
                }
                onObjectRemoved: (index, object) => vmMenu.removeItem(object)
            }
        }
        function _refocus() {
            if (!vm.visible) return;
            const w = vm.Window.window;
            const f = w ? w.activeFocusItem : null;
            // Nothing in the page took the keyboard: back to the value.
            if (!f || f === vm || !root._isInside(f, root) || root._isInside(f, vmMenu.contentItem))
                vm.forceActiveFocus();
        }
    }

    // A row that picks one of a few values (SegRow keeps its name and its
    // value / options / selected for the callers). Two options that are
    // only on and off are a switch (mockup 21: "CI упал", "Звук"); the rest
    // show the value with its menu (ValueMenu).
    component SegRow: SettingsRow {
        id: segRow
        property var options: []
        property string value: ""
        signal selected(string value)
        // The "on" value when the options are a plain on / off; "" else.
        readonly property string switchOnValue: root._onOffValue(segRow.options)
        readonly property bool asSwitch: segRow.switchOnValue.length > 0
        readonly property string offValue: segRow.switchOnValue === "on" ? "off" : segRow.switchOnValue === "yes" ? "no" : ""
        readonly property bool checked: segRow.asSwitch && segRow.value === segRow.switchOnValue
        function toggle() { segRow.selected(segRow.checked ? segRow.offValue : segRow.switchOnValue); }
        minor: segRow.asSwitch
        clickable: segRow.asSwitch
        onClicked: segRow.toggle()
        activeFocusOnTab: segRow.asSwitch
        Accessible.role: segRow.asSwitch ? Accessible.CheckBox : Accessible.Grouping
        Accessible.name: segRow.label
        Accessible.description: segRow.hint
        Accessible.checked: segRow.checked
        function toggleKey(event) {
            event.accepted = segRow.asSwitch;
            if (segRow.asSwitch && !event.isAutoRepeat) segRow.toggle();
        }
        Keys.onSpacePressed: event => segRow.toggleKey(event)
        Keys.onReturnPressed: event => segRow.toggleKey(event)
        Keys.onEnterPressed: event => segRow.toggleKey(event)
        SwitchTrack {
            objectName: segRow.objectName.length > 0 ? segRow.objectName + "-switch" : ""
            visible: segRow.asSwitch
            checked: segRow.checked
            FocusRing { target: segRow; radius: 13 }
        }
        ValueMenu {
            visible: !segRow.asSwitch
            options: segRow.options
            value: segRow.value
            name: segRow.objectName
            accessibleName: segRow.label
            onPicked: (v) => segRow.selected(String(v))
        }
    }

    // A row with buttons in the place of options (Изменить, Подключить).
    component ActRow: SettingsRow {
        id: actRow
        property var actions: []        // [{value,label}]
        signal triggered(string value)
        SegControl {
            Layout.maximumWidth: actRow.width
            options: actRow.actions
            actions: true
            name: actRow.objectName
            accessibleName: actRow.label
            onPicked: (v) => actRow.triggered(v)
        }
    }

    // A paragraph inside a group: full width, secondary colour, its own row.
    component NoteRow: SettingsRow {
        id: noteRow
        property string text: ""
        property color textColor: Theme.textDim
        fillControl: true
        separator: false
        Text {
            Layout.fillWidth: true
            text: noteRow.text
            color: noteRow.textColor
            font.pixelSize: Theme.fsSm
            lineHeight: 1.15
            wrapMode: Text.WordWrap
            textFormat: Text.StyledText
        }
    }

    component SwitchRow: SettingsRow {
        id: switchRow
        minor: true
        property bool checked: false
        signal toggled(bool checked)
        // The whole row toggles, not just the switch.
        clickable: true
        onClicked: switchRow.toggled(!switchRow.checked)
        activeFocusOnTab: true
        Accessible.role: Accessible.CheckBox
        Accessible.name: switchRow.label
        Accessible.description: switchRow.hint
        Accessible.checked: switchRow.checked
        Keys.onSpacePressed: e => { if (!e.isAutoRepeat) switchRow.toggled(!switchRow.checked); }
        Keys.onReturnPressed: e => { if (!e.isAutoRepeat) switchRow.toggled(!switchRow.checked); }
        Keys.onEnterPressed: e => { if (!e.isAutoRepeat) switchRow.toggled(!switchRow.checked); }

        // The app's one switch (SwitchTrack, mockup 5A): the accent track
        // and a dark knob when on, a hairline when off.
        SwitchTrack {
            objectName: switchRow.objectName.length > 0 ? switchRow.objectName + "-switch" : ""
            checked: switchRow.checked
            FocusRing { target: switchRow; radius: 13 }
        }
    }

    component SliderRow: SettingsRow {
        id: sliderRow
        property string unit: ""
        property real min: 0
        property real max: 100
        property real step: 1
        property real value: 0
        signal moved(real value)
        signal released()
        Slider {
            id: sliderCtl
            Layout.preferredWidth: Theme.px(200)
            Layout.fillWidth: sliderRow.stacked
            from: sliderRow.min; to: sliderRow.max; stepSize: sliderRow.step
            value: sliderRow.value
            onMoved: sliderRow.moved(value)
            onPressedChanged: if (!pressed) sliderRow.released()
            focusPolicy: Qt.StrongFocus
            Accessible.name: sliderRow.label
            Accessible.description: sliderRow.hint
            background: Rectangle {
                x: sliderCtl.leftPadding; y: sliderCtl.topPadding + sliderCtl.availableHeight / 2 - 2
                implicitWidth: 200; implicitHeight: 4
                width: sliderCtl.availableWidth; height: implicitHeight
                radius: 2
                color: Theme.panel3
                Rectangle {
                    width: sliderCtl.visualPosition * parent.width
                    height: parent.height; radius: 2; color: root.quiet ? Theme.textDim : Theme.accent
                }
            }
            handle: Rectangle {
                x: sliderCtl.leftPadding + sliderCtl.visualPosition * (sliderCtl.availableWidth - width)
                y: sliderCtl.topPadding + sliderCtl.availableHeight / 2 - height / 2
                width: 14; height: 14; radius: 7
                color: Theme.knob
                border.color: sliderCtl.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.border
                border.width: sliderCtl.activeFocus ? 2 : 1
            }
        }
        Text {
            Layout.preferredWidth: Math.max(Theme.px(56), Math.ceil(implicitWidth))
            horizontalAlignment: Text.AlignRight
            textFormat: Text.PlainText
            text: Math.round(sliderRow.value) + sliderRow.unit
            color: Theme.text
            font.family: Theme.fontUi
            font.features: Theme.tabularNums
            font.pixelSize: Theme.fsSm
        }
    }

    // What is changed rarely (DG-090): the last card of a section,
    // "Тонкая настройка", folded to one line that says what is inside and
    // how much ("Отложить, мелодии, сводки — 7 настроек", dogfood
    // 2026-10-21). Revealing a result opens just its enclosing fold.
    //
    // The card is drawn behind the head and the rows by the head itself, so
    // the head and the rows stay the fold's own children (tests and the
    // reveal walk `parent`).
    component MoreBlock: ColumnLayout {
        id: more
        property bool userOpen: false
        // Opened for a reveal, until the user folds it again.
        property bool forced: false
        readonly property bool open: more.userOpen || more.forced
        // How many settings it holds that can be on screen now.
        property int foldCount: 0
        // The section it belongs to (the remembered state's key).
        property string foldId: ""
        // What is inside, in a few words; by default the section's own
        // "settings.more.sum.<section>".
        property string summary: {
            const key = "settings.more.sum." + more.foldId;
            return more.foldId.length > 0 && I18n.tLang("en", key) !== key ? I18n.t(key) : "";
        }
        // A group inside draws no second card.
        readonly property bool _settingsCard: true
        readonly property int hpad: Theme.sp2xl
        readonly property int vpad: Theme.spXs
        default property alias content: moreCol.data
        Layout.fillWidth: true
        spacing: 0
        function _section() {
            for (let p = more.parent; p; p = p.parent) {
                const page = p as PageBlock;
                if (page) return page.sectionId;
            }
            return "";
        }
        function toggle() {
            const next = !more.open;
            more.forced = false;
            more.userOpen = next;
            if (more.foldId.length > 0) {
                const folds = Object.assign({}, root.settings.settingsFolds || {});
                if (next) folds[more.foldId] = true; else delete folds[more.foldId];
                const all = Object.assign({}, root.settings);
                all.settingsFolds = folds;
                root.settings = all;
                root._persistNow();
            }
        }
        // Counted with the fold shown for a moment: a row that hides itself
        // (the volume while the sound is off) does not count.
        function recount() {
            const was = moreCol.visible;
            if (!was) moreCol.visible = true;
            let n = 0;
            const walk = (it) => {
                const kids = it ? it.children : [];
                for (let i = 0; i < kids.length; i++) {
                    const k = kids[i];
                    if (!k || !k.visible) continue;
                    if (root._isRow(k)) {
                        if (k.label.length > 0 && k.countsAsSetting !== false) n++;
                        continue;
                    }
                    walk(k);
                }
            };
            walk(moreCol);
            if (!was) moreCol.visible = Qt.binding(() => more.open);
            more.foldCount = n;
        }
        // Off its page every row reads hidden: counted again when the page
        // comes on screen.
        onVisibleChanged: if (more.visible) Qt.callLater(more.recount)
        Component.onCompleted: {
            more.foldId = more._section();
            more.userOpen = !!(root.settings.settingsFolds && root.settings.settingsFolds[more.foldId]);
            Qt.callLater(more.recount);
        }
        Connections {
            target: AppController
            function onAppSettingsJsonChanged() { Qt.callLater(more.recount); }
        }
        Text {
            objectName: "settings-more-title"
            Layout.fillWidth: true
            Layout.leftMargin: Theme.spXs
            Layout.bottomMargin: Theme.spSm
            textFormat: Text.PlainText
            text: I18n.t("settings.more.title")
            color: Theme.textDim
            font.pixelSize: Theme.fsSm
            font.weight: Theme.fwTitle
            elide: Text.ElideRight
        }
        // The card's one line: what is inside, how much, and the chevron.
        Item {
            id: moreHead
            objectName: "settings-more-toggle"
            readonly property alias text: moreText.text
            Layout.fillWidth: true
            implicitHeight: moreRow.implicitHeight + 2 * Theme.px(12) + 2 * more.vpad
            // The card, behind the head and the open rows under it.
            Rectangle {
                objectName: "settings-more-card"
                z: -1
                width: more.width
                height: more.height - moreHead.y
                radius: Theme.radiusXl
                color: moreMA.hovered ? Theme.surfaceCardHover : Theme.surfaceCard
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                border.width: 1
                border.color: Theme.cardBorder
            }
            RowLayout {
                id: moreRow
                x: more.hpad
                width: parent.width - 2 * more.hpad
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.spMd
                Text {
                    id: moreText
                    objectName: "settings-more-text"
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: {
                        const n = more.foldCount > 0 ? I18n.count(more.foldCount, "settings.more.n") : "";
                        const s = more.summary.length > 0 && n.length > 0 ? more.summary + " — " + n
                                : more.summary.length > 0 ? more.summary : n;
                        return s.length > 0 ? s : I18n.t("settings.more.open");
                    }
                    color: moreMA.hovered ? Theme.text : Theme.textMuted
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    font.pixelSize: Theme.fsMd
                    wrapMode: Text.Wrap
                }
                Icon {
                    name: "chevron-down"
                    size: Theme.iconSize - 2
                    color: moreText.color
                    rotation: more.open ? 180 : 0
                    Behavior on rotation { NumberAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                }
            }
            ClickArea {
                id: moreMA
                objectName: "settings-more-click"
                label: moreText.text
                showTip: false
                role: Accessible.CheckBox
                checkable: true
                checked: more.open
                Keys.onRightPressed: if (!more.open) more.toggle()
                Keys.onLeftPressed: if (more.open) more.toggle()
                onActivated: more.toggle()
            }
        }
        ColumnLayout {
            id: moreCol
            // The last row here draws no hairline (SettingsRow).
            readonly property bool _cardRows: true
            visible: more.open
            onVisibleChanged: {
                if (visible && !Theme.reducedMotion) {
                    moreFade.restart();
                } else {
                    moreFade.stop();
                    moreCol.opacity = 1;
                }
            }
            NumberAnimation { id: moreFade; target: moreCol; property: "opacity"; from: 0; to: 1; duration: Theme.durPop; easing.type: Theme.easeEnter }
            Layout.fillWidth: true
            Layout.leftMargin: more.hpad
            Layout.rightMargin: more.hpad
            Layout.bottomMargin: more.vpad
            spacing: 0
            // A hairline between the head and the rows.
            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }
        }
    }

    // A card on Основное: a title, an optional control at its right
    // (`trailing`), and what it holds under them.
    component GeneralCard: Rectangle {
        id: card
        property string title: ""
        property string section: ""
        default property alias content: cardCol.data
        property alias trailing: trailSlot.data
        // Two equal halves in the grid: the same preferred width for both.
        Layout.fillWidth: true
        Layout.preferredWidth: Theme.px(300)
        Layout.alignment: Qt.AlignTop
        readonly property real verticalInset: root.shortPage ? Theme.spLg : Theme.sp2xl
        implicitHeight: cardCol.implicitHeight + 2 * verticalInset
        // The same card as every group of the page.
        radius: Theme.radiusXl
        color: Theme.surfaceCard
        border.width: 1
        border.color: Theme.cardBorder
        ColumnLayout {
            id: cardCol
            // Mockup 5A: 16px in from the card's edge.
            x: Theme.sp2xl
            y: card.verticalInset
            width: card.width - 2 * Theme.sp2xl
            spacing: root.shortPage ? Theme.spSm : Theme.spLg
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spMd
                Item {
                    Layout.fillWidth: true
                    implicitHeight: Math.max(Theme.px(24), cardTitle.implicitHeight)
                    Text {
                        id: cardTitle
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(0, parent.width - (sectionArrow.visible ? sectionArrow.width + Theme.spXs : 0))
                        textFormat: Text.PlainText
                        text: card.title
                        color: cardLink.hovered ? Theme.accent : Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        font.weight: Theme.fwTitle
                        wrapMode: Text.Wrap
                    }
                    Icon {
                        id: sectionArrow
                        visible: !!card.section
                        x: Math.min(cardTitle.width, cardTitle.paintedWidth) + Theme.spXs
                        anchors.verticalCenter: parent.verticalCenter
                        color: cardLink.hovered ? Theme.accent : Theme.textMuted
                        name: "chevron-right"
                        size: Theme.iconSize - 3
                    }
                    ClickArea {
                        id: cardLink
                        objectName: "settings-general-visit-" + card.section
                        visible: !!card.section
                        label: visible ? (root._sectionMeta(card.section) || {}).title || card.title : ""
                        onActivated: {
                            if (root.openSection(card.section)) Qt.callLater(root.enterPage);
                        }
                    }
                }
                Row {
                    id: trailSlot
                    spacing: Theme.spMd
                }
            }
        }
    }

    // A switch on its own (a card's corner): the track and knob of SwitchRow.
    component ToggleSwitch: SwitchTrack {
        id: tog
        property string label: ""
        signal toggled(bool checked)
        ClickArea {
            objectName: tog.objectName.length > 0 ? tog.objectName + "-click" : ""
            label: tog.label
            showTip: false
            role: Accessible.CheckBox
            checkable: true
            checked: tog.checked
            onActivated: tog.toggled(!tog.checked)
        }
    }

    // The working hours as a pill; a click opens the two ends. On Основное
    // and in Календарь alike.
    component WorkHoursRow: SettingsRow {
        id: hoursRow
        readonly property string _base: hoursRow.objectName.replace(/-hours$/, "")
        ValueMenu {
            mono: true
            name: hoursRow.objectName
            accessibleName: hoursRow.label
            value: "edit"
            options: [ ({ value: "edit", label: AppController.eventHourLabel(AppController.workdayStart) + " – " + AppController.eventHourLabel(AppController.workdayEnd), keepCase: true }) ]
            onPicked: hoursPopup.openUnder(hoursRow)
        }
        EditPopup {
            id: hoursPopup
            initialItem: startCombo
            RowLayout {
                spacing: Theme.spMd
                Text { text: I18n.t("settings.cal.workStart"); color: Theme.textMuted; font.pixelSize: Theme.fsSm }
                RowCombo {
                    id: startCombo
                    objectName: hoursRow._base + "-start"
                    label: I18n.t("settings.cal.workStart")
                    options: [6, 7, 8, 9, 10, 11, 12].map((h) => ({ value: h, label: AppController.eventHourLabel(h), keepCase: true }))
                    value: AppController.workdayStart
                    onChosen: (v) => AppController.workdayStart = Number(v)
                }
                Text { text: I18n.t("settings.cal.workEnd"); color: Theme.textMuted; font.pixelSize: Theme.fsSm }
                RowCombo {
                    objectName: hoursRow._base + "-end"
                    label: I18n.t("settings.cal.workEnd")
                    options: [14, 15, 16, 17, 18, 19, 20, 21, 22, 23].map((h) => ({ value: h, label: AppController.eventHourLabel(h), keepCase: true }))
                    value: AppController.workdayEnd
                    onChosen: (v) => AppController.workdayEnd = Number(v)
                }
            }
        }
    }

    // The configuration form and the one-time login form use the same
    // descriptor, including masking and accessible field names.
    component ProviderField: SettingsTextRow {
        required property var modelData
        required property string providerId
        readonly property string fieldKey: modelData.key
        fieldWidth: Math.max(Theme.px(236), Math.min(Theme.px(450), Math.round(width * .55)))
        minLabelWidth: Theme.px(148)
        label: Idx.fieldText(I18n, providerId, modelData, false, "") + (modelData.required ? " *" : "")
        placeholder: Idx.fieldText(I18n, providerId, modelData, true, "")
        mono: !!modelData.mono
        secret: !!modelData.secret || fieldKey === "mfaToken"
        alwaysMasked: secret
    }
    // How long a done task stays on the board (Основное, Задачи).
    component ArchiveCombo: ValueMenu {
        id: archCombo
        name: archCombo.objectName
        accessibleName: I18n.t("settings.tasks.archiveDone")
        readonly property int cur: root._num(root.settings.tasks && root.settings.tasks.archiveDoneAfterDays, 7)
        options: {
            const base = [0, 3, 7, 14, 30];
            if (base.indexOf(archCombo.cur) < 0) base.push(archCombo.cur);
            base.sort((a, b) => a - b);
            return base.map((d) => ({ value: d, label: d === 0 ? I18n.t("settings.tasks.archiveNever") : I18n.count(d, "settings.days") }));
        }
        value: archCombo.cur
        onPicked: (v) => root.set("tasks", "archiveDoneAfterDays", Number(v))
    }

    // A small surface for editing what a pill shows (hours, quiet hours).
    component EditPopup: Popup {
        id: editPop
        default property alias content: editCol.data
        property Item initialItem: null
        property Item trigger: null
        parent: Overlay.overlay
        modal: false
        focus: true
        padding: Theme.inset
        margins: Theme.spSm
        width: Theme.popupWidth(implicitWidth, Overlay.overlay)
        height: Theme.popupHeight(implicitHeight, Overlay.overlay)
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        background: PopupSurface {}
        Connections {
            target: root
            function onVisibleChanged() { if (!root.visible) editPop.close(); }
            function onActiveSectionChanged() { if (editPop.visible) editPop.close(); }
        }
        function openUnder(item) {
            trigger = item;
            editViewport.contentY = 0;
            place();
            editPop.open();
        }
        function place() {
            const overlay = Overlay.overlay;
            if (!trigger || !overlay) return;
            const p = trigger.mapToItem(overlay, 0, 0);
            const below = p.y + trigger.height + Theme.spXs;
            const above = p.y - height - Theme.spXs;
            x = Math.max(margins, Math.min(p.x + trigger.width - width, overlay.width - width - margins));
            y = Math.max(margins, Math.min(below + height <= overlay.height - margins ? below : above,
                                           overlay.height - height - margins));
        }
        onOpened: {
            place();
            if (initialItem) initialItem.forceActiveFocus(Qt.TabFocusReason);
            Qt.callLater(editViewport.reveal);
        }
        onHeightChanged: if (opened) place()
        contentItem: Flickable {
            id: editViewport
            implicitWidth: editCol.implicitWidth
            implicitHeight: editCol.implicitHeight
            contentWidth: width
            contentHeight: editCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ThinScrollBar { cue: true }
            function reveal() {
                const f = editViewport.Window.activeFocusItem;
                if (editPop.opened && f && root._isInside(f, editCol)) root._keepVisible(editViewport, f);
            }
            Connections {
                target: editViewport.Window.window
                function onActiveFocusItemChanged() { editViewport.reveal(); }
            }
            ColumnLayout {
                id: editCol
                width: editViewport.width
                spacing: Theme.spLg
            }
        }
    }

    // A dropdown in a row (Этап, "раз в 5 мин", "14 дней").
    component RowCombo: AppComboBox {
        id: rowCombo
        // [{value,label}]; the current `value` picks the row.
        property var options: []
        property var value: ""
        // What the combo is for, read out with its value.
        property string label: ""
        Accessible.name: rowCombo.label.length > 0 ? rowCombo.label + ": " + rowCombo.displayText : rowCombo.displayText
        signal chosen(var value)
        model: rowCombo.options.map((o) => root.opt(o.label, o.keepCase === true))
        currentIndex: {
            for (let i = 0; i < rowCombo.options.length; i++)
                if (String(rowCombo.options[i].value) === String(rowCombo.value)) return i;
            return -1;
        }
        implicitWidth: Math.max(Theme.px(110), contentItem.implicitWidth + Theme.spMd)
        onActivated: (index) => rowCombo.chosen(rowCombo.options[index].value)
    }

    // A text link (вернуть «Насыщенный», проверьте, Выйти).
    component LinkText: Text {
        id: link
        signal activated()
        color: linkMA.hovered ? Theme.text : Theme.textMuted
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        font.pixelSize: Theme.fsSm
        // A dim rule a little under the baseline, not the text's own
        // underline tight to the glyphs (b-25, H2-Board / Q-Settings).
        Rectangle {
            objectName: link.objectName.length > 0 ? link.objectName + "-underline" : ""
            y: link.baselineOffset + Theme.px(3)
            width: link.contentWidth
            height: 1
            color: Theme.borderStrong
        }
        ClickArea {
            id: linkMA
            objectName: link.objectName.length > 0 ? link.objectName + "-click" : ""
            label: link.text
            showTip: false
            onActivated: link.activated()
        }
    }

    // ── Section components ────────────────────────────────────────────

    // Основное (mockup 5A, dogfood 2026-10-20): what people change most, on
    // one screen — four cards, then the working day. Every one of these is
    // also in its own section; this is the short way to it.
    Component {
        id: sectionGeneral
        ColumnLayout {
            id: generalRoot
            spacing: root.groupGap
            readonly property var n: root.settings.notifications || ({})
            readonly property bool twoUp: generalRoot.width >= Theme.px(600)
            // What the notifications card says in one line.
            readonly property string notifLine: {
                if (generalRoot.n.desktopNotif === false) return I18n.t("settings.general.notif.off");
                const parts = [];
                if (generalRoot.n.meetingReminders !== false) parts.push(I18n.t("settings.general.notif.meetings"));
                if (generalRoot.n.deadlineReminders !== false) parts.push(I18n.t("settings.general.notif.deadlines"));
                if (generalRoot.n.ciFailed !== false) parts.push(I18n.t("settings.general.notif.ci"));
                if (generalRoot.n.taskBlockReminders === true) parts.push(I18n.t("settings.general.notif.taskStart"));
                let line = parts.length > 0 ? parts.join(", ") : I18n.t("settings.general.notif.nothing");
                line = line.charAt(0).toUpperCase() + line.slice(1) + ". ";
                const sound = root.settings.sound || ({});
                return line + I18n.t(sound.enabled === true ? "settings.general.notif.soundOn" : "settings.general.notif.soundOff");
            }
            // The connected trackers, in catalogue order: name and state.
            readonly property var trackers: {
                const cat = root.visibleProviders;
                const conf = root.settings.integrations || {};
                const out = [];
                for (let i = 0; i < cat.length; i++) {
                    const c = conf[cat[i].id] || {};
                    if (c.connected !== true) continue;
                    out.push({ id: String(cat[i].id), name: String(cat[i].name),
                               state: I18n.t(root.hasWriteAccess(c) ? "settings.trk.state.write" : "settings.trk.state.read") });
                }
                return out;
            }

            GridLayout {
                objectName: "settings-general-cards"
                Layout.fillWidth: true
                columns: generalRoot.twoUp ? 2 : 1
                columnSpacing: Theme.spLg
                rowSpacing: Theme.spLg

                GeneralCard {
                    objectName: "settings-general-theme-card"
                    section: "appearance"
                    title: I18n.t("settings.appearance.theme")
                    SegControl {
                        pills: true
                        Layout.fillWidth: true
                        name: "settings-general-theme"
                        accessibleName: I18n.t("settings.appearance.theme")
                        value: AppController.theme
                        options: [
                            ({ value: "dark", label: I18n.t("settings.appearance.theme.dark") }),
                            ({ value: "light", label: I18n.t("settings.appearance.theme.light") }),
                            ({ value: "system", label: I18n.t("settings.appearance.theme.system") })
                        ]
                        onPicked: (value) => AppController.theme = value
                    }
                }
                GeneralCard {
                    objectName: "settings-general-keymap-card"
                    section: "shortcuts"
                    title: I18n.t("settings.keys.scheme")
                    SegControl {
                        pills: true
                        Layout.fillWidth: true
                        name: "settings-general-keymap"
                        accessibleName: I18n.t("settings.keys.scheme")
                        value: AppController.keymapScheme
                        options: [
                            ({ value: "classic", label: I18n.t("settings.keys.scheme.classic") }),
                            ({ value: "vim", label: I18n.t("settings.keys.scheme.vim"), keepCase: true })
                        ]
                        onPicked: (value) => AppController.keymapScheme = value
                    }
                }
                GeneralCard {
                    objectName: "settings-general-notif-card"
                    section: "notifications"
                    title: I18n.t("settings.general.notif")
                    trailing: [
                        ToggleSwitch {
                            objectName: "settings-general-notif"
                            label: I18n.t("settings.general.notif")
                            checked: generalRoot.n.desktopNotif !== false
                            onToggled: (checked) => root.set("notifications", "desktopNotif", checked)
                        }
                    ]
                    Text {
                        objectName: "settings-general-notif-line"
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: generalRoot.notifLine
                        color: Theme.textDim
                        font.pixelSize: Theme.fsSm
                        wrapMode: Text.WordWrap
                    }
                }
                GeneralCard {
                    objectName: "settings-general-trackers-card"
                    title: I18n.t("settings.general.trackers")
                    trailing: [
                        LinkText {
                            objectName: "settings-general-connect"
                            text: I18n.t(generalRoot.trackers.length > 0 ? "settings.general.connectMore" : "settings.general.connect")
                            onActivated: { root.pickedTracker = ""; root.openSection("integrations"); }
                        }
                    ]
                    Flow {
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        Repeater {
                            model: generalRoot.trackers
                            delegate: Rectangle {
                                id: chip
                                required property var modelData
                                objectName: "settings-general-tracker-" + chip.modelData.id
                                implicitWidth: chipText.implicitWidth + 2 * Theme.spMd
                                implicitHeight: chipText.implicitHeight + 2 * Theme.spXs
                                radius: Theme.radiusMd
                                color: root.quiet ? "transparent" : Theme.panel2
                                border.width: root.quiet || chipClick.hovered ? 1 : 0
                                border.color: chipClick.hovered ? Theme.borderStrong : Theme.border
                                Text {
                                    id: chipText
                                    anchors.centerIn: parent
                                    textFormat: Text.PlainText
                                    text: chip.modelData.name + " · " + chip.modelData.state
                                    color: Theme.textMuted
                                    font.pixelSize: Theme.fsSm
                                }
                                ClickArea {
                                    id: chipClick
                                    label: chipText.text
                                    showTip: false
                                    onActivated: { root.pickedTracker = chip.modelData.id; root.openSection("integrations"); }
                                }
                            }
                        }
                        Text {
                            visible: generalRoot.trackers.length === 0
                            textFormat: Text.PlainText
                            text: I18n.t("settings.general.noTrackers")
                            color: Theme.textDim
                            font.pixelSize: Theme.fsSm
                        }
                    }
                }
            }

            // The working day: the rows the calendar and the board read.
            SettingsGroup {
                objectName: "settings-general-workday"
                title: I18n.t("settings.general.workday")
                WorkHoursRow {
                    objectName: "settings-general-work-hours"
                    label: I18n.t("settings.cal.workHours")
                    hint: I18n.t("settings.cal.workHours.hint")
                }
                SwitchRow {
                    objectName: "settings-general-lunch"
                    label: I18n.t("settings.cal.lunch")
                    hint: I18n.t("settings.cal.lunch.hint")
                    readonly property var cal: root.settings.calendar || ({})
                    status: checked ? (cal.lunchStart || "13:00") + " – " + (cal.lunchEnd || "14:00") : ""
                    checked: !!cal.lunchOn
                    onToggled: (checked) => root.set("calendar", "lunchOn", checked)
                }
                SettingsRow {
                    label: I18n.t("settings.tasks.archiveDone")
                    hint: I18n.t("settings.tasks.archiveDone.hint")
                    ArchiveCombo { objectName: "settings-general-archive-done" }
                }
            }
            // Window & startup controls right in General where users expect them.
            SettingsGroup {
                objectName: "settings-general-system"
                title: I18n.t("settings.general.system")
                visible: AppController.trayAvailable() || !!genStartAtLoginRow._os.supported
                SegRow {
                    objectName: "settings-general-close-to-tray"
                    visible: AppController.trayAvailable()
                    label: I18n.t("settings.system.closeToTray")
                    hint: I18n.t("settings.system.closeToTray.hint")
                    readonly property var _pref: root.settings.system ? root.settings.system.closeToTray : undefined
                    value: _pref === true ? "tray" : _pref === false ? "quit" : "ask"
                    options: [ ({ value: "ask",  label: I18n.t("settings.system.closeToTray.ask") }),
                               ({ value: "tray", label: I18n.t("settings.system.closeToTray.tray") }),
                               ({ value: "quit", label: I18n.t("settings.system.closeToTray.quit") }) ]
                    onSelected: (v) => root.set("system", "closeToTray", v === "ask" ? undefined : v === "tray")
                }
                SwitchRow {
                    id: genStartAtLoginRow
                    objectName: "settings-general-start-at-login"
                    property var _os: AppController.autostartState()
                    visible: !!_os.supported
                    label: I18n.t("settings.system.startAtLogin")
                    hint: I18n.t("settings.system.startAtLogin.hint")
                    checked: !!_os.enabled
                    onToggled: (checked) => {
                        AppController.setAutostart(checked, !!genStartAtLoginRow._os.minimized);
                        genStartAtLoginRow._os = AppController.autostartState();
                    }
                }
                SwitchRow {
                    objectName: "settings-general-start-minimized"
                    visible: !!genStartAtLoginRow._os.supported && !!genStartAtLoginRow._os.enabled
                    label: I18n.t("settings.system.startMinimized")
                    hint: I18n.t("settings.system.startMinimized.hint")
                    checked: !!genStartAtLoginRow._os.minimized
                    onToggled: (checked) => {
                        AppController.setAutostart(!!genStartAtLoginRow._os.enabled, checked);
                        genStartAtLoginRow._os = AppController.autostartState();
                    }
                }
            }
            MoreBlock {
                SegRow {
                    objectName: "settings-general-language"
                    label: I18n.t("settings.language.label")
                    value: AppController.language
                    options: [
                        ({value: "ru", label: "Русский", keepCase: true}),
                        ({value: "en", label: "English", keepCase: true})
                    ]
                    onSelected: (value) => AppController.language = value
                }
                SegRow {
                    objectName: "settings-general-time-format"
                    label: I18n.t("settings.language.dateFormat")
                    value: (root.settings.calendar && root.settings.calendar.timeFormat) || "24h"
                    options: [ ({ value: "system", label: I18n.t("settings.language.system") }),
                               ({ value: "24h", label: I18n.t("settings.language.h24"), keepCase: true }),
                               ({ value: "12h", label: I18n.t("settings.language.h12"), keepCase: true }) ]
                    onSelected: (value) => root.set("calendar", "timeFormat", value)
                }
                SegRow {
                    objectName: "settings-general-week-start"
                    label: I18n.t("settings.cal.weekStart")
                    value: (root.settings.calendar && root.settings.calendar.weekStart) || "mon"
                    options: [
                        ({value: "mon", label: I18n.t("settings.cal.weekStart.mon")}),
                        ({value: "sun", label: I18n.t("settings.cal.weekStart.sun")})
                    ]
                    onSelected: (value) => root.set("calendar", "weekStart", value)
                }
            }
        }
    }

    Component {
        id: sectionAppearance
        ColumnLayout {
            spacing: root.groupGap
            // What was in Tweaks (APP-270, sheet H2-Settings).
            SettingsGroup {
                objectName: "settings-appearance-main"
                title: I18n.t("settings.appearance.group.look")
                SegRow {
                    objectName: "settings-theme"
                    label: I18n.t("settings.appearance.theme")
                    value: AppController.theme
                    options: [
                        ({value: "system", label: I18n.t("settings.appearance.theme.system")}),
                        ({value: "dark", label: I18n.t("settings.appearance.theme.dark")}),
                        ({value: "light", label: I18n.t("settings.appearance.theme.light")})
                    ]
                    onSelected: (value) => AppController.theme = value
                }
                // Named overrides and custom swatches survive changes of theme.
                SegRow {
                    objectName: "settings-accent"
                    label: I18n.t("settings.appearance.accent")
                    hint: I18n.t("settings.appearance.accent.hint")
                    value: Theme.accentTone
                    options: [
                        ({value: "theme", label: I18n.t("settings.appearance.cursorColor.accent")}),
                        ({value: "ink", label: I18n.t("settings.appearance.accent.ink")}),
                        ({value: "graphite", label: I18n.t("settings.appearance.accent.graphite")})
                    ].concat(Theme.accentTone === "custom"
                             ? [({value: "custom", label: I18n.t("settings.appearance.accent.custom")})] : [])
                    onSelected: (value) => { if (value !== "custom") root.set("appearance", "cursorColor", value === "theme" ? "" : value); }
                }
                SegRow {
                    objectName: "settings-density"
                    label: I18n.t("settings.appearance.density")
                    hint: I18n.t("settings.appearance.density.hint")
                    value: AppController.density === "compact" || AppController.density === "spacious" ? AppController.density : "comfy"
                    options: [ ({ value: "compact",  label: I18n.t("common.density.compact") }),
                               ({ value: "comfy",    label: I18n.t("common.density.comfy") }),
                               ({ value: "spacious", label: I18n.t("common.density.spacious") }) ]
                    onSelected: (value) => AppController.density = value
                }
                // The text's face (APP-314): three bundled, one x-height.
                SegRow {
                    objectName: "settings-font-face"
                    label: I18n.t("settings.appearance.font")
                    hint: I18n.t("settings.appearance.font.hint")
                    value: Theme.fontFace
                    options: [
                        { value: "inter", label: "Inter" },
                        { value: "golos", label: "Golos" },
                        { value: "onest", label: "Onest" }
                    ]
                    onSelected: (value) => root.set("appearance", "fontFace", value)
                }
                SegRow {
                    objectName: "settings-motion"
                    label: I18n.t("settings.appearance.reducedMotion")
                    hint: I18n.t("settings.appearance.reducedMotion.hint")
                    value: Theme.reducedMotion ? "min" : "full"
                    options: [ ({ value: "full", label: I18n.t("settings.appearance.motion.full") }),
                               ({ value: "min",  label: I18n.t("settings.appearance.motion.min") }) ]
                    onSelected: (value) => root.set("appearance", "reducedMotion", value === "min")
                }
            }
            // Curated theme collection (always visible right under main look settings)
            SettingsGroup {
                objectName: "settings-theme-card"
                title: I18n.t("settings.appearance.group.themes")
                SettingsRow {
                    separator: false
                    ThemeSettings {
                        Layout.fillWidth: true
                        appearance: root.settings.appearance || ({})
                        onSetKey: (key, value) => root.set("appearance", key, value)
                    }
                }
            }
            // The style (APP-275, sheet X·N-Set-StyleKeys): Тихий, Насыщенный
            // or Свой — each a set of the switches below; flip one and the
            // style is Свой.
            SettingsGroup {
                objectName: "settings-style-card"
                title: I18n.t("settings.appearance.group.style")
                SettingsRow {
                    objectName: "settings-style-row"
                    label: I18n.t("settings.appearance.style")
                    hint: I18n.t("settings.appearance.group.style.desc")
                    separator: true
                    RowLayout {
                        spacing: Theme.spLg
                        LinkText {
                            objectName: "settings-style-reset"
                            visible: Style.name === "custom"
                            text: I18n.t("settings.appearance.style.reset").arg(I18n.t("style." + Style.base))
                            onActivated: Style.apply(Style.base)
                        }
                        ValueMenu {
                            objectName: "settings-style"
                            name: "settings-style"
                            accessibleName: I18n.t("settings.appearance.style")
                            value: Style.name
                            options: [ ({ value: "quiet",  label: I18n.t("style.quiet") }),
                                       ({ value: "bold",   label: I18n.t("style.bold") }),
                                       ({ value: "custom", label: I18n.t("style.custom") }) ]
                            // "Свой" is what the switches make, not a set to
                            // pick: it only says so.
                            onPicked: (value) => { if (value !== "custom") Style.apply(value); }
                        }
                    }
                }
                SwitchRow {
                    objectName: "settings-style-urgency"
                    label: I18n.t("style.flag.urgency")
                    hint: I18n.t("style.flag.urgency.hint")
                    checked: Style.urgency
                    onToggled: (checked) => Style.setFlag("urgency", checked)
                }
                SwitchRow {
                    objectName: "settings-style-counters"
                    label: I18n.t("style.flag.counters")
                    checked: Style.counters
                    onToggled: (checked) => Style.setFlag("counters", checked)
                }
                SwitchRow {
                    objectName: "settings-style-keyHints"
                    label: I18n.t("style.flag.keyHints")
                    hint: I18n.t("style.flag.keyHints.hint")
                    checked: Style.keyHints
                    onToggled: (checked) => Style.setFlag("keyHints", checked)
                }
                SwitchRow {
                    objectName: "settings-style-chipFill"
                    label: I18n.t("style.flag.chipFill")
                    hint: I18n.t("style.flag.chipFill.hint")
                    checked: Style.chipFill
                    onToggled: (checked) => Style.setFlag("chipFill", checked)
                }
                SwitchRow {
                    objectName: "settings-style-factsLine"
                    label: I18n.t("style.flag.factsLine")
                    hint: I18n.t("style.flag.factsLine.hint")
                    checked: Style.factsLine
                    onToggled: (checked) => Style.setFlag("factsLine", checked)
                }
                // Open or folded (DG-098: a switch); a "hidden" left from 0.8.0
                // reads as folded and stays until switched.
                SwitchRow {
                    objectName: "settings-style-todayExtras"
                    label: I18n.t("style.flag.todayExtras")
                    checked: Style.todayExtras === "open"
                    onToggled: (checked) => Style.setFlag("todayExtras", checked ? "open" : "collapsed")
                }
                // Not a switch: without the icons a meeting and a task cannot
                // be told apart.
                SettingsRow {
                    objectName: "settings-style-icons"
                    label: I18n.t("style.flag.icons")
                    hint: I18n.t("style.flag.icons.hint")
                    Text {
                        textFormat: Text.PlainText
                        text: root.opt(I18n.t("style.flag.icons.always"))
                        color: Theme.textMuted
                        font.pixelSize: Theme.fsMd
                    }
                }
            }
            // Login and close behaviour live together in General.
            // The note's columns (dogfood 2026-10-19): the same numbers its
            // right edges set when dragged.
            SettingsGroup {
                objectName: "settings-notes-group"
                title: I18n.t("settings.notes.group")
                SettingsTextRow {
                    objectName: "settings-notes-text-width"
                    label: I18n.t("settings.notes.textWidth")
                    hint: I18n.t("settings.notes.textWidth.hint").arg(NotesWidth.MIN).arg(NotesWidth.MAX).arg(NotesWidth.TEXT_DEFAULT)
                    mono: true
                    fieldWidth: Theme.px(80)
                    placeholder: String(NotesWidth.TEXT_DEFAULT)
                    validator: RegularExpressionValidator { regularExpression: /^\d{0,5}$/ }
                    value: String(NotesWidth.clamp(root.settings.notes ? root.settings.notes.textWidth : undefined, NotesWidth.TEXT_DEFAULT))
                    // Out of range is held to it; empty goes back to the default.
                    onCommitted: (text) => root.set("notes", "textWidth", String(text).trim().length === 0 ? undefined
                                                            : NotesWidth.clamp(parseInt(text), NotesWidth.TEXT_DEFAULT))
                }
                // The guide line at that edge (dogfood 2026-10-20): on unless
                // turned off; for code and tables, off unless turned on.
                SwitchRow {
                    objectName: "settings-notes-text-edge"
                    label: I18n.t("settings.notes.textEdge")
                    hint: I18n.t("settings.notes.textEdge.hint")
                    checked: root.settings.notes && typeof root.settings.notes.textEdge === "boolean"
                             ? root.settings.notes.textEdge : NotesWidth.TEXT_EDGE_DEFAULT
                    onToggled: (checked) => root.set("notes", "textEdge", checked)
                }
                SettingsTextRow {
                    objectName: "settings-notes-code-width"
                    label: I18n.t("settings.notes.codeWidth")
                    hint: I18n.t("settings.notes.codeWidth.hint").arg(NotesWidth.MIN).arg(NotesWidth.MAX).arg(NotesWidth.CODE_DEFAULT)
                    mono: true
                    fieldWidth: Theme.px(80)
                    placeholder: String(NotesWidth.CODE_DEFAULT)
                    validator: RegularExpressionValidator { regularExpression: /^\d{0,5}$/ }
                    value: String(NotesWidth.clamp(root.settings.notes ? root.settings.notes.codeWidth : undefined, NotesWidth.CODE_DEFAULT))
                    // Out of range is held to it; empty goes back to the default.
                    onCommitted: (text) => root.set("notes", "codeWidth", String(text).trim().length === 0 ? undefined
                                                            : NotesWidth.clamp(parseInt(text), NotesWidth.CODE_DEFAULT))
                }
                SwitchRow {
                    objectName: "settings-notes-code-edge"
                    label: I18n.t("settings.notes.codeEdge")
                    hint: I18n.t("settings.notes.codeEdge.hint")
                    checked: root.settings.notes && typeof root.settings.notes.codeEdge === "boolean"
                             ? root.settings.notes.codeEdge : NotesWidth.CODE_EDGE_DEFAULT
                    onToggled: (checked) => root.set("notes", "codeEdge", checked)
                }
            }
            MoreBlock {
                id: appearanceMore
                // The finer knobs: scale and contrast, a cursor colour of its
                // own, the themes. Scale and contrast went under "more" with
                // DG-090 — the sheet shows four rows at rest; the face stays
                // there (APP-314). Ctrl +/- still scale from anywhere (b-11).
                SettingsGroup {
                    objectName: "settings-appearance-more"
                    Layout.bottomMargin: Theme.spLg
                    SegRow {
                        objectName: "settings-ui-scale"
                        label: I18n.t("settings.appearance.scale")
                        // Unset, the scale is the system's text size (APP-183).
                        hint: (Theme._appearance.uiScale === undefined && Theme.systemScale() > Theme.defaultScale
                              ? I18n.t("settings.appearance.scale.system")
                              : I18n.t("settings.appearance.scale.hint"))
                              + " " + I18n.t("settings.appearance.scale.default").arg(Math.round(AppController.defaultUiScale(Theme.scaleSteps) * 100))
                            + (I18n.shortcut("zoom.in") && I18n.shortcut("zoom.out")
                               ? " " + I18n.t("settings.appearance.scale.keys").arg(I18n.shortcut("zoom.in")).arg(I18n.shortcut("zoom.out"))
                               : "")
                        value: String(Math.round(Theme.scale * 100))
                        options: Theme.scaleSteps.map((s) => ({ value: String(Math.round(s * 100)), label: Math.round(s * 100) + "%" }))
                        onSelected: (value) => root.set("appearance", "uiScale", Number(value) / 100)
                    }
                    SegRow {
                        objectName: "settings-contrast"
                        label: I18n.t("settings.appearance.contrast")
                        hint: I18n.t("settings.appearance.contrast.hint")
                        value: Theme.contrast
                        options: [
                            ({ value: "soft",   label: I18n.t("settings.appearance.contrast.soft") }),
                            ({ value: "normal", label: I18n.t("settings.appearance.contrast.normal") }),
                            ({ value: "high",   label: I18n.t("settings.appearance.contrast.high") })
                        ]
                        onSelected: (value) => {
                            root.set("appearance", "contrast", value);
                            root.set("appearance", "highContrast", value === "high");
                        }
                    }
                }
                // "Your own" accent (APP-174): the cursor colour from the swatches.
                CursorColorRow {
                    objectName: "settings-cursor-color"
                    label: I18n.t("settings.appearance.cursorColor")
                    hint: I18n.t("settings.appearance.cursorColor.hint")
                    // Ink and Graphite are adaptive. Only the theme pick
                    // corresponds to the first swatch, even in a custom theme.
                    value: Theme.accentTone === "theme" ? ""
                           : Theme.accentTone === "custom" ? Theme.cursorColorPick : Theme.accentTone
                    onSelected: (color) => root.set("appearance", "cursorColor", color)
                }
            }
        }
    }

    // Changing a stage or moving a column replaces the status delegates.
    // Keep an unfinished name/limit with its profile and column until
    // Enter or Escape, including when another page is opened in between.
    component ColumnEdit: DesktopField {
        id: edit
        required property var page
        required property Item returnTo
        required property string kind
        property string statusId: ""
        property string initial: ""
        readonly property string editKey: JSON.stringify([page.owner, statusId, kind])
        readonly property var draft: page.columnEdits[editKey] || null
        visible: draft !== null
        text: draft ? draft.value : ""
        onTextEdited: if (draft) draft.value = text
        implicitHeight: Theme.px(28)
        color: Theme.text
        font.pixelSize: Theme.fsMd
        background: FieldFrame {}
        function begin() {
            const resume = !!draft;
            if (!resume) {
                const next = Object.assign({}, page.columnEdits);
                next[editKey] = {value: initial, before: initial};
                page.columnEdits = next;
            }
            forceActiveFocus(Qt.TabFocusReason);
            if (!resume) selectAll();
        }
        function finish() {
            if (!draft || !visible) return false;
            if (draft.before !== initial) {
                draft.before = initial;
                AppController.showToast(I18n.t("settings.cols.changed").arg(initial || "—"));
                return false;
            }
            forget();
            return true;
        }
        function forget() {
            const next = Object.assign({}, page.columnEdits);
            delete next[editKey];
            page.columnEdits = next;
        }
        function cancelSettingsEdit() {
            if (!draft || !activeFocus) return false;
            forget();
            returnTo.forceActiveFocus(Qt.TabFocusReason);
            return true;
        }
        Keys.onPressed: event => {
            if (event.isAutoRepeat && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter))
                event.accepted = true;
        }
        Keys.onEscapePressed: event => { if (!event.isAutoRepeat) edit.cancelSettingsEdit(); }
    }

    // Задачи и процесс (sheet X·N-Set-Columns): the board's columns as a
    // table, then the defaults for a new task.
    Component {
        id: sectionTasks
        ColumnLayout {
            id: sectionTasksRoot
            spacing: root.groupGap
            // A one-shot intent: rename existing ids when the prefix changes.
            property bool renameExistingOnCommit: false
            readonly property string owner: {
                const id = AppController.activeProfileId;
                const profile = AppController.profiles.find(p => p.id === id);
                return JSON.stringify([id, profile && profile.createdAt]);
            }
            onOwnerChanged: renameExistingOnCommit = false
            property var columnEdits: ({})
            function nameAvailable(name, id) {
                if (!name) return false;
                if (!AppController.statuses.some(s => s.id !== id && s.name.trim().toLowerCase() === name.toLowerCase()))
                    return true;
                AppController.showToast(I18n.t("settings.cols.nameTaken").arg(name));
                return false;
            }
            // Columns whose stage the upgrade picked, not the user.
            property var guessed: AppController.columnsWithGuessedCategory()
            Connections {
                target: AppController
                function onStatusesChanged() { sectionTasksRoot.guessed = AppController.columnsWithGuessedCategory(); }
            }
            readonly property var stages: ["backlog", "todo", "half", "prog", "review", "blocked", "done"]
            readonly property bool smallColumns: width < Theme.px(635)
            readonly property bool twoLineColumns: width < Theme.px(500)
            readonly property bool stageOnOwnLine: width < Theme.px(360)
            readonly property int colStage: Theme.px(smallColumns ? 144 : 180)
            readonly property int colWip: Theme.px(smallColumns ? 58 : 90)
            readonly property int colCount: Theme.px(smallColumns ? 84 : 110)
            readonly property int colGap: smallColumns ? Theme.spSm : Theme.spLg
            function restoreColumnFocus(id) {
                if (!visible) return;
                const row = root._findChildByName(sectionTasksRoot, "settings-column-" + id);
                if (row && row.visible) row.forceActiveFocus(Qt.TabFocusReason);
            }
            function moveColumn(id, to) {
                if (to < 0 || to >= colRep.count) return;
                AppController.moveStatus(id, to);
                Qt.callLater(sectionTasksRoot.restoreColumnFocus, id);
            }

            // The columns as a table, in a card of their own.
            SettingsGroup {
                objectName: "settings-columns-group"
                title: I18n.t("settings.tasks.group.columns")
                // Header.
                RowLayout {
                    objectName: "settings-columns-header"
                    visible: !sectionTasksRoot.twoLineColumns
                    Layout.fillWidth: true
                    Layout.preferredHeight: Theme.px(34)
                    spacing: sectionTasksRoot.colGap
                    Item { Layout.preferredWidth: Theme.px(14) }
                    Text { Layout.fillWidth: true; text: I18n.t("settings.cols.column"); color: Theme.textDim; font.pixelSize: Theme.fsXs }
                    Text { Layout.preferredWidth: sectionTasksRoot.colStage; text: I18n.t("settings.cols.stage"); color: Theme.textDim; font.pixelSize: Theme.fsXs }
                    Text { Layout.preferredWidth: sectionTasksRoot.colWip; text: I18n.t("settings.cols.wip"); color: Theme.textDim; font.pixelSize: Theme.fsXs }
                    Text { Layout.preferredWidth: sectionTasksRoot.colCount; text: I18n.t("settings.cols.count"); color: Theme.textDim; font.pixelSize: Theme.fsXs }
                    Item { Layout.preferredWidth: Theme.px(24) }
                }
                Rectangle { visible: !sectionTasksRoot.twoLineColumns; Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }

                Repeater {
                    id: colRep
                    model: AppController.statuses
                    delegate: Item {
                        id: colRow
                        required property var modelData
                        required property int index
                        readonly property string sid: String(colRow.modelData.id)
                        readonly property string category: AppController.statusCategory(colRow.sid)
                        readonly property bool isGuessed: sectionTasksRoot.guessed.indexOf(colRow.sid) >= 0
                        function requestDelete() {
                            if (colRep.count > 1 && root.settingsBus && root.settingsBus.requestDeleteColumn)
                                root.settingsBus.requestDeleteColumn(sid, modelData.name);
                        }
                        objectName: "settings-column-" + colRow.sid
                        Layout.fillWidth: true
                        implicitHeight: Theme.px(sectionTasksRoot.stageOnOwnLine ? 108 : sectionTasksRoot.twoLineColumns ? 76 : 45)
                        // Reorder from the keyboard as on the board (Ctrl Shift ↑↓).
                        activeFocusOnTab: true
                        Accessible.role: Accessible.ListItem
                        Accessible.name: colRow.modelData.name
                        Keys.onPressed: (event) => {
                            if (!colRow.activeFocus) return;
                            if (event.modifiers === Qt.NoModifier && (event.key === Qt.Key_F2
                                || event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                                if (!event.isAutoRepeat) renameField.begin();
                                event.accepted = true;
                                return;
                            }
                            if ((event.modifiers & Qt.ControlModifier) && (event.modifiers & Qt.ShiftModifier)
                                    && (event.key === Qt.Key_Up || event.key === Qt.Key_Down)) {
                                const to = colRow.index + (event.key === Qt.Key_Up ? -1 : 1);
                                event.accepted = true;
                                sectionTasksRoot.moveColumn(colRow.sid, to);
                            }
                        }
                        FocusRing {}
                        // A stage the upgrade picked: a bar at the row's edge,
                        // amber in the bold style.
                        Rectangle {
                            visible: colRow.isGuessed
                            width: 2; height: parent.height
                            color: root.quiet ? Theme.textDim : Theme.warning
                        }
                        Rectangle {
                            anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                            height: 1; color: Theme.border
                        }
                        GridLayout {
                            anchors.fill: parent
                            columns: sectionTasksRoot.twoLineColumns ? 4 : 6
                            columnSpacing: sectionTasksRoot.colGap
                            rowSpacing: 0
                            // Drag handle: two columns of dots (drawn, no glyph).
                            Item {
                                id: handle
                                objectName: "settings-column-handle"
                                Layout.row: 0
                                Layout.column: 0
                                Layout.preferredWidth: Theme.px(14)
                                Layout.fillHeight: true
                                Grid {
                                    anchors.centerIn: parent
                                    columns: 2; spacing: Theme.sp2xs
                                    Repeater {
                                        model: 6
                                        delegate: Rectangle { width: 2; height: 2; radius: 1; color: Theme.textDim; opacity: 0.6 }
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.SizeVerCursor
                                    property real startY: 0
                                    onPressed: (mouse) => startY = mapToItem(colRow.parent, mouse.x, mouse.y).y
                                    onReleased: (mouse) => {
                                        const dy = mapToItem(colRow.parent, mouse.x, mouse.y).y - startY;
                                        const to = Math.max(0, Math.min(colRep.count - 1, colRow.index + Math.round(dy / colRow.height)));
                                        if (to !== colRow.index) AppController.moveStatus(colRow.sid, to);
                                    }
                                }
                            }
                            RowLayout {
                                Layout.row: 0
                                Layout.column: 1
                                Layout.columnSpan: sectionTasksRoot.twoLineColumns ? 2 : 1
                                Layout.fillWidth: true
                                spacing: Theme.spMd
                                StatusRing { category: colRow.category }
                                Text {
                                    id: columnName
                                    visible: !renameField.draft
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: colRow.modelData.name
                                    color: Theme.text
                                    font.pixelSize: Theme.fsMd
                                    font.weight: Theme.fwTitle
                                    elide: Text.ElideRight
                                    ToolTip.visible: truncated && (nameMouse.containsMouse || colRow.activeFocus)
                                    ToolTip.text: text
                                    ToolTip.delay: 450
                                    MouseArea { id: nameMouse; anchors.fill: parent; hoverEnabled: true; onDoubleClicked: renameField.begin() }
                                }
                                ColumnEdit {
                                    Accessible.name: I18n.t("kanban.rename")
                                    id: renameField
                                    objectName: "settings-column-rename-field"
                                    page: sectionTasksRoot
                                    kind: "name"
                                    statusId: colRow.sid
                                    initial: colRow.modelData.name
                                    returnTo: colRow
                                    Layout.fillWidth: true
                                    maximumLength: 60
                                    onAccepted: {
                                        const name = text.trim();
                                        const id = colRow.sid;
                                        if (!sectionTasksRoot.nameAvailable(name, id)) {
                                            selectAll();
                                            return;
                                        }
                                        if (!finish()) return;
                                        AppController.renameStatus(id, name);
                                        Qt.callLater(sectionTasksRoot.restoreColumnFocus, id);
                                    }
                                }
                            }
                            RowCombo {
                                objectName: "settings-column-stage"
                                Layout.row: sectionTasksRoot.twoLineColumns ? 1 : 0
                                Layout.column: sectionTasksRoot.twoLineColumns ? 0 : 2
                                Layout.columnSpan: sectionTasksRoot.stageOnOwnLine ? 4 : sectionTasksRoot.twoLineColumns ? 2 : 1
                                Layout.fillWidth: sectionTasksRoot.twoLineColumns
                                label: I18n.t("settings.cols.stage") + " · " + colRow.modelData.name
                                Layout.preferredWidth: sectionTasksRoot.colStage
                                options: sectionTasksRoot.stages.map((s) => ({ value: s, label: I18n.t("status.stage." + s).toLowerCase(), keepCase: true }))
                                value: colRow.category
                                onChosen: (v) => AppController.setStatusCategory(colRow.sid, v)
                            }
                            Item {
                                Layout.row: sectionTasksRoot.stageOnOwnLine ? 2 : sectionTasksRoot.twoLineColumns ? 1 : 0
                                Layout.column: sectionTasksRoot.stageOnOwnLine ? 0 : sectionTasksRoot.twoLineColumns ? 2 : 3
                                Layout.columnSpan: sectionTasksRoot.stageOnOwnLine ? 2 : 1
                                Layout.preferredWidth: sectionTasksRoot.colWip
                                Layout.fillHeight: true
                                Text {
                                    visible: !wipField.draft
                                    anchors.verticalCenter: parent.verticalCenter
                                    textFormat: Text.PlainText
                                    text: (sectionTasksRoot.twoLineColumns ? I18n.t("settings.cols.wip") + " " : "")
                                          + (Number(colRow.modelData.wip || 0) > 0 ? String(colRow.modelData.wip) : "—")
                                    color: Theme.textMuted
                                    font.pixelSize: Theme.fsSm
                                    font.features: Theme.tabularNums
                                    ClickArea {
                                        id: wipAction
                                        objectName: "settings-column-wip"
                                        label: I18n.t("settings.cols.wipSet") + " · " + colRow.modelData.name
                                        showTip: false
                                        onActivated: wipField.begin()
                                    }
                                }
                                ColumnEdit {
                                    id: wipField
                                    Accessible.name: I18n.t("settings.cols.wip")
                                    objectName: "settings-column-wip-field"
                                    page: sectionTasksRoot
                                    kind: "wip"
                                    statusId: colRow.sid
                                    initial: Number(colRow.modelData.wip || 0) > 0 ? String(colRow.modelData.wip) : ""
                                    returnTo: wipAction
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Theme.px(56); height: Theme.px(26)
                                    validator: RegularExpressionValidator { regularExpression: /^[0-9]{0,3}$/ }
                                    font.pixelSize: Theme.fsSm
                                    onAccepted: {
                                        const id = colRow.sid;
                                        const limit = Number(text || 0);
                                        if (!finish()) return;
                                        AppController.setStatusWipLimit(id, limit);
                                        Qt.callLater(sectionTasksRoot.restoreColumnFocus, id);
                                    }
                                }
                            }
                            Text {
                                Layout.row: sectionTasksRoot.stageOnOwnLine ? 2 : sectionTasksRoot.twoLineColumns ? 1 : 0
                                Layout.column: sectionTasksRoot.stageOnOwnLine ? 2 : sectionTasksRoot.twoLineColumns ? 3 : 4
                                Layout.columnSpan: sectionTasksRoot.stageOnOwnLine ? 2 : 1
                                Layout.preferredWidth: sectionTasksRoot.colCount
                                textFormat: Text.PlainText
                                text: sectionTasksRoot.visible && AppController.statusCounts
                                    ? I18n.count(AppController.countByStatus(colRow.sid), "settings.cols.tasks") : ""
                                color: Theme.textMuted
                                font.pixelSize: Theme.fsSm
                                font.features: Theme.tabularNums
                            }
                            // ⋯ — three dots drawn, the column's menu.
                            Item {
                                Layout.row: 0
                                Layout.column: sectionTasksRoot.twoLineColumns ? 3 : 5
                                Layout.alignment: Qt.AlignRight
                                Layout.preferredWidth: Theme.px(24)
                                Layout.fillHeight: true
                                Row {
                                    anchors.centerIn: parent
                                    spacing: Theme.sp2xs
                                    Repeater {
                                        model: 3
                                        delegate: Rectangle { width: 2; height: 2; radius: 1; color: Theme.textDim }
                                    }
                                }
                                ClickArea {
                                    objectName: "settings-column-menu"
                                    label: I18n.t("settings.cols.menu") + " · " + colRow.modelData.name
                                    onActivated: colMenu.popup()
                                }
                                AppMenu {
                                    id: colMenu
                                    AppMenuItem { text: I18n.t("kanban.rename"); keyText: "F2"; onTriggered: renameField.begin() }
                                    AppMenuItem { text: I18n.t("settings.cols.wipSet"); onTriggered: wipField.begin() }
                                    AppMenuItem { text: I18n.t("settings.cols.up"); enabled: colRow.index > 0; onTriggered: sectionTasksRoot.moveColumn(colRow.sid, colRow.index - 1) }
                                    AppMenuItem { text: I18n.t("settings.cols.down"); enabled: colRow.index < colRep.count - 1; onTriggered: sectionTasksRoot.moveColumn(colRow.sid, colRow.index + 1) }
                                    AppMenuSeparator {}
                                    AppMenuItem {
                                        text: I18n.t("settings.cols.delete")
                                        enabled: colRep.count > 1 && !!root.settingsBus && !!root.settingsBus.requestDeleteColumn
                                        danger: true
                                        onTriggered: colRow.requestDelete()
                                    }
                                }
                            }
                        }
                    }
                }
                // + Колонка: a name, Enter adds it at the end.
                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spMd
                    spacing: Theme.spMd
                    Text {
                        id: addColLink
                        objectName: "settings-column-add"
                        visible: !addColField.draft
                        textFormat: Text.PlainText
                        text: "+ " + root.opt(I18n.t("settings.cols.add"))
                        color: addColMA.hovered ? Theme.text : Theme.textMuted
                        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                        font.pixelSize: Theme.fsMd
                        ClickArea { id: addColMA; label: parent.text; showTip: false; onActivated: addColField.begin() }
                    }
                    ColumnEdit {
                        Accessible.name: I18n.t("settings.cols.addPh")
                        id: addColField
                        objectName: "settings-column-add-field"
                        page: sectionTasksRoot
                        kind: "add"
                        returnTo: addColMA
                        Layout.preferredWidth: Theme.px(240)
                        placeholderText: I18n.t("settings.cols.addPh")
                        maximumLength: 60   // IDIOT-TASKS-16
                        placeholderTextColor: Theme.textDim
                        onAccepted: {
                            const name = text.trim();
                            if (!sectionTasksRoot.nameAvailable(name, "")) {
                                selectAll();
                                return;
                            }
                            const before = AppController.statuses.length;
                            AppController.addStatus(name);
                            if (AppController.statuses.length > before) cancelSettingsEdit();
                            else selectAll();
                        }
                    }
                }
                // The upgrade picked a stage for a column the user made.
                Text {
                    objectName: "settings-columns-guessed"
                    visible: sectionTasksRoot.guessed.length > 0
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spXl
                    wrapMode: Text.Wrap
                    color: Theme.textMuted
                    font.pixelSize: Theme.fsSm
                    textFormat: Text.StyledText
                    linkColor: Theme.text
                    text: {
                        const names = [];
                        const list = AppController.statuses;
                        for (let i = 0; i < list.length; i++)
                            if (sectionTasksRoot.guessed.indexOf(String(list[i].id)) >= 0) names.push("«" + AppController.escapeHtml(list[i].name) + "»");
                        // Insert the link first. A literal %2 in a column
                        // name belongs to the user, not the format string.
                        const link = "<a href=\"check\">" + I18n.t("settings.cols.guessedLink") + "</a>";
                        return I18n.t("settings.cols.guessed").replace("%2", link).arg(names.join(", "));
                    }
                    // "проверьте": the first such column's stage takes focus.
                    onLinkActivated: {
                        const column = AppController.statuses.find(s => sectionTasksRoot.guessed.includes(String(s.id)));
                        if (column) sectionTasksRoot.restoreColumnFocus(column.id);
                    }
                    HoverHandler { cursorShape: parent.hoveredLink ? Qt.PointingHandCursor : Qt.ArrowCursor }
                }
                // How to reorder, once, under the table.
                Text {
                    objectName: "settings-columns-reorder"
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spSm
                    Layout.bottomMargin: Theme.spMd
                    textFormat: Text.PlainText
                    text: I18n.t("settings.tasks.group.columns.desc")
                              .arg(AppController.keyText("Ctrl+Shift+Up")).arg(AppController.keyText("Ctrl+Shift+Down"))
                    color: Theme.textDim
                    font.pixelSize: Theme.fsSm
                    wrapMode: Text.WordWrap
                }
            }

            SettingsGroup {
                title: I18n.t("settings.tasks.group.defaults")
                SettingsTextRow {
                    objectName: "settings-id-prefix"
                    label: I18n.t("settings.tasks.idPrefix")
                    mono: true; placeholder: "TASK"
                    fieldWidth: Theme.px(64)
                    // A letter, then letters and digits (SHELL-10). Upper case.
                    validator: RegularExpressionValidator { regularExpression: /^([A-Za-z][A-Za-z0-9]{0,15})?$/ }
                    upperCase: true
                        status: AppController.statusCounts ? I18n.t("settings.tasks.idPrefix.hint")
                            .arg(AppController.nextTaskIdFor((root.settings.tasks && root.settings.tasks.idPrefix) || "TASK")) : ""
                    value: (root.settings.tasks && root.settings.tasks.idPrefix) || ""
                    onCommitted: (text) => {
                        const next = (text || "").toUpperCase().trim();
                        const prior = (((root.settings.tasks && root.settings.tasks.idPrefix) || "")).toUpperCase().trim();
                        root.set("tasks", "idPrefix", next);
                        if (sectionTasksRoot.renameExistingOnCommit && next.length > 0 && prior.length > 0 && prior !== next) {
                            AppController.renameTaskIdPrefix(prior, next);
                            sectionTasksRoot.renameExistingOnCommit = false;
                        }
                    }
                }
                SettingsRow {
                    label: I18n.t("settings.tasks.defaultColumn")
                    hint: I18n.t("settings.tasks.defaultColumn.hint")
                    ValueMenu {
                        id: defaultColumnMenu
                        name: "settings-default-column"
                        accessibleName: I18n.t("settings.tasks.defaultColumn")
                        options: AppController.statuses.filter(s => AppController.statusCategory(s.id) !== "done")
                            .map(s => ({ value: String(s.id), label: String(s.name), keepCase: true }))
                        value: defaultColumnMenu.options.length > 0
                            ? AppController.defaultTaskStatus((root.settings.tasks && root.settings.tasks.defaultStatus) || "")
                            : ""
                        onPicked: (v) => root.set("tasks", "defaultStatus", v)
                    }
                }
                SettingsRow {
                    label: I18n.t("settings.tasks.archiveDone")
                    hint: I18n.t("settings.tasks.archiveDone.hint")
                    ArchiveCombo { objectName: "settings-archive-done" }
                }
            }
            MoreBlock {
                SwitchRow {
                    label: I18n.t("settings.tasks.renameExisting")
                    hint: I18n.t("settings.tasks.renameExisting.hint")
                        .arg(((root.settings.tasks && root.settings.tasks.idPrefix) || "TASK").toUpperCase())
                    checked: sectionTasksRoot.renameExistingOnCommit
                    onToggled: (checked) => sectionTasksRoot.renameExistingOnCommit = checked
                }
                SegRow {
                    label: I18n.t("settings.tasks.defaultPriority")
                    value: (root.settings.tasks && root.settings.tasks.defaultPriority) || "P2"
                    options: [ ({ value: "P0", label: "P0", keepCase: true }), ({ value: "P1", label: "P1", keepCase: true }),
                               ({ value: "P2", label: "P2", keepCase: true }), ({ value: "P3", label: "P3", keepCase: true }) ]
                    onSelected: (value) => root.set("tasks", "defaultPriority", value)
                }
                SliderRow {
                    label: I18n.t("settings.tasks.blockedHi")
                    unit: " " + I18n.t("common.daysShort"); min: 1; max: 14; step: 1
                    value: root._num(root.settings.tasks && root.settings.tasks.autoMoveBlockedAfterDays, 3)
                    onMoved: (value) => root.set("tasks", "autoMoveBlockedAfterDays", Math.round(value))
                }
                SwitchRow {
                    label: I18n.t("settings.tasks.branchOnReview")
                    hint: I18n.t("settings.tasks.branchOnReview.hint")
                    checked: !!(root.settings.tasks && root.settings.tasks.requireBranchOnReview)
                    onToggled: (checked) => root.set("tasks", "requireBranchOnReview", checked)
                }
            }
        }
    }

    // Календарь (sheet X·N-Set-CalNotif).
    Component {
        id: sectionCalendar
        ColumnLayout {
            id: calRoot
            spacing: root.groupGap
            readonly property var subs: AppController.calendarSubscriptions
            // Either end can be edited first. A temporarily reversed range
            // never removes the previous lunch break from the calendar.
            readonly property bool validLunch: lunchStart.acceptableInput && lunchEnd.acceptableInput
                && root._hhmm(lunchStart.currentText()) < root._hhmm(lunchEnd.currentText())
            function commitLunch() {
                if (!validLunch) return;
                root.setGroup("calendar", {lunchStart: root._hhmm(lunchStart.currentText()),
                                           lunchEnd: root._hhmm(lunchEnd.currentText())});
            }
            SettingsGroup {
                objectName: "settings-cal-week"
                title: I18n.t("settings.cal.group.week")
                SettingsRow {
                    id: workDaysRow
                    objectName: "settings-workdays"
                    label: I18n.t("settings.cal.workDays")
                    readonly property var days: (root.settings.calendar && root.settings.calendar.workDays
                                                 && root.settings.calendar.workDays.length > 0)
                                                ? root.settings.calendar.workDays : [1, 2, 3, 4, 5]
                    Flow {
                        Layout.maximumWidth: workDaysRow.width
                        Layout.preferredWidth: Theme.px(330)
                        spacing: Theme.spXs
                        Repeater {
                            model: 7
                            delegate: Rectangle {
                                id: wdChip
                                required property int index
                                readonly property int day: wdChip.index + 1
                                readonly property bool on: workDaysRow.days.indexOf(wdChip.day) >= 0
                                width: wdTxt.implicitWidth + 2 * Theme.spLg; height: Theme.px(28)
                                radius: Theme.radiusMd
                                color: wdChip.on && !root.quiet ? Theme.borderStrong : "transparent"
                                border.color: wdChip.on && root.quiet ? Theme.fieldBorder : "transparent"
                                border.width: 1
                                Text {
                                    id: wdTxt
                                    anchors.centerIn: parent
                                    // The case every option on the page has ("Mon"
                                    // bold, "mon" quiet), as "Week starts on" has it
                                    // (F3-EYES-14).
                                    readonly property string _name: I18n.dayName(wdChip.day % 7)
                                    textFormat: Text.PlainText
                                    text: root.opt(_name.charAt(0).toUpperCase() + _name.slice(1), false)
                                    color: wdChip.on ? Theme.text : Theme.textDim
                                    font.pixelSize: Theme.fsSm
                                    font.weight: wdChip.on && !root.quiet ? Theme.fwHeading : Theme.fwBody
                                }
                                ClickArea {
                                    objectName: "settings-workday-" + wdChip.day
                                    label: I18n.t("settings.cal.workDays") + ": " + I18n.dayName(wdChip.day % 7)
                                    showTip: false
                                    role: Accessible.CheckBox
                                    checkable: true
                                    checked: wdChip.on
                                    onActivated: {
                                        const next = workDaysRow.days.slice();
                                        const i = next.indexOf(wdChip.day);
                                        if (i >= 0) next.splice(i, 1); else next.push(wdChip.day);
                                        next.sort();
                                        // At least one working day.
                                        if (next.length > 0) root.set("calendar", "workDays", next);
                                    }
                                }
                            }
                        }
                    }
                }
                // The hours as a pill; a click opens the two ends.
                WorkHoursRow {
                    objectName: "settings-work-hours"
                    label: I18n.t("settings.cal.workHours")
                    hint: I18n.t("settings.cal.workHours.hint")
                }
                // Lunch (APP-319): off by default. On a working day it is
                // neither free time nor a place for a new block.
                SwitchRow {
                    objectName: "settings-lunch"
                    label: I18n.t("settings.cal.lunch")
                    hint: I18n.t("settings.cal.lunch.hint")
                    checked: !!(root.settings.calendar && root.settings.calendar.lunchOn)
                    onToggled: (checked) => root.set("calendar", "lunchOn", checked)
                }
                SettingsTextRow {
                    id: lunchStart
                    objectName: "settings-lunch-start"
                    visible: !!(root.settings.calendar && root.settings.calendar.lunchOn)
                    label: I18n.t("settings.cal.lunchStart")
                    mono: true; placeholder: "13:00"
                    fieldWidth: Theme.px(80)
                    clockTime: true
                    validValue: calRoot.validLunch
                    status: !acceptableInput ? I18n.t("settings.cal.standupTime.invalid") : ""
                    value: (root.settings.calendar && root.settings.calendar.lunchStart) || "13:00"
                    onCommitted: calRoot.commitLunch()
                }
                SettingsTextRow {
                    id: lunchEnd
                    objectName: "settings-lunch-end"
                    visible: !!(root.settings.calendar && root.settings.calendar.lunchOn)
                    label: I18n.t("settings.cal.lunchEnd")
                    mono: true; placeholder: "14:00"
                    fieldWidth: Theme.px(80)
                    clockTime: true
                    validValue: calRoot.validLunch
                    status: invalid && lunchStart.acceptableInput ? I18n.t("settings.cal.lunch.invalid") : ""
                    value: (root.settings.calendar && root.settings.calendar.lunchEnd) || "14:00"
                    onCommitted: calRoot.commitLunch()
                }
                SegRow {
                    objectName: "settings-week-start"
                    label: I18n.t("settings.cal.weekStart")
                    value: (root.settings.calendar && root.settings.calendar.weekStart) || "mon"
                    options: [
                        ({value: "mon", label: I18n.t("settings.cal.weekStart.mon")}),
                        ({value: "sun", label: I18n.t("settings.cal.weekStart.sun")})
                    ]
                    onSelected: (value) => root.set("calendar", "weekStart", value)
                }
            }
            SettingsGroup {
                objectName: "settings-cal-today"
                title: I18n.t("settings.cal.group.today")
                // Today with one profile or every one (A1-17): another
                // profile's rows are labelled and open in that profile.
                SegRow {
                    objectName: "settings-today-scope"
                    label: I18n.t("settings.cal.todayScope")
                    hint: I18n.t("settings.cal.todayScope.hint")
                    value: (root.settings.calendar && root.settings.calendar.todayScope) || "profile"
                    options: [
                        ({value: "profile", label: I18n.t("settings.cal.todayScope.this")}),
                        ({value: "all", label: I18n.t("settings.cal.todayScope.all")})
                    ]
                    onSelected: (value) => root.set("calendar", "todayScope", value)
                }
                // Today's "Ближайшие" deadlines (dogfood 2026-10-19): how
                // many days after the shown day they reach.
                SegRow {
                    objectName: "settings-deadline-horizon"
                    label: I18n.t("settings.cal.deadlineHorizon")
                    hint: I18n.t("settings.cal.deadlineHorizon.hint")
                    value: AppController.appSettingsJson.length >= 0 ? String(AppController.deadlineHorizon()) : "7"
                    options: AppController.deadlineHorizonChoices().map(n => ({
                        value: String(n),
                        label: n <= 1 ? I18n.t("today.horizon.tomorrow") : I18n.count(n, "today.horizon.days")
                    }))
                    onSelected: (value) => root.set("calendar", "deadlineHorizon", Number(value))
                }
            }
            SettingsGroup {
                objectName: "settings-cal-subs"
                title: I18n.t("settings.cal.group.subs")
                // Source management also covers CalDAV and desktop Outlook.
                ActRow {
                    id: icsRow
                    objectName: "settings-ics"
                    label: I18n.t("settings.cal.ics")
                    status: {
                        const s = calRoot.subs || [];
                        if (s.length === 0) return I18n.t("settings.cal.ics.none");
                        return s.map(source => sourceCard.summaryOf(source)).join(" · ");
                    }
                    actions: (calRoot.subs || []).length > 0
                        ? [ ({ value: "add", label: I18n.t("settings.cal.manage") }), ({ value: "refresh", label: I18n.t("settings.cal.ics.refresh") }) ]
                        : [ ({ value: "add", label: "+ " + I18n.t("settings.cal.ics.add") }) ]
                    onTriggered: (v) => {
                        if (v === "refresh") {
                            for (let i = 0; i < calRoot.subs.length; i++) AppController.refreshCalendarSubscription(calRoot.subs[i].id);
                        } else {
                            icsPopup.open();
                        }
                    }
                    Popup {
                        id: icsPopup
                        objectName: "calendar-source-popup"
                        parent: Overlay.overlay
                        anchors.centerIn: parent
                        modal: true
                        focus: true
                        closePolicy: Popup.NoAutoClose
                        function dismissTop() {
                            sourceCard.confirmClose(() => icsPopup.close());
                            return true;
                        }
                        Overlay.onPressed: if (PopupStack.isTopmost(icsPopup, Overlay.overlay)
                            && PopupStack.pressedOutside(icsPopup, AppController.lastPressGlobalPos())) icsPopup.dismissTop()
                        Connections {
                            target: AppController
                            function onActiveProfileChanged() { if (icsPopup.visible) icsPopup.close(); }
                        }
                        padding: Theme.inset
                        width: Math.min(Theme.px(860), (parent ? parent.width : 860) - 2 * Theme.spMd)
                        height: Math.min(sourceCard.implicitHeight + 2 * padding, (parent ? parent.height : 600) - 2 * Theme.spMd)
                        background: PopupSurface {}
                        contentItem: Flickable {
                            id: sourceScroll
                            clip: true
                            contentWidth: width
                            contentHeight: sourceCard.height
                            boundsBehavior: Flickable.StopAtBounds
                            ScrollBar.vertical: ThinScrollBar { cue: true }
                            Keys.onEscapePressed: event => { if (!event.isAutoRepeat) icsPopup.dismissTop(); }
                            function reveal() {
                                const target = sourceScroll.Window.activeFocusItem;
                                if (icsPopup.opened && target && root._isInside(target, sourceCard))
                                    root._keepVisible(sourceScroll, target);
                            }
                            Connections {
                                target: sourceScroll.Window.window
                                function onActiveFocusItemChanged() { if (icsPopup.opened) Qt.callLater(sourceScroll.reveal); }
                            }
                            CalendarSubscriptionsCard {
                                id: sourceCard
                                embedded: true
                                onCloseRequested: icsPopup.dismissTop()
                                width: sourceScroll.contentWidth
                                height: implicitHeight
                            }
                        }
                        onOpened: {
                            sourceScroll.contentX = 0;
                            sourceScroll.contentY = 0;
                            sourceCard.focusInput();
                        }
                        onClosed: sourceCard.clearCredentials()
                    }
                }
                // My answer to an invitation: read from the calendar by
                // my address; Outlook on this computer knows it by itself.
                SettingsTextRow {
                    objectName: "settings-cal-my-addresses"
                    label: I18n.t("settings.cal.myAddresses")
                    hint: I18n.t("settings.cal.myAddresses.hint")
                    mono: true
                    placeholder: "me@corp.local"
                    value: (root.settings.calendar && root.settings.calendar.myAddresses) || ""
                    onCommitted: (text) => root.set("calendar", "myAddresses", String(text).trim() || undefined)
                }
                SwitchRow {
                    objectName: "settings-cal-hide-declined"
                    label: I18n.t("settings.cal.hideDeclined")
                    hint: I18n.t("settings.cal.hideDeclined.hint")
                    checked: !(root.settings.calendar && root.settings.calendar.hideDeclined === false)
                    onToggled: (checked) => root.set("calendar", "hideDeclined", checked)
                }
            }
            MoreBlock {
                SwitchRow {
                    label: I18n.t("settings.cal.showWeekends")
                    checked: !!(root.settings.calendar && root.settings.calendar.showWeekends)
                    onToggled: (checked) => root.set("calendar", "showWeekends", checked)
                }
                SegRow {
                    label: I18n.t("settings.cal.snap")
                    value: String(root._num(root.settings.calendar && root.settings.calendar.snapMinutes, 15))
                    options: ["5", "10", "15", "30"].map((m) => ({ value: m, label: m + " " + I18n.t("common.minutes"), keepCase: true }))
                    onSelected: (value) => root.set("calendar", "snapMinutes", parseInt(value))
                }
                SwitchRow {
                    objectName: "settings-cal-auto-focus"
                    label: I18n.t("settings.cal.autoFocus")
                    hint: I18n.t("settings.cal.autoFocus.hint")
                    checked: !!(root.settings.calendar && root.settings.calendar.autoFocusBlock)
                    onToggled: (checked) => root.set("calendar", "autoFocusBlock", checked)
                }
                SliderRow {
                    // This is the fallback for manual drag to Calendar as
                    // well, even when automatic scheduling is turned off.
                    objectName: "settings-cal-focus-duration"
                    label: I18n.t("settings.cal.focusDuration")
                    hint: I18n.t("settings.cal.focusDuration.hint")
                    unit: " " + I18n.t("common.minutes"); min: 30; max: 240; step: 15
                    value: root._num(root.settings.calendar && root.settings.calendar.focusBlockDuration, 90)
                    onMoved: (value) => root.set("calendar", "focusBlockDuration", value)
                }
                SettingsTextRow {
                    objectName: "standupTimeRow"
                    label: I18n.t("settings.cal.standupTime")
                    mono: true; placeholder: "10:00"
                    fieldWidth: Theme.px(80)
                    clockTime: true
                    status: invalid ? I18n.t("settings.cal.standupTime.invalid") : ""
                    value: (root.settings.calendar && root.settings.calendar.standupTime) || ""
                    onCommitted: (text) => root.set("calendar", "standupTime", text)
                }
            }
        }
    }

    // Уведомления (sheet X·N-Set-CalNotif): segments, quiet hours last.
    Component {
        id: sectionNotifications
        ColumnLayout {
            id: notifRoot
            spacing: root.groupGap
            readonly property var n: root.settings.notifications || ({})
            readonly property var sound: root.settings.sound || ({})
            SettingsGroup {
                objectName: "settings-notif-what"
                title: I18n.t("settings.notif.group.what")
                // Off, at the start, or 5 / 15 minutes before; the chimes
                // follow the sound switch.
                SegRow {
                    objectName: "settings-notif-meetings"
                    label: I18n.t("settings.notif.meetings")
                    hint: I18n.t("settings.notif.meetings.hint")
                    readonly property int lead: root._num(notifRoot.n.meetingLead, 5)
                    value: notifRoot.n.meetingReminders === false ? "off" : String(lead)
                    options: [ ({ value: "15", label: I18n.t("settings.notif.lead15") }),
                               ({ value: "5", label: I18n.t("settings.notif.lead5") }),
                               ({ value: "0", label: I18n.t("settings.notif.leadStart") }),
                               ({ value: "off", label: I18n.t("settings.off") }) ]
                    onSelected: (value) => {
                        if (value === "off") { root.set("notifications", "meetingReminders", false); return; }
                        root.set("notifications", "meetingReminders", true);
                        root.set("notifications", "meetingLead", parseInt(value));
                    }
                }
                // One reminder ahead of a deadline; the lead is said as it is.
                SegRow {
                    objectName: "settings-notif-deadlines"
                    label: I18n.t("settings.notif.deadlines")
                    hint: I18n.t("settings.notif.deadlines.hint")
                    value: notifRoot.n.deadlineReminders === false ? "off" : "on"
                    options: [ ({ value: "on", label: I18n.t("settings.notif.deadlineLead").arg(root._num(notifRoot.n.deadlineLeadHours, 24)) }),
                               ({ value: "off", label: I18n.t("settings.off") }) ]
                    onSelected: (value) => root.set("notifications", "deadlineReminders", value === "on")
                }
                SegRow {
                    objectName: "settings-task-block-reminders"
                    label: I18n.t("settings.notif.taskBlock")
                    hint: I18n.t("settings.notif.taskBlock.hint")
                    value: notifRoot.n.taskBlockReminders === true ? "on" : "off"
                    options: [ ({ value: "on", label: I18n.t("settings.on") }), ({ value: "off", label: I18n.t("settings.off") }) ]
                    onSelected: (value) => root.set("notifications", "taskBlockReminders", value === "on")
                }
                // My merge / pull request's CI went red (APP-318): on by
                // default (owner, 2026-10-16).
                SegRow {
                    objectName: "settings-ci-failed"
                    label: I18n.t("settings.notif.ciFailed")
                    hint: I18n.t("settings.notif.ciFailed.hint")
                    value: notifRoot.n.ciFailed === false ? "off" : "on"
                    options: [ ({ value: "on", label: I18n.t("settings.on") }), ({ value: "off", label: I18n.t("settings.off") }) ]
                    onSelected: (value) => root.set("notifications", "ciFailed", value === "on")
                }
                // ...and went green after a run: on, quieter (no sound).
                SegRow {
                    objectName: "settings-ci-passed"
                    label: I18n.t("settings.notif.ciPassed")
                    hint: I18n.t("settings.notif.ciPassed.hint")
                    value: notifRoot.n.ciPassed === false ? "off" : "on"
                    options: [ ({ value: "on", label: I18n.t("settings.on") }), ({ value: "off", label: I18n.t("settings.off") }) ]
                    onSelected: (value) => root.set("notifications", "ciPassed", value === "on")
                }
            }
            SettingsGroup {
                objectName: "settings-notif-how"
                title: I18n.t("settings.notif.group.how")
                SwitchRow {
                    objectName: "settings-desktop-notif"
                    label: I18n.t("settings.notif.desktopNotif")
                    hint: I18n.t("settings.notif.desktopNotif.hint")
                    checked: notifRoot.n.desktopNotif !== false
                    onToggled: (checked) => root.set("notifications", "desktopNotif", checked)
                }
                // The sound palette (APP-177): off by default.
                SegRow {
                    objectName: "settings-sound-enabled"
                    label: I18n.t("settings.sound.enabled")
                    hint: I18n.t("settings.sound.enabled.hint")
                    value: notifRoot.sound.enabled === true ? "on" : "off"
                    options: [ ({ value: "on", label: I18n.t("settings.on") }), ({ value: "off", label: I18n.t("settings.off") }) ]
                    onSelected: (value) => root.set("sound", "enabled", value === "on")
                }
                // Quiet hours as a pill (20:00 – 09:00); a click opens the ends.
                SettingsRow {
                    id: quietRow
                    objectName: "settings-quiet-hours"
                    label: I18n.t("settings.notif.quietHours")
                    hint: I18n.t("settings.notif.quietHours.hint")
                    ValueMenu {
                        name: "settings-quiet-hours"
                        mono: notifRoot.n.quietHours !== false
                        accessibleName: I18n.t("settings.notif.quietHours")
                        value: notifRoot.n.quietHours === false ? "off" : "on"
                        options: [ ({ value: "on", label: (notifRoot.n.quietFrom || "19:00") + " – " + (notifRoot.n.quietTo || "09:00"), keepCase: true }),
                                   ({ value: "off", label: I18n.t("settings.off") }) ]
                        onPicked: (v) => {
                            if (v === "off") { root.set("notifications", "quietHours", false); return; }
                            if (notifRoot.n.quietHours === false) root.set("notifications", "quietHours", true);
                            else quietPopup.openUnder(quietRow);
                        }
                    }
                    EditPopup {
                        id: quietPopup
                        objectName: "settings-quiet-popup"
                        initialItem: quietFrom
                        modal: true
                        readonly property bool same: quietFrom.acceptableInput && quietTo.acceptableInput
                            && root._hhmm(quietFrom.text) === root._hhmm(quietTo.text)
                        readonly property bool valid: quietFrom.acceptableInput && quietTo.acceptableInput && !same
                        readonly property bool dirty: quietFrom.text !== (notifRoot.n.quietFrom || "19:00")
                            || quietTo.text !== (notifRoot.n.quietTo || "09:00")
                        closePolicy: Popup.CloseOnEscape | (dirty ? 0 : Popup.CloseOnPressOutside)
                        onAboutToShow: {
                            quietFrom.text = notifRoot.n.quietFrom || "19:00";
                            quietTo.text = notifRoot.n.quietTo || "09:00";
                            quietFrom.selectAll();
                        }
                        function save() {
                            if (!opened || !valid) return;
                            root.setGroup("notifications", {quietFrom: root._hhmm(quietFrom.text),
                                                            quietTo: root._hhmm(quietTo.text)});
                            close();
                        }
                        RowLayout {
                            spacing: Theme.spMd
                            Text { text: I18n.t("common.from"); color: Theme.textMuted; font.pixelSize: Theme.fsSm }
                            DesktopField {
                                id: quietFrom
                                Accessible.name: I18n.t("common.from")
                                objectName: "settings-quiet-from"
                                implicitWidth: Theme.px(72); implicitHeight: Theme.px(28)
                                validator: RegularExpressionValidator { regularExpression: root._hhmmRe }
                                color: Theme.text; font.family: Theme.fontMono; font.pixelSize: Theme.fsSm
                                background: FieldFrame {}
                                onAccepted: quietPopup.save()
                            }
                            Text { text: I18n.t("common.to"); color: Theme.textMuted; font.pixelSize: Theme.fsSm }
                            DesktopField {
                                id: quietTo
                                Accessible.name: I18n.t("common.to")
                                objectName: "settings-quiet-to"
                                implicitWidth: Theme.px(72); implicitHeight: Theme.px(28)
                                validator: RegularExpressionValidator { regularExpression: root._hhmmRe }
                                color: Theme.text; font.family: Theme.fontMono; font.pixelSize: Theme.fsSm
                                background: FieldFrame {}
                                onAccepted: quietPopup.save()
                            }
                        }
                        Text {
                            visible: !quietPopup.valid
                            Layout.fillWidth: true
                            Layout.preferredWidth: 0
                            text: I18n.t(quietPopup.same ? "settings.notif.quietDifferent" : "settings.cal.standupTime.invalid")
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                            color: Theme.danger
                            font.pixelSize: Theme.fsSm
                        }
                        RowLayout {
                            Layout.alignment: Qt.AlignRight
                            spacing: Theme.spMd
                            ActionButton { text: I18n.t("common.cancel"); onActivated: quietPopup.close() }
                            ActionButton {
                                objectName: "settings-quiet-save"
                                kind: "primary"
                                text: I18n.t("common.save")
                                enabled: quietPopup.valid
                                onActivated: quietPopup.save()
                            }
                        }
                    }
                }
            }
            MoreBlock {
                ActRow {
                    objectName: "settings-test-notification"
                    label: I18n.t("settings.notif.test")
                    actions: [ ({ value: "test", label: I18n.t("settings.notif.testButton") }) ]
                    onTriggered: AppController.sendTestNotification()
                }
                SliderRow {
                    visible: notifRoot.n.deadlineReminders !== false
                    label: I18n.t("settings.notif.leadHours")
                    unit: " " + I18n.t("common.hoursShort"); min: 1; max: 72; step: 1
                    value: root._num(notifRoot.n.deadlineLeadHours, 24)
                    onMoved: (value) => root.set("notifications", "deadlineLeadHours", Math.round(value))
                }
                SliderRow {
                    objectName: "settings-task-block-lead"
                    visible: notifRoot.n.taskBlockReminders === true
                    label: I18n.t("settings.notif.taskBlockLead")
                    unit: " " + I18n.t("common.minutes"); min: 0; max: 5; step: 5
                    value: root._num(notifRoot.n.taskBlockLead, 0)
                    onMoved: (value) => root.set("notifications", "taskBlockLead", value)
                }
                // The two snooze buttons on a reminder (APP-155).
                SliderRow {
                    objectName: "settings-snooze-short"
                    label: I18n.t("settings.notif.snoozeShort")
                    unit: " " + I18n.t("common.minutes"); min: 5; max: 30; step: 5
                    value: root._num(notifRoot.n.snoozeShortMin, 10)
                    onMoved: (value) => root.set("notifications", "snoozeShortMin", value)
                }
                SliderRow {
                    objectName: "settings-snooze-long"
                    label: I18n.t("settings.notif.snoozeLong")
                    unit: " " + I18n.t("common.minutes"); min: 30; max: 240; step: 30
                    value: root._num(notifRoot.n.snoozeLongMin, 60)
                    onMoved: (value) => root.set("notifications", "snoozeLongMin", value)
                }
                SwitchRow {
                    label: I18n.t("settings.notif.standupReminder")
                    checked: notifRoot.n.standupReminder !== false
                    onToggled: (checked) => root.set("notifications", "standupReminder", checked)
                }
                SwitchRow {
                    label: I18n.t("settings.notif.blockedDigest")
                    checked: notifRoot.n.blockedDailyDigest === true
                    onToggled: (checked) => root.set("notifications", "blockedDailyDigest", checked)
                }
                SwitchRow {
                    objectName: "settings-weekly-recap"
                    label: I18n.t("settings.notif.weeklyRecap")
                    hint: I18n.t("settings.notif.weeklyRecap.hint")
                    checked: notifRoot.n.weeklyRecap !== false
                    onToggled: (checked) => root.set("notifications", "weeklyRecap", checked)
                }
                // Letting go of the slider plays the "done" sound at the new level.
                SliderRow {
                    id: soundVolumeRow
                    objectName: "settings-sound-volume"
                    visible: notifRoot.sound.enabled === true
                    label: I18n.t("settings.sound.volume")
                    min: 0; max: 100; step: 5
                    value: typeof notifRoot.sound.volume === "number" ? notifRoot.sound.volume : 55
                    onMoved: (value) => root.set("sound", "volume", Math.round(value))
                    onReleased: AppController.previewSound(Math.round(soundVolumeRow.value))
                }
                SwitchRow {
                    objectName: "settings-sound-alerts"
                    visible: notifRoot.sound.enabled === true
                    label: I18n.t("settings.notif.soundOnPing")
                    hint: I18n.t("settings.notif.soundOnPing.hint")
                    checked: notifRoot.n.soundOnPing === true
                    onToggled: (checked) => root.set("notifications", "soundOnPing", checked)
                }
                SwitchRow {
                    objectName: "settings-sound-meeting"
                    visible: notifRoot.sound.enabled === true
                    label: I18n.t("settings.sound.meeting")
                    hint: I18n.t("settings.sound.meeting.hint")
                    checked: notifRoot.sound.meetingChimes !== false
                    onToggled: (checked) => root.set("sound", "meetingChimes", checked)
                }
                SettingsTextRow {
                    id: chimeMinutesRow
                    objectName: "settings-sound-meeting-minutes"
                    visible: notifRoot.sound.enabled === true && notifRoot.sound.meetingChimes !== false
                    label: I18n.t("settings.sound.meetingMinutes")
                    hint: I18n.t("settings.sound.meetingMinutes.hint")
                    validValue: currentText().split(",").every(m => Number(m) >= 1 && Number(m) <= 120)
                    status: chimeMinutesRow.invalid ? I18n.t("settings.sound.meetingMinutes.invalid") : ""
                    placeholder: "15, 10, 5"
                    fieldWidth: 120
                    validator: RegularExpressionValidator { regularExpression: /^\s*\d{1,3}(\s*,\s*\d{1,3}){0,2}\s*$/ }
                    value: root.chimeMinutesText(notifRoot.sound.meetingChimeMinutes)
                    onCommitted: (text) => {
                        const list = root.parseChimeMinutes(text);
                        if (list.length > 0) root.set("sound", "meetingChimeMinutes", list);
                    }
                }
            }
        }
    }

    // Подстраховка (sheet X·N-Set-CalNotif): how Tabless keeps the data.
    Component {
        id: sectionSafety
        ColumnLayout {
            id: safetyRoot
            spacing: root.groupGap
            readonly property var d: root.settings.data || ({})
            SettingsGroup {
                objectName: "settings-safety-history"
                title: I18n.t("settings.safety.group.history")
                SegRow {
                    objectName: "settings-history-every"
                    label: I18n.t("settings.safety.snapshots")
                    value: safetyRoot.d.historyEvery === "daily" ? "daily" : "hourly"
                    options: [ ({ value: "daily", label: I18n.t("settings.safety.everyDay") }),
                               ({ value: "hourly", label: I18n.t("settings.safety.everyHour") }) ]
                    onSelected: (value) => root.set("data", "historyEvery", value)
                }
                SegRow {
                    objectName: "settings-history-days"
                    label: I18n.t("settings.safety.keep")
                    hint: I18n.t("settings.safety.keep.hint")
                    readonly property int cur: root._num(safetyRoot.d.historyDays, 30)
                    value: String(cur)
                    options: {
                        const base = [7, 14, 30];
                        if (base.indexOf(cur) < 0) base.push(cur);
                        return base.map((n) => ({ value: String(n), label: String(n), keepCase: true }));
                    }
                    onSelected: (value) => root.set("data", "historyDays", parseInt(value))
                }
                SegRow {
                    objectName: "settings-snapshot-before-import"
                    label: I18n.t("settings.safety.beforeImport")
                    value: safetyRoot.d.snapshotBeforeImport === false ? "no" : "yes"
                    options: [ ({ value: "yes", label: I18n.t("settings.on") }), ({ value: "no", label: I18n.t("settings.off") }) ]
                    onSelected: (value) => root.set("data", "snapshotBeforeImport", value === "yes")
                }
            }
            SettingsGroup {
                objectName: "settings-safety-immersion-group"
                title: I18n.t("settings.safety.group.immersion")
                SegRow {
                    objectName: "settings-safety-immersion"
                    label: I18n.t("settings.safety.immersion")
                    hint: I18n.keyHint("focus.immersion", "settings.safety.immersion.hint", "settings.safety.immersion.noKey")
                    value: AppController.safety.immersion === true ? "on" : "off"
                    options: [ ({ value: "on", label: I18n.t("settings.on") }), ({ value: "off", label: I18n.t("settings.off") }) ]
                    onSelected: (value) => AppController.setSafetySetting("immersion", value === "on")
                }
                SwitchRow {
                    objectName: "settings-safety-immersionPassMeetings"
                    visible: AppController.safety.immersion === true
                    label: I18n.t("settings.safety.immersionPassMeetings")
                    hint: I18n.t("settings.safety.immersionPassMeetings.hint")
                    checked: AppController.safety.immersionPassMeetings !== false
                    onToggled: (checked) => AppController.setSafetySetting("immersionPassMeetings", checked)
                }
            }
            MoreBlock {
                SwitchRow {
                    objectName: "settings-safety-endOfDay"
                    label: I18n.t("settings.safety.endOfDay")
                    hint: I18n.t("settings.safety.endOfDay.hint")
                    checked: AppController.safety.endOfDay === true
                    onToggled: (checked) => AppController.setSafetySetting("endOfDay", checked)
                }
                SettingsTextRow {
                    objectName: "settings-safety-endOfDayTime"
                    visible: AppController.safety.endOfDay === true
                    label: I18n.t("settings.safety.endOfDayTime")
                    status: invalid ? I18n.t("settings.cal.standupTime.invalid") : ""
                    mono: true; placeholder: "18:00"
                    fieldWidth: Theme.px(80)
                    clockTime: true
                    value: AppController.safety.endOfDayTime || "18:00"
                    onCommitted: (text) => AppController.setSafetySetting("endOfDayTime", text)
                }
                SliderRow {
                    objectName: "settings-safety-staleDays"
                    visible: AppController.safety.endOfDay === true
                    label: I18n.t("settings.safety.staleDays")
                    unit: " " + I18n.t("common.daysShort"); min: 1; max: 14; step: 1
                    value: root._num(AppController.safety.staleDays, 3)
                    onMoved: (value) => AppController.setSafetySetting("staleDays", Math.round(value))
                }
                SwitchRow {
                    objectName: "settings-safety-waiting"
                    label: I18n.t("settings.safety.waiting")
                    hint: I18n.t("settings.safety.waiting.hint")
                    checked: AppController.safety.waitingOn === true
                    onToggled: (checked) => AppController.setSafetySetting("waitingOn", checked)
                }
                SliderRow {
                    objectName: "settings-safety-waitingDays"
                    visible: AppController.safety.waitingOn === true
                    label: I18n.t("settings.safety.waitingDays")
                    unit: " " + I18n.t("common.daysShort"); min: 1; max: 14; step: 1
                    value: root._num(AppController.safety.waitingDays, 2)
                    onMoved: (value) => AppController.setSafetySetting("waitingDays", Math.round(value))
                }
                SwitchRow {
                    objectName: "settings-safety-seenBefore"
                    label: I18n.t("settings.safety.seen")
                    hint: I18n.t("settings.safety.seen.hint")
                    checked: AppController.safety.seenBefore === true
                    onToggled: (checked) => AppController.setSafetySetting("seenBefore", checked)
                }
                SwitchRow {
                    objectName: "settings-safety-standupDraft"
                    label: I18n.t("settings.safety.standup")
                    hint: I18n.t("settings.safety.standup.hint")
                    checked: AppController.safety.standupDraft === true
                    onToggled: (checked) => AppController.setSafetySetting("standupDraft", checked)
                }
            }
            SettingsGroup {
                objectName: "settings-devtools-group"
                title: I18n.t("settings.dev.group")
                SwitchRow {
                    objectName: "settings-dev-retro"
                    label: I18n.t("settings.dev.retro")
                    hint: I18n.t("settings.dev.retro.hint")
                    checked: AppController.devTools.retrospective !== false
                    onToggled: (checked) => AppController.setDevToolSetting("retrospective", checked)
                }
                SwitchRow {
                    objectName: "settings-dev-utils"
                    label: I18n.t("settings.dev.utils")
                    hint: I18n.keyHint("devtools.open", "settings.dev.utils.hint", "settings.dev.utils.noKey")
                    checked: AppController.devTools.devUtils !== false
                    onToggled: (checked) => AppController.setDevToolSetting("devUtils", checked)
                }
                SwitchRow {
                    objectName: "settings-dev-errorMemory"
                    label: I18n.t("settings.dev.errorMemory")
                    hint: {
                        const key = I18n.shortcut("palette.open") || I18n.shortcut("palette.open.alt");
                        return key ? I18n.t("settings.dev.errorMemory.hint").arg(key)
                                   : I18n.t("settings.dev.errorMemory.noKey");
                    }
                    checked: AppController.devTools.errorMemory !== false
                    onToggled: (checked) => AppController.setDevToolSetting("errorMemory", checked)
                }
                SwitchRow {
                    objectName: "settings-dev-debugLog"
                    label: I18n.t("settings.dev.debugLog")
                    hint: I18n.t("settings.dev.debugLog.hint")
                    checked: AppController.devTools.debugLog !== false
                    onToggled: (checked) => AppController.setDevToolSetting("debugLog", checked)
                }
                SwitchRow {
                    objectName: "settings-dev-wipCycleTime"
                    label: I18n.t("settings.dev.wipCycleTime")
                    hint: I18n.t("settings.dev.wipCycleTime.hint")
                    checked: AppController.devTools.wipCycleTime !== false
                    onToggled: (checked) => AppController.setDevToolSetting("wipCycleTime", checked)
                }
                SegRow {
                    objectName: "settings-dev-softWipDefault"
                    visible: AppController.devTools.wipCycleTime !== false
                    label: I18n.t("settings.dev.softWipDefault")
                    value: String(root._num(AppController.devTools.softWipDefault, 3))
                    options: [
                        ({ value: "0", label: I18n.t("settings.dev.softWip.off") }),
                        ({ value: "2", label: "2", keepCase: true }),
                        ({ value: "3", label: "3", keepCase: true }),
                        ({ value: "4", label: "4", keepCase: true }),
                        ({ value: "5", label: "5", keepCase: true })
                    ]
                    onSelected: (value) => AppController.setDevToolSetting("softWipDefault", parseInt(value))
                }
            }
            MoreBlock {
                SwitchRow {
                    objectName: "settings-dev-breadcrumb"
                    label: I18n.t("settings.dev.breadcrumb")
                    hint: I18n.t("settings.dev.breadcrumb.hint")
                    checked: AppController.devTools.contextBreadcrumb === true
                    onToggled: (checked) => AppController.setDevToolSetting("contextBreadcrumb", checked)
                }
                SwitchRow {
                    objectName: "settings-dev-deepWork"
                    label: I18n.t("settings.dev.deepWork")
                    hint: I18n.t("settings.dev.deepWork.hint")
                    checked: AppController.devTools.deepWorkBudget === true
                    onToggled: (checked) => AppController.setDevToolSetting("deepWorkBudget", checked)
                }
                SwitchRow {
                    objectName: "settings-dev-branchTodos"
                    label: I18n.t("settings.dev.branchTodos")
                    hint: I18n.t("settings.dev.branchTodos.hint")
                    checked: AppController.devTools.branchTodoScan === true
                    onToggled: (checked) => AppController.setDevToolSetting("branchTodoScan", checked)
                }
            }
        }
    }

    // Клавиши (sheet X·N-Set-StyleKeys): find an action, rebind it in place.
    Component {
        id: sectionShortcuts
        ColumnLayout {
            id: keysRoot
            objectName: "shortcut-editor"
            spacing: root.groupGap
            property string query: ""
            // The action recording now, "" when none; what it has heard; who
            // holds that key already.
            property string capturingId: ""
            property bool resetting: false
            property Item recordingRow: null
            function checkFocus() {
                if (!keysRoot.capturing) return;
                for (let p = keysRoot.Window.activeFocusItem; p; p = p.parent)
                    if (p === keysRoot.recordingRow) return;
                keysRoot.cancel();
            }
            Connections {
                target: keysRoot.Window.window
                enabled: keysRoot.capturing
                function onActiveFocusItemChanged() { Qt.callLater(keysRoot.checkFocus); }
            }
            TapHandler {
                enabled: keysRoot.capturing
                parent: root
                onTapped: point => {
                    const row = keysRoot.recordingRow;
                    if (row && !row.contains(row.mapFromItem(root, point.position))) keysRoot.cancel();
                }
            }
            property string candidate: ""
            property string conflictId: ""
            property bool conflictBuiltin: false
            property string reserved: ""
            // A key every app uses for one thing: taken after a question (A7-9).
            property string soft: ""
            readonly property bool capturing: capturingId.length > 0
            function cancelSettingsEdit() {
                if (keysRoot.capturing) {
                    keysRoot.cancel();
                    return true;
                }
                if (!keysRoot.query.length) return false;
                keysSearch.clear();
                keysSearch.forceActiveFocus(Qt.TabFocusReason);
                return true;
            }
            onCapturingChanged: {
                if (root.settingsBus && root.settingsBus.setKeyCapture) root.settingsBus.setKeyCapture(keysRoot.capturing);
            }
            // Windows and the desktop portal can deliver a registered chord
            // as an OS activation without a KeyPress reaching the recorder.
            readonly property bool recordGlobalKeys: keysRoot.capturing && keysRoot.visible && keysRoot.Window.active
                && keysRoot.Window.activeFocusItem?.objectName === "hotkey-chip-" + keysRoot.capturingId
                && root._isInside(keysRoot.Window.activeFocusItem, keysRoot.recordingRow)
            onRecordGlobalKeysChanged: AppController.setRecordingGlobalShortcuts(keysRoot.recordGlobalKeys)
            Component.onDestruction: {
                if (keysRoot.recordGlobalKeys) AppController.setRecordingGlobalShortcuts(false);
                if (keysRoot.capturing && root.settingsBus && root.settingsBus.setKeyCapture) root.settingsBus.setKeyCapture(false);
            }
            onVisibleChanged: if (!visible && keysRoot.capturing) keysRoot.cancel()
            onQueryChanged: if (keysRoot.capturing) keysRoot.cancel()
            Connections {
                target: AppController
                function onShortcutsChanged() { if (keysRoot.capturing) keysRoot.cancel(); }
                function onGlobalShortcutRecorded(sequence) {
                    if (!keysRoot.recordGlobalKeys) return;
                    if (sequence) keysRoot.propose(sequence, false);
                    else {
                        keysRoot.start(keysRoot.capturingId);
                        keysRoot.reserved = I18n.t("settings.keys.portalShortcut");
                    }
                }
            }

            // The search index and the editor use the same bindings. A row
            // owns every key for one action, including unbound alternatives.
            readonly property var catalog: KeyRules.shortcutRows(AppController.shortcuts)
            readonly property var rows: {
                const q = Idx.norm(keysRoot.query);
                const filter = KeyRules.keyFilter(keysRoot.query);
                let group = "";
                const result = [];
                for (const row of keysRoot.catalog) {
                    if (q.length > 0 && !Idx.textMatches(q, row.label, row.labelEn)
                            && !Idx.textMatches(q, row.description, "")
                            && !Idx.shortcutAliases(row.id).some(term => Idx.textMatches(q, term, ""))
                            && !(filter ? KeyRules.filterMatches(filter, row.keys)
                                        : row.keys.some(s => String(AppController.keyText(s)).toLowerCase().indexOf(q) >= 0)))
                        continue;
                    result.push(Object.assign({first: row.group !== group}, row));
                    group = row.group;
                }
                return result;
            }
            function start(id, row) {
                if (row) keysRoot.recordingRow = row;
                keysRoot.resetting = false;
                keysRoot.capturingId = id;
                keysRoot.candidate = "";
                keysRoot.conflictId = "";
                keysRoot.conflictBuiltin = false;
                keysRoot.reserved = "";
                keysRoot.soft = "";
            }
            function cancel() {
                keysRoot.capturingId = "";
                keysRoot.recordingRow = null;
                keysRoot.candidate = "";
                keysRoot.resetting = false;
                keysRoot.conflictId = "";
                keysRoot.conflictBuiltin = false;
                keysRoot.reserved = "";
                keysRoot.soft = "";
            }
            function commit() {
                const id = keysRoot.capturingId;
                const seq = keysRoot.candidate;
                const reset = keysRoot.resetting;
                keysRoot.cancel();
                if (reset) AppController.resetShortcut(id);
                else if (id.length > 0) AppController.setShortcut(id, seq);
                keysRoot.refocus(id);
            }
            // A changed key rebuilds the list, and focus fell to nowhere: the
            // next Tab started over at the sidebar (A7-8). Back on the key
            // just changed, once the rows are rebuilt.
            function refocus(id) {
                if (!id) return;
                Qt.callLater(function () {
                    const chip = keysRoot._chip(keysRoot, "hotkey-chip-" + id);
                    if (chip) chip.forceActiveFocus(Qt.TabFocusReason);
                    else if (keysSearch.visible) keysSearch.forceActiveFocus(Qt.TabFocusReason);
                });
            }
            function _chip(item, name) {
                if (!item) return null;
                if (item.objectName === name) return item;
                const kids = item.children || [];
                for (let i = 0; i < kids.length; i++) {
                    const hit = keysRoot._chip(kids[i], name);
                    if (hit) return hit;
                }
                return null;
            }
            // A key heard while recording. Enter with nothing heard keeps the
            // old key; a conflict waits for the box below.
            readonly property bool pending: keysRoot.conflictId.length > 0 || keysRoot.reserved.length > 0 || keysRoot.soft.length > 0
            readonly property bool canReplace: keysRoot.reserved.length === 0 && !keysRoot.conflictBuiltin
            // Plain letters can start a two-stroke shortcut such as G, B.
            // Enter keeps a single letter. A second stroke has no typing deadline.
            readonly property bool waitingForNext: /^(?:Shift\+)?[A-Z0-9]$/.test(keysRoot.candidate)
            function hear(event) {
                if (event.isAutoRepeat) return;
                const plain = !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.ShiftModifier | Qt.MetaModifier));
                if (event.key === Qt.Key_Escape) { keysRoot.cancel(); return; }
                if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && plain) {
                    if (!keysRoot.candidate.length) keysRoot.cancel();
                    else if (keysRoot.canReplace) keysRoot.commit();
                    return;
                }
                if (event.key === Qt.Key_Backspace && plain) {
                    keysRoot.start(keysRoot.capturingId);
                    return;
                }
                if (event.key === Qt.Key_Delete && plain) {
                    const id = keysRoot.capturingId;
                    keysRoot.cancel();
                    AppController.setShortcut(id, "");
                    keysRoot.refocus(id);
                    return;
                }
                if (event.key === Qt.Key_Control || event.key === Qt.Key_Shift || event.key === Qt.Key_Alt
                        || event.key === Qt.Key_Meta || event.key === Qt.Key_AltGr) return;
                const chord = AppController.keyChord(event.key, event.modifiers, event.text, event.nativeScanCode);
                if (!chord) return;
                const seq = keysRoot.waitingForNext && KeyRules.isRouterSequence(chord)
                    ? keysRoot.candidate + ", " + chord : chord;
                keysRoot.propose(seq, false);
            }
            function propose(seq, reset) {
                keysRoot.resetting = reset;
                keysRoot.candidate = seq;
                keysRoot.reserved = AppController.reservedShortcutReason(seq);
                keysRoot.soft = reset || keysRoot.reserved.length > 0 ? "" : AppController.commonShortcutWarning(keysRoot.capturingId, seq);
                keysRoot.conflictId = AppController.findShortcutConflict(keysRoot.capturingId, seq);
                keysRoot.conflictBuiltin = keysRoot.conflictId.length > 0
                    && (AppController.builtinShortcutConflict(keysRoot.capturingId, seq).length > 0
                        || AppController.prefixShortcutConflict(keysRoot.capturingId, seq).length > 0);
                if (!keysRoot.pending && (reset || !keysRoot.waitingForNext)) keysRoot.commit();
            }

            // Two keymaps (dogfood 2026-10-19): Classic is a new install's,
            // Vim the 0.8 one. The user's own keys stay on top of either.
            SettingsGroup {
                objectName: "settings-keys-scheme-group"
                title: I18n.t("settings.keys.group.scheme")
                SegRow {
                    objectName: "settings-keymap-scheme"
                    label: I18n.t("settings.keys.scheme")
                    hint: I18n.t("settings.keys.scheme.hint")
                    value: AppController.keymapScheme
                    options: [
                        ({value: "classic", label: I18n.t("settings.keys.scheme.classic")}),
                        ({value: "vim", label: I18n.t("settings.keys.scheme.vim"), keepCase: true})
                    ]
                    onSelected: (value) => AppController.keymapScheme = value
                }
            }
            // Every action and its key: found by name or by the key itself.
            SettingsGroup {
                objectName: "settings-keys-all-group"
                title: I18n.t("settings.shortcuts.group.all")
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Theme.px(32)
                    Layout.topMargin: Theme.spMd
                    Layout.bottomMargin: Theme.spSm
                    radius: Theme.radiusMd
                    color: "transparent"
                    border.color: keysSearch.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.border
                    border.width: keysSearch.activeFocus ? 2 : 1
                    TextField {
                        Accessible.name: I18n.t("settings.keys.search")
                        id: keysSearch
                        objectName: "settings-keys-search"
                        readonly property int settingsPreviewHeight: Theme.px(155)
                        ContextMenu.menu: TextEditMenu { editor: keysSearch }
                        anchors.fill: parent
                        leftPadding: Theme.spLg
                        verticalAlignment: TextInput.AlignVCenter
                        placeholderText: I18n.t(width < Theme.px(235) ? "settings.searchShort" : "settings.keys.search")
                        placeholderTextColor: Theme.textDim
                        color: Theme.text
                        font.pixelSize: Theme.fsSm
                        background: Item {}
                        onTextChanged: keysRoot.query = text
                    }
                }
                Text {
                    objectName: "settings-keys-empty"
                    visible: keysRoot.query.length > 0 && !keysRoot.rows.length
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spMd
                    Layout.bottomMargin: Theme.spMd
                    text: I18n.t("settings.search.empty")
                    textFormat: Text.PlainText
                    color: Theme.textMuted
                    font.pixelSize: Theme.fsMd
                    wrapMode: Text.Wrap
                }
                Repeater {
                    model: keysRoot.rows
                    delegate: ColumnLayout {
                        id: keyItem
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 0
                        signal chooseConflict()
                        readonly property bool recording: keysRoot.recordingRow === keyItem && keysRoot.capturing
                        // Reveal only the part that moved beyond the viewport, including
                        // conflict choices that appear underneath the active shortcut.
                        function reveal() {
                            if (!keyItem.visible) return;
                            const top = keyRow.mapToItem(bodyScroll.contentItem, 0, 0).y - Theme.spMd;
                            const bottom = keyItem.mapToItem(bodyScroll.contentItem, 0, keyItem.height).y + Theme.spMd;
                            if (top < bodyScroll.contentY || bottom > bodyScroll.contentY + bodyScroll.height) {
                                scrollAnim.stop();
                                const y = top < bodyScroll.contentY ? top : Math.min(top, bottom - bodyScroll.height);
                                bodyScroll.contentY = Math.max(0, Math.min(y, bodyScroll.contentHeight - bodyScroll.height));
                            }
                        }
                        onHeightChanged: if (keyItem.recording) Qt.callLater(keyItem.reveal)
                        Text {
                            visible: keyItem.modelData.first
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.spLg
                            color: Theme.textDim
                            font.pixelSize: Theme.fsSm
                            font.weight: Theme.fwTitle
                            textFormat: Text.PlainText
                            text: I18n.t("hotkeys.group." + keyItem.modelData.group)
                        }
                        SettingsRow {
                            id: keyRow
                            objectName: "settings-key-" + keyItem.modelData.id
                            label: keyItem.modelData.label
                            GridLayout {
                                columns: keyRow.width > Theme.px(400) ? 2 : 1
                                columnSpacing: Theme.spSm
                                rowSpacing: Theme.spXs
                                Repeater {
                                    model: keyItem.modelData.bindings
                                    delegate: RowLayout {
                                        id: binding
                                        required property var modelData
                                        required property int index
                                        readonly property string aid: String(binding.modelData.id)
                                        readonly property bool rec: keysRoot.capturingId === binding.aid
                                        readonly property bool changed: String(binding.modelData.sequence) !== String(binding.modelData.defaultSequence)
                                        readonly property string currentKey: String(binding.modelData.sequence || "")
                                        readonly property string title: binding.index === 0 ? keyRow.label
                                            : I18n.t("settings.keys.alternative").arg(keyRow.label)
                                        spacing: Theme.spXs
                                        Layout.alignment: Qt.AlignRight
                                        Rectangle {
                                            id: keyCap
                                        Layout.preferredWidth: Math.max(Theme.px(72),
                                            Math.min(Theme.px(192), keyRow.width - (binding.changed ? Theme.px(30) : 0),
                                                capText.implicitWidth + 2 * Theme.spLg))
                                        Layout.preferredHeight: Math.max(Theme.px(28), capText.implicitHeight + 2 * Theme.spXs)
                                            radius: Theme.radiusMd
                                            readonly property bool unbound: !binding.rec && binding.currentKey.length === 0
                                            color: binding.rec ? Theme.accentSoft : capMouse.containsMouse ? Theme.panel3 : "transparent"
                                            border.width: keyCap.unbound && !capFocus.activeFocus ? 0 : 1
                                            border.color: binding.rec ? Theme.accent : (capFocus.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.borderStrong)
                                            DashedRect {
                                                anchors.fill: parent
                                                visible: keyCap.unbound && !capFocus.activeFocus
                                                radius: keyCap.radius
                                                strokeColor: Theme.borderStrong
                                            }
                                            Text {
                                                id: capText
                                                anchors.centerIn: parent
                                                width: Math.max(0, keyCap.width - 2 * Theme.spSm)
                                                horizontalAlignment: Text.AlignHCenter
                                            wrapMode: Text.WrapAnywhere
                                                textFormat: Text.PlainText
                                                text: binding.rec ? (keysRoot.candidate.length ? AppController.keyText(keysRoot.candidate) : I18n.t("settings.keys.press"))
                                                    : binding.currentKey.length ? AppController.keyText(binding.currentKey) : "—"
                                                color: binding.rec || binding.changed ? Theme.text : (keyCap.unbound ? Theme.textDim : Theme.textMuted)
                                                font.family: binding.rec && !keysRoot.candidate.length ? Theme.fontUi : Theme.fontMono
                                                font.pixelSize: Theme.fsSm
                                                font.weight: binding.changed || binding.rec ? Theme.fwHeading : Theme.fwBody
                                            }
                                            Item {
                                                id: capFocus
                                                objectName: "hotkey-chip-" + binding.aid
                                                anchors.fill: parent
                                                activeFocusOnTab: true
                                                Accessible.role: Accessible.Button
                                                Accessible.name: binding.title
                                                Accessible.description: keyCap.unbound ? I18n.t("common.notSet") : capText.text
                                                Accessible.onPressAction: capFocus.activate()
                                                function activate() {
                                                    capFocus.forceActiveFocus();
                                                    if (binding.rec) keysRoot.cancel();
                                                    else keysRoot.start(binding.aid, keyItem);
                                                }
                                                Keys.onShortcutOverride: event => { if (binding.rec) event.accepted = true; }
                                                Keys.onPressed: event => {
                                                    if (!binding.rec) {
                                                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                                                            if (!event.isAutoRepeat) keysRoot.start(binding.aid, keyItem);
                                                            event.accepted = true;
                                                        }
                                                        return;
                                                    }
                                                    if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                                                        if (keysRoot.pending && conflict.item) {
                                                            keyItem.chooseConflict();
                                                            event.accepted = true;
                                                        } else {
                                                            keysRoot.cancel();
                                                            event.accepted = false;
                                                        }
                                                        return;
                                                    }
                                                    keysRoot.hear(event);
                                                    event.accepted = true;
                                                }
                                                onActiveFocusChanged: if (activeFocus) Qt.callLater(keyItem.reveal)
                                            }
                                            MouseArea {
                                                id: capMouse
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                hoverEnabled: true
                                                onClicked: capFocus.activate()
                                            }
                                            ToolTip.visible: !binding.rec && capMouse.containsMouse
                                            ToolTip.delay: 600
                                            ToolTip.text: binding.title + " · " + (keyCap.unbound ? I18n.t("hotkeys.edit") : capText.text)
                                        }
                                        Text {
                                            visible: binding.changed && !binding.rec
                                            Layout.preferredWidth: Theme.px(24)
                                            Layout.preferredHeight: Theme.px(28)
                                            textFormat: Text.PlainText
                                            text: "↺"
                                            horizontalAlignment: Text.AlignHCenter
                                            verticalAlignment: Text.AlignVCenter
                                            color: resetMA.hovered ? Theme.text : Theme.textDim
                                            font.pixelSize: Theme.fsMd
                                            ClickArea {
                                                id: resetMA
                                                objectName: "hotkeys-reset-" + binding.aid
                                                label: I18n.t("settings.keys.reset").arg(String(binding.modelData.defaultSequence).length
                                                    ? AppController.keyText(binding.modelData.defaultSequence) : I18n.t("common.notSet"))
                                                onActivated: {
                                                    capFocus.forceActiveFocus(Qt.TabFocusReason);
                                                    keysRoot.start(binding.aid, keyItem);
                                                    keysRoot.propose(String(binding.modelData.defaultSequence), true);
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        Text {
                            visible: keyItem.recording
                            Layout.fillWidth: true
                            Layout.bottomMargin: Theme.spSm
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                            text: keysRoot.waitingForNext ? I18n.t("settings.keys.nextKey") : I18n.t("settings.keys.recordHint")
                            color: Theme.textDim
                            font.pixelSize: Theme.fsXs
                        }
                        Loader {
                            id: conflict
                            active: keyItem.recording && keysRoot.pending
                            visible: active
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.spSm
                            Layout.bottomMargin: Theme.spLg
                            sourceComponent: Rectangle {
                                objectName: "settings-keys-conflict"
                                Connections {
                                    target: keyItem
                                    function onChooseConflict() {
                                        (keysRoot.canReplace ? replaceBtn : otherBtn).forceActiveFocus(Qt.TabFocusReason);
                                    }
                                }
                                Keys.onEscapePressed: {
                                    keysRoot.refocus(keysRoot.capturingId);
                                    keysRoot.cancel();
                                }
                                implicitHeight: conflictCol.implicitHeight + 2 * Theme.spXl
                                radius: Theme.radiusLg
                                color: "transparent"
                                border.color: Theme.fieldBorder
                                border.width: 1
                                ColumnLayout {
                                    id: conflictCol
                                    anchors.left: parent.left; anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.margins: Theme.spXl
                                    spacing: Theme.spLg
                                    Text {
                                        Layout.fillWidth: true
                                        wrapMode: Text.WordWrap
                                    textFormat: Text.PlainText
                                        color: Theme.textMuted
                                        font.pixelSize: Theme.fsSm
                                        text: keysRoot.reserved.length > 0 ? keysRoot.reserved
                                            : keysRoot.soft.length > 0 && keysRoot.conflictId.length === 0 ? keysRoot.soft
                                            : keysRoot.conflictBuiltin
                                              ? I18n.t("hotkeys.conflict.builtin").arg(AppController.shortcutLabel(keysRoot.conflictId))
                                              : I18n.t("settings.keys.conflict").arg(AppController.keyText(keysRoot.candidate)).arg(AppController.shortcutLabel(keysRoot.conflictId))
                                    }
                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: width < replaceBtn.implicitWidth + otherBtn.implicitWidth + Theme.spMd ? 1 : 2
                                    columnSpacing: Theme.spMd
                                    rowSpacing: Theme.spSm
                                        PillButton {
                                            id: replaceBtn
                                            objectName: "settings-keys-replace"
                                            visible: keysRoot.reserved.length === 0 && !keysRoot.conflictBuiltin
                                            text: keysRoot.soft.length > 0 && keysRoot.conflictId.length === 0
                                                  ? I18n.t("settings.keys.takeAnyway") : I18n.t("settings.keys.replace")
                                            primary: true
                                            onClicked: keysRoot.commit()
                                        }
                                        PillButton {
                                            id: otherBtn
                                            objectName: "settings-keys-other"
                                            text: I18n.t("settings.keys.other")
                                            onClicked: {
                                        const id = keysRoot.capturingId;
                                        const chip = keysRoot._chip(keysRoot.recordingRow, "hotkey-chip-" + id);
                                        if (chip) chip.forceActiveFocus(Qt.TabFocusReason);
                                        keysRoot.start(id);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            MoreBlock {
                // Where Tabless cannot listen for the capture hotkey system-wide
                // (Wayland without the shortcuts portal), the desktop can run
                // `tabless --capture` instead (APP-171).
                NoteRow {
                    objectName: "settings-capture-command-hint"
                    visible: Qt.platform.os === "linux" && AppController.globalHotkeyBackendName === "none"
                    text: I18n.t("settings.shortcuts.captureCommand").arg("tabless --capture")
                }
                SwitchRow {
                    objectName: "settings-shortcut-hints"
                    label: I18n.t("settings.shortcuts.mouseHints")
                    hint: I18n.t("settings.shortcuts.mouseHints.hint")
                    checked: !(root.settings.shortcuts && root.settings.shortcuts.mouseHints === false)
                    onToggled: (checked) => root.set("shortcuts", "mouseHints", checked)
                }
                // Never reset the entire keymap on one press or a double click.
                SettingsDangerRow {
                    objectName: "settings-keys-reset-all"
                    label: I18n.t("settings.keys.resetAll")
                    buttonName: "settings-keys-reset-all-reset-click"
                    buttonKind: "secondary"
                    buttonText: I18n.t("settings.keys.resetAllButton")
                    confirmText: I18n.t("hotkeys.allClear.confirm")
                    onTriggered: AppController.resetAllShortcuts()
                }
            }
        }
    }

    // Трекеры (sheet X·N-Set-Trackers): the list with each tracker's state on
    // the left, the picked one's settings and status mapping on the right.
    Component {
        id: sectionIntegrations
        ColumnLayout {
            id: intSection
            spacing: 0

            readonly property var catalog: root.visibleProviders
            readonly property var primary: catalog.filter(p => !Idx.otherProvider(p.id))
            readonly property var others: catalog.filter(p => Idx.otherProvider(p.id))
            property bool showOthers: false
            onCurrentChanged: {
                if (current.length && Idx.otherProvider(current)) showOthers = true;
                if (root.searching) Qt.callLater(root._applySearchMarks);
            }
            function selectProvider(id) {
                if (current === id) return;
                root._cancelReveal();
                root.pickedTracker = id;
                // A provider switch starts at its account, even after the
                // previous form was scrolled all the way to review roles.
                if (!trackerLayout.stacked) {
                    scrollAnim.stop();
                    bodyScroll.cancelFlick();
                    bodyScroll.contentY = 0;
                }
            }
            function step(fromId, delta) {
                const shown = showOthers ? primary.concat(others) : primary;
                if (!shown.length) return;
                const currentIndex = shown.findIndex(p => p.id === fromId);
                const next = shown[(currentIndex + shown.length + delta) % shown.length];
                if (!next) return;
                selectProvider(next.id);
                const button = root._findChildByName(intSection, "int-list-" + next.id + "-click");
                if (button) button.forceActiveFocus(Qt.TabFocusReason);
            }
            // The picked tracker: the first connected one, else the first.
            readonly property string current: {
                if (root.pickedTracker.length && catalog.some(p => p.id === root.pickedTracker))
                        return root.pickedTracker;
                for (let i = 0; i < intSection.catalog.length; i++) {
                    const c = (root.settings.integrations || {})[intSection.catalog[i].id] || {};
                    if (c.connected === true) return intSection.catalog[i].id;
                }
                return intSection.catalog.length > 0 ? intSection.catalog[0].id : "";
            }
            // The health of the connected ones (APP-164), by id; re-read each
            // minute so "2 мин назад" moves.
            property int _tick: 0
            Timer { interval: 60000; running: intSection.visible && AppController.appActive; repeat: true; onTriggered: intSection._tick++ }
            readonly property var health: {
                const out = {};
                const rows = intSection._tick >= 0 && intSection.connectionsRev >= 0 ? AppController.integrationHealth() : [];
                for (let i = 0; i < rows.length; i++) out[rows[i].id] = rows[i];
                return out;
            }

            // Device-flow OAuth (GitHub): the code the user types in the browser.
            property string dcProvider: ""
            property string dcCode: ""
            property string dcUri: ""
            // Invokables have no NOTIFY signal. Keep one revision for everything
            // that can change the set of connections, including an unlocked
            // keychain. Qt's AOT compiler can drop unused comma expressions.
            property int configRev: 0
            readonly property int connectionsRev: intSection.configRev + root._secretsRev
            // A sign-in that still needs a scope field: id → empty labels.
            property var pendingFields: ({})
            Connections {
                target: AppController
                function onOauthDeviceCode(provider, code, uri) {
                    intSection.dcProvider = provider
                    intSection.dcCode = code
                    intSection.dcUri = uri
                }
                function onActiveProfileChanged() { intSection.configRev++ }
                function onAppSettingsJsonChanged() { intSection.configRev++ }
                function onIntegrationActionFinished() { intSection._tick++ }
                function onIntegrationNeedsFields(provider, labels) {
                    const next = Object.assign({}, intSection.pendingFields)
                    next[provider] = labels
                    intSection.pendingFields = next
                }
            }

            RowLayout {
                objectName: "int-keychain-problems"
                readonly property var problem: AppController.keychainProblem
                visible: !!problem && !!problem.name && !!problem.dismissed
                Layout.fillWidth: true
                spacing: Theme.spMd
                Text {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    text: I18n.t(AppController.keychainProblem.reading ? "keychain.readTitle" : "keychain.title")
                                .arg(AppController.keychainProblem.name || "")
                    color: Theme.warning
                    font.pixelSize: Theme.fsSm
                }
                PillButton {
                    objectName: "int-keychain-retry"
                    text: I18n.t("keychain.retry")
                    onClicked: AppController.retryKeychain()
                }
            }

            // Where the tokens are, when there is no keychain.
            Text {
                objectName: "int-secrets-file-note"
                visible: !AppController.secretsInKeychain()
                Layout.fillWidth: true
                Layout.bottomMargin: Theme.spLg
                wrapMode: Text.WordWrap
                textFormat: Text.PlainText
                text: I18n.t("settings.integrations.sessionOnly")
                color: Theme.textDim
                font.pixelSize: Theme.fsSm
            }

            GridLayout {
                id: trackerLayout
                readonly property bool stacked: intSection.width < Theme.px(605)
                Layout.fillWidth: true
                columns: stacked ? 1 : 2
                columnSpacing: Theme.px(28)
                rowSpacing: Theme.sp2xl

                // The list.
                Item {
                    // One width whatever the rows say, so the detail column
                    // starts at the same x for every tracker (R3-128).
                    Layout.fillWidth: trackerLayout.stacked
                    Layout.preferredWidth: trackerLayout.stacked ? 0 : Theme.px(170)
                    Layout.minimumWidth: trackerLayout.stacked ? 0 : Theme.px(170)
                    Layout.maximumWidth: trackerLayout.stacked ? Number.POSITIVE_INFINITY : Theme.px(170)
                    Layout.alignment: Qt.AlignTop
                    implicitHeight: trackerList.implicitHeight
                    GridLayout {
                        id: trackerList
                        objectName: "int-list"
                        width: parent.width
                        // Keep the selected service beside long forms. A list
                        // taller than the viewport scrolls with the page.
                        y: {
                            if (trackerLayout.stacked || height + Theme.spXl * 2 > bodyScroll.height
                                || trackerLayout.height <= height || !intSection.visible) return 0;
                            const top = trackerLayout.mapToItem(bodyScroll.contentItem, 0, 0).y;
                            return Math.max(0, Math.min(trackerLayout.height - height,
                                bodyScroll.contentY + Theme.spXl - top));
                        }
                        columns: trackerLayout.stacked ? Math.max(1, Math.floor(intSection.width / Theme.px(170))) : 1
                        columnSpacing: Theme.spMd
                        rowSpacing: 0
                        uniformCellWidths: true
                        Repeater {
                            model: intSection.primary
                            delegate: TrackerChoice {}
                        }
                        Item {
                            objectName: "int-more"
                            visible: intSection.others.length > 0
                            Layout.fillWidth: true
                            Layout.columnSpan: trackerList.columns
                            Layout.topMargin: Theme.spSm
                            implicitHeight: Math.max(Theme.px(36), moreLabel.implicitHeight + 2 * Theme.spSm)
                            Icon {
                                id: moreChevron
                                anchors.left: parent.left
                                anchors.leftMargin: Theme.spMd
                                anchors.verticalCenter: parent.verticalCenter
                                name: intSection.showOthers ? "chevron-down" : "chevron-right"
                                size: Theme.iconSize - 2
                                color: Theme.textMuted
                            }
                            Text {
                                id: moreLabel
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: moreChevron.right
                                anchors.leftMargin: Theme.spSm
                                anchors.right: parent.right
                                textFormat: Text.PlainText
                                wrapMode: Text.WordWrap
                                color: Theme.textMuted
                                font.pixelSize: Theme.fsSm
                                text: I18n.t("settings.trk.others")
                            }
                            ClickArea {
                                objectName: "int-more-click"
                                label: I18n.t("settings.trk.others")
                                checkable: true
                                checked: intSection.showOthers
                                onActivated: intSection.showOthers = !intSection.showOthers
                                Keys.onRightPressed: intSection.showOthers = true
                                Keys.onLeftPressed: intSection.showOthers = false
                            }
                        }
                        Repeater {
                            model: intSection.others
                            delegate: TrackerChoice { visible: intSection.showOthers }
                        }
                        component TrackerChoice: Item {
                            id: trk
                            required property var modelData
                            readonly property string tid: String(trk.modelData.id)
                            readonly property var conf: (root.settings.integrations && root.settings.integrations[trk.tid]) || ({})
                            readonly property bool isConn: trk.conf.connected === true
                            readonly property var h: intSection.health[trk.tid] || ({})
                            readonly property bool failing: trk.isConn && (trk.h.failing === true || trk.h.offline === true)
                            readonly property bool sel: intSection.current === trk.tid
                            objectName: "int-list-" + trk.tid
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(34)
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: Theme.spMd
                                spacing: Theme.spMd
                                // The state as a dot: filled when connected
                                // (red when the sign-in fails), a ring when not.
                                Rectangle {
                                    Layout.preferredWidth: Theme.px(6); Layout.preferredHeight: Theme.px(6)
                                    radius: width / 2
                                    color: !trk.isConn ? "transparent"
                                         : trk.failing ? (root.quiet ? "transparent" : Theme.danger)
                                         : (root.quiet ? Theme.textMuted : Theme.success)
                                    border.width: 1
                                    border.color: !trk.isConn ? Theme.textDim
                                                : trk.failing ? (root.quiet ? Theme.text : Theme.danger)
                                                : (root.quiet ? Theme.textMuted : Theme.success)
                                }
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: trk.modelData.name
                                    color: trk.sel ? Theme.text : Theme.textMuted
                                    font.pixelSize: Theme.fsMd
                                    font.weight: trk.sel && !root.quiet ? Theme.fwTitle : Theme.fwBody
                                    elide: Text.ElideRight
                                    CursorBar {
                                        shown: trk.sel
                                        anchors.left: parent.left
                                        anchors.top: parent.bottom
                                        anchors.topMargin: Theme.sp2xs
                                    }
                                }
                                Text {
                                    visible: trk.isConn
                                    textFormat: Text.PlainText
                                    text: AppController.disabledTrackers.indexOf(trk.tid) >= 0 ? I18n.t("settings.trk.state.off")
                                        : trk.failing ? I18n.t(trk.h.offline ? "settings.trk.state.offline" : "settings.trk.state.failing")
                                        : (root.hasWriteAccess(trk.conf) ? I18n.t("settings.trk.state.write") : I18n.t("settings.trk.state.read"))
                                    color: trk.failing && !root.quiet ? Theme.danger : Theme.textDim
                                    font.pixelSize: Theme.fsXs
                                }
                            }
                            ClickArea {
                                objectName: "int-list-" + trk.tid + "-click"
                                label: trk.modelData.name
                                showTip: false
                                role: Accessible.PageTab
                                checkable: true
                                checked: trk.sel
                                activeFocusOnTab: trk.sel || activeFocus
                                        || (intSection.showOthers && !Idx.otherProvider(intSection.current)
                                            && intSection.others.length > 0 && trk.tid === intSection.others[0].id)
                                        || (!intSection.showOthers && Idx.otherProvider(intSection.current)
                                            && trk.tid === intSection.primary[0].id)
                                onActivated: intSection.selectProvider(trk.tid)
                                Keys.onDownPressed: intSection.step(trk.tid, 1)
                                Keys.onUpPressed: intSection.step(trk.tid, -1)
                                Keys.onRightPressed: intSection.step(trk.tid, 1)
                                Keys.onLeftPressed: intSection.step(trk.tid, -1)
                            }
                        }
                    }
                }

                // One form per visited provider. Preserve partially entered
                // fields across switches without building unused providers.
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    spacing: 0
                    Repeater {
                        model: intSection.catalog
                        delegate: Loader {
                            id: cardHost
                            required property var modelData
                            objectName: "int-slot-" + cardHost.modelData.id
                            readonly property bool chosen: intSection.current === String(cardHost.modelData.id)
                            Layout.fillWidth: true
                            visible: chosen
                            active: false
                            asynchronous: false
                            Component.onCompleted: if (chosen) active = true
                            onChosenChanged: if (chosen) active = true
                            sourceComponent: ProviderCard { modelData: cardHost.modelData }
                        }
                        component ProviderCard: ColumnLayout {
                            id: intCard
                            required property var modelData
                            readonly property string intKey: String(intCard.modelData.id)
                            objectName: "int-card-" + intCard.intKey
                            visible: intSection.current === intCard.intKey
                            Layout.fillWidth: true
                            spacing: 0
                            readonly property var conf: (root.settings.integrations && root.settings.integrations[intCard.intKey]) || ({})
                            // Switched off (dogfood 2026-10-23 #7): nothing syncs or
                            // writes, the sign-in and the cards stay.
                            readonly property bool trackerOff: AppController.disabledTrackers.indexOf(intCard.intKey) >= 0
                            readonly property bool isConn: !intCard.archiveOnly && intCard.conf.connected === true
                            readonly property bool offersWrites: Idx.supportsSetting(intCard.modelData, "settings.trk.group.access")
                                || AppController.trackerCanEditContent(intCard.intKey)
                            readonly property var liveState: AppController.integrationStates[intCard.intKey] || ({})
                            readonly property bool offline: !!intCard.liveState.offline
                            readonly property int outOfScope: intCard.liveState.outOfScope || 0
                            readonly property var h: intSection.health[intCard.intKey] || ({})
                            readonly property var act: IntegrationActivity.states[intCard.intKey] || ({})
                            readonly property var busy: intCard.act.busy || ({})
                            readonly property string lastError: intCard.act.error || ""
                            // Merge / pull requests (APP-242), read-only: whether
                            // they come in, which ones, and whether their cards
                            // may be moved here.
                            readonly property string reviewEnabledKey: intCard.modelData.reviewEnabledKey || ""
                            readonly property string reviewRolesKey: intCard.modelData.reviewRolesKey || ""
                            readonly property bool hasReviews: Idx.supportsSetting(intCard.modelData, "settings.trk.group.reviews")
                            readonly property bool reviewsOn: intCard.reviewEnabledKey === ""
                                || intCard.conf[intCard.reviewEnabledKey] === true
                                || intCard.conf[intCard.reviewEnabledKey] === "true"
                            readonly property var reviewRoles: {
                                const v = intCard.conf[intCard.reviewRolesKey];
                                if (v === undefined || v === null)
                                    return intCard.modelData.reviewRolesDefault || [];
                                return String(v).split(",").map(s => s.trim().toLowerCase()).filter(s => s.length > 0);
                            }
                            function toggleReviewRole(role) {
                                const next = intCard.reviewRoles.filter(r => r !== role);
                                if (next.length === intCard.reviewRoles.length) next.push(role);
                                root.setNested("integrations", intCard.intKey, intCard.reviewRolesKey, next.join(","));
                            }
                            function run(action) {
                                intCard.commitFields()
                                IntegrationActivity.start(intCard.intKey, action)
                                if (action === "sync") AppController.syncProvider(intCard.intKey)
                                else if (action === "test") AppController.testIntegration(intCard.intKey)
                                else if (action === "oauth") AppController.connectOAuth(intCard.intKey)
                            }
                            readonly property bool isOAuth: intCard.modelData.oauth === true
                            // One-click browser sign-in only with a client ID —
                            // baked in (oauthReady) or entered under the fields.
                            readonly property bool canOneClick: intCard.modelData.oauthReady === true
                                || (intCard.isOAuth && intCard.conf.clientId !== undefined && String(intCard.conf.clientId).length > 0)
                            property bool advanced: false
                            readonly property bool hasLogin: (intCard.modelData.loginFields || []).length > 0 && !intCard.isConn
                            property bool useToken: intCard.hasLogin && AppController.hasIntegrationSecret(intCard.intKey, "token")
                            readonly property bool archiveOnly: modelData.archiveOnly === true
                            readonly property var serverField: (modelData.fields || []).find(f => f.key === "baseUrl" || f.key === "host")
                            function searchField(key) {
                                if (archiveOnly) return null;
                                if (!key && serverField && !isConn) key = serverField.key;
                                if (!key) return null;
                                if (isConn && filterField && key === filterField.key) return filterRow;
                                if (hasLogin) {
                                    for (let i = 0; i < loginRep.count; ++i) {
                                        const input = loginRep.itemAt(i) as ProviderField;
                                        if (input && input.fieldKey === key) { useToken = false; return input; }
                                    }
                                    if (key === "token") useToken = true;
                                }
                                if (isConn || canOneClick) advanced = true;
                                for (let i = 0; i < fieldsRep.count; ++i) {
                                    const row = fieldsRep.itemAt(i) as ProviderField;
                                    if (row && row.fieldKey === key) return row;
                                }
                                return null;
                            }
                            function columnName(id) {
                                const list = AppController.statuses
                                for (let i = 0; i < list.length; i++) if (list[i].id === id) return list[i].name
                                return id
                            }
                            readonly property var filterField: Idx.filterField(intCard.modelData)
                            readonly property var missingFields: intSection.pendingFields[intCard.intKey] || []
                            onMissingFieldsChanged: if (intCard.missingFields.length > 0) intCard.advanced = true
                            readonly property string account: String(intCard.conf.account || intCard.conf.email || intCard.conf.login || intCard.conf.username || "")
                            readonly property string loginOwner: JSON.stringify([AppController.activeProfileId, intCard.intKey,
                                intCard.conf.profileId || "", intCard.conf.connectionId || "primary"])
                            readonly property var accounts: intSection.connectionsRev >= 0
                                ? AppController.trackerConnections(intCard.intKey) : []
                            readonly property bool choosing: root._secretsRev >= 0 && AppController.trackerConnectionBusy(intCard.intKey)
                            readonly property var unavailable: intSection.connectionsRev >= 0
                                ? AppController.trackerConnectionChange(intCard.intKey, "recover", "") : ({})
                            function askForAccount(destination: string) {
                                if (choosing || accountDialog.visible) return;
                                intCard.commitFields();
                                accountDialog.destination = destination;
                                accountName.text = "";
                                accountDialog.selected = destination === "add" ? ({}) :
                                    AppController.trackerConnectionChange(intCard.intKey, destination, "");
                                if (destination === "add" || accountDialog.selected.key) accountDialog.open();
                            }

                            // Flush every field that is still mid-edit before an
                            // action: buttons never take focus from a TextField.
                            function commitFields() {
                                const pending = []
                                for (let i = 0; i < fieldsRep.count; ++i) {
                                    const row = fieldsRep.itemAt(i) as ProviderField
                                    if (!row) continue
                                    const text = row.pendingText()
                                    if (text !== null) pending.push({ row: row, text: text })
                                }
                                if (filterRow.visible) {
                                    const t = filterRow.pendingText()
                                    if (t !== null) pending.push({ row: filterRow, text: t })
                                }
                                for (let i = 0; i < pending.length; ++i) pending[i].row.committed(pending[i].text)
                            }

                            // ── Header: name, who it is signed in as, Выйти.
                            GridLayout {
                                id: accountHeader
                                objectName: "int-card-header"
                                Layout.fillWidth: true
                                readonly property bool ownLine: headerActions.visible
                                    && intCard.width < providerName.implicitWidth + headerActions.implicitWidth + columnSpacing
                                readonly property bool compact: intCard.width < providerName.implicitWidth
                                    + Math.min(accountState.implicitWidth, Theme.px(200)) + columnSpacing
                                    + (headerActions.visible ? headerActions.implicitWidth + columnSpacing : 0)
                                columns: compact ? 2 : 3
                                columnSpacing: Theme.spLg
                                rowSpacing: Theme.spSm
                                Text {
                                    id: providerName
                                    Layout.fillWidth: accountHeader.compact
                                    Layout.column: 0
                                    Layout.row: 0
                                    Layout.columnSpan: accountHeader.ownLine ? 2 : 1
                                    textFormat: Text.PlainText
                                    text: intCard.modelData.name
                                    color: Theme.text
                                    font.family: Theme.fontDisplay
                                    font.pixelSize: Theme.fsXl
                                    font.weight: root.quiet ? Theme.fwTitle : Theme.fwHeading
                                }
                                Text {
                                    id: accountState
                                    objectName: "int-card-state"
                                    Layout.column: accountHeader.compact ? 0 : 1
                                    Layout.columnSpan: accountHeader.compact ? 2 : 1
                                    Layout.row: accountHeader.compact ? 1 : 0
                                    Layout.fillWidth: true
                                    wrapMode: Text.Wrap
                                    textFormat: Text.PlainText
                                    text: !intCard.isConn ? I18n.t("settings.trk.notConnected")
                                        : intCard.trackerOff ? I18n.t("settings.trk.state.off")
                                        : intCard.offline ? I18n.t("settings.integrations.offline")
                                        : intCard.account.length > 0 ? I18n.t("settings.trk.connectedAs").arg(intCard.account)
                                        : I18n.t("settings.trk.connected")
                                    color: intCard.offline ? Theme.warning : Theme.textDim
                                    font.pixelSize: Theme.fsSm
                                }
                                RowLayout {
                                    id: headerActions
                                    readonly property bool canDisconnect: intCard.conf.connected === true
                                        || (root._secretsRev >= 0 && AppController.hasIntegrationSecret(intCard.intKey, "token"))
                                        || !!(intCard.conf.heldSecrets || []).length
                                    visible: intCard.isConn || canDisconnect
                                    Layout.column: accountHeader.ownLine ? 0 : accountHeader.columns - 1
                                    Layout.columnSpan: accountHeader.ownLine ? 2 : 1
                                    Layout.row: accountHeader.ownLine ? 2 : 0
                                    Layout.alignment: accountHeader.ownLine ? Qt.AlignLeft : Qt.AlignRight
                                    spacing: Theme.spLg
                                    LinkText {
                                        objectName: "int-enable-" + intCard.intKey
                                        visible: intCard.isConn
                                        text: I18n.t(intCard.trackerOff ? "settings.trk.enable" : "settings.trk.disable")
                                        onActivated: AppController.setTrackerEnabled(intCard.intKey, intCard.trackerOff)
                                    }
                                    LinkText {
                                        objectName: "int-disconnect-" + intCard.intKey
                                        visible: headerActions.canDisconnect
                                        text: I18n.t(intCard.isConn ? "settings.trk.signOut" : "trackerGrant.forget")
                                        onActivated: accessDialog.open()
                                    }
                                }
                            }
                            // A single login needs no selector. A second one gets
                            // its own keys even when the server address is identical.
                            LinkText {
                                objectName: "int-account-add-" + intCard.intKey
                                visible: intCard.isConn && intCard.accounts.length === 1
                                enabled: !intCard.choosing
                                text: I18n.t(intCard.choosing ? "trackerAccount.reading" : "trackerAccount.add")
                                onActivated: intCard.askForAccount("add")
                            }
                            SettingsRow {
                                objectName: "int-connection-" + intCard.intKey
                                Layout.fillWidth: true
                                visible: intCard.accounts.length > 1
                                label: I18n.t("trackerAccount.label")
                                status: intCard.choosing ? I18n.t("trackerAccount.reading") : ""
                                ValueMenu {
                                    id: accountMenu
                                    name: "int-account-menu-" + intCard.intKey
                                    enabled: !intCard.choosing
                                    accessibleName: I18n.t("trackerAccount.label")
                                    value: String(intCard.conf.connectionId || "primary")
                                    display: {
                                        const text = String((intCard.accounts[0] || {}).label || "");
                                        return text.length > 32 ? text.slice(0, 30) + "…" : text;
                                    }
                                    options: {
                                        const rows = intCard.accounts.filter(entry => entry.active || !entry.profileId ||
                                            entry.profileId === AppController.activeProfileId ||
                                            !AppController.profiles.some(profile => profile.id === entry.profileId))
                                            .map(entry => ({value: entry.id, label: entry.label, keepCase: true}));
                                        if (intCard.isConn) rows.push({value:"add", label:I18n.t("trackerAccount.add"), keepCase:true});
                                        rows.push({value:"remove", label:I18n.t("trackerAccount.remove"), keepCase:true});
                                        return rows;
                                    }
                                    onPicked: destination => {
                                        if (destination !== accountMenu.value) intCard.askForAccount(destination);
                                    }
                                }
                            }
                            LinkText {
                                objectName: "int-account-recover-" + intCard.intKey
                                visible: !!intCard.unavailable.key
                                enabled: !intCard.choosing
                                text: I18n.t("trackerAccount.recover").arg(String(intCard.unavailable.to || ""))
                                onActivated: intCard.askForAccount("recover")
                            }
                            SmallDialog {
                                id: accountDialog
                                objectName: "int-account-dialog-" + intCard.intKey
                                property string destination: ""
                                property var selected: ({})
                                readonly property bool adding: destination === "add"
                                readonly property bool removing: destination === "remove"
                                readonly property bool recovering: destination === "recover"
                                readonly property var proposal: adding
                                    ? (visible && accountName.text.trim()
                                        ? AppController.trackerConnectionChange(intCard.intKey, "add", accountName.text) : ({}))
                                    : selected
                                eyebrow: [intCard.modelData.name, accountDialog.proposal.profile ||
                                    String((intCard.accounts[0] || {}).profileName || "")].filter(Boolean).join(" · ")
                                title: accountDialog.adding ? I18n.t("trackerAccount.confirmAdd").arg(intCard.modelData.name)
                                    : accountDialog.removing ? I18n.t("trackerAccount.confirmRemove").arg(String(accountDialog.selected.from || ""))
                                    : I18n.t("trackerAccount.move").arg(String(accountDialog.selected.to || ""))
                                fact: accountDialog.removing
                                    ? I18n.t("trackerAccount.removal").arg(String(accountDialog.selected.to || ""))
                                    : accountDialog.recovering ? I18n.t("trackerAccount.recovery")
                                    : I18n.t("trackerAccount.consequences")
                                function apply() {
                                    const change = accountDialog.proposal;
                                    if (!change.key || intCard.choosing) return;
                                    if (AppController.changeTrackerConnection(intCard.intKey, change.destination, change.name, change.key)) {
                                        accountDialog.close();
                                        intCard.advanced = (accountDialog.adding || accountDialog.recovering) && !intCard.canOneClick;
                                    }
                                }
                                onOpened: {
                                    if (accountDialog.adding) accountName.focusField();
                                    else keepAccount.forceActiveFocus(Qt.TabFocusReason);
                                }
                                onAccepted: accountDialog.close()
                                Connections {
                                    target: AppController
                                    function onActiveProfileChanged() { accountDialog.close(); }
                                }
                                DialogField {
                                    id: accountName
                                    fieldName: "int-account-name-" + intCard.intKey
                                    visible: accountDialog.adding
                                    label: I18n.t("trackerAccount.name")
                                    placeholderText: I18n.t("trackerAccount.example")
                                    maximumLength: 64
                                    onAccepted: accountDialog.apply()
                                }
                                Text {
                                    Layout.fillWidth: true
                                    visible: accountDialog.adding && !!accountName.text.trim() && !accountDialog.proposal.key
                                    text: I18n.t("trackerAccount.invalidName")
                                    textFormat: Text.PlainText
                                    wrapMode: Text.Wrap
                                    color: Theme.warning
                                    font.pixelSize: Theme.fsSm
                                }
                                buttons: [
                                    PillButton { id: keepAccount; text: I18n.t("common.cancel"); onClicked: accountDialog.close() },
                                    PillButton {
                                        objectName: "int-account-apply-" + intCard.intKey
                                        primary: !accountDialog.removing && !accountDialog.recovering
                                        enabled: !!accountDialog.proposal.key && !intCard.choosing
                                        text: I18n.t(accountDialog.adding ? "trackerAccount.add" :
                                            accountDialog.recovering ? "trackerAccount.reconnect" :
                                            accountDialog.removing ? "trackerAccount.remove" : "trackerAccount.select")
                                        onClicked: accountDialog.apply()
                                    }
                                ]
                            }
                            SmallDialog {
                                id: profileDialog
                                objectName: "int-profile-change-" + intCard.intKey
                                property var change: ({})
                                eyebrow: [intCard.modelData.name, change.site, change.project].filter(Boolean).join(" · ")
                                title: I18n.t("trackerProfile.confirm").arg(change.from || "").arg(change.to || "")
                                fact: I18n.t("trackerProfile.consequences")
                                onAccepted: profileDialog.close()
                                onOpened: keepProfile.forceActiveFocus(Qt.TabFocusReason)
                                buttons: [
                                    PillButton { id: keepProfile; primary: true; text: I18n.t("common.cancel"); onClicked: profileDialog.close() },
                                    PillButton {
                                        objectName: "int-profile-apply-" + intCard.intKey
                                        text: I18n.t("trackerProfile.apply")
                                        onClicked: {
                                            const choice = profileDialog.change;
                                            profileDialog.close();
                                            AppController.changeTrackerProfile(intCard.intKey, choice.destination, choice.key);
                                            root._loadFromController();
                                        }
                                    }
                                ]
                            }
                            SmallDialog {
                                id: accessDialog
                                objectName: "int-access-" + intCard.intKey
                                preferredWidth: Theme.px(490)
                                // The active connection label omits URL credentials, query and fragment.
                                readonly property var account: intCard.accounts[0] || ({})
                                eyebrow: [accessDialog.account.label || intCard.account, accessDialog.account.profileName].filter(Boolean).join(" · ")
                                // Disconnection and key removal operate on the current provider.
                                // Expire the choice if it now points to another connection.
                                readonly property string identity: JSON.stringify([intCard.loginOwner, intCard.isConn, intCard.account,
                                    intCard.conf.authMode, intCard.conf.host, intCard.conf.baseUrl, intCard.conf.siteUrl,
                                    intCard.conf.repo, intCard.conf.project, intCard.conf.projectId, accessDialog.account.label])
                                property string reviewed: ""
                                onAboutToShow: reviewed = identity
                                onIdentityChanged: if (visible && reviewed && identity !== reviewed) close()
                                title: I18n.t(intCard.isConn ? "trackerGrant.disconnect" : "trackerGrant.forgetTitle").arg(intCard.modelData.name)
                                fact: I18n.t(!intCard.isConn ? "trackerGrant.forgetOnly" : intCard.conf.authMode ? "trackerGrant.endSession" : "trackerGrant.keepPat")
                                onAccepted: accessDialog.close()
                                onOpened: {
                                    if (reviewed !== identity) close();
                                    else keepAccess.forceActiveFocus(Qt.TabFocusReason);
                                }
                                function finish(forget) {
                                    if (!opened || reviewed !== identity) return;
                                    accessDialog.close();
                                    IntegrationActivity.clear(intCard.intKey);
                                    if (forget) AppController.forgetIntegration(intCard.intKey);
                                    else AppController.disconnectIntegration(intCard.intKey);
                                }
                                buttons: [
                                    PillButton { id: keepAccess; primary: true; text: I18n.t("common.cancel"); onClicked: accessDialog.close() },
                                    PillButton { visible: intCard.isConn; text: I18n.t("settings.trk.signOut"); onClicked: accessDialog.finish(false) },
                                    PillButton { danger: true; text: I18n.t("trackerGrant.forget"); onClicked: accessDialog.finish(true) }
                                ]
                            }
                            Text {
                                objectName: "int-off-note-" + intCard.intKey
                                Layout.fillWidth: true
                                Layout.topMargin: Theme.spXs
                                visible: intCard.isConn && intCard.trackerOff
                                wrapMode: Text.WordWrap
                                textFormat: Text.PlainText
                                text: I18n.t("settings.trk.off.note")
                                color: Theme.textMuted
                                font.pixelSize: Theme.fsSm
                            }
                            // When it last synced, how much, what failed.
                            Text {
                                objectName: "int-last-sync-" + intCard.intKey
                                Layout.fillWidth: true
                                Layout.topMargin: Theme.spXs
                                visible: intCard.isConn
                                wrapMode: Text.Wrap
                                color: Theme.textDim
                                font.pixelSize: Theme.fsSm
                                textFormat: Text.PlainText
                                text: {
                                    const parts = [];
                                    parts.push(intCard.h.lastOk ? I18n.t("settings.trk.synced").arg(intCard.h.lastOk) : I18n.t("settings.trk.neverSynced"));
                                    if (intCard.h.items > 0) parts.push(I18n.count(intCard.h.items, "settings.trk.tickets"));
                                    if (intCard.h.failing && !intCard.lastError) parts.push(I18n.t("settings.trk.failed").arg(intCard.h.errorAge || "").arg(intCard.h.error || ""));
                                    return parts.join(" · ");
                                }
                            }
                            Text {
                                objectName: "int-last-error-" + intCard.intKey
                                visible: intCard.lastError.length > 0
                                Layout.fillWidth: true
                                Layout.topMargin: Theme.spMd
                                wrapMode: Text.Wrap
                                color: Theme.danger
                                font.pixelSize: Theme.fsSm
                                textFormat: Text.PlainText
                                text: intCard.lastError.length > 0 && intCard.act.errorAt
                                      ? I18n.t("settings.integrations.lastError").arg(I18n.fmtDateTime(intCard.act.errorAt, "dayMonthYear")).arg(intCard.lastError)
                                      : intCard.lastError
                            }
                            Text {
                                objectName: "int-desc-" + intCard.intKey
                                Layout.fillWidth: true
                                Layout.topMargin: Theme.spXs
                                visible: !intCard.isConn
                                wrapMode: Text.WordWrap
                                color: Theme.textDim
                                font.pixelSize: Theme.fsSm
                                textFormat: Text.PlainText
                                text: I18n.t(intCard.modelData.descKey)
                            }
                            Rectangle { Layout.fillWidth: true; Layout.topMargin: Theme.spLg; Layout.preferredHeight: 1; color: Theme.border }

                            // ── Not connected: how to get in.
                            ColumnLayout {
                                visible: !intCard.isConn && !intCard.archiveOnly
                                Layout.fillWidth: true
                                Layout.topMargin: Theme.spLg
                                spacing: Theme.spMd
                                // Device-flow code (GitHub).
                                Rectangle {
                                    visible: intSection.dcCode !== "" && intSection.dcProvider === intCard.intKey
                                    Layout.fillWidth: true
                                    radius: Theme.radiusMd
                                    color: "transparent"
                                    border.color: Theme.fieldBorder; border.width: 1
                                    implicitHeight: dcCol.implicitHeight + 2 * Theme.spLg
                                    ColumnLayout {
                                        id: dcCol
                                        anchors.left: parent.left; anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.margins: Theme.spLg
                                        spacing: Theme.spXs
                                        Text {
                                            textFormat: Text.PlainText
                                            text: I18n.t("settings.integrations.deviceCodePrompt")
                                            color: Theme.textMuted; font.pixelSize: Theme.fsSm
                                            Layout.fillWidth: true; wrapMode: Text.WordWrap
                                        }
                                        SelectableText {
                                            text: intSection.dcCode
                                            color: Theme.text; font.family: Theme.fontMono
                                            font.pixelSize: Theme.fsXl; font.weight: Theme.fwTitle
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            wrapMode: Text.Wrap
                                            textFormat: Text.PlainText
                                            text: intSection.dcUri
                                            color: Theme.textMuted; font.family: Theme.fontMono; font.pixelSize: Theme.fsXs
                                        }
                                    }
                                }
                                Rectangle {
                                    visible: intCard.missingFields.length > 0
                                    Layout.fillWidth: true
                                    radius: Theme.radiusMd
                                    color: "transparent"
                                    border.color: Theme.warning; border.width: 1
                                    implicitHeight: missTxt.implicitHeight + 16
                                    Text {
                                        id: missTxt
                                        anchors.left: parent.left; anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.margins: Theme.spLg
                                        wrapMode: Text.WordWrap
                                        color: Theme.text; font.pixelSize: Theme.fsSm
                                        textFormat: Text.PlainText
                                        text: I18n.t("settings.integrations.needsFields").arg(intCard.missingFields.map(label => {
                                            const field = intCard.modelData.fields.find(f => f.label === label || f.key === label);
                                            return field ? Idx.fieldText(I18n, intCard.intKey, field, false, "") : label;
                                        }).join(", "))
                                    }
                                }
                                GridLayout {
                                    visible: intCard.canOneClick
                                    columns: oauthAction.implicitWidth + Math.max(showManual.advanceWidth, hideManual.advanceWidth)
                                        + columnSpacing <= intCard.width ? 2 : 1
                                    rowSpacing: Theme.spMd
                                    columnSpacing: Theme.spMd
                                    ActionButton {
                                        id: oauthAction
                                        objectName: "int-oauth-" + intCard.intKey
                                        text: I18n.t("settings.integrations.browserSignIn")
                                        busy: !!intCard.busy.oauth
                                        busyText: I18n.t("settings.integrations.waitingBrowser")
                                        onActivated: intCard.run("oauth")
                                    }
                                    LinkText {
                                        id: manualFields
                                        objectName: "int-card-advanced"
                                        TextMetrics {
                                            id: showManual
                                            font: manualFields.font
                                            text: I18n.t(intCard.serverField ? "settings.trk.serverOrToken" : "settings.trk.manual")
                                        }
                                        TextMetrics {
                                            id: hideManual
                                            font: manualFields.font
                                            text: I18n.t("settings.trk.hideManual")
                                        }
                                        text: intCard.advanced ? hideManual.text : showManual.text
                                        onActivated: intCard.advanced = !intCard.advanced
                                    }
                                }
                                Text {
                                    visible: intCard.canOneClick
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    textFormat: Text.PlainText
                                    text: I18n.t("settings.integrations.connectBrowserHint")
                                    color: Theme.textDim; font.pixelSize: Theme.fsXs
                                }
                                Text {
                                    visible: intCard.isOAuth && !intCard.canOneClick
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    textFormat: Text.PlainText
                                    text: I18n.t("settings.integrations.oauthNeedsId")
                                    color: Theme.textDim; font.pixelSize: Theme.fsXs
                                }
                            }

                            // Credential / scope fields: secrets go to the OS
                            // keychain, never into state.json.
                            SegControl {
                                objectName: "int-login-method-" + intCard.intKey
                                name: "int-login-method-" + intCard.intKey
                                visible: intCard.hasLogin
                                enabled: !intCard.busy.signin
                                Layout.fillWidth: true
                                pills: true
                                accessibleName: I18n.t("settings.field.loginMethod")
                                value: intCard.useToken ? "token" : "password"
                                options: [
                                    ({ value: "password", label: I18n.t("settings.field.password") }),
                                    ({ value: "token", label: I18n.t("settings.field.token") })
                                ]
                                onPicked: value => intCard.useToken = value === "token"
                            }
                            ColumnLayout {
                                visible: !intCard.archiveOnly && (intCard.advanced || (!intCard.canOneClick && !intCard.isConn))
                                Layout.fillWidth: true
                                spacing: 0
                                Text {
                                    visible: ["jira", "gitlab", "github"].indexOf(intCard.intKey) >= 0
                                    Layout.fillWidth: true
                                    Layout.bottomMargin: Theme.spSm
                                    wrapMode: Text.Wrap
                                    textFormat: Text.PlainText
                                    text: I18n.t("settings.trk.sso")
                                    color: Theme.textDim
                                    font.pixelSize: Theme.fsXs
                                }
                                Repeater {
                                    id: fieldsRep
                                    model: intCard.modelData.fields
                                    delegate: ProviderField {
                                        providerId: intCard.intKey
                                        visible: (!intCard.hasLogin || intCard.useToken || fieldKey !== "token")
                                                 && (intCard.filterField === null || fieldKey !== intCard.filterField.key || !intCard.isConn)
                                        objectName: "int-field-" + intCard.intKey + "-" + fieldKey
                                        value: secret && root._secretsRev >= 0
                                               ? AppController.integrationSecret(intCard.intKey, fieldKey)
                                               : ((intCard.conf && intCard.conf[fieldKey]) || "")
                                        onCommitted: txt => {
                                            if (fieldKey === "clientId" && txt.length) intCard.advanced = true;
                                            if (secret) AppController.setIntegrationSecret(intCard.intKey, fieldKey, txt);
                                            else root.setNested("integrations", intCard.intKey, fieldKey, txt);
                                        }
                                    }
                                }
                            }
                            // Password sign-in (Mattermost): never stored.
                            ColumnLayout {
                                id: loginBlock
                                visible: intCard.hasLogin && !intCard.useToken
                                Layout.fillWidth: true
                                spacing: 0
                                function credentials() {
                                    const out = ({})
                                    for (let i = 0; i < loginRep.count; ++i) {
                                        const row = loginRep.itemAt(i) as ProviderField
                                        if (row && row.fieldKey) out[row.fieldKey] = row.currentText()
                                    }
                                    return out
                                }
                                function clearFields(keepName) {
                                    for (let i = 0; i < loginRep.count; ++i) {
                                        const row = loginRep.itemAt(i) as ProviderField;
                                        if (row && (!keepName || row.fieldKey !== "loginId")) row.clear();
                                    }
                                }
                                Connections {
                                    target: intCard
                                    function onLoginOwnerChanged() { loginBlock.clearFields(false); }
                                    function onHasLoginChanged() { if (!intCard.hasLogin) loginBlock.clearFields(false); }
                                }
                                Connections {
                                    target: AppController
                                    function onIntegrationLoginFinished(provider, ok) {
                                        if (provider !== intCard.intKey) return;
                                        // A password or one-time code is never reused. Keep
                                        // the username after a failed attempt for an easy retry.
                                        loginBlock.clearFields(!ok);
                                    }
                                }
                                Repeater {
                                    id: loginRep
                                    model: intCard.modelData.loginFields
                                    delegate: ProviderField {
                                        providerId: intCard.intKey
                                        objectName: "int-login-" + intCard.intKey + "-" + fieldKey
                                        enabled: !intCard.busy.signin
                                    }
                                }
                                ActionButton {
                                    objectName: "int-signin-" + intCard.intKey
                                    Layout.topMargin: Theme.spMd
                                    text: I18n.t("settings.integrations.signIn")
                                    busy: !!intCard.busy.signin
                                    busyText: I18n.t("settings.integrations.signingIn")
                                    onActivated: {
                                        intCard.commitFields()
                                        IntegrationActivity.start(intCard.intKey, "signin")
                                        AppController.connectWithCredentials(intCard.intKey, loginBlock.credentials())
                                    }
                                }
                            }
                            GridLayout {
                                visible: !intCard.isConn && !intCard.archiveOnly && (!intCard.canOneClick || intCard.advanced)
                                         && (!intCard.hasLogin || intCard.useToken)
                                Layout.topMargin: Theme.spLg
                                columns: connectAction.implicitWidth + testAction.implicitWidth + columnSpacing <= intCard.width ? 2 : 1
                                columnSpacing: Theme.spMd
                                rowSpacing: Theme.spMd
                                ActionButton {
                                    id: connectAction
                                    objectName: "int-connect-" + intCard.intKey
                                    text: I18n.t("common.connect")
                                    onActivated: { intCard.commitFields(); AppController.connectIntegrationManually(intCard.intKey) }
                                }
                                ActionButton {
                                    id: testAction
                                    objectName: "int-test-" + intCard.intKey
                                    text: I18n.t("settings.integrations.testConnection")
                                    busy: !!intCard.busy.test
                                    busyText: I18n.t("settings.integrations.testing")
                                    onActivated: intCard.run("test")
                                }
                            }

                            // ── Connected: the rows of the sheet.
                            SettingsGroup {
                                objectName: "int-sync-group-" + intCard.intKey
                                visible: intCard.isConn
                                Layout.topMargin: Theme.sp2xl
                                title: I18n.t("settings.trk.group.sync")
                                SettingsRow {
                                    id: profileSetting
                                    objectName: "int-profile-" + intCard.intKey
                                    label: I18n.t("settings.trk.profile")
                                    hint: I18n.t("settings.trk.profile.hint")
                                    ValueMenu {
                                        Layout.maximumWidth: profileSetting.width
                                        name: "int-profile-choice-" + intCard.intKey
                                        accessibleName: I18n.t("settings.trk.profile")
                                        options: (AppController.profiles || []).map(p => ({ value: p.id, label: p.name, keepCase: true }))
                                        value: String(intCard.conf.profileId || "")
                                        display: current >= 0 ? "" : I18n.t(value ? "trackerProfile.missing" : "trackerProfile.first")
                                        onPicked: destination => {
                                            if (destination === value) return;
                                            intCard.commitFields();
                                            root._persistNow();
                                            profileDialog.change = AppController.trackerProfileChange(intCard.intKey, destination);
                                            if (profileDialog.change.key) profileDialog.open();
                                        }
                                    }
                                }
                                // "Какие тикеты брать": the tracker's filter.
                                SettingsTextRow {
                                    id: filterRow
                                    objectName: "int-filter-" + intCard.intKey
                                    visible: intCard.filterField !== null
                                    label: I18n.t("settings.trk.filter")
                                    hint: intCard.filterField ? I18n.t("settings.trk.filter.hint").arg(
                                        Idx.fieldText(I18n, intCard.intKey, intCard.filterField, false, "")) : ""
                                    mono: true
                                    fieldWidth: Math.max(Theme.px(300), Math.min(Theme.px(450), Math.round(width * .55)))
                                    placeholder: intCard.filterField ? Idx.fieldText(I18n, intCard.intKey, intCard.filterField, true, "") : ""
                                    value: intCard.filterField ? String(intCard.conf[intCard.filterField.key] || "") : ""
                                    onCommitted: (txt) => { if (intCard.filterField) root.setNested("integrations", intCard.intKey, intCard.filterField.key, txt); }
                                }
                                // How often: one cadence for every tracker, and on
                                // every launch.
                                SettingsRow {
                                    id: cadenceRow
                                    label: I18n.t("settings.trk.often")
                                    hint: I18n.t("settings.trk.often.hint")
                                    GridLayout {
                                        columns: cadenceChoice.implicitWidth + syncAction.implicitWidth + columnSpacing <= cadenceRow.width ? 2 : 1
                                        columnSpacing: Theme.spMd
                                        rowSpacing: Theme.spMd
                                        ValueMenu {
                                            id: cadenceChoice
                                            name: "int-often-" + intCard.intKey
                                            accessibleName: I18n.t("settings.trk.often")
                                            readonly property int cur: root._num(root.settings.integrations && root.settings.integrations.autoSyncMinutes, 0)
                                            options: {
                                                const base = [0, 5, 15, 60, 1440];
                                                if (base.indexOf(cur) < 0) base.push(cur);
                                                base.sort((a, b) => a - b);
                                                return base.map((m) => ({ value: m, label: m === 0 ? I18n.t("settings.trk.manualSync")
                                                    : m % 1440 === 0 ? I18n.t("settings.trk.everyDays").arg(m / 1440)
                                                    : m % 60 === 0 ? I18n.t("settings.trk.everyHours").arg(m / 60)
                                                    : I18n.t("settings.trk.everyMin").arg(m) }));
                                            }
                                            value: cur
                                            onPicked: (v) => root.set("integrations", "autoSyncMinutes", Number(v))
                                        }
                                        ActionButton {
                                            id: syncAction
                                            objectName: "int-sync-" + intCard.intKey
                                            text: I18n.t("settings.integrations.syncNow")
                                            busy: !!intCard.busy.sync
                                            busyText: I18n.t("settings.integrations.syncing")
                                            onActivated: intCard.run("sync")
                                        }
                                    }
                                }
                                // Live updates: like the cadence, one switch for
                                // every tracker. Reads only — writes stay off.
                                SegRow {
                                    objectName: "int-live-" + intCard.intKey
                                    label: I18n.t("settings.trk.live")
                                    hint: I18n.t("settings.trk.live.hint")
                                    value: root.settings.integrations && root.settings.integrations.liveUpdates === false ? "off" : "on"
                                    options: [ ({ value: "off", label: I18n.t("settings.trk.liveOff") }), ({ value: "on", label: I18n.t("settings.trk.liveOn") }) ]
                                    onSelected: (v) => root.set("integrations", "liveUpdates", v === "on")
                                }
                                // The timer, live updates and catch-up pulls of
                                // this tracker; Sync now works either way. The
                                // problems strip's "switch off" for a paused sync
                                // turns this off (2026-10-21).
                                SegRow {
                                    objectName: "int-auto-sync-" + intCard.intKey
                                    label: I18n.t("settings.trk.autoSync")
                                    hint: I18n.t("settings.trk.autoSync.hint")
                                    value: intCard.conf.autoSync === false ? "off" : "on"
                                    options: [ ({ value: "off", label: I18n.t("settings.trk.liveOff") }), ({ value: "on", label: I18n.t("settings.trk.liveOn") }) ]
                                    onSelected: (v) => AppController.setTrackerAutoSync(intCard.intKey, v === "on")
                                }
                                // The CI of open MRs / PRs, read with each pull.
                                SegRow {
                                    objectName: "int-ci-" + intCard.intKey
                                    visible: Idx.supportsSetting(intCard.modelData, "settings.trk.ci")
                                    label: I18n.t("settings.trk.ci")
                                    hint: I18n.t("settings.trk.ci.hint")
                                    value: intCard.conf.ciFacts === false ? "off" : "on"
                                    options: [ ({ value: "off", label: I18n.t("settings.trk.liveOff") }), ({ value: "on", label: I18n.t("settings.trk.liveOn") }) ]
                                    onSelected: (v) => AppController.setTrackerCiFacts(intCard.intKey, v === "on")
                                }
                                // Pictures of a ticket's description: one switch
                                // for every tracker, like live updates.
                                SegRow {
                                    objectName: "int-images-" + intCard.intKey
                                    label: I18n.t("settings.trk.images")
                                    hint: I18n.t("settings.trk.images.hint")
                                    value: root.settings.integrations && root.settings.integrations.trackerImages === false ? "off" : "on"
                                    options: [ ({ value: "off", label: I18n.t("settings.trk.liveOff") }), ({ value: "on", label: I18n.t("settings.trk.liveOn") }) ]
                                    onSelected: (v) => root.set("integrations", "trackerImages", v === "on")
                                }
                            }
                            // Writing to the tracker is the user's call, per
                            // tracker, and off until they make it (APP-243).
                            SettingsGroup {
                                objectName: "int-write-group-" + intCard.intKey
                                visible: intCard.isConn && intCard.offersWrites
                                Layout.topMargin: root.groupGap
                                title: I18n.t("settings.trk.group.access")
                                SegRow {
                                    objectName: "int-write-status-" + intCard.intKey
                                    visible: Idx.supportsSetting(intCard.modelData, "settings.integrations.writeStatus")
                                    label: I18n.t("settings.integrations.writeStatus").arg(intCard.modelData.name)
                                    hint: I18n.t("settings.trk.write.hint")
                                    value: intCard.conf.writeStatus === true ? "on" : "off"
                                    options: [ ({ value: "off", label: I18n.t("settings.trk.writeOff") }), ({ value: "on", label: I18n.t("settings.trk.writeOn") }) ]
                                    onSelected: (v) => AppController.setTrackerWriteEnabled(intCard.intKey, v === "on")
                                }
                                SegRow {
                                    objectName: "int-write-create-" + intCard.intKey
                                    visible: Idx.supportsSetting(intCard.modelData, "settings.trk.writeCreate")
                                    label: I18n.t("settings.trk.writeCreate")
                                    hint: I18n.t("settings.trk.writeCreate.hint")
                                    value: intCard.conf.writeCreate === true ? "on" : "off"
                                    options: [ ({ value: "off", label: I18n.t("settings.trk.writeOff") }), ({ value: "on", label: I18n.t("settings.trk.writeOn") }) ]
                                    onSelected: (v) => root.setNested("integrations", intCard.intKey, "writeCreate", v === "on")
                                }
                                SegRow {
                                    objectName: "int-write-comments-" + intCard.intKey
                                    visible: Idx.supportsSetting(intCard.modelData, "settings.trk.writeComments")
                                    label: I18n.t("settings.trk.writeComments")
                                    hint: I18n.t("settings.trk.writeComments.hint")
                                    value: intCard.conf.writeComments === true ? "on" : "off"
                                    options: [ ({ value: "off", label: I18n.t("settings.trk.writeOff") }), ({ value: "on", label: I18n.t("settings.trk.writeOn") }) ]
                                    onSelected: (v) => root.setNested("integrations", intCard.intKey, "writeComments", v === "on")
                                }
                                SegRow {
                                    objectName: "int-write-ci-" + intCard.intKey
                                    visible: Idx.supportsSetting(intCard.modelData, "settings.trk.writeCi")
                                    label: I18n.t("settings.trk.writeCi")
                                    hint: I18n.t("settings.trk.writeCi.hint")
                                    value: intCard.conf.writeCi === true ? "on" : "off"
                                    options: [ ({ value: "off", label: I18n.t("settings.trk.writeOff") }), ({ value: "on", label: I18n.t("settings.trk.writeOn") }) ]
                                    onSelected: (v) => root.setNested("integrations", intCard.intKey, "writeCi", v === "on")
                                }
                                SegRow {
                                    objectName: "int-write-reviews-" + intCard.intKey
                                    visible: Idx.supportsSetting(intCard.modelData, "settings.trk.writeReviews")
                                    label: I18n.t("settings.trk.writeReviews")
                                    hint: I18n.t("settings.trk.writeReviews.hint")
                                    value: intCard.conf.writeReviews === true ? "on" : "off"
                                    options: [ ({ value: "off", label: I18n.t("settings.trk.writeOff") }), ({ value: "on", label: I18n.t("settings.trk.writeOn") }) ]
                                    onSelected: (v) => root.setNested("integrations", intCard.intKey, "writeReviews", v === "on")
                                }
                                SegRow {
                                    objectName: "int-write-read-state-" + intCard.intKey
                                    visible: Idx.supportsSetting(intCard.modelData, "settings.trk.writeReadState")
                                    label: I18n.t("settings.trk.writeReadState")
                                    hint: I18n.t("settings.trk.writeReadState.hint")
                                    value: intCard.conf.writeReadState === true ? "on" : "off"
                                    options: [ ({ value: "off", label: I18n.t("settings.trk.writeOff") }), ({ value: "on", label: I18n.t("settings.trk.writeOn") }) ]
                                    onSelected: (v) => root.setNested("integrations", intCard.intKey, "writeReadState", v === "on")
                                }
                                SegRow {
                                    objectName: "int-write-worklog-" + intCard.intKey
                                    visible: Idx.supportsSetting(intCard.modelData, "settings.trk.writeWorklog")
                                    label: I18n.t("settings.trk.writeWorklog")
                                    hint: I18n.t("settings.trk.writeWorklog.hint")
                                    value: intCard.conf.writeWorklog === true ? "on" : "off"
                                    options: [ ({ value: "off", label: I18n.t("settings.trk.writeOff") }), ({ value: "on", label: I18n.t("settings.trk.writeOn") }) ]
                                    onSelected: (v) => root.setNested("integrations", intCard.intKey, "writeWorklog", v === "on")
                                }
                                SegRow {
                                    objectName: "int-write-request-review-" + intCard.intKey
                                    visible: Idx.supportsSetting(intCard.modelData, "settings.trk.writeRequestReview")
                                    label: I18n.t("settings.trk.writeRequestReview")
                                    hint: I18n.t("settings.trk.writeRequestReview.hint")
                                    value: intCard.conf.writeRequestReview === true ? "on" : "off"
                                    options: [ ({ value: "off", label: I18n.t("settings.trk.writeOff") }), ({ value: "on", label: I18n.t("settings.trk.writeOn") }) ]
                                    onSelected: (v) => root.setNested("integrations", intCard.intKey, "writeRequestReview", v === "on")
                                }
                                // Editing what came from the tracker — description,
                                // checklist, title, due, assignee — off until the
                                // user turns it on (dogfood 2026-10-23 #16).
                                SegRow {
                                    objectName: "int-write-content-" + intCard.intKey
                                    visible: AppController.trackerCanEditContent(intCard.intKey)
                                    label: I18n.t("settings.trk.writeContent")
                                    hint: I18n.t("settings.trk.writeContent.hint")
                                    value: intCard.conf.writeContent === true ? "on" : "off"
                                    options: [ ({ value: "off", label: I18n.t("settings.trk.writeOff") }), ({ value: "on", label: I18n.t("settings.trk.writeOn") }) ]
                                    onSelected: (v) => AppController.setTrackerContentWriteEnabled(intCard.intKey, v === "on")
                                }
                            }
                            SettingsGroup {
                                objectName: "int-card-options-" + intCard.intKey
                                visible: intCard.isConn && Idx.supportsSetting(intCard.modelData, "settings.trk.group.cards")
                                Layout.topMargin: root.groupGap
                                title: I18n.t("settings.trk.group.cards")
                                // Jira Server / Data Center wiki markup: shown
                                // as markdown or as it is (APP-313).
                                SegRow {
                                    objectName: "int-wiki-" + intCard.intKey
                                    visible: intCard.intKey === "jira"
                                    label: I18n.t("settings.trk.wiki")
                                    hint: I18n.t("settings.trk.wiki.hint")
                                    value: intCard.conf.wikiToMarkdown === false ? "raw" : "md"
                                    options: [ ({ value: "md", label: I18n.t("settings.trk.wikiMd") }), ({ value: "raw", label: I18n.t("settings.trk.wikiRaw") }) ]
                                    onSelected: (v) => AppController.setTrackerWikiToMarkdown(intCard.intKey, v === "md")
                                }
                                // Cards a filter change left behind: kept as
                                // "only here" until the user says otherwise.
                                SettingsRow {
                                    objectName: "int-out-of-scope"
                                    label: I18n.t("settings.trk.outside")
                                    hint: I18n.t("settings.trk.outside.hint")
                                    status: intCard.outOfScope > 0 ? I18n.t("settings.integrations.outOfScope").replace("%1", intCard.outOfScope) : ""
                                    ValueMenu {
                                        name: "int-out-of-scope"
                                        accessibleName: I18n.t("settings.trk.outside")
                                        value: "keep"
                                        options: intCard.outOfScope > 0
                                            ? [ ({ value: "keep", label: I18n.t("settings.trk.keep") }), ({ value: "archive", label: I18n.t("settings.integrations.archiveOutOfScope") }) ]
                                            : [ ({ value: "keep", label: I18n.t("settings.trk.keep") }) ]
                                        onPicked: (v) => { if (v === "archive") AppController.archiveOutOfScope(intCard.intKey); }
                                    }
                                }
                            }
                            // Merge / pull requests (APP-242).
                            SettingsGroup {
                                objectName: "int-review-group-" + intCard.intKey
                                visible: intCard.isConn && intCard.hasReviews
                                Layout.topMargin: root.groupGap
                                title: I18n.t("settings.trk.group.reviews")
                                SwitchRow {
                                    objectName: "int-review-pull-" + intCard.intKey
                                    visible: intCard.hasReviews && intCard.reviewEnabledKey !== ""
                                    label: I18n.t("settings.int.review.pull")
                                    checked: intCard.reviewsOn
                                    onToggled: (checked) => root.setNested("integrations", intCard.intKey, intCard.reviewEnabledKey, checked)
                                }
                                SettingsRow {
                                    id: roleRow
                                    objectName: "int-review-roles-" + intCard.intKey
                                    visible: intCard.hasReviews && intCard.reviewRolesKey !== "" && intCard.reviewsOn
                                    label: I18n.t(intCard.intKey === "github" ? "settings.int.review.prRoles" : "settings.int.review.roles")
                                    status: intCard.reviewRoles.length ? "" : I18n.t("settings.int.review.noRoles")
                                    Flow {
                                        Layout.fillWidth: true
                                        Layout.preferredWidth: Theme.px(318)
                                        Layout.maximumWidth: roleRow.width
                                        spacing: Theme.spXs
                                        Repeater {
                                            model: ["author", "assignee", "reviewer"]
                                            delegate: Rectangle {
                                                id: roleChip
                                                required property string modelData
                                                readonly property bool on: intCard.reviewRoles.indexOf(roleChip.modelData) >= 0
                                                objectName: "int-review-role-" + intCard.intKey + "-" + roleChip.modelData
                                                implicitWidth: roleTxt.implicitWidth + roleMark.width + Theme.spXs + 2 * Theme.spMd
                                                implicitHeight: Theme.px(28)
                                                radius: Theme.radiusMd
                                                color: roleChip.on && !root.quiet ? Theme.panel3 : roleAction.hovered ? Theme.panel2 : "transparent"
                                                border.color: roleChip.on ? Theme.accentStrong : Theme.borderStrong
                                                border.width: 1
                                                Icon {
                                                    id: roleMark
                                                    anchors.left: parent.left
                                                    anchors.leftMargin: Theme.spMd
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    name: "check"
                                                    size: Theme.iconSize - 2
                                                    color: Theme.text
                                                    visible: roleChip.on
                                                }
                                                Text {
                                                    id: roleTxt
                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                    anchors.horizontalCenterOffset: roleChip.on ? (roleMark.width + Theme.spXs) / 2 : 0
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    textFormat: Text.PlainText
                                                    text: root.opt(I18n.t("settings.int.review.role." + roleChip.modelData))
                                                    color: roleChip.on || roleAction.hovered ? Theme.text : Theme.textMuted
                                                    font.pixelSize: Theme.fsSm
                                                }
                                                ClickArea {
                                                    id: roleAction
                                                    objectName: roleChip.objectName + "-click"
                                                    label: roleTxt.text
                                                    role: Accessible.CheckBox
                                                    checkable: true
                                                    checked: roleChip.on
                                                    showTip: false
                                                    onActivated: intCard.toggleReviewRole(roleChip.modelData)
                                                }
                                            }
                                        }
                                    }
                                }
                                SwitchRow {
                                    objectName: "int-review-movable-" + intCard.intKey
                                    visible: intCard.hasReviews && intCard.reviewsOn
                                    label: I18n.t("settings.int.review.movable")
                                    hint: I18n.t("settings.int.review.movable.hint")
                                    checked: intCard.conf.reviewMovable === true
                                    onToggled: (checked) => root.setNested("integrations", intCard.intKey, "reviewMovable", checked)
                                }
                                // A review that closes a Jira issue shows on the
                                // issue's card (APP-293); off, it is a card of its
                                // own and the folded ones come back (0.9.4).
                                SwitchRow {
                                    objectName: "int-review-fold-" + intCard.intKey
                                    visible: intCard.hasReviews && intCard.reviewsOn
                                    label: I18n.t("settings.int.review.fold")
                                    hint: I18n.t(checked ? "settings.int.review.fold.hint" : "settings.int.review.fold.hintOff")
                                    checked: intCard.conf.reviewFold !== false
                                    onToggled: (checked) => AppController.setReviewFold(intCard.intKey, checked)
                                }
                            }
                            LinkText {
                                visible: intCard.isConn
                                Layout.topMargin: Theme.spMd
                                text: I18n.t(intCard.advanced ? "settings.trk.hideFields" : "settings.trk.fields")
                                onActivated: intCard.advanced = !intCard.advanced
                            }

                            // ── Status mapping: what each status of the tracker
                            // becomes here. The rows are the statuses it sent.
                            ColumnLayout {
                                id: statusMapBlock
                                objectName: "status-map-" + intCard.intKey
                                Layout.fillWidth: true
                                Layout.topMargin: Theme.sp2xl
                                spacing: 0
                                visible: intCard.isConn && intCard.modelData.directory !== true && statusMapRep.count > 0
                                // Folds by its heading (APP-291). It starts open
                                // when a status maps to nothing yet — once, so
                                // picking a column does not fold it under the
                                // cursor. Only a direct search for the map opens it.
                                property bool userOpen: false
                                readonly property bool open: userOpen
                                function choose(status: string, column: string) {
                                    // Changing the destination sorts and rebuilds the
                                    // rows. Return to this status, not its old index.
                                    AppController.setStatusMapping(intCard.intKey, status, column);
                                    Qt.callLater(statusMapBlock.restoreChoice, status);
                                }
                                function restoreChoice(status: string) {
                                    if (!statusMapBlock.visible || !statusMapBlock.open) return;
                                    for (let i = 0; i < statusMapRep.count; ++i) {
                                        const combo = root._findChildByName(statusMapRep.itemAt(i), "status-map-combo");
                                        if (combo && combo.label === status) {
                                            combo.forceActiveFocus(Qt.TabFocusReason);
                                            return;
                                        }
                                    }
                                    mapCA.forceActiveFocus(Qt.TabFocusReason);
                                }
                                function needsAttention() {
                                    const rows = statusMapRep.model || [];
                                    for (let i = 0; i < rows.length; i++)
                                        if (rows[i].known === false && !rows[i].overridden) return true;
                                    return false;
                                }
                                Component.onCompleted: {
                                    userOpen = needsAttention()
                                    // The synced projects' statuses, read again when
                                    // over 5 minutes old (throttled in C++).
                                    if (intCard.isConn && intCard.modelData.directory !== true)
                                        AppController.refreshTrackerStatuses(intCard.intKey)
                                }
                                Item {
                                    objectName: "status-map-toggle-" + intCard.intKey
                                    Layout.fillWidth: true
                                    Layout.bottomMargin: statusMapBlock.open ? Theme.spSm : 0
                                    implicitHeight: mapHead.implicitHeight
                                    RowLayout {
                                        id: mapHead
                                        anchors.left: parent.left; anchors.right: parent.right
                                        spacing: Theme.sp2xs
                                        Icon {
                                            name: statusMapBlock.open ? "chevron-down" : "chevron-right"
                                            size: Theme.iconSize - 2
                                            color: mapCA.hovered ? Theme.text : Theme.textDim
                                            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: I18n.t("settings.trk.statusMap").arg(intCard.modelData.name)
                                            color: Theme.text
                                            font.pixelSize: Theme.fsMd
                                            font.weight: root.quiet ? Theme.fwTitle : Theme.fwHeading
                                            wrapMode: Text.Wrap
                                        }
                                        Text {
                                            textFormat: Text.PlainText
                                            text: String(statusMapRep.count)
                                            color: Theme.textDim
                                            font.pixelSize: Theme.fsSm
                                            font.features: Theme.tabularNums
                                        }
                                    }
                                    ClickArea {
                                        id: mapCA
                                        label: I18n.t("settings.trk.statusMap").arg(intCard.modelData.name)
                                        showTip: false
                                        role: Accessible.CheckBox
                                        checkable: true
                                        checked: statusMapBlock.open
                                            onActivated: {
                                                root._cancelReveal();
                                                statusMapBlock.userOpen = !statusMapBlock.userOpen;
                                            }
                                    }
                                }
                                Repeater {
                                    id: statusMapRep
                                    // In the order of the columns they land in, as a
                                    // workflow reads (To Do … Done); by project first
                                    // when several are synced (dogfood 2026-10-20),
                                    // statuses of no known project last.
                                    model: {
                                        const rows = intSection.configRev >= 0 ? AppController.statusMappingFor(intCard.intKey) : [];
                                        const order = {};
                                        const cols = AppController.statuses;
                                        for (let i = 0; i < cols.length; i++) order[String(cols[i].id)] = i;
                                        const at = (c) => order[c] === undefined ? 99 : order[c];
                                        const groups = [];
                                        for (let i = 0; i < rows.length; i++) {
                                            const g = String(rows[i].group || "");
                                            if (groups.indexOf(g) < 0) groups.push(g);
                                        }
                                        const gi = (r) => {
                                            const g = String(r.group || "");
                                            return g.length === 0 ? groups.length : groups.indexOf(g);
                                        };
                                        const sorted = rows.slice().sort((a, b) => (gi(a) - gi(b)) || (at(a.column) - at(b.column)));
                                        // A heading over each group, only when there is more than one.
                                        return sorted.map((r, i) => Object.assign({}, r, {
                                            groupHead: groups.length > 1 && (i === 0 || String(sorted[i - 1].group || "") !== String(r.group || ""))
                                                       ? (String(r.group || "").length > 0 ? String(r.group) : I18n.t("settings.trk.statusOther"))
                                                       : ""
                                        }));
                                    }
                                    delegate: Item {
                                        id: mapRow
                                        objectName: "status-map-row"
                                        required property var modelData
                                        Layout.fillWidth: true
                                        visible: statusMapBlock.open
                                        readonly property string groupHead: String(mapRow.modelData.groupHead || "")
                                        readonly property real headH: mapRow.groupHead.length > 0 ? groupText.implicitHeight + Theme.spLg : 0
                                        implicitHeight: Math.max(Theme.px(39), mapChoice.implicitHeight + 2 * Theme.spSm) + mapRow.headH
                                        Text {
                                            id: groupText
                                            objectName: "status-map-group"
                                            visible: mapRow.groupHead.length > 0
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.bottom: mapLine.top
                                            anchors.bottomMargin: Theme.spXs
                                            text: mapRow.groupHead
                                            textFormat: Text.PlainText
                                            wrapMode: Text.Wrap
                                            color: Theme.textMuted
                                            font.pixelSize: Theme.fsSm
                                            font.weight: Theme.fwTitle
                                        }
                                        Rectangle {
                                            id: mapLine
                                            anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                                            anchors.topMargin: mapRow.headH
                                            height: 1; color: Theme.border
                                        }
                                        RowLayout {
                                            id: mapChoice
                                            anchors.fill: parent
                                            anchors.topMargin: mapRow.headH
                                            spacing: mapRow.width < Theme.px(430) ? Theme.spSm : Theme.spLg
                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                spacing: Theme.sp2xs
                                                Text {
                                                    objectName: "status-map-label"
                                                    Layout.fillWidth: true
                                                    textFormat: Text.PlainText
                                                    text: mapRow.modelData.status
                                                    wrapMode: Text.Wrap
                                                    color: Theme.text
                                                    font.pixelSize: Theme.fsMd
                                                }
                                                Text {
                                                    objectName: "status-map-hint"
                                                    Layout.fillWidth: true
                                                    visible: !mapRow.modelData.overridden && mapRow.modelData.known === false
                                                    wrapMode: Text.Wrap
                                                    textFormat: Text.PlainText
                                                    text: I18n.t("settings.trk.unknownStatus")
                                                    color: Theme.textMuted
                                                    font.pixelSize: Theme.fsSm
                                                }
                                            }
                                            Text { text: "→"; color: Theme.textDim; font.pixelSize: Theme.fsMd }
                                            RowCombo {
                                                id: columnPick
                                                objectName: "status-map-combo"
                                                label: mapRow.modelData.status
                                                // A pill with the column's ring (R3-127).
                                                compact: true
                                                ring: AppController.statusCategory(String(mapRow.modelData.column))
                                                Layout.preferredWidth: implicitWidth
                                                Layout.maximumWidth: Math.max(Theme.px(100), mapRow.width * 0.46)
                                                // The guess while the user has
                                                // not decided; their pick after.
                                                options: {
                                                    const rows = AppController.statuses.map(s => ({value:String(s.id), label:String(s.name), keepCase:true}));
                                                    if (mapRow.modelData.overridden)
                                                        rows.push({value:"", label:I18n.t("settings.trk.statusReset"), keepCase:true});
                                                    return rows;
                                                }
                                                value: mapRow.modelData.column
                                                onChosen: v => statusMapBlock.choose(mapRow.modelData.status, v)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // Слежение за Git (sheet X·N-Set-GitLangAbout).
    Component {
        id: sectionGit
        ColumnLayout {
            spacing: root.groupGap
            SettingsGroup {
                objectName: "settings-git-repos-group"
                title: I18n.t("settings.git.group.repos")
                ActRow {
                    id: reposRow
                    objectName: "settings-git-repos"
                    label: I18n.t("settings.git.repos")
                    readonly property var repos: (root.settings.git && root.settings.git.watchedRepos) || []
                    status: {
                        if (!repos.length) return I18n.t("settings.git.repos.none");
                        const limit = root.roomy ? 3 : 1;
                        const shown = repos.slice(0, limit);
                        if (repos.length > limit) shown.push(I18n.t("settings.git.repos.more").arg(repos.length - limit));
                        return shown.join(" · ");
                    }
                    actions: [ ({ value: "add", label: "+ " + I18n.t("settings.git.addFolder") }),
                               ({ value: "scan", label: I18n.t("first.findRepos") }) ].concat(
                        reposRow.repos.length > 0 ? [ ({ value: "edit", label: I18n.t("settings.git.editFolders") }) ] : [])
                    onTriggered: v => {
                        if (v === "scan") { repoPicker.find(); return; }
                        reposPopup.initialItem = v === "add" ? newRepoField : null;
                        reposPopup.openUnder(reposRow);
                    }
                    GitRepoPicker { id: repoPicker }
                    Native.FolderDialog {
                        id: localGitFolder
                        title: I18n.t("settings.git.addFolder")
                        onAccepted: AppController.addLocalRepoFolder(selectedFolder)
                    }
                    EditPopup {
                        id: reposPopup
                        objectName: "settings-repositories-popup"
                        width: Theme.popupWidth(Theme.px(root.roomy ? 640 : 510), Overlay.overlay)
                        Repeater {
                            model: reposRow.repos
                            delegate: RowLayout {
                                id: repoEntry
                                required property string modelData
                                required property int index
                                Layout.fillWidth: true
                                spacing: Theme.spMd
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: repoEntry.modelData
                                    wrapMode: Text.Wrap
                                    color: Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: Theme.fsSm
                                }
                                // A repository on a dev server: "ssh · main",
                                // or why the last poll could not reach it.
                                // Right after Add, the test run then: while
                                // it connects, and what it found (with ssh's
                                // details) until a poll reaches the server.
                                Text {
                                    id: remoteTag
                                    objectName: "settings-git-remote-tag"
                                    property int _rev: 0
                                    Connections {
                                        target: AppController
                                        function onRemoteReposChanged() { remoteTag._rev++; }
                                    }
                                    readonly property var status: remoteTag._rev >= 0 && AppController.isRemoteRepo(repoEntry.modelData)
                                        ? AppController.remoteRepoStatus(repoEntry.modelData) : ({})
                                    readonly property var test: remoteForm.rowTests[repoEntry.modelData] || null
                                    readonly property bool polledOk: String(remoteTag.status.error || "").length === 0
                                                                     && String(remoteTag.status.branch || "").length > 0
                                    readonly property bool testing: remoteTag.test !== null && remoteTag.test.status === "testing"
                                    readonly property string error: remoteTag.test !== null && !remoteTag.polledOk
                                                                    && remoteTag.test.status !== "testing" && remoteTag.test.status !== "ok"
                                        ? remoteTag.test.status : String(remoteTag.status.error || "")
                                    readonly property string detail: remoteTag.test !== null && remoteTag.error === remoteTag.test.status
                                        ? String(remoteTag.test.detail || "") : ""
                                    readonly property string branch: String(remoteTag.status.branch || "").length
                                        ? String(remoteTag.status.branch)
                                        : remoteTag.test !== null ? String(remoteTag.test.branch || "") : ""
                                    visible: AppController.isRemoteRepo(repoEntry.modelData)
                                    textFormat: Text.PlainText
                                    text: remoteTag.testing && !remoteTag.polledOk
                                        ? I18n.t("settings.git.remote.tag") + " · " + I18n.t("settings.git.remote.testing")
                                        : remoteTag.error.length
                                        ? I18n.t("settings.git.remote.tag") + " · " + I18n.t("settings.git.remote.err." + remoteTag.error)
                                          + (remoteTag.detail.length ? " (" + remoteTag.detail + ")" : "")
                                        : remoteTag.branch.length
                                          ? I18n.t("settings.git.remote.tag") + " · " + remoteTag.branch
                                          : I18n.t("settings.git.remote.tag")
                                    Layout.maximumWidth: Theme.px(200)
                                    wrapMode: Text.Wrap
                                    color: remoteTag.error.length ? Theme.danger : Theme.textDim
                                    font.family: Theme.fontMono
                                    font.pixelSize: Theme.fsXs
                                }
                                LinkText {
                                    objectName: "settings-git-remove-repo"
                                    text: I18n.t("settings.git.removeRepo")
                                    onActivated: {
                                        const arr = reposRow.repos.slice();
                                        if (arr[repoEntry.index] !== repoEntry.modelData) return;
                                        arr.splice(repoEntry.index, 1);
                                        root.set("git", "watchedRepos", arr);
                                    }
                                }
                            }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spMd
                            TextField {
                                Accessible.name: I18n.t("settings.git.repos")
                                id: newRepoField
                                objectName: "settings-git-repo-field"
                                ContextMenu.menu: TextEditMenu { editor: newRepoField }
                                Layout.fillWidth: true
                                implicitHeight: Theme.px(30)
                                placeholderText: "C:/path/to/repo"
                                color: Theme.text
                                placeholderTextColor: Theme.textDim
                                font.family: Theme.fontMono
                                font.pixelSize: Theme.fsSm
                                background: FieldFrame {}
                                selectByMouse: true
                                onAccepted: addRepo.press()
                            }
                            ActionButton {
                                objectName: "settings-git-browse"
                                text: I18n.t("settings.net.browse")
                                onActivated: localGitFolder.open()
                            }
                            ActionButton {
                                id: addRepo
                                objectName: "settings-git-add-repo"
                                text: I18n.t("common.add")
                                enabled: newRepoField.text.trim().length > 0
                                onActivated: {
                                    // "host:/path" typed here is a remote one too.
                                    const p = AppController.normalizeRepoEntry(newRepoField.text);
                                    if (!p.length) {
                                        AppController.showToast(I18n.t("settings.git.remote.bad.forge"));
                                    } else if (AppController.isRemoteRepo(p)) {
                                        remoteHost.text = p;
                                        remotePath.text = "";
                                        remoteHost.forceActiveFocus();
                                    } else if (AppController.addDiscoveredRepos([p]) > 0) {
                                        newRepoField.text = "";
                                    }
                                }
                            }
                        }
                        // A repository on an SSH dev server: host from
                        // ~/.ssh/config (or user@host) and the path there.
                        // Test checks it first; Add does not wait for one
                        // (the server may be down right now): it adds, then
                        // tests, and the repository's row says what it found.
                        ColumnLayout {
                            id: remoteForm
                            objectName: "settings-git-remote"
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.spMd
                            spacing: Theme.spSm
                            readonly property var hosts: reposPopup.visible ? AppController.sshHosts() : []
                            // Read as it is typed: the entry settings keep, or
                            // what is wrong so far (a pasted https:// address…).
                            readonly property var check: AppController.remoteRepoForm(remoteHost.text, remotePath.text)
                            readonly property string entry: String(remoteForm.check.entry || "")
                            readonly property string problem: String(remoteForm.check.problem || "")
                            Text {
                                visible: !!remoteForm.entry
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                wrapMode: Text.WrapAnywhere
                                font.pixelSize: Theme.fsSm
                                color: Theme.textMuted
                                text: I18n.t("git.repo.remoteRead").arg(remoteForm.entry)
                            }
                            readonly property bool valid: remoteForm.entry.length > 0 && remoteForm.problem.length === 0
                            property string testedEntry: ""
                            property string status: ""   // "", "testing", "ok", or a failure key
                            property string detail: ""
                            property string branch: ""
                            // The test run after Add, by entry, for the rows:
                            // { status: "testing" | "ok" | failure key, detail, branch }.
                            property var rowTests: ({})
                            // How a test is run (a QML test hands in its own).
                            property var runTest: null
                            function testAdded(entry) {
                                const t = Object.assign({}, remoteForm.rowTests);
                                t[entry] = { status: "testing", detail: "", branch: "" };
                                remoteForm.rowTests = t;
                                const test = remoteForm.runTest;
                                if (typeof test === "function") test(entry);
                                else AppController.testRemoteRepo(entry);
                            }
                            onEntryChanged: { remoteForm.status = ""; remoteForm.detail = ""; }
                            Connections {
                                target: AppController
                                function onRemoteRepoTested(entry, failure, detail, branch) {
                                    if (remoteForm.rowTests[entry] !== undefined) {
                                        const t = Object.assign({}, remoteForm.rowTests);
                                        t[entry] = { status: failure.length ? failure : "ok", detail: detail, branch: branch };
                                        remoteForm.rowTests = t;
                                    }
                                    if (entry !== remoteForm.testedEntry || entry !== remoteForm.entry) return;
                                    remoteForm.status = failure.length ? failure : "ok";
                                    remoteForm.detail = detail;
                                    remoteForm.branch = branch;
                                }
                            }
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("settings.git.remote.title")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                font.weight: Theme.fwTitle
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Theme.spMd
                                TextField {
                                    id: remoteHost
                                    objectName: "settings-git-remote-host"
                                    Accessible.name: I18n.t("settings.git.remote.host")
                                    ContextMenu.menu: TextEditMenu { editor: remoteHost }
                                    Layout.preferredWidth: Theme.px(170)
                                    implicitHeight: Theme.px(30)
                                    placeholderText: I18n.t("settings.git.remote.hostPh")
                                    color: Theme.text
                                    placeholderTextColor: Theme.textDim
                                    font.family: Theme.fontMono
                                    font.pixelSize: Theme.fsSm
                                    background: FieldFrame {}
                                    selectByMouse: true
                                }
                                TextField {
                                    id: remotePath
                                    objectName: "settings-git-remote-path"
                                    Accessible.name: I18n.t("settings.git.remote.path")
                                    ContextMenu.menu: TextEditMenu { editor: remotePath }
                                    Layout.fillWidth: true
                                    implicitHeight: Theme.px(30)
                                    placeholderText: I18n.t("settings.git.remote.pathPh")
                                    color: Theme.text
                                    placeholderTextColor: Theme.textDim
                                    font.family: Theme.fontMono
                                    font.pixelSize: Theme.fsSm
                                    background: FieldFrame {}
                                    selectByMouse: true
                                    onAccepted: remoteTest.press()
                                }
                            }
                            // The hosts ~/.ssh/config names: a click fills the field.
                            Flow {
                                Layout.fillWidth: true
                                visible: remoteForm.hosts.length > 0
                                spacing: Theme.spSm
                                Repeater {
                                    model: remoteForm.hosts
                                    delegate: LinkText {
                                        required property string modelData
                                        objectName: "settings-git-remote-pick"
                                        text: modelData
                                        onActivated: remoteHost.text = modelData
                                    }
                                }
                            }
                            // What is wrong with what is typed, as it is typed.
                            Text {
                                objectName: "settings-git-remote-problem"
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                visible: remoteForm.problem.length > 0
                                textFormat: Text.PlainText
                                text: remoteForm.problem.length ? I18n.t("settings.git.remote.bad." + remoteForm.problem) : ""
                                color: Theme.danger
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                            Text {
                                objectName: "settings-git-remote-hint"
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                textFormat: Text.PlainText
                                text: I18n.t("settings.git.remote.hint")
                                color: Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                            Text {
                                objectName: "settings-git-remote-examples"
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                text: I18n.t("settings.git.remote.examples")
                                textFormat: Text.PlainText
                                color: Theme.textDim
                                font.family: Theme.fontMono
                                font.pixelSize: Theme.fsXs
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Theme.spMd
                                Text {
                                    objectName: "settings-git-remote-status"
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    visible: remoteForm.status.length > 0
                                    textFormat: Text.PlainText
                                    text: remoteForm.status === "testing" ? I18n.t("settings.git.remote.testing")
                                        : remoteForm.status === "ok" ? I18n.t("settings.git.remote.ok").arg(remoteForm.branch || "—")
                                        : I18n.t("settings.git.remote.err." + remoteForm.status)
                                          + (remoteForm.detail.length ? " (" + remoteForm.detail + ")" : "")
                                    color: remoteForm.status === "ok" ? Theme.success
                                         : remoteForm.status === "testing" ? Theme.textDim : Theme.danger
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                }
                                Item { Layout.fillWidth: true; visible: remoteForm.status.length === 0 }
                                ActionButton {
                                    id: remoteTest
                                    objectName: "settings-git-remote-test"
                                    text: I18n.t("settings.git.remote.test")
                                    enabled: remoteForm.valid && remoteForm.status !== "testing"
                                    onActivated: {
                                        remoteForm.testedEntry = remoteForm.entry;
                                        remoteForm.status = "testing";
                                        AppController.testRemoteRepo(remoteForm.entry);
                                    }
                                }
                                ActionButton {
                                    objectName: "settings-git-remote-add"
                                    text: I18n.t("common.add")
                                    // Allowed untested and after a failed
                                    // test: tested again once added.
                                    enabled: remoteForm.valid
                                    onActivated: {
                                        const entry = remoteForm.entry;
                                        const arr = reposRow.repos.slice();
                                        if (!arr.includes(entry)) arr.push(entry);
                                        root.set("git", "watchedRepos", arr);
                                        remoteForm.testAdded(entry);
                                        remoteHost.text = "";
                                        remotePath.text = "";
                                    }
                                }
                            }
                        }
                    }
                }
            }
            SettingsGroup {
                objectName: "settings-git-cards-group"
                title: I18n.t("settings.git.group.cards")
                SegRow {
                    objectName: "settings-git-link"
                    label: I18n.t("settings.git.link")
                    hint: I18n.t("settings.git.link.hint").arg(((root.settings.tasks && root.settings.tasks.idPrefix) || "APP").toUpperCase())
                    value: root._get("git", "linkBranches", true) === false ? "no" : "yes"
                    options: [ ({ value: "yes", label: I18n.t("settings.on") }), ({ value: "no", label: I18n.t("settings.off") }) ]
                    onSelected: (v) => root.set("git", "linkBranches", v === "yes")
                }
                SegRow {
                    objectName: "settings-git-pr"
                    label: I18n.t("settings.git.prState")
                    hint: I18n.t("settings.git.prState.hint")
                    value: root._get("git", "watchPrState", true) === false ? "no" : "yes"
                    options: [ ({ value: "yes", label: I18n.t("settings.on") }), ({ value: "no", label: I18n.t("settings.off") }) ]
                    onSelected: (v) => root.set("git", "watchPrState", v === "yes")
                }
                SegRow {
                    objectName: "settings-git-line"
                    label: I18n.t("settings.git.line")
                    hint: I18n.t("settings.git.line.hint")
                    value: root._get("git", "workingOnLine", false) === true ? "on" : "off"
                    options: [ ({ value: "on", label: I18n.t("settings.on") }), ({ value: "off", label: I18n.t("settings.off") }) ]
                    onSelected: (v) => root.set("git", "workingOnLine", v === "on")
                }
            }
            MoreBlock {
                SwitchRow {
                    objectName: "settings-git-prompt-switch"
                    label: I18n.t("settings.git.autoMove")
                    hint: I18n.t("settings.git.autoMove.hint")
                    checked: root._get("git", "autoMoveToInProgress", true) !== false
                             && root._get("git", "promptOnBranchSwitch", true) !== false
                    onToggled: (checked) => {
                        const git = Object.assign({}, root.settings.git, { promptOnBranchSwitch: checked, autoMoveToInProgress: checked });
                        root.settings = Object.assign({}, root.settings, { git: git });
                        root._persistNow();
                    }
                }
                SwitchRow {
                    label: I18n.t("settings.git.autoFocus")
                    hint: I18n.t("settings.git.autoFocus.hint")
                    checked: root._get("git", "autoCreateFocusBlock", false) === true
                    onToggled: (checked) => root.set("git", "autoCreateFocusBlock", checked)
                }
                SwitchRow {
                    objectName: "settings-git-show-move"
                    label: I18n.t("settings.git.showMove")
                    hint: I18n.t("settings.git.showMove.hint")
                    checked: !(root.settings.git && root.settings.git.showWhoseMove === false)
                    onToggled: (checked) => root.set("git", "showWhoseMove", checked)
                }
                SwitchRow {
                    objectName: "settings-git-code-owners"
                    label: I18n.t("settings.git.codeOwners")
                    hint: I18n.t("settings.git.codeOwners.hint")
                    checked: !(root.settings.git && root.settings.git.codeOwners === false)
                    onToggled: (checked) => root.set("git", "codeOwners", checked)
                }
                SwitchRow {
                    objectName: "settings-git-mr-threads"
                    label: I18n.t("settings.git.mrThreads")
                    hint: I18n.t("settings.git.mrThreads.hint")
                    checked: !(root.settings.git && root.settings.git.mrThreads === false)
                    onToggled: (checked) => root.set("git", "mrThreads", checked)
                }
                SettingsTextRow {
                    objectName: "settings-git-branch-template"
                    label: I18n.t("settings.git.branchTemplate")
                    hint: I18n.t("settings.git.branchTemplate.hint")
                    mono: true
                    placeholder: "{type}/{id}-{slug}"
                    value: String((root.settings.git && root.settings.git.branchTemplate)
                                  || (root.settings.integrations && root.settings.integrations.github && root.settings.integrations.github.branchTemplate)
                                  || "{type}/{id}-{slug}")
                    onCommitted: (text) => root.set("git", "branchTemplate", text)
                }
            }
        }
    }

    // Данные (sheet H2-Settings): backups and export.
    Component {
        id: sectionData
        ColumnLayout {
            id: dataRoot
            objectName: "settings-data-root"
            spacing: root.groupGap
            // Read on demand: listBackups() is a plain invokable.
            property var backups: []
            property bool backupsOpen: false
            // Same default as AppController::backupDueNow, also for older
            // profiles that predate the autoBackup field.
            readonly property bool automatic: (root.settings.data || {}).autoBackup !== false
            function refreshBackups() { dataRoot.backups = AppController.listBackups(); }
            // When a copy was taken, the way the rest of the app says a
            // time ("today 14:45", a day otherwise), never the raw ISO
            // stamp (A7-6).
            function whenTaken(mtime) {
                const at = new Date(mtime);
                if (isNaN(at.getTime())) return String(mtime);
                return at.toDateString() === AppController.today.toDateString()
                    ? I18n.t("settings.data.today").arg(I18n.fmtTime(at))
                    : I18n.fmtDateTime(at, "dayMonthYear");
            }
            Component.onCompleted: dataRoot.refreshBackups()
            Connections {
                target: root
                function onShownAgain() { dataRoot.refreshBackups(); }
            }
            SettingsGroup {
                objectName: "settings-data-backups-group"
                title: I18n.t("settings.data.group.backups")
                ActRow {
                    objectName: "settings-backups"
                    label: I18n.t("settings.data.backups")
                    status: dataRoot.backupsOpen && dataRoot.backups.length > 0 ? "" : dataRoot.backups.length > 0
                            ? I18n.t("settings.data.backups.last").arg(dataRoot.whenTaken(dataRoot.backups[0].mtime))
                            : I18n.t("settings.data.restore.empty")
                    actions: [ ({ value: "folder", label: I18n.t("settings.data.openFolder") }),
                               ({ value: "restore", label: I18n.t("settings.data.restoreDots") }) ]
                             .concat(dataRoot.backups.length ? [({ value: "list",
                                 label: dataRoot.backupsOpen ? I18n.t("settings.data.hideCopies")
                                    : I18n.t("settings.data.showCopies").arg(dataRoot.backups.length) })] : [])
                    onTriggered: (v) => {
                        if (v === "folder") AppController.openBackupFolder();
                        else if (v === "list") dataRoot.backupsOpen = !dataRoot.backupsOpen;
                        else settingsBridge.timeMachineRequested();
                    }
                }
                Repeater {
                    model: dataRoot.backupsOpen ? dataRoot.backups : []
                    delegate: SettingsDangerRow {
                        required property var modelData
                        objectName: "settings-backup-row"
                        countsAsSetting: false
                        label: dataRoot.whenTaken(modelData.mtime)
                        status: modelData.fileName + "  ·  " + I18n.t("common.kb").arg(modelData.sizeKb)
                        buttonName: "settings-restore-backup"
                        buttonKind: "secondary"
                        buttonText: I18n.t("settings.data.restore.button")
                        confirmText: I18n.t("settings.data.restore.confirm")
                        onTriggered: {
                            AppController.restoreFromBackup(modelData.fileName);
                            dataRoot.refreshBackups();
                        }
                    }
                }
                SwitchRow {
                    objectName: "settings-data-auto-backup"
                    label: I18n.t("settings.data.autoBackup")
                    hint: I18n.t("settings.data.autoBackup.hint").arg(AppController.backupRetention())
                    checked: dataRoot.automatic
                    onToggled: (checked) => root.set("data", "autoBackup", checked)
                }
                SegRow {
                    objectName: "settings-data-backup-interval"
                    visible: dataRoot.automatic
                    label: I18n.t("settings.data.interval")
                    value: (root.settings.data && root.settings.data.backupInterval) || "daily"
                    options: [
                        ({value: "hourly", label: I18n.t("settings.data.interval.hourly")}),
                        ({value: "daily", label: I18n.t("settings.data.interval.daily")}),
                        ({value: "weekly", label: I18n.t("settings.data.interval.weekly")})
                    ]
                    onSelected: (value) => root.set("data", "backupInterval", value)
                }
            }
            SettingsGroup {
                objectName: "settings-data-transfer-group"
                title: I18n.t("settings.data.group.transfer")
                ActRow {
                    id: exportRow
                    objectName: "settings-export"
                    label: I18n.t("settings.data.export")
                    actions: [ ({ value: "export", label: I18n.t("settings.data.exportDots") }) ]
                    onTriggered: exportMenu.popup()
                    AppMenu {
                        id: exportMenu
                        AppMenuItem { objectName: "settings-export-json"; text: I18n.t("settings.data.export.json"); onTriggered: settingsBridge.exportJsonRequested() }
                        AppMenuItem { objectName: "settings-export-md"; text: I18n.t("settings.data.export.md"); onTriggered: settingsBridge.exportMarkdownRequested() }
                    }
                }
                ActRow {
                    objectName: "settings-import-json"
                    label: I18n.t("settings.data.importJson")
                    hint: I18n.t("settings.data.importExport.hint")
                    actions: [ ({ value: "import", label: I18n.t("settings.data.importDots") }) ]
                    onTriggered: settingsBridge.importJsonRequested()
                }
            }
            SettingsGroup {
                id: gitSyncGroup
                objectName: "settings-data-sync-group"
                title: I18n.t("settings.sync.group")
                property int _syncRev: 0
                Connections {
                    target: AppController
                    function onGitSyncChanged() { gitSyncGroup._syncRev++; }
                }
                readonly property var syncState: gitSyncGroup._syncRev >= 0 ? AppController.gitSyncStatus() : ({})
                // Action buttons can keep the keyboard in the text field.
                // Never fall back to the last saved address after a bad paste.
                function prepareDestination(): bool {
                    const typed = gitSyncRemote.currentText().trim();
                    gitSyncRemote.commitPending();
                    return typed.length > 0 && AppController.gitSyncStatus().remote === typed;
                }
                SettingsTextRow {
                    id: gitSyncRemote
                    objectName: "settings-sync-remote"
                    enabled: !gitSyncGroup.syncState.syncing
                    label: I18n.t("settings.sync.remote")
                    hint: I18n.t("settings.sync.remote.hint")
                    mono: true
                    placeholder: I18n.t("settings.sync.remote.placeholder")
                    value: String(gitSyncGroup.syncState.remote || "")
                    onCommitted: (text) => {
                        AppController.setGitSyncRemote(String(text));
                        if (gitSyncRemote.currentText() !== AppController.gitSyncStatus().remote) {
                            const input = gitSyncRemote.control as TextInput;
                            if (input) input.text = Qt.binding(() => gitSyncRemote.value);
                        }
                    }
                }
                ActRow {
                    objectName: "settings-sync-now"
                    label: I18n.t("settings.sync.status")
                    status: I18n.gitSyncInfo(gitSyncGroup.syncState, false).text
                    enabled: gitSyncRemote.currentText().trim().length > 0 && (!gitSyncGroup.syncState.syncing || !!gitSyncGroup.syncState.canCancel)
                    actions: gitSyncGroup.syncState.syncing ? [
                        ({ value: "stop", label: I18n.t("settings.sync.cancel") })
                    ] : [
                        ({ value: "test", label: I18n.t("settings.sync.test") }),
                        ({ value: "sync", label: I18n.t("settings.sync.now") })
                    ]
                    onTriggered: (v) => {
                        if (v === "stop") { AppController.cancelPersonalGitSync(); return; }
                        if (!gitSyncGroup.prepareDestination()) return;
                        if (v === "test") AppController.testGitSyncRemote(String(gitSyncGroup.syncState.remote || ""));
                        else AppController.runPersonalGitSync();
                    }
                }
                SettingsRow {
                    id: collisionRow
                    objectName: "settings-sync-task-collision"
                    readonly property var proposal: gitSyncGroup.syncState.taskCollision || ({})
                    readonly property bool inProfile: AppController.activeProfileId === proposal.profileId
                    visible: !!proposal.key
                    enabled: !gitSyncGroup.syncState.syncing
                    fillControl: true
                    ColumnLayout {
                        Layout.fillWidth: true
                        Text {
                            Layout.fillWidth: true
                            color: Theme.text
                            font.pixelSize: Theme.fsSm
                            wrapMode: Text.Wrap
                            textFormat: Text.PlainText
                            text: {
                                const p = collisionRow.proposal;
                                if (!p.key) return "";
                                return I18n.t("settings.sync.local") + " · " + p.profileName + " (" + p.profileId + ") · " + p.localId + " · " + p.localTitle
                                     + "\n" + I18n.t("settings.sync.remoteVersion") + " · " + p.remoteProfileName + " (" + p.remoteProfileId + ") · "
                                     + p.remoteId + " · " + p.remoteTitle;
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            color: Theme.warning
                            font.pixelSize: Theme.fsSm
                            wrapMode: Text.Wrap
                            textFormat: Text.PlainText
                            text: !collisionRow.proposal.key ? ""
                                  : collisionRow.inProfile ? I18n.t("settings.sync.renamePlan").arg(collisionRow.proposal.localId).arg(collisionRow.proposal.proposedId)
                                  : I18n.t("settings.sync.renameProfile").arg(collisionRow.proposal.profileName).arg(collisionRow.proposal.profileId)
                        }
                        PillButton {
                            objectName: "settings-sync-rename-local"
                            visible: collisionRow.inProfile
                            text: I18n.t("settings.sync.renameLocal")
                            onClicked: {
                                const proposal = String(collisionRow.proposal.key || "");
                                if (gitSyncGroup.prepareDestination()) AppController.renameGitSyncTask(proposal);
                            }
                        }
                    }
                }
                Repeater {
                    model: gitSyncGroup.syncState.conflicts || []
                    delegate: SettingsRow {
                        id: conflictRow
                        required property int index
                        required property var modelData
                        objectName: "settings-sync-conflict-" + index
                        fillControl: true
                        enabled: !gitSyncGroup.syncState.syncing
                        ColumnLayout {
                            Layout.fillWidth: true
                            Text {
                                visible: !!conflictRow.modelData.caption
                                Layout.fillWidth: true
                                color: Theme.warning
                                font.pixelSize: Theme.fsMd
                                text: String(conflictRow.modelData.caption || "")
                                textFormat: Text.PlainText
                                wrapMode: Text.Wrap
                            }
                            Text {
                                Layout.fillWidth: true
                                color: Theme.text
                                font.pixelSize: Theme.fsSm
                                readonly property bool shortPath: !!conflictRow.modelData.caption && text.startsWith("/")
                                text: conflictRow.modelData.path
                                textFormat: Text.PlainText
                                wrapMode: shortPath ? Text.NoWrap : Text.WrapAnywhere
                                elide: shortPath ? Text.ElideMiddle : Text.ElideNone
                                ToolTip.visible: truncated && pathHover.hovered
                                ToolTip.delay: 450
                                ToolTip.text: text
                                HoverHandler { id: pathHover }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: conflictChoice.gap
                                Repeater {
                                    model: ["local", "remote"]
                                    delegate: ScrollView {
                                        id: side
                                        required property string modelData
                                        Layout.fillWidth: true
                                        Layout.preferredWidth: 1
                                        Layout.preferredHeight: Math.min(140, Math.max(50, body.implicitHeight))
                                        clip: true
                                        contentWidth: availableWidth
                                        TextArea {
                                            id: body
                                            readOnly: true
                                            selectByMouse: true
                                            color: Theme.text
                                            font.pixelSize: Theme.fsSm
                                            wrapMode: TextEdit.Wrap
                                            textFormat: TextEdit.PlainText
                                            text: String(conflictRow.modelData[side.modelData] || "")
                                            Accessible.name: I18n.t(side.modelData === "local" ? "settings.sync.local" : "settings.sync.remoteVersion")
                                            background: Rectangle {
                                                color: Theme.bg
                                                border.color: conflictRow.modelData.choice === side.modelData || body.activeFocus ? Theme.accent : Theme.border
                                                radius: 5
                                            }
                                        }
                                    }
                                }
                            }
                            SegControl {
                                id: conflictChoice
                                pills: true
                                equalWidth: true
                                Layout.fillWidth: true
                                name: conflictRow.objectName
                                accessibleName: conflictRow.modelData.path
                                options: [
                                    ({ value: "local", label: conflictRow.modelData.localLabel || I18n.t("settings.sync.local") }),
                                    ({ value: "remote", label: conflictRow.modelData.remoteLabel || I18n.t("settings.sync.remoteVersion") })
                                ]
                                value: conflictRow.modelData.choice || ""
                                onPicked: (value) => AppController.resolveGitSyncConflict(conflictRow.index, value === "remote")
                            }
                        }
                    }
                }
                SwitchRow {
                    objectName: "settings-sync-files"
                    enabled: !!gitSyncGroup.syncState.remote && !gitSyncGroup.syncState.syncing
                    label: I18n.t("settings.sync.files")
                    hint: I18n.t("settings.sync.files.hint")
                    checked: !!gitSyncGroup.syncState.files
                    onToggled: (checked) => { if (gitSyncGroup.prepareDestination()) AppController.setGitSyncFiles(checked); }
                }
                SwitchRow {
                    objectName: "settings-sync-auto"
                    enabled: !!gitSyncGroup.syncState.remote && !gitSyncGroup.syncState.syncing
                    label: I18n.t("settings.sync.auto")
                    status: gitSyncGroup.syncState.autoPaused ? I18n.t("settings.sync.autoPaused") : ""
                    hint: gitSyncGroup.syncState.autoPaused ? "" : I18n.t("settings.sync.auto.hint")
                    Accessible.description: status || hint
                    checked: !!gitSyncGroup.syncState.autoSync
                    onToggled: (checked) => { if (gitSyncGroup.prepareDestination()) AppController.setGitAutoSync(checked); }
                }
            }
            MoreBlock {
                // Attached files nothing links any more.
                SettingsRow {
                    id: attCleanup
                    objectName: "settings-attachments-cleanup"
                    label: I18n.t("att.cleanup.title")
                    readonly property var unused: AppController.attachmentCleanup
                    readonly property bool canClean: !!attCleanup.unused.review
                    property bool ready: false
                    property bool armed: false
                    property real armedAt: 0
                    function cancelSettingsEdit() {
                        if (!attCleanup.armed) return false;
                        attCleanup.disarm();
                        return true;
                    }
                    function disarm() {
                        attCleanupDisarm.stop();
                        attCleanup.armed = false;
                    }
                    function refresh() {
                        attCleanup.disarm();
                        if (attCleanup.ready && attCleanup.visible && !attCleanup.unused.busy)
                            AppController.scanUnusedAttachments();
                    }
                    Component.onCompleted: {
                        attCleanup.ready = true;
                        attCleanup.refresh();
                    }
                    onVisibleChanged: if (attCleanup.ready) attCleanup.refresh()
                    onUnusedChanged: if (attCleanup.armed) attCleanup.disarm()
                    Connections {
                        target: root
                        function onShownAgain() { attCleanup.refresh(); }
                    }
                    Connections {
                        target: AppController
                        function onActiveProfileChanged() { attCleanup.refresh(); }
                    }
                    status: {
                        const info = attCleanup.unused;
                        if (info.busy) return I18n.t(info.removing ? "att.cleanup.removing" : "att.cleanup.scanning");
                        if (info.error) return String(info.error);
                        if (info.removed !== undefined && info.removed > 0)
                            return I18n.t("att.cleanup.result").arg(info.removed).arg(info.sizeText);
                        if (attCleanup.canClean)
                            return I18n.t("att.cleanup.hint").arg(info.count).arg(info.sizeText);
                        return info.count === 0 ? I18n.t("att.cleanup.none") : "";
                    }
                    ActionButton {
                        objectName: "att-cleanup-button"
                        onActiveFocusChanged: if (!activeFocus) attCleanup.disarm()
                        visible: !attCleanup.unused.busy && (attCleanup.canClean || !!attCleanup.unused.error
                                 || attCleanup.unused.removed !== undefined)
                        kind: attCleanup.armed ? "danger" : "secondary"
                        text: !attCleanup.canClean ? I18n.t("att.cleanup.rescan")
                              : attCleanup.armed ? I18n.t("att.cleanup.confirm").arg(attCleanup.unused.sizeText)
                              : I18n.t("att.cleanup.button")
                        onActivated: {
                            if (!attCleanup.canClean) {
                                attCleanup.refresh();
                                return;
                            }
                            if (!attCleanup.armed) {
                                forceActiveFocus(Qt.OtherFocusReason);
                                attCleanup.armed = true;
                                attCleanup.armedAt = Date.now();
                                attCleanupDisarm.restart();
                                return;
                            }
                            if (ArmGuard.tooSoon(attCleanup.armedAt)) return;
                            attCleanup.disarm();
                            if (!AppController.cleanUpUnusedAttachments(String(attCleanup.unused.review)))
                                attCleanup.refresh();
                        }
                        Timer { id: attCleanupDisarm; interval: 3500; onTriggered: attCleanup.armed = false }
                    }
                }
                SettingsDangerRow {
                    objectName: "settings-reset"
                    label: I18n.t("settings.data.reset")
                    hint: I18n.t("settings.data.reset.hint")
                    buttonText: I18n.t("settings.data.resetButton")
                    onTriggered: root.resetAll()
                }
                // Full wipe → first run, confirmed in a dialog that says what
                // goes (DES-16).
                SettingsRow {
                    id: wipeRow
                    label: I18n.t("settings.data.wipe")
                    hint: I18n.t("settings.data.wipe.hint")
                    ActionButton {
                        objectName: "settings-wipe"
                        kind: "danger"
                        text: I18n.t("settings.data.wipeButton")
                        onActivated: wipeDialog.open()
                        SmallDialog {
                            id: wipeDialog
                            objectName: "settings-wipe-dialog"
                            width: Theme.popupWidth(Theme.px(540), Overlay.overlay)
                            eyebrow: problem || (ready || !ticket ? "" : I18n.t("settings.data.wipe.checking"))
                            title: I18n.t("settings.data.wipe.dialogTitle")
                            fact: I18n.t("settings.data.wipe.dialogBody").arg(wipeDialog.confirmed.map(p => p[1]).join(", "))
                            factColor: Theme.textMuted
                            property var confirmed: []
                            property string ticket: ""
                            property string problem: ""
                            property bool ready: false
                            function profiles() {
                                return (AppController.profiles || []).map(p => [p.id, p.name || p.id,
                                    p.createdAt, p.tasks, p.notes, p.people, p.docs]);
                            }
                            onAboutToShow: {
                                confirmed = profiles();
                                ready = false;
                                problem = "";
                                ticket = AppController.reviewLocalReset();
                            }
                            onAboutToHide: {
                                AppController.cancelLocalReset(ticket);
                                ticket = "";
                                ready = false;
                            }
                            onOpened: wipeCancel.forceActiveFocus(Qt.TabFocusReason)
                            Connections {
                                target: AppController
                                function onLocalResetReviewed(ticket, error) {
                                    if (ticket !== wipeDialog.ticket) return;
                                    wipeDialog.problem = error;
                                    wipeDialog.ready = !error;
                                }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: AppController.dataDir
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                textFormat: Text.PlainText
                                wrapMode: Text.WrapAnywhere
                            }
                            buttons: [
                                PillButton {
                                    id: wipeCancel
                                    objectName: "settings-wipe-cancel"
                                    text: I18n.t("common.cancel")
                                    onClicked: wipeDialog.close()
                                },
                                PillButton {
                                    objectName: "settings-wipe-commit"
                                    text: I18n.t("settings.data.wipe.commit")
                                    enabled: wipeDialog.ready
                                    danger: true
                                    onClicked: {
                                        if (!wipeDialog.opened || !wipeDialog.ready) return;
                                        wipeDialog.ready = false;
                                        if (JSON.stringify(wipeDialog.confirmed) !== JSON.stringify(wipeDialog.profiles())) {
                                            wipeDialog.problem = I18n.t("profile.err.changed");
                                            return;
                                        }
                                        if (AppController.resetToFirstRun(wipeDialog.ticket)) wipeDialog.close();
                                        else if (!wipeDialog.problem) wipeDialog.problem = I18n.t("settings.data.wipe.blocked");
                                    }
                                }
                            ]
                        }
                    }
                }
            }
        }
    }

    // Язык (sheet X·N-Set-GitLangAbout).
    Component {
        id: sectionLanguage
        ColumnLayout {
            spacing: root.groupGap
            SettingsGroup {
                title: I18n.t("settings.language.group")
                SegRow {
                    objectName: "settings-language"
                    label: I18n.t("settings.language.label")
                    value: AppController.language
                    options: [
                        ({value: "ru", label: "Русский", keepCase: true}),
                        ({value: "en", label: "English", keepCase: true})
                    ]
                    onSelected: (value) => AppController.language = value
                }
                // 24 h, 12 h or the system's clock; the hint is a date in it.
                SegRow {
                    objectName: "settings-time-format"
                    label: I18n.t("settings.language.dateFormat")
                    // In the app's own date format: "ddd, d MMM" made English
                    // read "Tue, 13 Oct", an order it shows nowhere (F3-EYES-12).
                    status: {
                        const d = new Date();
                        return I18n.fmtDate(d, "weekdayDay") + " · " + I18n.fmtTime(d);
                    }
                    value: (root.settings.calendar && root.settings.calendar.timeFormat) || "24h"
                    options: [ ({ value: "system", label: I18n.t("settings.language.system") }),
                               ({ value: "24h", label: I18n.t("settings.language.h24"), keepCase: true }),
                               ({ value: "12h", label: I18n.t("settings.language.h12"), keepCase: true }) ]
                    onSelected: (value) => root.set("calendar", "timeFormat", value)
                }
                // The capture box reads dates in both languages whatever the
                // interface speaks. A static value has no menu or Tab stop.
                SettingsRow {
                    objectName: "settings-date-parsing"
                    label: I18n.t("settings.language.parsing")
                    hint: I18n.t("settings.language.parsing.hint")
                    Text {
                        objectName: "settings-date-parsing-text"
                        text: I18n.t("settings.language.parsing.both")
                        textFormat: Text.PlainText
                        color: Theme.textMuted
                        font.pixelSize: Theme.fsMd
                        wrapMode: Text.Wrap
                    }
                }
            }
        }
    }

    // Сеть: the proxy, the company's certificates and the servers
    // the user chose to trust. Every request the app makes goes through it.
    Component {
        id: sectionNetwork
        ColumnLayout {
            id: netPage
            objectName: "settings-network-root"
            spacing: root.groupGap
            readonly property var net: root.settings.network || ({})
            readonly property string mode: netPage.net.proxyMode || "system"
            property var status: AppController.networkStatus()
            property var untrusted: AppController.untrustedCertificates()
            Connections {
                target: AppController
                function onNetworkChanged() {
                    netPage.status = AppController.networkStatus();
                    netPage.untrusted = AppController.untrustedCertificates();
                }
            }
            function err(key) { return key && key.length > 0 ? I18n.t("net.error." + key) : ""; }
            function clientLine() {
                const st = netPage.status;
                if (st.clientError) return netPage.err(st.clientError);
                if (!st.clientSubject) return "";
                // The year matters for an expiry: the date as yyyy-MM-dd.
                const until = st.clientExpires ? String(st.clientExpires).slice(0, 10) : "";
                return I18n.t("settings.net.clientOk").arg(st.clientSubject).arg(until);
            }
            function certificateDetails(cert) {
                return [I18n.t("settings.net.trust.refused").arg((cert.errors || []).join(", ")),
                        I18n.t("settings.net.trust.issuer").arg(cert.issuer || cert.subject || "—"),
                        "SHA-256 " + cert.fingerprint].join("\n");
            }
            function localCertificatePath(url) {
                const file = String(url);
                if (!file.startsWith("file://")) return "";
                let path;
                try { path = decodeURIComponent(file.slice(7)); } catch (e) { return ""; }
                if (!path) return "";
                if (/^\/[A-Za-z]:\//.test(path)) return path.slice(1);
                return path[0] === "/" ? path : "//" + path;
            }
            Native.FileDialog {
                id: certificateFile
                property bool client: false
                title: I18n.t(client ? "settings.net.clientCert" : "settings.net.caFile")
                fileMode: Native.FileDialog.OpenFile
                nameFilters: [client ? "PKCS #12 (*.p12 *.pfx)" : "PEM (*.pem *.crt *.cer)", I18n.t("settings.net.allFiles")]
                onAccepted: {
                    const path = netPage.localCertificatePath(selectedFile);
                    if (path) root.set("network", client ? "clientCertFile" : "caFile", path);
                    else AppController.showToast(I18n.t("net.error.unreadable"));
                }
            }
            // Confirm the exact certificate seen, never just the host. A
            // certificate may rotate while this sheet is being read.
            SmallDialog {
                id: netDecision
                objectName: "settings-net-confirm"
                property var cert: null
                property string passwordKey: ""
                property string passwordLabel: ""
                // Keep the whole fingerprint on one line when it fits. The
                // selectable text stays byte-for-byte identical for copying.
                readonly property TextMetrics digestWidth: TextMetrics {
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    text: netDecision.cert ? "SHA-256 " + netDecision.cert.fingerprint : ""
                }
                preferredWidth: Math.max(Theme.px(428), Math.ceil(digestWidth.advanceWidth)
                    + 2 * Theme.inset + Theme.spSm)
                title: cert ? I18n.t("settings.net.trust.title").arg(cert.host) : I18n.t("settings.net.forgetTitle")
                fact: cert ? netPage.certificateDetails(cert) + "\n\n" + I18n.t("settings.net.trust.check") : passwordLabel
                factColor: Theme.textMuted
                function review(cert) {
                    netDecision.cert = Object.assign({}, cert);
                    netDecision.passwordKey = "";
                    open();
                }
                function forget(key, label) {
                    cert = null;
                    passwordKey = key;
                    passwordLabel = label;
                    open();
                }
                readonly property bool current: cert
                    ? !!cert.sha256 && netPage.untrusted.some(entry => entry.host === cert.host && entry.sha256 === cert.sha256)
                    : passwordKey === "proxyPassword" ? !!netPage.status.hasProxyPassword
                    : passwordKey === "clientCertPassword" && !!netPage.status.hasClientCertPassword
                onCurrentChanged: if (opened && !current) close()
                onOpened: netCancel.forceActiveFocus(Qt.TabFocusReason)
                buttons: [
                    PillButton {
                        id: netCancel
                        objectName: "settings-net-cancel"
                        text: I18n.t("common.cancel")
                        onClicked: netDecision.close()
                    },
                    PillButton {
                        objectName: "settings-net-confirm-button"
                        text: I18n.t(netDecision.cert ? "settings.net.trust.trust" : "settings.net.forget")
                        enabled: netDecision.current
                        danger: true
                        onClicked: {
                            if (!netDecision.opened || !netDecision.current) return;
                            netDecision.close();
                            const cert = netDecision.cert;
                            if (cert) AppController.trustCertificate(cert.host, cert.sha256);
                            else AppController.setNetworkPassword(netDecision.passwordKey, "");
                        }
                    }
                ]
            }
            SettingsGroup {
                objectName: "settings-net-proxy-group"
                title: I18n.t("settings.net.group.proxy")
                SegRow {
                    objectName: "settings-net-proxy-mode"
                    label: I18n.t("settings.net.proxyMode")
                    hint: I18n.t("settings.net.proxyMode.hint")
                    status: netPage.err(netPage.status.proxyProblem)
                    value: netPage.mode
                    options: [ ({ value: "system", label: I18n.t("settings.net.mode.system") }),
                               ({ value: "none", label: I18n.t("settings.net.mode.none") }),
                               ({ value: "manual", label: I18n.t("settings.net.mode.manual") }) ]
                    onSelected: (value) => root.set("network", "proxyMode", value)
                }
                SegRow {
                    objectName: "settings-net-proxy-type"
                    visible: netPage.mode === "manual"
                    label: I18n.t("settings.net.proxyType")
                    value: netPage.net.proxyType === "socks5" ? "socks5" : "http"
                    options: [ ({ value: "http", label: "HTTP", keepCase: true }),
                               ({ value: "socks5", label: "SOCKS5", keepCase: true }) ]
                    onSelected: (value) => root.set("network", "proxyType", value === "socks5" ? "socks5" : undefined)
                }
                SettingsTextRow {
                    objectName: "settings-net-proxy-host"
                    visible: netPage.mode === "manual"
                    label: I18n.t("settings.net.proxyHost")
                    mono: true
                    placeholder: "proxy.corp.local"
                    value: netPage.net.proxyHost || ""
                    onCommitted: (text) => root.set("network", "proxyHost", String(text).trim() || undefined)
                }
                SettingsTextRow {
                    objectName: "settings-net-proxy-port"
                    visible: netPage.mode === "manual"
                    label: I18n.t("settings.net.proxyPort")
                    status: invalid ? I18n.t("settings.net.portRange") : ""
                    mono: true
                    fieldWidth: Theme.px(90)
                    placeholder: "3128"
                    validator: IntValidator { bottom: 1; top: 65535; locale: "C" }
                    value: netPage.net.proxyPort ? String(netPage.net.proxyPort) : ""
                    onCommitted: (text) => root.set("network", "proxyPort", Number.fromLocaleString(Qt.locale("C"), text))
                }
                SettingsTextRow {
                    objectName: "settings-net-proxy-user"
                    visible: netPage.mode !== "none"
                    label: I18n.t("settings.net.proxyUser")
                    hint: I18n.t("settings.net.proxyUser.hint")
                    value: netPage.net.proxyUser || ""
                    onCommitted: (text) => root.set("network", "proxyUser", String(text).trim() || undefined)
                }
                SettingsTextRow {
                    id: proxyPasswordRow
                    objectName: "settings-net-proxy-password"
                    visible: netPage.mode !== "none"
                    label: I18n.t("settings.net.proxyPassword")
                    hint: I18n.t(AppController.secretsInKeychain() ? "settings.net.proxyPassword.hint" : "settings.integrations.sessionOnly")
                    alwaysMasked: true
                    fieldWidth: Math.max(Theme.px(128), Math.min(Theme.px(270), width - Theme.px(153)))
                    placeholder: netPage.status.hasProxyPassword
                        ? I18n.t(AppController.secretsInKeychain() ? "settings.net.saved" : "settings.net.sessionOnly") : ""
                    value: ""
                    onCommitted: text => {
                        AppController.setNetworkPassword("proxyPassword", text);
                        proxyPasswordRow.clear();
                    }
                    ActionButton {
                        objectName: "settings-net-forget-proxy"
                        visible: !!netPage.status.hasProxyPassword && !proxyPasswordRow.currentText().length
                        text: I18n.t("settings.net.forget")
                        onActivated: netDecision.forget("proxyPassword", I18n.t("settings.net.proxyPasswordName"))
                    }
                }
                SettingsTextRow {
                    objectName: "settings-net-no-proxy"
                    visible: netPage.mode === "manual"
                    label: I18n.t("settings.net.noProxy")
                    hint: I18n.t("settings.net.noProxy.hint")
                    mono: true
                    placeholder: "corp.local, 10.0.0.5"
                    value: Array.isArray(netPage.net.noProxy) ? netPage.net.noProxy.join(", ") : (netPage.net.noProxy || "")
                    onCommitted: (text) => root.set("network", "noProxy", String(text).trim() || undefined)
                }
            }
            SettingsGroup {
                objectName: "settings-net-tls-group"
                title: I18n.t("settings.net.group.tls")
                SettingsTextRow {
                    objectName: "settings-net-ca-file"
                    label: I18n.t("settings.net.caFile")
                    hint: I18n.t("settings.net.caFile.hint")
                    status: netPage.status.caError ? netPage.err(netPage.status.caError)
                          : netPage.status.caCount > 0 ? I18n.t("settings.net.caCount").arg(netPage.status.caCount) : ""
                    hintColor: netPage.status.caError ? Theme.danger : Theme.textDim
                    mono: true
                    fieldWidth: Math.max(Theme.px(136), Math.min(Theme.px(320), width - Theme.px(128)))
                    placeholder: "C:/certs/company-root.pem"
                    value: netPage.net.caFile || ""
                    onCommitted: (text) => root.set("network", "caFile", String(text).trim() || undefined)
                    ActionButton {
                        objectName: "settings-net-choose-ca"
                        text: I18n.t("settings.net.browse")
                        onActivated: { certificateFile.client = false; certificateFile.open(); }
                    }
                }
                SettingsTextRow {
                    objectName: "settings-net-client-cert"
                    label: I18n.t("settings.net.clientCert")
                    hint: I18n.t("settings.net.clientCert.hint")
                    status: netPage.clientLine()
                    hintColor: netPage.status.clientError ? Theme.danger : Theme.textDim
                    mono: true
                    fieldWidth: Math.max(Theme.px(136), Math.min(Theme.px(320), width - Theme.px(128)))
                    placeholder: "C:/certs/me.p12"
                    value: netPage.net.clientCertFile || ""
                    onCommitted: (text) => root.set("network", "clientCertFile", String(text).trim() || undefined)
                    ActionButton {
                        objectName: "settings-net-choose-client"
                        text: I18n.t("settings.net.browse")
                        onActivated: { certificateFile.client = true; certificateFile.open(); }
                    }
                }
                SettingsTextRow {
                    id: clientPasswordRow
                    objectName: "settings-net-client-cert-password"
                    visible: (netPage.net.clientCertFile || "").length > 0 || !!netPage.status.hasClientCertPassword
                    label: I18n.t("settings.net.clientCertPassword")
                    hint: I18n.t(AppController.secretsInKeychain() ? "settings.net.proxyPassword.hint" : "settings.integrations.sessionOnly")
                    alwaysMasked: true
                    fieldWidth: Math.max(Theme.px(128), Math.min(Theme.px(270), width - Theme.px(153)))
                    placeholder: netPage.status.hasClientCertPassword
                        ? I18n.t(AppController.secretsInKeychain() ? "settings.net.saved" : "settings.net.sessionOnly") : ""
                    value: ""
                    onCommitted: text => {
                        AppController.setNetworkPassword("clientCertPassword", text);
                        clientPasswordRow.clear();
                    }
                    ActionButton {
                        objectName: "settings-net-forget-client"
                        visible: !!netPage.status.hasClientCertPassword && !clientPasswordRow.currentText().length
                        text: I18n.t("settings.net.forget")
                        onActivated: netDecision.forget("clientCertPassword", I18n.t("settings.net.clientCertPassword"))
                    }
                }
            }
            SettingsGroup {
                objectName: "settings-net-trust-group"
                title: I18n.t("settings.net.group.trust")
                NoteRow {
                    objectName: "settings-net-trust-none"
                    visible: netPage.untrusted.length === 0 && (netPage.status.trusted || []).length === 0
                    text: I18n.t("settings.net.trust.none")
                }
                // Refused just now: what the server presented, and why.
                Repeater {
                    model: netPage.untrusted
                    delegate: ActRow {
                        required property var modelData
                        objectName: "settings-net-untrusted-" + modelData.host
                        label: modelData.host
                        stackBelow: Theme.px(560)
                        status: netPage.certificateDetails(modelData)
                        hintColor: Theme.danger
                        actions: [ ({ value: "trust", label: I18n.t("settings.net.trust.review") }),
                                   ({ value: "dismiss", label: I18n.t("settings.net.trust.dismiss") }) ]
                        onTriggered: (v) => v === "trust" ? netDecision.review(modelData)
                                                          : AppController.dismissCertificate(modelData.host, modelData.sha256)
                    }
                }
                Repeater {
                    model: netPage.status.trusted || []
                    delegate: ActRow {
                        required property var modelData
                        objectName: "settings-net-trusted-" + modelData.host
                        label: modelData.host
                        stackBelow: Theme.px(560)
                        status: "SHA-256 " + modelData.fingerprint
                        actions: [ ({ value: "forget", label: I18n.t("settings.net.trust.forget") }) ]
                        onTriggered: AppController.forgetTrustedCertificate(modelData.host, modelData.sha256)
                    }
                }
            }
        }
    }

    // Помощь: three rows (sheet X·N-Set-GitLangAbout).
    Component {
        id: sectionHelp
        ColumnLayout {
            spacing: root.groupGap
            HintsListPopup {
                id: hintsList
                onActionRequested: (id) => {
                    if (id !== "settings:safety") {
                        root.actionRequested(id);
                        return;
                    }
                    const row = { yearRetro: "settings-dev-retro", devUtils: "settings-dev-utils",
                                  errorMemory: "settings-dev-errorMemory", debugLog: "settings-dev-debugLog",
                                  standupDraft: "settings-safety-standupDraft" }[hintsList.openId];
                    root.revealItem({ section: "safety", objectName: row || "settings-devtools-group" });
                }
            }
            SettingsGroup {
                ActRow {
                    objectName: "settings-help-keys"
                    label: I18n.t("settings.help.keys")
                    actions: [ ({ value: "open", label: I18n.shortcut("hotkeys.open")
                                 ? I18n.t("settings.help.openKey").arg(I18n.shortcut("hotkeys.open")) : I18n.t("settings.help.open") }) ]
                    onTriggered: settingsBridge.cheatSheetRequested()
                }
                ActRow {
                    objectName: "settings-help-start"
                    label: I18n.t("settings.help.start")
                    actions: [ ({ value: "open", label: I18n.t("settings.help.open") }) ]
                    onTriggered: root.openHelp("")
                }
                // How hints come (dogfood 2026-10-22, Hints.dc.html): in
                // portions (three a day, one per visit), all at once (one at
                // a time, no budget) or none.
                SettingsRow {
                    id: hintsModeRow
                    objectName: "settings-help-hints-mode"
                    label: I18n.t("settings.help.hintsMode")
                    status: I18n.t("settings.help.hintsMode." + AppController.hintsMode + "Hint")
                    SegControl {
                        Layout.maximumWidth: hintsModeRow.width
                        objectName: "settings-help-hints-mode-seg"
                        name: "settings-help-hints-mode"
                        accessibleName: hintsModeRow.label
                        value: AppController.hintsMode
                        options: [ ({ value: "batch", label: I18n.t("settings.help.hintsMode.batch") }),
                                   ({ value: "all", label: I18n.t("settings.help.hintsMode.all") }),
                                   ({ value: "off", label: I18n.t("settings.help.hintsMode.off") }) ]
                        onPicked: (v) => AppController.hintsMode = v
                    }
                }
                // Every one-time hint unread again ("Skip all" too), with how
                // many were read.
                ActRow {
                    objectName: "settings-help-hints"
                    label: I18n.t("settings.help.hints")
                    status: I18n.t("settings.help.hintsRead").arg(AppController.coachMarksRead).arg(AppController.coachMarkCount)
                    actions: [ ({ value: "show", label: I18n.t("settings.help.hints.action") }) ]
                    onTriggered: {
                        AppController.forgetCoachMarks("");
                        AppController.toast(I18n.t("settings.help.hints.done"), "info");
                    }
                }
                // Every hint as a list: read any, go to its place.
                ActRow {
                    objectName: "settings-help-hints-list"
                    label: I18n.t("settings.help.hintsList")
                    status: I18n.t("settings.help.hintsList.hint")
                    actions: [ ({ value: "open", label: I18n.t("settings.help.open") }) ]
                    onTriggered: hintsList.open()
                }
                ActRow {
                    objectName: "settings-report-issue"
                    label: I18n.t("settings.help.report")
                    actions: [ ({ value: "open", label: I18n.t("settings.help.open") }) ]
                    onTriggered: root.actionRequested("app.report")
                }
            }
        }
    }

    // О программе (sheet X·N-Set-GitLangAbout).
    Component {
        id: sectionAbout
        ColumnLayout {
            id: aboutRoot
            spacing: root.groupGap
            readonly property bool canCheck: AppController.updatePhase === "" || AppController.updatePhase === "error"
            readonly property string licensesUrl: "https://github.com/sectapunterx/tabless/blob/master/THIRD_PARTY_NOTICES.md"
            SmallDialog {
                id: previewAction
                objectName: "settings-preview-confirm"
                property string operation: ""
                property string version: ""
                function request(kind) {
                    if (visible || featureRow.busy) return;
                    operation = kind;
                    version = kind === "remove" ? featureRow.fb.installedVersion : featureRow.fb.remoteVersion;
                    if (version && current) open();
                }
                readonly property bool removing: operation === "remove"
                readonly property bool replacing: operation === "update"
                readonly property bool current: !featureRow.busy && (removing
                        ? featureRow.fb.installed && featureRow.fb.installedVersion === version
                        : featureRow.mayInstall && featureRow.fb.remoteVersion === version
                          && featureRow.fb.installed === replacing)
                title: I18n.t(removing ? "settings.about.feature.confirmRemove"
                              : replacing ? "settings.about.feature.confirmReplace" : "settings.about.feature.confirm")
                eyebrow: version
                fact: I18n.t(removing ? "settings.about.feature.removeBody"
                             : replacing ? "settings.about.feature.replaceBody" : "settings.about.feature.confirmBody")
                factColor: Theme.textMuted
                onOpened: cancelPreview.forceActiveFocus(Qt.TabFocusReason)
                onAccepted: previewAction.close()
                buttons: [
                    PillButton {
                        id: cancelPreview
                        objectName: "settings-preview-cancel"
                        text: I18n.t("common.cancel")
                        onClicked: previewAction.close()
                    },
                    PillButton {
                        objectName: "settings-preview-commit"
                        enabled: previewAction.opened && previewAction.current
                        text: I18n.t(previewAction.removing ? "settings.about.feature.removeAction"
                                     : previewAction.replacing ? "settings.about.feature.updateAction" : "settings.about.feature.installAction")
                        danger: previewAction.removing
                        onClicked: {
                            if (!enabled) return;
                            previewAction.close();
                            if (previewAction.removing) featureRow.fb.remove();
                            else featureRow.fb.install();
                        }
                    }
                ]
            }
            // Who made this and where it lives (copy deck §7): the wordmark,
            // the tagline (English in every language), one paragraph of
            // facts, and the four places to go from here.
            ColumnLayout {
                objectName: "settings-about-header"
                Layout.fillWidth: true
                spacing: 0
                BrandLogo {
                    objectName: "settings-about-logo"
                    variant: "wordmark"
                    theme: Theme.dark ? "dark" : "light"
                    Layout.preferredHeight: Theme.fsXl
                    Accessible.role: Accessible.Heading
                    Accessible.name: "Tabless"
                }
                Text {
                    objectName: "settings-about-tagline"
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spMd
                    textFormat: Text.PlainText
                    text: I18n.t("settings.about.tagline")
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    wrapMode: Text.WordWrap
                }
                Text {
                    objectName: "settings-about-body"
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spXs
                    textFormat: Text.PlainText
                    text: I18n.t("settings.about.body")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    lineHeight: 1.15
                    wrapMode: Text.WordWrap
                }
                Flow {
                    objectName: "settings-about-links"
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spMd
                    spacing: Theme.spSm
                    LinkText {
                        objectName: "settings-about-website"
                        text: I18n.t("settings.about.website")
                        onActivated: AppController.openExternalLink("https://tabless.dev/")
                    }
                    AboutDot {}
                    LinkText {
                        objectName: "settings-about-source"
                        text: I18n.t("settings.about.source")
                        onActivated: AppController.openExternalLink("https://github.com/sectapunterx/tabless")
                    }
                    AboutDot {}
                    LinkText {
                        objectName: "settings-about-report"
                        text: I18n.t("settings.about.report")
                        onActivated: root.actionRequested("app.report")
                    }
                    AboutDot {}
                    LinkText {
                        objectName: "settings-about-licences"
                        text: I18n.t("settings.about.licences")
                        onActivated: AppController.openExternalLink(aboutRoot.licensesUrl)
                    }
                }
            }
            SettingsGroup {
                objectName: "settings-about-updates-group"
                title: I18n.t("settings.about.group.updates")
                // Check by itself or only by hand; check now, and what an
                // update in flight needs, on the same row.
                SettingsRow {
                    objectName: "settings-updates"
                    label: I18n.t("settings.about.updates")
                    // The hint follows the choice (A7-3): "only by hand" never checks
                    // on launch.
                    // A Flatpak is updated by its software centre (Flathub's rule):
                    // no check, no download, only where updates come from.
                    status: root.updatesHint(AppController.updateStatus, root._get("updates", "autoCheck", true) !== false,
                                             AppController.manualUpdatesOnly, AppController.updatesFromStore)
                    LinkText {
                        objectName: "settings-check-updates"
                        visible: !AppController.updatesFromStore && aboutRoot.canCheck
                        text: I18n.t("settings.about.checkUpdates")
                        onActivated: AppController.checkForUpdates()
                    }
                    ActionButton {
                        objectName: "settings-download-update"
                        visible: !AppController.updatesFromStore && aboutRoot.canCheck && AppController.availableUpdateVersion.length > 0
                        text: AppController.updateCanInstall ? I18n.t("settings.about.install") : I18n.t("settings.about.download")
                        onActivated: AppController.updateCanInstall ? AppController.downloadUpdate() : AppController.openLatestRelease()
                    }
                    ActionButton {
                        objectName: "settings-cancel-update"
                        visible: AppController.updatePhase === "downloading"
                        text: I18n.t("settings.about.cancelUpdate")
                        onActivated: AppController.cancelUpdateDownload()
                    }
                    ActionButton {
                        objectName: "settings-restart-update"
                        visible: AppController.updatePhase === "ready"
                        text: I18n.t("settings.about.restartToUpdate")
                        onActivated: AppController.updateInstallRequested()
                    }
                    Rectangle {
                        objectName: "settings-update-progress"
                        visible: AppController.updatePhase === "downloading"
                        Layout.preferredWidth: Theme.px(160)
                        Layout.preferredHeight: Theme.spSm
                        radius: height / 2
                        color: Theme.panel3
                        Rectangle {
                            width: parent.width * Math.max(0, Math.min(1, AppController.updateProgress))
                            height: parent.height
                            radius: parent.radius
                            color: root.quiet ? Theme.textDim : Theme.accent
                        }
                    }
                    ValueMenu {
                        name: "settings-updates"
                        visible: !AppController.updatesFromStore && !AppController.manualUpdatesOnly
                        accessibleName: I18n.t("settings.about.updates")
                        value: root._get("updates", "autoCheck", true) === false ? "manual" : "auto"
                        options: [ ({ value: "auto", label: I18n.t("settings.about.updates.auto") }), ({ value: "manual", label: I18n.t("settings.about.updates.manual") }) ]
                        onPicked: (v) => root.set("updates", "autoCheck", v === "auto")
                    }
                }
                // The feature build beside this one (APP-309): downloaded,
                // opened, updated and removed from here, so trying what is
                // coming never means uninstalling stable.
                SettingsRow {
                    id: featureRow
                    objectName: "settings-feature-build"
                    readonly property var fb: AppController.featureBuild
                    readonly property bool busy: fb.phase === "downloading" || fb.phase === "installing" || fb.phase === "checking"
                    readonly property bool mayInstall: fb.supported && !busy && fb.phase !== "error" && !!fb.remoteVersion
                                                        && (!fb.installed || fb.updateAvailable)
                    visible: fb.supported
                    label: I18n.t("settings.about.feature")
                    status: fb.phase === "error" ? I18n.t("settings.about.feature.err." + fb.error)
                        : fb.phase === "checking" ? I18n.t("settings.about.feature.checking")
                        : fb.phase === "installing" ? I18n.t("settings.about.feature.installing")
                        : fb.installed && fb.updateAvailable ? I18n.t("settings.about.feature.newer").arg(fb.installedVersion).arg(fb.remoteVersion)
                        : fb.installed ? I18n.t("settings.about.feature.installed").arg(fb.installedVersion)
                        : fb.remoteVersion.length > 0 ? I18n.t("settings.about.feature.available").arg(fb.remoteVersion)
                        : ""
                    // What it is, behind the "?": the line under the row is
                    // for the state only (dogfood 2026-10-21).
                    hint: I18n.t("settings.about.feature.hint")
                    // Opening About is local. Check preview builds only on request.
                    GridLayout {
                        columns: featureRow.width < Theme.px(290) ? 1 : featureRow.width < Theme.px(480) ? 2 : 4
                        rowSpacing: Theme.spMd
                        columnSpacing: Theme.spMd
                        Layout.maximumWidth: featureRow.width
                        LinkText {
                            objectName: "settings-feature-check"
                            visible: !featureRow.busy
                            text: I18n.t("settings.about.feature.check")
                            onActivated: featureRow.fb.check()
                        }
                        ActionButton {
                            objectName: "settings-feature-get"
                            visible: featureRow.mayInstall
                            text: featureRow.fb.installed ? I18n.t("settings.about.feature.update") : I18n.t("settings.about.feature.get")
                            onActivated: previewAction.request(featureRow.fb.installed ? "update" : "install")
                        }
                        ActionButton {
                            objectName: "settings-feature-open"
                            visible: !featureRow.busy && featureRow.fb.installed
                            text: I18n.t("settings.about.feature.open")
                            onActivated: featureRow.fb.open()
                        }
                        ActionButton {
                            objectName: "settings-feature-remove"
                            visible: !featureRow.busy && featureRow.fb.installed
                            text: I18n.t("settings.about.feature.remove")
                            onActivated: previewAction.request("remove")
                        }
                        ActionButton {
                            objectName: "settings-feature-cancel"
                            visible: featureRow.fb.phase === "downloading"
                            text: I18n.t("settings.about.cancelUpdate")
                            onActivated: featureRow.fb.cancel()
                        }
                        Rectangle {
                            objectName: "settings-feature-progress"
                            visible: featureRow.fb.phase === "downloading"
                            Layout.preferredWidth: Theme.px(160)
                            Layout.preferredHeight: Theme.spSm
                            radius: height / 2
                            color: Theme.panel3
                            Rectangle {
                                width: parent.width * Math.max(0, Math.min(1, featureRow.fb.progress))
                                height: parent.height
                                radius: parent.radius
                                color: root.quiet ? Theme.textDim : Theme.accent
                            }
                        }
                    }
                }
                ActRow {
                    objectName: "settings-whats-new"
                    label: I18n.t("settings.about.whatsNew")
                    actions: [ ({ value: "open", label: I18n.t("settings.help.open") }) ]
                    // This release line's notes in the app (R2-054); the full
                    // history stays on GitHub.
                    onTriggered: {
                        if (root.settingsBus && root.settingsBus.openWhatsNew && root.settingsBus.openWhatsNew()) return;
                        AppController.openExternalLink("https://github.com/sectapunterx/tabless/releases");
                    }
                }
            }
            SettingsGroup {
                ActRow {
                    objectName: "settings-open-logs"
                    label: I18n.t("settings.about.logs")
                    hint: I18n.t("settings.about.logs.hint")
                    status: Diagnostics.recording ? I18n.t("diagnostics.recording")
                          : Diagnostics.hasData ? I18n.t("diagnostics.ready") : ""
                    actions: [ ({ value: "diagnostics", label: I18n.t("settings.about.diagnostics") }),
                               ({ value: "open", label: I18n.t("settings.about.openLogs") }) ]
                    onTriggered: value => {
                        if (value === "diagnostics") root.diagnosticsRequested();
                        else if (value === "open") AppController.openLogsFolder();
                    }
                }
            }
            MoreBlock {
                AboutRow {
                    objectName: "settings-about-version"
                    label: I18n.t("settings.about.version")
                    // "0.9.6 · 23 окт 2026, 14:20" (dogfood 2026-10-23 #13).
                    value: [AppController.appVersion, I18n.fmtDateTime(AppController.currentReleasedAt, "dayMonthYear")]
                           .filter((s) => s.length > 0).join(" · ")
                }
                // stable, or "feature · abc1234 · 2026-10-20": the commit is
                // what tells two feature builds apart.
                AboutRow {
                    objectName: "settings-about-channel"
                    label: I18n.t("settings.about.channel")
                    value: Brand.channelBuild
                        ? [Brand.channel, AppController.buildSha, AppController.buildDate].filter((s) => s.length > 0).join(" · ")
                        : I18n.t("settings.about.channel.stable")
                }
                AboutRow {
                    label: I18n.t("settings.about.storage"); value: AppController.dataDir
                }
                AboutRow {
                    label: I18n.t("settings.about.engine"); value: "Qt " + AppController.qtVersion + " · QML"
                }
                ActRow {
                    objectName: "settings-licenses"
                    label: I18n.t("settings.about.licenses")
                    actions: [ ({ value: "open", label: I18n.t("settings.help.open") }) ]
                    onTriggered: AppController.openExternalLink(aboutRoot.licensesUrl)
                }
            }
        }
    }

    // A section reached from under the list: its name, small, and the
    // search's count beside it.
    component NavLink: Row {
        id: navLink
        property string sectionId: ""
        readonly property var meta: root._sectionMeta(navLink.sectionId) || ({ title: "" })
        readonly property bool current: root.navSelection === navLink.sectionId
        visible: root._sectionMatches(navLink.meta)
        spacing: Theme.spXs
        Text {
            objectName: "settings-nav-" + navLink.sectionId
            visible: navLink.visible
            textFormat: Text.PlainText
            text: navLink.meta.title
            color: navLink.current || linkClick.hovered ? Theme.text : Theme.textDim
            font.pixelSize: Theme.fsSm
            ClickArea {
                id: linkClick
                objectName: "settings-nav-" + navLink.sectionId + "-click"
                label: navLink.meta.title
                showTip: false
                role: Accessible.PageTab
                checkable: true
                checked: navLink.current
                // Part of the list's one Tab stop: ↑/↓ walk on from its end.
                activeFocusOnTab: linkClick.activeFocus || (!allAction.checked && root._navTabIndex >= 0
                                  && root.sections[root._navTabIndex].id === navLink.sectionId)
                Keys.onUpPressed: root._focusNav(navLink.sectionId === "about" ? -2 : navRep.count - 1, -1)
                Keys.onLeftPressed: root._focusNav(navLink.sectionId === "about" ? -2 : navRep.count - 1, -1)
                Keys.onDownPressed: root._focusNav(navLink.sectionId === "help" ? navRep.count + 1 : navRep.count + 2, 1)
                Keys.onRightPressed: root._focusNav(navLink.sectionId === "help" ? navRep.count + 1 : navRep.count + 2, 1)
                // Enter opens the page and goes into it, as on the list.
                onActivated: root._selectSection(navLink.sectionId, linkClick.activeFocus || root.singlePane)
            }
        }
        Text {
            objectName: "settings-nav-count-" + navLink.sectionId
            visible: root.searching && (root.searchCounts[navLink.sectionId] || 0) > 0
            textFormat: Text.PlainText
            text: String(root.searchCounts[navLink.sectionId] || 0)
            color: Theme.textDim
            font.features: Theme.tabularNums
            font.pixelSize: Theme.fsXs
        }
    }

    component AboutDot: Text {
        text: "·"
        color: Theme.textDim
        font.pixelSize: Theme.fsSm
        Accessible.ignored: true
    }

    component AboutRow: SettingsRow {
        id: aboutRow
        property string value: ""
        labelWidth: 160
        fillControl: true
        Text {
            textFormat: Text.PlainText
            text: aboutRow.value
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.features: Theme.tabularNums
            font.pixelSize: Theme.fsSm
            Layout.fillWidth: true
            horizontalAlignment: aboutRow.stacked ? Text.AlignLeft : Text.AlignRight
            elide: Text.ElideMiddle
            HoverHandler { id: aboutHover }
            ToolTip.visible: aboutHover.hovered && truncated
            ToolTip.delay: 400
            ToolTip.text: aboutRow.value
        }
    }

    // The guide (HelpContent) in a reader over the page: "С чего начать" and
    // Ctrl K "welcome.replay" open it.
    Popup {
        PopupArrival { popup: helpReader }
        id: helpReader
        objectName: "settings-help-reader"
        readonly property bool roomy: !!parent && parent.width > Theme.px(1280) && parent.height > Theme.px(780)
        readonly property bool tight: !!parent && (parent.width < Theme.px(950) || parent.height < Theme.px(650))
        parent: Overlay.overlay
        modal: true
        focus: true
        anchors.centerIn: parent
        width: Theme.popupWidth(Theme.px(roomy ? 1000 : 860), parent)
        height: Theme.popupHeight(Theme.px(roomy ? 830 : 720), parent)
        // The surface's own margin around the guide.
        padding: tight ? Theme.spLg : Theme.sp3xl
        // Esc is the guide's own: it clears the search first, then closes.
        closePolicy: Popup.CloseOnPressOutside
        Overlay.modal: ModalScrim {}
        background: ModalSurface {}
        function openAt(anchor) {
            // The guide is built the first time it is read, not with the page.
            helpDoc.active = true;
            helpReader.open();
            const guide = helpDoc.item as HelpContent;
            if (guide) guide.reset(anchor || "");
        }
        function scrollToAnchor(name) {
            const guide = helpDoc.item as HelpContent;
            if (guide) guide.scrollToAnchor(name);
        }
        // A modal layer holds the keyboard (dogfood 2026-10-21): opened with
        // the mouse, focus stayed on the page behind, and a typed "t" went
        // on to the app ("t теперь — таймер"). The guide takes it on open.
        onOpened: helpDoc.forceActiveFocus()
        contentItem: Loader {
            id: helpDoc
            active: false
            focus: true
            // What the guide does not use stops here, short of the page and
            // the app behind; Tab still walks the guide.
            Keys.onPressed: (event) => {
                if (event.key !== Qt.Key_Tab && event.key !== Qt.Key_Backtab) event.accepted = true;
            }
            sourceComponent: HelpContent {
                id: guideContent
                onCloseRequested: helpReader.close()
                // A help link can navigate or open one of these dialogs, never dispatch
                // an arbitrary command. Respect features disabled while the guide is open.
                onShowRequested: (target) => {
                    if (!helpReader.visible || !target || !guideContent.sections.some((s) => s.show === target)) return;
                    if (target === "settings:safety") {
                        helpReader.close();
                        const name = guideContent.currentAnchor === "help-retro" ? "settings-dev-retro"
                            : guideContent.currentAnchor === "help-devtools" ? "settings-dev-utils" : "settings-devtools-group";
                        root.revealItem({section: "safety", objectName: name});
                        return;
                    }
                    if (["settings:integrations", "settings:git", "settings:notifications", "settings:shortcuts",
                         "settings:appearance", "settings:data"].indexOf(target) >= 0) {
                        if (root.openSection(target.slice(9))) helpReader.close();
                    } else if (["today", "board", "week", "notes", "docs"].indexOf(target) >= 0) {
                        helpReader.close();
                        AppController.currentView = target;
                    } else if (["palette.open", "profile.open", "quick-capture", "app.report",
                                "people.open", "retro.open", "devtools.open", "workspace.customize"].indexOf(target) >= 0) {
                        helpReader.close();
                        Qt.callLater(() => root.actionRequested(target));
                    }
                }
            }
        }
    }

    // ── Bridge to Main.qml for popups (cheat sheet, FileDialogs) ──────
    QtObject {
        id: settingsBridge
        signal cheatSheetRequested()
        signal exportJsonRequested()
        signal exportMarkdownRequested()
        signal importJsonRequested()
        signal timeMachineRequested()
    }
    Connections {
        target: settingsBridge
        function onCheatSheetRequested()     { if (root.settingsBus) root.settingsBus.openCheatSheet() }
        function onExportJsonRequested()     { if (root.settingsBus) root.settingsBus.exportJson() }
        function onExportMarkdownRequested() { if (root.settingsBus) root.settingsBus.exportMarkdown() }
        function onImportJsonRequested()     { if (root.settingsBus) root.settingsBus.importJson() }
        function onTimeMachineRequested()    { if (root.settingsBus) root.settingsBus.openTimeMachine() }
    }

    // Over the list, not in it: parented to the Flickable itself, so it
    // stays put while the rows scroll.
    ScrollFade {
        objectName: "settings-nav-fade"
        parent: navScroll
        anchors.fill: parent
        flick: navScroll
        color: Theme.bg
    }
}
