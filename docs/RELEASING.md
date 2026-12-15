# Releasing VoxBar

Everything is built by one workflow, [`.github/workflows/ci_and_release.yml`](../.github/workflows/ci_and_release.yml). This page covers the release channels, how to cut a release, what a release contains, how to roll back, and which secrets turn on signing and the app stores.

## Channels

| Channel | Comes from | Where | Who gets it |
| --- | --- | --- | --- |
| **nightly** | Every push to `main` that passes CI | The `nightly` pre-release, updated in place (no release notification); image `ghcr.io/huangyingting/voxbar-server:nightly`; the staging server | Testers. The app's update check ignores pre-releases. |
| **stable** | *Run workflow › stable* on `main`, or pushing a `v*` tag | Release `v<major>.<minor>.<run>` (or the pushed tag), marked **latest**; image `:<version>` and `:latest`; the production server; TestFlight and Google Play when configured | Everyone. Apps offer it as an update within a day. |

Pull requests are tested and built but never published. A push that only changes documentation (`docs/`, Markdown, `LICENSE`) doesn't run CI.

Every commit on `main` is tested in full. Runs on `main` are never cancelled; only a newer push to the same pull request cancels the older run. Publishing takes turns per channel, and a nightly whose commit is no longer `main`'s newest is not published. Nothing is published unless the *CI result* check passed. That check is also what branch protection requires on `main`.

## Cutting a stable release

1. Make sure the commit's CI run is green. The nightly built from it is the release candidate: try it on the devices you care about.
2. Move the *Unreleased* section of [CHANGELOG.md](../CHANGELOG.md) under the new version.
3. Start the release:
   ```bash
   gh workflow run ci_and_release.yml --ref main -f channel=stable
   # or choose a version:
   gh workflow run ci_and_release.yml --ref main -f channel=stable -f release_tag=v1.5.0
   # or: git tag v1.5.0 && git push origin v1.5.0
   ```
   Without a tag the version is `v<major>.<minor>.<run number>`; the major and minor come from `app/pubspec.yaml`. Raise them there for a bigger release.
4. If the `production` environment requires approval (recommended), approve the *deploy-server* job when the release is out.

The version is the same everywhere: the app (`--build-name`, shown in Settings › About), the build number (the run number, so every build installs over the previous one), the server image and its `/healthz`.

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

The release notes list the commits since the previous stable release.

## Checks before anything is published

Everything in [CONTRIBUTING.md › What CI checks](../CONTRIBUTING.md#what-ci-checks): lint, every test (on Windows, Linux and macOS with the release's own speech libraries and real models, nothing skipped), coverage floors, the server image against Postgres, the apps starting on each platform, the installer, and the release APK on an emulator.

## Rolling back

- **App**: an installed app can't be unpublished. Publish a fixed stable release. To stop apps from being offered a bad release in the meantime, mark it as a pre-release; *latest* then falls back to the previous one:
  ```bash
  gh release edit v1.4.70 --prerelease
  ```
- **Server**: see [OPERATIONS.md › Deploy](OPERATIONS.md#deploy). Run the previous image or re-run the previous release's *deploy-server* job.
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
| Server deploy | Variables `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`; per environment (`staging`, `production`): `CONTAINERAPP_NAME`, `CONTAINERAPP_RESOURCE_GROUP`, `CLOUD_URL` | Nightly to staging, stable to production | [OPERATIONS.md › Continuous deployment](OPERATIONS.md#continuous-deployment) |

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
