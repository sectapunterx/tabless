# Verifying the public Tabless pages

Use this checklist for the [home and download copy](src/data/i18n.ts), the
[offline guides](src/data/topics.ts), [machine-readable summary](public/llms.txt),
[structured data](src/lib/seo.ts) and [repository overview](../README.md).
Check the current release separately from the version used for the site
tour. The README recording uses a 0.14.4 development build. The items below
describe checks for the build, account and device you are testing.

## From download to one task

| Public guidance | How to check it | Evidence in this repository |
| --- | --- | --- |
| Stable packages and file sizes | Compare all four exact file names, tag, repository and sizes with the published stable release. Check its SHA256SUMS asset. With incomplete metadata, direct users to GitHub Releases. | [Release workflow](../.github/workflows/release.yml), [selector](src/lib/releases.ts), [negative cases](tests/unit/releases.test.ts) |
| Platform and publisher | Verify the actual Windows publisher signature and macOS notarization for each release before changing the warnings. Check the Mac architecture, Linux AppImage architecture and approved installation path on a managed device. | [Packaging](../docs/PACKAGING.md), [Mac cask](../packaging/homebrew/Casks/tabless.rb), [download page](src/components/Download.astro) |
| Start with a personal task | On an empty profile without integrations, create a task in Today, inspect its plan, correct it, undo, restart and search by title. Check that the deadline stays separate. | [First task](../qml/FirstRunHero.qml), [Today](../qml/TodayView.qml), [search](../qml/CommandPalette.qml), [tutorial](../docs/TUTORIAL.md) |
| Board and calendar | Move a local task, undo it, drag a block to a different day and resize it. Compare the estimate before and after the edit. | [Board](../qml/KanbanBoard.qml), [calendar](../qml/CalendarView.qml), [data model](../docs/DATA.md) |
| Classic by default, Vim by choice | Check both presets, existing users’ overrides and shortcuts on a non-English keyboard. For global capture, test conflicts and system permission refusal. | [Keyboard guide](../docs/HOTKEYS.md), [keyboard cheat sheet](../qml/KeyCheatSheet.qml), [command definitions](../src/AppController.cpp) |
| First steps and release notes | Follow the local task example without a tracker. Check that the release link matches the download page and that the dependency example only appears for stable releases with the map. Compare screenshots with the app using synthetic data. | [Local planning](../docs/TUTORIAL.md#plan-work-that-depends-on-another-task), [release tests](tests/unit/releases.test.ts), [asset tests](tests/unit/screens.test.ts) |
| Website examples | The browser task list and Git scene are simulations. Verify that branch matching alone leaves status unchanged. Verify Classic, Vim, undo, invalid input and reset on reload. Check the seven board palettes against the running app and verify both languages. | [Preview script](src/scripts/landing.ts), [browser tests](tests/e2e/site.spec.ts) |

## Files, permissions and network

| Public guidance | How to check it | Evidence in this repository |
| --- | --- | --- |
| Local work and update checks | Use a clean data directory with and without `--no-update-check`. Test the manual check independently. Keep local work usable when offline. An existing data directory can still have other connections. | [Startup](../src/main.cpp), [verification procedure](../docs/DATA.md#check-network-access) |
| Desktop stack and startup | Check the packaged C++20 and Qt 6 desktop runtime separately from the Astro site. Report measurements with dataset, build and environment. | [Build](../CMakeLists.txt), [Windows startup script](../tools/measure-startup.ps1) |
| Saved tracker tokens | Verify the keychain requirement for release builds. Distinguish temporary sign-ins and credentials awaiting migration. | [Credential storage](../docs/INTEGRATIONS.md#where-secrets-live), [release build](../.github/workflows/release.yml) |
| Files and moving a profile | Export, import into an isolated location, open attachments and compare bytes. Also test missing files. State alone has references to separate attachment files. Protect exports and Git repository access. | [Storage](../docs/DATA.md), [attachment handling](../src/storage/Attachments.h), [desktop checks](../docs/DESKTOP_QOL.md) |
| Trackers and Git | Check the host before authenticating. Verify sign-in cancellation, read-only access, permission for the specific operation, account scope, approval, failure and the resulting server state. Check branch suggestions against a known repository. | [Integrations](../docs/INTEGRATIONS.md), [provider list](../src/integrations/ProviderRegistry.cpp), [account setup](../docs/OAUTH-SETUP.md) |
| Calendar and Mattermost | Check read-only ICS, opt-in write access, refusal and delivery state on supported CalDAV and classic Outlook invitations. Verify a Mattermost destination and draft before sending in an authorized test environment. | [Integration limits](../docs/INTEGRATIONS.md), [calendar checks](../docs/INTEGRATIONS.md#calendars) |
| Markdown imports | Preview notes and attachments, repeat the import after edits on both sides and inspect conflicts. Avoid promising compatibility with third-party plugins. | [Import preview](../qml/VaultImportDialog.qml) |

## Website verification

Run the [site checks](README.md#develop) for both languages. Test the download page
with and without build-time metadata. Check all internal destinations, keyboard navigation,
mobile search, reduced motion and third-party requests. The browser does not need a GitHub
token to view the generated site. Never put a personal token into public assets.

The [guide checks](tests/e2e/guides.spec.ts) compare the sitemap with the English
and Russian pages, verify canonical links, breadcrumbs and FAQ answers, and exercise
the example board with touch, drag and keyboard input. Read the guide with scripts
off as well. The example uses its own in-memory cards and cannot save desktop tasks.
Check terminal examples with an isolated data folder before publishing.
