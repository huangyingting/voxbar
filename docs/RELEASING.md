# Releasing VoxBar

Everything is built by one workflow, [`.github/workflows/ci_and_release.yml`](../.github/workflows/ci_and_release.yml). This page covers the release channels, how to cut a release, what a release contains, how to roll back, and which secrets turn on signing and the app stores.

## Branches and channels

```
feature work ──► dev ──(Release PR)──► main
                  │                      │
              nightly                stable vX.Y.Z → VoxBar Cloud
```

| | Comes from | Published as | Who gets it |
| --- | --- | --- | --- |
| **nightly** | Every push to `dev` that passes CI | The `nightly` pre-release, version `X.Y.Z-dev.N` (the coming release), updated in place without a release notification; image `ghcr.io/huangyingting/voxbar-server:nightly` | Testers. The app offers nightlies no updates, and offers `X.Y.Z` when it is out. |
| **stable** | Merging the Release PR into `main` | Release `vX.Y.Z`, marked **latest**; image `:X.Y.Z` and `:latest`; VoxBar Cloud deployed; TestFlight and Google Play when configured | Everyone. Apps offer it as an update within a day. |

- Work happens on `dev`, by pushing to it or through pull requests into it. `main` changes only by pull request, and only by releases. Both require the *CI result* and CodeQL checks.
- Pull requests into `dev` are tested and built (version `X.Y.Z-pr.N`) but never published. Pull requests into `main` come from `dev` or a `hotfix/…` branch, whose own runs test the same commit. A push that only changes documentation (`docs/`, Markdown, `LICENSE`) doesn't run CI.
- Every commit on `dev` and `main` is tested in full. Runs there are never cancelled; only a newer push to the same pull request cancels the older run. Publishing takes turns per channel, and a nightly whose commit is no longer `dev`'s newest is not published. Nothing is published unless *CI result* passed.

## Versions

Releases follow [SemVer](https://semver.org), computed from [Conventional Commits](https://www.conventionalcommits.org) since the last release ([`next_version.sh`](../app/scripts/ci/next_version.sh)):

| Commits since the last release include | Next version after 1.6.0 |
| --- | --- |
| `feat!: …` / `fix(scope)!: …`, or a `BREAKING CHANGE:` line | 2.0.0 |
| `feat: …` | 1.7.0 |
| only `fix:`, `docs:`, `ci:`, `test:`, `refactor:`, `chore:`… | 1.6.1 |

A `release:major`, `release:minor` or `release:patch` label on the Release PR overrides the commits.

The version is the same everywhere: the tag, the app (Settings › About; platforms get the plain `X.Y.Z` as their build name), the build number (the workflow's run number, so every build installs over the previous one), the server image and its `/healthz`. The repository holds no version files to bump: `app/pubspec.yaml`'s version is only used by local builds.

## Cutting a release

1. **The Release PR is always ready.** Every push to `dev` creates or updates the pull request *Release vX.Y.Z* from `dev` to `main` ([`release-pr.yml`](../.github/workflows/release-pr.yml)). It shows the version and the changes grouped by type. Its checks are CI's on `dev`'s newest commit.
2. Try the nightly built from that commit on the devices you care about.
3. Move the *Unreleased* highlights of [CHANGELOG.md](../CHANGELOG.md) under the new version, on `dev`.
4. Merge the PR with **Create a merge commit** (not squash or rebase, so `dev` and `main` keep the same history).
5. CI runs on `main`, then publishes `vX.Y.Z` and deploys VoxBar Cloud ([OPERATIONS.md › Deploy](OPERATIONS.md#deploy)).

**Hotfix:** fix on `dev` and release it the same way; it takes as long as one CI run. If `dev` holds changes that can't ship yet, branch `hotfix/…` from `main`, open a PR into `main`, and afterwards merge `main` into `dev`.

**By hand:** *Actions › CI & Release › Run workflow* with *stable* on `main` publishes `main` again (for example after a failed publish), optionally with a given version; *nightly* on `dev` rebuilds the nightly.

## What a release contains

| File | What |
| --- | --- |
| `voxbar-windows-x64-setup.exe` | Windows installer: per user, no administrator rights, Start menu entry, uninstaller |
| `voxbar-windows-x64.zip` | The same app, portable |
| `voxbar-macos-arm64.dmg` | macOS (Apple Silicon, 13+); notarized when the Apple secrets are set, otherwise ad-hoc signed |
| `voxbar-linux-x86_64.AppImage` | Linux, runs as is |
| `voxbar-linux-x64.tar.gz` | Linux bundle with `install.sh` |
| `app-arm64-v8a-release.apk`, `app-x86_64-release.apk` | Android phones; Chromebooks and emulators |
| `voxbar-ios-unsigned.ipa` | iOS, unsigned |
| `SHA256SUMS.txt` | Checksums of all of the above |

Each file, and the server image, has a [build provenance attestation](https://docs.github.com/actions/security-for-github-actions/using-artifact-attestations): `gh attestation verify voxbar-windows-x64-setup.exe -R huangyingting/voxbar` proves which workflow run and commit built it.

The release notes list the changes since the previous release, grouped as Features, Fixes, Performance and Other changes.

## Checks before anything is published

Everything in [CONTRIBUTING.md › What CI checks](../CONTRIBUTING.md#what-ci-checks): lint, every test (on Windows, Linux and macOS with the release's own speech libraries and real models, nothing skipped), coverage floors, the server image against Postgres, the apps starting on each platform, the installer, and the release APK on an emulator.

## Rolling back

- **App**: an installed app can't be unpublished. Publish a fixed stable release. To stop apps from being offered a bad release in the meantime, mark it as a pre-release; *latest* then falls back to the previous one:
  ```bash
  gh release edit v1.6.1 --prerelease
  ```
- **Server**: see [OPERATIONS.md › Deploy](OPERATIONS.md#deploy). *Deploy VoxBar Cloud* › *Run workflow* with the previous release's image.
- **Store builds**: halt the rollout in Google Play Console. Expire the build in TestFlight.

## Signing and app stores

Each path switches on as soon as its secrets (Settings › Secrets and variables › Actions) exist, without changing the workflow. Until then it is skipped.

| Platform | Secrets / variables | What it turns on | How to get them |
| --- | --- | --- | --- |
| Android | `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` (**set**) | APKs and the App Bundle signed with the upload key, so updates install over each other | The upload keystore; never lose it. |
| Google Play | `PLAY_SERVICE_ACCOUNT_JSON`; optional variable `PLAY_RELEASE_STATUS` (default `completed`; `draft` while the app is still a draft in Play Console) | Stable releases go to the internal testing track | A Play Console developer account (one-time fee). Create the app `com.voxbar.voxbar`, upload the first `app-release.aab` (a workflow artifact) by hand, then create a service account with release permissions and download its JSON key. |
| Windows | `WINDOWS_CERT_PFX_BASE64`, `WINDOWS_CERT_PASSWORD` | `voxbar.exe`, the speech DLLs and the installer signed and timestamped, so SmartScreen stops warning (immediately with EV, after some downloads with OV) | A code-signing certificate from a CA, exported as `.pfx` (`base64 -w0 cert.pfx`). EV certificates on hardware tokens can't be exported. For those, use a cloud signing service (for example Azure Trusted Signing), which needs a small workflow change. |
| macOS | `MACOS_CERT_P12_BASE64`, `MACOS_CERT_PASSWORD`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64` | Developer ID signature with the hardened runtime, notarization and stapling; no more right-click › Open | Apple Developer Program. A *Developer ID Application* certificate exported as `.p12`, and an App Store Connect API key (Users and Access › Integrations, role Developer) with its `.p8`. Once notarized, secrets can move from the `0600` file back to the Keychain (see `app/README.md` › macOS). |
| iOS | `IOS_DIST_CERT_P12_BASE64`, `IOS_DIST_CERT_PASSWORD`, `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64` | Stable releases signed for the App Store and uploaded to TestFlight; Xcode creates the provisioning profile with the API key | Apple Developer Program. An *Apple Distribution* certificate as `.p12`, the app `com.voxbar.voxbar` in App Store Connect, the API key above (role App Manager). Not tested end to end until these exist. |
| VoxBar Cloud | Repository variable `VM_DEPLOY_ENABLED`; environment `production`: the Azure variables and the `APPLICATION_ENV` secret (**set**) | Each stable release deploys to the WebStack VM | [OPERATIONS.md › Deploy](OPERATIONS.md#deploy) |

Base64 for a secret: `base64 -w0 file` (Linux) or `base64 -i file` (macOS); `gh secret set NAME < value.txt`.

## Keeping the pipeline healthy

- **Flutter** is pinned by `FLUTTER_VERSION` at the top of the workflow. To upgrade, change it there, use the same version locally, run `flutter test`, and refresh the goldens (below).
- **Go**: CI and the image use the newest Go 1.27 patch release, so standard-library security fixes arrive by themselves.
- **Golden tests** (`app/test/golden`) compare screenshots of the design system and the first screen at phone and desktop sizes. They run on Linux only. After an intended visual change:
  ```bash
  cd app && flutter test --update-goldens --tags golden
  ```
  Look at the new images before committing them. When they fail in CI, the *golden-failures* artifact has the differences.
- **Dependencies**: Dependabot opens one weekly pull request per ecosystem (Actions, Go modules, the server's base image, pub, Gradle). Patch and minor updates merge by themselves once CI passes; majors wait for review. Actions are pinned to commit SHAs, which Dependabot updates too. Flutter and the native speech runtimes ([`app/native/versions.env`](../app/native/versions.env)) are outside Dependabot: the weekly *dependency watch* keeps an issue open while either is behind its latest release.
- **Security**: vulnerabilities are reported privately ([SECURITY.md](../SECURITY.md)); Dependabot alerts and security updates are on. CodeQL scans the Go server, the native shims and the workflows on every push and weekly (Security › Code scanning). `govulncheck` fails the server job on a reachable known vulnerability. Secret scanning with push protection blocks committed credentials.
