# Releasing `sum.`

Releases are built and published automatically by GitHub Actions ([`.github/workflows/release.yml`](../.github/workflows/release.yml)) on Apple Silicon (`macos-26` / Xcode 26).

## Cutting a new release

1. Bump `MARKETING_VERSION` (and `CURRENT_PROJECT_VERSION` if desired) in [`project.yml`](../project.yml) and commit to `main`:
   ```bash
   git add project.yml
   git commit -m "Bump version to 1.1.0"
   git push origin main
   ```
2. Create and push an annotated `v*` tag:
   ```bash
   git tag -a v1.1.0 -m "sum. v1.1.0"
   git push origin v1.1.0
   ```

Pushing any `v*` tag triggers the **Release macOS DMG** workflow, which:
1. Generates `Sum.xcodeproj` with `xcodegen generate`.
2. Runs the `SumCore` Swift Testing suite (`swift test`).
3. Builds a universal Release `Sum.app` (`generic/platform=macOS`), ad-hoc signed with no personal `DEVELOPMENT_TEAM`.
4. Packages `Sum-<version>-macOS.dmg` (with an `Applications` drag-and-drop shortcut) and generates `Sum-<version>-macOS.dmg.sha256`.
5. Uploads both artifacts to the GitHub Release for that tag (creating the release with generated notes if it does not exist yet, or updating the assets on an existing release).

## Re-running or attaching a DMG to an existing tag

Trigger the workflow manually via GitHub Actions (**Actions › Release macOS DMG › Run workflow**) or from the CLI:

```bash
gh workflow run release.yml -f tag=v1.0.0
```

## Signing & Gatekeeper notes

- **No Apple Developer Team ID is committed.** For local Xcode builds on your own Mac, put your team ID in a gitignored `Config/Local.xcconfig`:
  ```text
  DEVELOPMENT_TEAM = YOUR_TEAM_ID
  ```
- **Ad-hoc signing on CI:** Prebuilt release DMGs are ad-hoc signed (not notarized with a paid Apple Developer ID), so they never expire on macOS, and users clear the download quarantine flag once before first launch:
  ```bash
  xattr -cr /Applications/Sum.app
  ```
