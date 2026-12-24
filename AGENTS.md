# Meterkat

Tracks AI plan usage. `companion/` is a stdlib-only Python 3.9+ HTTP server and CLI (`meterkat.py`). The iPhone app (`App/`), Watch, Mac app and widgets (`Mac/`, `MacWidgets/`, `Widgets/`), Android (`Android/`) and a Home Assistant integration (`custom_components/meterkat/`) read its snapshot. Client code shared by the Apple apps is in `Shared/`.

Stage: beta

The gitignored `CLAUDE.local.md` holds per-machine notes, such as deploy hosts. Read it too when it exists.

## Rules

- No `CLAUDE.md`; this file is the instructions file. Machine-specific notes go in the gitignored `CLAUDE.local.md`.
- The companion stays stdlib-only. Don't add pip dependencies to it.
- Never print or commit a companion token, a device token, a pairing link, or provider credentials. Test fixtures use fake values.
- The wire format is shared by five clients. Change `/v1/*` additively only: no removed or renamed field, route or meaning, and no new required field, so builds already installed keep working. A change that can't be additive needs a migration (a new route or versioned field next to the old one, a deprecation window); propose it in an issue first. Put the matching client changes in the same PR as the companion change. Bump `VERSION` in `companion/meterkat.py` (it is also read by `meterkat update` and the Mac app's bundled copy) when companion behavior changes, and bump `version` in `custom_components/meterkat/manifest.json` when the Home Assistant integration changes.
- A pairing, token or stored-data change keeps working for installed builds, or ships with a migration.
- Squash-merge PRs. No `Co-Authored-By` or "generated with" lines.

## Build and test

- Companion tests: `cd companion && python3 -m unittest discover`. CI: `.github/workflows/companion.yml`. `tests/fixtures/v1-usage.json` is the `/v1/usage` golden file every client's tests decode; the companion writes it, and `cd companion && METERKAT_WRITE_FIXTURE=1 python3 -m unittest test_v1_fixture` regenerates it after an additive wire change. The Android, Home Assistant and SharedTests decodes all run in CI.
- Home Assistant integration tests: needs Python 3.14. `python3.14 -m venv .venv && .venv/bin/pip install -r tests/ha_meterkat/requirements.txt && cd tests/ha_meterkat && ../../.venv/bin/pytest`. CI: `.github/workflows/home-assistant.yml`.
- Mac app: `Mac/build.sh` (needs Xcode and `xcodegen`; the Xcode project is generated from `project.yml`, never committed). `--install` copies it to `/Applications`. `--notarize` is for releases only. Team ID `627Y9R25T5`.
- iPhone app and Watch: `xcodegen generate`, then build the `Meterkat` scheme.
- Apple CI: `.github/workflows/apple.yml` runs SharedTests and unsigned builds of the iPhone, Watch and Mac apps on GitHub-hosted runners. Never use a self-hosted runner: the repo is public, so a pull request could run code on it.
- Watch complications (`WatchWidgets/`, target `MeterkatWatchWidgets`): the Watch app saves the iPhone's last payload in the `group.com.sahil.meterkat` App Group and the extension only draws it. `xcodebuild -scheme MeterkatWatchWidgets -destination 'generic/platform=watchOS Simulator' CODE_SIGNING_ALLOWED=NO build` builds it alone; the `MeterkatWatch` scheme builds it embedded. A signed build needs App Store profiles for `com.sahil.meterkat.watchkitapp.widgets` and `com.sahil.meterkat.watchkitapp`, both with the App Group. A simulator build must be signed (ad hoc is enough, no `CODE_SIGNING_ALLOWED=NO`) or the group container isn't set up.
- Shared/ unit tests (run them, and they must pass, for any change to `Shared/`, `tests/SharedTests/` or the `SharedTests` target in `project.yml`): `xcodegen generate && xcodebuild test -scheme SharedTests -destination 'platform=macOS'`. macOS only, no host app or simulator; the scheme pins `TZ=UTC` and the `en_US` locale, so run them through it. Sources: `tests/SharedTests/`; new Shared files they need are listed in the `SharedTests` target in `project.yml`.
- Android: `cd Android && ./gradlew testDebugUnitTest lintDebug assembleDebug` (CI: `.github/workflows/android.yml`).
- Xcode builds write several GB to DerivedData. Check free disk first and delete this project's DerivedData afterwards.

## Release

- Companion: bump `VERSION`, merge, then deploy to every host it runs on, with each host's deploy commands (maintainers keep theirs in the gitignored `CLAUDE.local.md`). The Mac app carries its own copy and updates it from Settings > Platform > Updates, together with the app.
- Homebrew tap: the Meterkat cask must include `auto_updates true`.
- Mac app: check out the release tag and run `scripts/release-mac.sh vX.Y.Z --notes "…"` (one plain sentence, shown as "What's new") to notarize (with the App Store Connect API key from `~/.claude/meterkat-asc.env` when present, else the `meterkat-notary` keychain profile; the key also works while the screen is locked), sign the appcast with the Sparkle key (exported from the login keychain by `generate_keys`, so this also works locked), and upload `Meterkat.dmg` and `appcast.xml`. Publishing marks the release as GitHub's latest, which the Sparkle feed (`releases/latest/download/appcast.xml`) reads. `Mac/build.sh --install` updates this Mac.
- Android: pushing a `v*` tag builds signed phone and Wear APKs and uploads both to a draft GitHub release, which nobody sees until it is published. Write its notes for users (the Android app shows them), add the Mac files with `scripts/release-mac.sh`, then publish it with the command that script prints. `install.sh` installs the newest published release, and so does `meterkat update` outside a git checkout, so publishing also ships the companion. For a release without the Mac app, publish with `--draft=false --prerelease`, so the Mac feed keeps reading the last one that has it. Repository secrets: `ANDROID_KEYSTORE_BASE64`, `ANDROID_STORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`. Local release builds use `METERKAT_KEYSTORE_PATH`, `METERKAT_STORE_PASSWORD`, `METERKAT_KEY_ALIAS`, `METERKAT_KEY_PASSWORD`; without them, release builds are unsigned and debug builds work normally. Back up the signing key and passwords before publishing.
- Android updates: the phone and Wear OS apps' updater (`Android/updater`, shared) and Obtainium read GitHub releases. Keep the asset names `Meterkat-android.apk` and `Meterkat-wear.apk` and `vX.Y.Z` tags, set each app's `versionName` to the tag's version, and raise its `versionCode`, or the app won't offer or install the update.
- iPhone and Watch: the App Store (https://apps.apple.com/app/id6818635379), with TestFlight for test builds. Build from the release tag with Xcode and upload with an App Store Connect API key. The Watch app ships inside the iPhone app.
- Home Assistant integration: bump `version` in `custom_components/meterkat/manifest.json`. Keep `hacs.json` valid.
