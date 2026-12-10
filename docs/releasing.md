# Releasing

From the release after 0.6.0, releases are built only by [`.github/workflows/release.yml`](../.github/workflows/release.yml), on GitHub-hosted standard runners, and nobody uploads a locally built file. 0.6.0 and earlier were built on the maintainer's Mac.

1. Bump the version everywhere: `version` in `windows-agent/Cargo.toml`, `versionName` and `versionCode` in `android-agent/app/build.gradle.kts`, and the `LITEBRIDGE_VERSION` default in `mac-agent/scripts/build-app.sh` and `build-dmg.sh`. `scripts/check-version.sh` checks that they agree.
2. Merge to `main`, then push a tag: `git tag v0.7.0 && git push origin v0.7.0`.
3. The workflow checks the version against the tag, builds the three apps, verifies each one and publishes the GitHub Release with:

| File | Built on | Checks before publishing |
| --- | --- | --- |
| `LiteBridge-<version>.dmg` | `xcode-27` (macOS, Xcode 27) | Developer ID signature, notarization accepted and stapled, Gatekeeper assessment, Developer ID team equals `APPLE_TEAM_ID` |
| `LiteBridge-<version>.apk` | `ubuntu-24.04` | Unit tests, signed with the release key (certificate SHA-256 `6d29d676…b5da35`) |
| `LiteBridge-<version>-windows.exe` | `windows-2025` | Unit tests, `ProductName` is `LiteBridge` and `ProductVersion` is the release version; once SignPath is on, a valid Authenticode signature |

The in-app updaters depend on these names: the Mac and Android apps take the first `.dmg` and `.apk` of the latest release, the Windows app looks for an `.exe`, and the Mac installs only when the tag matches the app version. A release must always carry all three files.

Running the workflow by hand (**Actions → Release → Run workflow**) builds and checks everything, gathers the three files in the publish job and keeps them as workflow artifacts, without publishing a release.

The local scripts (`mac-agent/scripts/build-dmg.sh`, `android-agent/scripts/build-release.sh`, `windows-agent/scripts/build-release.sh`) remain for test builds. The workflow runs the first two itself.

## Secrets and variables

Set under **Settings → Secrets and variables → Actions**.

| Secret | Contents |
| --- | --- |
| `MACOS_DEVELOPER_ID_P12_BASE64` | The "Developer ID Application" certificate with its private key, exported from Keychain Access as `.p12`, base64-encoded |
| `MACOS_DEVELOPER_ID_P12_PASSWORD` | The password chosen when exporting the `.p12` |
| `APPLE_NOTARY_KEY_P8_BASE64` | An App Store Connect API key (`AuthKey_<KEY ID>.p8`, role Developer or higher) of the same team, base64-encoded |
| `APPLE_NOTARY_KEY_ID` | That key's Key ID |
| `APPLE_NOTARY_ISSUER_ID` | The Issuer ID shown above the key list in App Store Connect → Users and Access → Integrations |
| `ANDROID_KEYSTORE_BASE64` | The release keystore (`.jks`, alias `litebridge`), base64-encoded |
| `ANDROID_KEYSTORE_PASSWORD` | Its store and key password (they are the same) |
| `SIGNPATH_API_TOKEN` | SignPath API token of a user with submitter rights on the project. Only after SignPath approves the project |

| Variable | Contents |
| --- | --- |
| `APPLE_TEAM_ID` | Developer ID team that signs the Mac app (`THG2GV26Z9`). The workflow fails if the DMG is signed by another team, since the Mac updater would refuse it |
| `SIGNPATH_ORGANIZATION_ID` | SignPath organization ID. **Setting it turns Windows signing on** |
| `SIGNPATH_PROJECT_SLUG` | SignPath project slug |
| `SIGNPATH_SIGNING_POLICY_SLUG` | SignPath signing policy slug |

## Windows signing with SignPath

Windows signing is provided by the [SignPath Foundation](https://signpath.org) programme for open source projects (see [Code signing policy](../README.md#code-signing-policy)). Until the four SignPath values above exist, the workflow publishes the unsigned exe.

On the SignPath side the project needs:

- The trusted build system **GitHub.com** linked to the project, so SignPath verifies that the artifact came from this workflow on a GitHub-hosted runner.
- An artifact configuration for the uploaded workflow artifact. `actions/upload-artifact` zips it, so the root is a `<zip-file>` holding one `<pe-file>`, `LiteBridge-*-windows.exe`.
- Metadata restrictions on that file: product name `LiteBridge`, product version equal to the release version. `windows-agent/build.rs` stamps both into every build from `Cargo.toml`.
- Manual approval for every signing request. The workflow waits up to an hour for it; if approval takes longer, re-run the failed jobs.
