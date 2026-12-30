# Getting Tabless 0.14.3

Use the [latest stable release](https://github.com/sectapunterx/tabless/releases/latest).
Check that GitHub marks `v0.14.3` as **Latest** before looking for the filenames
below. A tag can be visible as a pre-release while the full checks are running.
If the latest tag is different, use the files and checksums for that tag.

## Stable packages

| System | Release file | Installation |
| --- | --- | --- |
| Windows x64 | `tabless-v0.14.3-windows-setup.exe` | Choose the current user for a personal install. The default all-users install needs administrator rights. |
| Windows x64, portable | `tabless-v0.14.3-windows-portable.zip` | Extract the entire ZIP into its own writable folder and start `tabless.exe`. Use `tabless-cli.exe` in a terminal. |
| macOS 12+ on Apple silicon | `tabless-v0.14.3-macos.dmg` | Drag `Tabless.app` to Applications and eject the disk image. The build targets arm64. |
| Linux x86_64 | `tabless-v0.14.3-linux-x86_64.AppImage` | Allow execution in the file properties and run the AppImage. It includes Qt. |

Check the signing notices on the release you download. The default Windows
builds are unsigned. The default macOS app uses ad hoc signing without Apple
notarization. On a managed computer, use an approved package. If installation
is blocked, ask IT for an approved build.

Download `SHA256SUMS` from the same release. Compare the hash of the file
you downloaded with the line matching its **exact filename**. Discard a
mismatched download.

| System | Example for one download |
| --- | --- |
| Windows PowerShell | `Get-FileHash -Algorithm SHA256 .\tabless-v0.14.3-windows-setup.exe` |
| macOS | `shasum -a 256 tabless-v0.14.3-macos.dmg` |
| Linux | `sha256sum tabless-v0.14.3-linux-x86_64.AppImage` |

The release also includes a software bill of materials,
`tabless-v0.14.3-sbom.spdx.json`. See [release verification](PACKAGING.md#release-verification)
for build provenance and [in-app updates](PACKAGING.md#in-app-updates) for
upgrading a copy you already use. The portable ZIP keeps program files together.
[Your data](DATA.md#where-your-data-lives) lives in the same per-user location
as an installed copy by default.

## Package-manager recipes

The release workflow publishes the four desktop packages above. Updating a
recipe here and publishing it to a package manager are separate steps.
**The Scoop bucket in this repository still points to 0.10.0.** Use the
Windows setup or portable ZIP for 0.14.3.

| Recipe in this repository | Checked-in version | Maintenance before distribution |
| --- | --- | --- |
| [Scoop](../bucket/tabless.json) | 0.10.0 | Update the ZIP URL and hash in the Tabless manifest. Test the desktop app, the CLI and removal of the portable marker. |
| [WinGet](../packaging/winget/) | 0.10.0 | Set `PackageVersion` in all three manifests. Update the setup URL and SHA-256 for both user and machine scope. |
| [Homebrew cask](../packaging/homebrew/README.md) | 0.10.0 | Verify the DMG and update the cask in the separate tap. |
| [Flatpak](../packaging/flatpak/) | Source tag `v0.14.3` | Update the metainfo and pin the release tag and commit in the downstream submission. Flathub publication is separate. |

Scoop's `checkver` and `autoupdate` fields help maintainers prepare a new
manifest. They do not publish one. For WinGet, run
`winget validate --manifest packaging\winget` and submit the versioned
manifests to [winget-pkgs](https://github.com/microsoft/winget-pkgs).

The [Flatpak workflow](../.github/workflows/flatpak.yml) tests the local
checkout in place of the tagged source on packaging changes or manual runs.
It builds against KDE 6.11 with QtKeychain, tests startup offscreen, on X11
and on Wayland, and lints the manifest and repository. It does not publish
a Flatpak to the stable release. A Flatpak installation gets updates through
its package manager.

For a local build, see [Building Tabless](BUILDING.md).
