# Releasing

Releases are cut from **`<version>-release` branches** (for example `1.2.0-release`) and nowhere else.

## Rules (enforced)

| Rule | Where it is enforced |
|---|---|
| Nobody pushes directly to `main` or `*-release`; changes arrive by pull request | `.github/rulesets/main.json`, `release-branches.json` |
| Pull requests need one approval from the code owner (`@pwngoblin`, see `CODEOWNERS`); the owner may merge their own PR | rulesets (admin bypass is *pull request only*) |
| Required checks: `build-test`, `codeql`, `branch-name`; branch up to date; signed commits; linear history; no force-push or deletion | rulesets |
| Only the owner can create `*-release` branches and `v*` tags; tags cannot be moved or deleted | `release-branch-creation.json`, `version-tags.json` |
| Release branches are named `<major>.<minor>.<patch>-release`; no other branch may contain the word "release" | `scripts/check_branch_name.sh` (workflow `branch-policy.yml`) |
| PRs into a `*-release` branch come from `main` or `fix/*` | same script |
| A release build only runs for a commit that is on `<version>-release` | `release.yml` ("Require the release branch") |

The rulesets only take effect once they are applied: `./scripts/apply_repo_rules.sh` (repository owner, after the repo is public).

## Cutting a release

1. On `main`, make sure CI is green and `GOAL.md`/docs are current. Bump the default version in `build.sh` if needed.
2. Create the branch: `git switch -c 1.2.0-release main && git push -u origin 1.2.0-release`.
3. Hotfixes go to `fix/<name>` → PR into `1.2.0-release` (and a PR of the same fix into `main`).
4. Tag the tip of the release branch: `git tag -s v1.2.0 && git push origin v1.2.0`.
   `release.yml` runs the gate and tests, builds the universal DMG and `SHA256SUMS.txt`, and publishes the GitHub Release.
5. Verify the download: `shasum -a 256 -c SHA256SUMS.txt`, mount the DMG, `codesign --verify --deep --strict Scour.app`.

## Signing

Builds are **ad-hoc signed and not notarized** (no Apple Developer ID yet), so macOS shows a Gatekeeper warning on first launch;
the README explains `xattr -cr`. With a Developer ID, add the certificate as an Actions secret to the `production` environment,
sign in `build.sh`, and add `xcrun notarytool submit … --wait` and `stapler staple` before the DMG step.
