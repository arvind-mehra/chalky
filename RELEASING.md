# Releasing Chalky

Maintainer notes for publishing a new version.

## Release steps

1. **Bump the version** in `VERSION` (for example `0.2.0`) and commit it.
2. **Build the release:**
   ```bash
   scripts/release.sh
   ```
   This makes a universal (Apple Silicon + Intel), symbol-stripped app and writes to `dist/`:
   - `Chalky-<version>.zip` and `Chalky-<version>.dmg` (with an Applications link for drag-to-install)
   - `SHA256SUMS.txt`
   - `chalky.rb`: the Homebrew cask, with version and checksum filled in

   The build number is the git commit count, so commit before releasing.
3. **Smoke-test** the zip: unzip it, open the app, draw, use Rewind, and export a GIF.
4. **Tag and publish** on GitHub:
   ```bash
   git tag v<version> && git push origin v<version>
   gh release create v<version> dist/Chalky-<version>.zip dist/Chalky-<version>.dmg dist/SHA256SUMS.txt \
     --title "Chalky <version>" --notes "What's new…"
   ```
5. **Update Homebrew:** copy `dist/chalky.rb` to the tap repo `arvind-mehra/homebrew-tap` as `Casks/chalky.rb`, then commit and push.

## Signing and notarization

Without a paid Apple Developer account, releases are ad-hoc signed. They run fine, but users go through **Open Anyway** once on first launch (the README explains how).

With an account ($99/year), the same script signs with your Developer ID and gets the app notarized by Apple, so it opens with no prompt:

1. Install your **Developer ID Application** certificate in Keychain (Xcode → Settings → Accounts → Manage Certificates).
2. Store notarization credentials once:
   ```bash
   xcrun notarytool store-credentials chalky-notary --apple-id <your Apple ID> --team-id <TEAMID>
   ```
3. Release with:
   ```bash
   CHALKY_SIGN_ID="Developer ID Application: Your Name (TEAMID)" \
   CHALKY_NOTARY_PROFILE="chalky-notary" \
   scripts/release.sh
   ```

The script turns on the hardened runtime, signs the app and DMG, submits both for notarization, and staples the result. Once releases are notarized, remove the "First launch" step from the README.

## Notes

- **Bundle ID** is `local.chalky`. Changing it later resets users' settings (hotkey, toggles, window position), so decide before the first public release.
- **Minimum macOS** is 14.0, set in `Package.swift` and `scripts/make-app.sh`. The release script prints what the built binary declares.
- **App icon:** edit `scripts/make-icon.swift`, then run `swift scripts/make-icon.swift` to regenerate `Resources/AppIcon.icns`.
