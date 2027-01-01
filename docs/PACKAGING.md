# Packaging and releasing Tabless

For downloads, see the [0.14.3 package list](DISTRIBUTION.md#stable-packages).
For a local development build, see [Building Tabless](BUILDING.md).

## Triggering a release

The [Release workflow](../.github/workflows/release.yml) reads the project
version from [CMakeLists.txt](../CMakeLists.txt). For a stable release, land
the version change and any highlights in `docs/releases/vX.Y.Z.md` on
`master`. Tag the reviewed commit with the matching `vX.Y.Z`. For 0.14.3
the tag is `v0.14.3` and the [notes](releases/v0.14.3.md) come from that
revision. The `meta` job rejects a tag whose numeric core differs from CMake.

| Trigger | Result |
| --- | --- |
| Push a stable tag | Build all three platforms. Publish a pre-release first, then promote it after the checks below. |
| Push a hyphenated tag such as `v0.14.3-rc.1` | Publish as a pre-release. Windows and Linux packaging must pass. The macOS package can be absent. The stable updater skips it. |
| Run **Release** on a branch with `channel=none` | Build `vX.Y.Z-dev.<short-sha>` artifacts for that workflow run. This creates no tag or release. |

A channel selection can publish files. For a packaging dry run, keep
`channel=none` and select a **branch**. The workflow treats a tag ref as a
release even on a manual run.

## Package jobs

All release packages require QtKeychain. Linux and macOS build it against the
same Qt 6.9.3 SDK as the app. Windows uses the current MSYS2 UCRT64 packages.
Each job starts the packaged UI with `--smoke` and a temporary data directory.

- **Windows x64.** The `portable` target runs `windeployqt`, keeps the Basic
  Controls style and [prunes unused QML modules](../packaging/windows/prune-bundle.sh).
  [Dependency checks](../packaging/windows/copy-deps.sh) copy missing runtime
  DLLs and fail the build on unresolved imports. The smoke test removes
  MSYS2 from `PATH`. The ZIP and [Inno Setup installer](../installer/tabless.iss)
  use the same `build/tabless-portable` contents. The only executables in
  the root are `tabless.exe`, `tabless-cli.exe` and `tabless-updater.exe`.
  The build checks that all three are present and rejects extra launchers.
- **Linux x86_64.** The Ubuntu 24.04 job verifies the hashes of `linuxdeploy`
  and its Qt plugin before building the AppImage. A [clean container](../packaging/linux/smoke-appimage.sh)
  extracts it and runs `AppRun` under Xvfb with a D-Bus session.
- **macOS arm64.** On `macos-26` the build sets the deployment target to
  12.0. After `macdeployqt`, the job checks for bundled QtCore and leftover
  SDK paths, signs and verifies the app, then
  [builds a drag-to-Applications DMG](../packaging/macos/make-dmg.sh).
  The release smoke test runs the app from the mounted image.

These checks exercise startup. They do not simulate a Windows setup upgrade,
an OS policy decision on another computer or a full update from an older app.

## Release verification

1. The `publish` job collects the platform artifacts. For a stable tag it
   requires successful Windows, Linux **and** macOS jobs. It creates an SPDX
   software bill of materials, writes hashes of the packages and SBOM into
   `SHA256SUMS` and attests the files in the release directory. The notes
   include the same checksums and any applicable signing warnings.
2. In parallel, `full-ci` calls [CI](../.github/workflows/ci.yml) with
   `full: true` for the tagged revision. This includes the C++ and QML suites
   on all three platforms, platform smoke tests and a Linux ASan/UBSan job.
   A green pull-request build alone does not promote a release.
3. For a stable tag, `promote` waits for publication and full CI. It checks
   that the published release matches the tag and is out of draft, then
   requires exactly one uploaded, nonempty copy of each desktop package
   and `SHA256SUMS`. Only then does it mark the release **Latest**.
   A failed full CI leaves the build as a pre-release. Check the failed
   **Report a held release** job and the run summary in Actions. The updater
   skips that build. Re-run the failed jobs or prepare a correction.

The upload check verifies names, states and sizes. To verify downloaded
bytes, [compare SHA-256](DISTRIBUTION.md#stable-packages). This example
uses GitHub CLI to check the downloaded DMG's build provenance.

```sh
gh attestation verify tabless-v0.14.3-macos.dmg --repo sectapunterx/tabless
```

An attestation ties the file to its build. OS publisher requirements still apply.

## In-app updates

Open **Settings → About → Updates**. By default the desktop app checks GitHub
shortly after launch. While open, it checks hourly whether another request
is due, normally 24 hours after a successful check. Failed requests use a
retry delay. **Check now** allows a manual check at least 30 seconds after
the previous attempt. Choose **Only by hand** to disable automatic checks,
or [disable them for one session](DATA.md#disable-background-update-checks).

1. The stable updater compares versions against GitHub's latest release
   and looks for the exact package name for this installation. A check
   alone never downloads a package.
2. **Download and install** starts the download. You can cancel while it
   is in progress. Tabless checks the package against the matching entry
   in `SHA256SUMS`. A missing entry or mismatched digest stops the update.
3. Choose **Restart and update** when ready. Tabless verifies the download
   again, saves the current edits and writes a Time Machine snapshot.
   A failed save or snapshot stops installation. This snapshot covers
   workspace state. [Back up attachments separately](DATA.md#attachments).
4. After the restart, check the version in **About**. If the app failed to
   start, keep any reported recovery copies until you have a working version.

### Replacement and recovery

- **Windows setup.** `unins000.exe` identifies an installed copy.
  [The helper](../src/updater/main_win.cpp) locks and rechecks the download,
  waits for exit and runs setup in the detected user or machine scope.
  Machine-wide setup can request elevation.
- **Windows portable.** A writable folder with the
  [portable marker](../packaging/windows/tabless-portable.txt) uses the ZIP.
  The helper extracts it with `tar.exe` and
  [replaces matching top-level entries](../src/updater/BundleSwap.cpp),
  including whole directories. It attempts to restore replaced entries
  if copying fails.
- **macOS app.** In a writable parent folder, a detached installer verifies
  the DMG, copies `Tabless.app` to the same volume and atomically exchanges
  bundles after exit. The new GUI confirms its launch before the old copy
  is removed. Cancellation or an early exit triggers a rollback. If startup
  is still pending after 90 seconds, a bundle changed or rollback failed,
  the installer reports both paths for recovery on the next launch.
- **Linux AppImage.** With `APPIMAGE` set and the parent folder writable,
  Tabless stages and verifies the image on the same volume. It checks both
  files again before renaming the new image over the old one. If it cannot
  schedule the restart, reopen the installed AppImage manually.

The installer comes from **the version you are leaving**. In particular,
a Mac running 0.13.10 uses that version's installer to reach 0.14.3.
[Launch confirmation and rollback](../src/update/UpdateInstall.cpp) apply
to upgrades started from 0.14.1 and later.

When the running copy cannot install a matching package, **Download** opens
the release page. This includes Windows copies under the usual Scoop path.
Flatpak skips in-app checks and downloads entirely. Use the store or
package manager for managed copies.

## Windows signing

Without signing credentials the Windows packages are unsigned. The workflow can use SignPath
for approved builds. It requires the `SIGNPATH_API_TOKEN`
secret, the `SIGNPATH_ORG_ID`, `SIGNPATH_PROJECT_SLUG` and
`SIGNPATH_POLICY_SLUG` variables, and the [portable and installer artifact
configurations](../packaging/windows/signpath/).

When enabled, the job checks Authenticode signatures on every bundled
`.exe` and `.dll` before packaging, then checks the setup executable
separately. Missing variables with a configured token or invalid signatures
fail the job. Without the token, a stable build carries an unsigned warning.

## macOS signing and notarization

Without signing credentials the app uses an ad hoc signature and lacks Apple
notarization. The workflow always checks bundle integrity with `codesign`.

For an approved Developer ID build, `MACOS_CERT_P12` enables signing with
the certificate and `MACOS_CERT_PASSWORD`. The workflow signs nested code
before the app, uses the [hardened runtime entitlements](../packaging/macos/tabless.entitlements)
and signs the DMG. Notarization uses `MACOS_NOTARY_APPLE_ID`,
`MACOS_NOTARY_PASSWORD` and `MACOS_NOTARY_TEAM_ID`. The workflow then staples
the ticket and checks the DMG with `spctl`.

If the OS or your organization blocks a package, request an approved build.

## Separate development builds

The [channel workflow](../.github/workflows/channels.yml) reuses the package
jobs. The `unstable` channel replaces the rolling `channel-unstable`
pre-release. The `feature` publishing job can attach separately named preview
files and `SHA256SUMS-feature` to an existing latest release. It omits the
Windows setup executable. Stable updates use the exact stable filenames and
`SHA256SUMS`. Preview files are outside the stable package set.
