# Maintaining the Tabless Homebrew cask

The [cask in this repository](Casks/tabless.rb) still targets 0.10.0.
The release workflow publishes a DMG to GitHub. It does not update the
[separate tap](https://github.com/sectapunterx/homebrew-tabless).
For 0.14.1, follow the [stable package instructions](../../docs/DISTRIBUTION.md#stable-packages).

## Before updating the tap

1. Confirm the stable tag and the exact DMG filename in the published
   release. Compare `shasum -a 256 tabless-v0.14.1-macos.dmg` with the
   matching line in that release's `SHA256SUMS`.
2. Set `version` to the numeric version without the leading `v` and `sha256`
   to the verified digest. Check that the generated URL resolves to that
   DMG. The `livecheck` stanza only discovers a version.
3. Verify the app name, the `tabless` command pointing to
   `Tabless.app/Contents/MacOS/Tabless`, and the platform requirements.
   The 0.14.1 build targets Apple silicon and macOS 12 or later.
4. Review the caveats against the release notes. The 0.14.1 app is
   ad hoc signed and lacks Apple notarization. Replace any instructions
   for overriding macOS policy with guidance to request an approved build.
   Check the `zap` stanza as well. It targets the user's Tabless data
   folder, including profiles and attachments.
5. Apply the same reviewed cask to the tap and audit the updated copy
   before publishing it. Check the version and checksum in the tap after
   publication.

```sh
brew audit --cask --online sectapunterx/tabless/tabless
```
