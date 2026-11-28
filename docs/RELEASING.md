# Releasing Vaulto Island

1. Bump `VERSION`, add `docs/releases/<version>.html` (a few `<li>` lines — shown in the
   in-app update window), and commit. The build number is the commit count, so it always grows.
2. `scripts/package-release.sh` — run it **in the foreground**. It builds a universal app,
   signs it with Developer ID, notarizes and staples it, writes
   `build/release/Vaulto-Island-<version>.zip` (+ `.sha256`) and a version-less
   `Vaulto-Island.zip`, then signs the Sparkle feed `build/release/appcast.xml` and
   verifies it against the public key inside the app. macOS asks once to allow access to
   the Sparkle key in the Keychain — choose *Always Allow*.
   Notarization needs the Mac unlocked: while it's locked, notarytool reports
   "No Keychain password item found for profile: vaulto-notary".
3. Tag `v<version>`, push the tag, and create the release with **all four files**:
   ```bash
   gh release create v<version> build/release/Vaulto-Island-<version>.zip \
     build/release/Vaulto-Island-<version>.zip.sha256 build/release/Vaulto-Island.zip \
     build/release/appcast.xml --title "Vaulto Island <version> — …" --notes-file <notes.md>
   ```
   Installed apps read `releases/latest/download/appcast.xml` daily; the feed points at the
   versioned ZIP. Never replace a published ZIP without regenerating the feed.
4. Homebrew: the [dirusanov/homebrew-tap](https://github.com/dirusanov/homebrew-tap) cask
   follows the latest release within 6 hours. To update it right away:
   `gh workflow run bump.yml -R dirusanov/homebrew-tap`.
5. Images in `docs/` come from demo mode: `scripts/make-docs.sh` (never real calendar data).

## Update signing key

The app trusts the EdDSA public key in `build.sh` (`SUPublicEDKey`). The private key lives
only in the maintainer's login Keychain under the Sparkle account
`com.vaulto.island.sparkle` — never in the repository. Back it up:
`build/sparkle-tools/bin/generate_keys --account com.vaulto.island.sparkle -x <file>` and keep
the file somewhere safe outside the repo. Losing it means installed apps can't accept new
updates; restore with `generate_keys --account com.vaulto.island.sparkle -f <file>`.
Never generate a replacement key.

## Testing an update locally

Build the current version into a scratch folder, build a higher version, zip it, run
`generate_appcast --download-url-prefix http://127.0.0.1:8765/` on a folder with that ZIP,
serve it with `python3 -m http.server 8765`, then
`defaults write com.vaulto.island SUFeedURL http://127.0.0.1:8765/appcast.xml` and
`defaults write com.vaulto.island SULastCheckTime -date "2020-01-01 00:00:00 +0000"`.
Launch the older copy: it offers the update, installs and relaunches.
**Afterwards:** `defaults delete com.vaulto.island SUFeedURL`.
