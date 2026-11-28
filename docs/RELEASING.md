# Releasing Vaulto Island

1. Bump `VERSION` and commit.
2. `scripts/package-release.sh` — builds a universal app, signs it with Developer ID,
   notarizes and staples it, and writes `build/release/Vaulto-Island-<version>.zip`,
   its `.sha256` and a version-less `Vaulto-Island.zip`.
3. Tag `v<version>`, push the tag, and create the GitHub release with all three files:
   ```bash
   gh release create v<version> build/release/Vaulto-Island-<version>.zip \
     build/release/Vaulto-Island-<version>.zip.sha256 build/release/Vaulto-Island.zip \
     --title "Vaulto Island <version> — …" --notes-file <notes.md>
   ```
   `Vaulto-Island.zip` keeps the README's link
   `releases/latest/download/Vaulto-Island.zip` working.
4. Homebrew: the [dirusanov/homebrew-tap](https://github.com/dirusanov/homebrew-tap) cask
   follows the latest release within 6 hours. To update it right away:
   `gh workflow run bump.yml -R dirusanov/homebrew-tap`.
5. Images in `docs/` come from demo mode: `scripts/make-docs.sh` (never real calendar data).
