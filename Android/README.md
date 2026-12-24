# Meterkat for Android

Native Kotlin and Jetpack Compose client for the Meterkat companion. This is an
unpublished beta build. Pairing accepts only current
`meterkat://pair?local=...&remote=...&code=...` links. The code expires after five minutes and works once. Either address can be omitted;
legacy `url=` links and manual address/token forms are unsupported.

## Build and install

Use JDK 17 and the Android SDK with platform 36. Open this directory in Android
Studio, or set `JAVA_HOME` and `ANDROID_HOME` for the terminal. The Gradle wrapper
pins the build version.

```sh
./gradlew testDebugUnitTest lintDebug assembleDebug assembleRelease
adb -s pacman:5555 install -r app/build/outputs/apk/debug/app-debug.apk
```

The debug APK is installable. The optimized release APK is unsigned until signed
with a chosen key. Do not publish a build signed with the local debug key.

Run `meterkat pair` on a companion computer. Paste or scan its link in the app.
Use Tailscale on both devices for remote access. QR scanning uses Google Play
services; pairing-link paste works when scanning is unavailable.

## Behavior

- "Try with sample data" on the not-paired screen shows made-up usage for four providers
  (bundled in the app, no network, nothing saved). A "Sample data" banner with "Exit demo"
  stays on every page while it is on. It is only offered while no client is paired, and
  pairing a client or exiting ends it. Widgets and Wear OS are not part of it.
- Usage and Settings navigation, multiple paired clients and provider accounts.
- Used/remaining bars with pace markers, recorded history graphs and projections.
- Product breakdowns, provider details, estimated API costs, and token summaries.
- Provider visibility and alert preferences, system light/dark appearance, and
  optional dynamic colors for app controls.
- Cached usage appears immediately. Failed clients retain visibly stale data.
- Foreground refresh runs every 60 seconds. Background refresh uses WorkManager
  every 15 minutes, subject to Android battery and network restrictions. Settings
  warns while battery limits can delay alerts or widgets, with one tap to
  Unrestricted, and shows the status under Platform.
- Limit warnings are deduplicated per account/window/cycle. Reset reminders use
  inexact alarms and may arrive late. Turning an alert on asks for the notification
  permission; Android's settings open only when Android blocks the prompt or the channel.
- Three home-screen widgets with the iPhone's layouts: Provider Limits (its small
  widget), Usage Overview (medium) and All Limits (large). `widget/WidgetLayouts.kt`
  follows `Shared/WidgetLayouts.swift`: change them together. Extra room becomes
  even space around the layout, and a widget too small for its layout shows a
  smaller one. Text is drawn as pictures in the app's font, with labels for TalkBack.
- Wear OS companion app (`:wear`) adapts the iOS all-limits widget into scrollable
  provider cards with provider colors, usage bars, pace markers, reset countdowns,
  and cached-data labels. It receives the phone's latest cached summary through the
  Wear Data Layer; pair and open the phone app first. Build it with
  `./gradlew :wear:assembleDebug`.
- Both apps update themselves from GitHub releases through the shared `:updater`
  module: the phone app installs `Meterkat-android.apk`, the watch app
  `Meterkat-wear.apk`. Release builds check when opened, at most every 12 hours.
  When a watch won't install from the app, it says to install the APK from the
  phone (see "Wear OS" in the top-level README).
- Pairing tokens are encrypted with Android Keystore. Backup and device transfer
  exclude app data. HTTP is supported for LAN/Tailscale companions; tokens are
  never sent across redirects.

The companion API remains the shared contract. Usage percentages represent an
account-wide limit and are never summed across computers. Local CLI cost and token
estimates are summed for reports of the same account, matching the iOS app.

## Tests

Local JUnit tests cover links, merging, usage projections, alert rules, and HTTP
transport behavior. Instrumented Compose tests cover pairing, preferences,
visibility, failure recovery, and cancellation on a real Android runtime.

```sh
./gradlew connectedDebugAndroidTest
```

Widget-host tests need temporary widget binding permission for the test host:

```sh
adb -s pacman:5555 shell appwidget grantbind --package com.sahil.meterkat --user 0
# Run WidgetHostTest, then revoke this test-only permission.
adb -s pacman:5555 shell appwidget revokebind --package com.sahil.meterkat --user 0
```

GitHub Actions builds both variants, runs unit tests and lint, and uploads the
installable debug APK. Android instrumentation runs locally on a connected device.

## Code map

`data/` owns route fallback, secure pairing, Room snapshots, and DataStore
preferences. `domain/` owns merge and projection calculations. `ui/` owns Compose
screens and the lifecycle-aware ViewModel. `background/` owns refresh work,
notifications, and reset schedules. `widget/` owns Glance layouts and configuration.

Provider vector artwork is ported from `Shared/ProviderLogo.swift`; the original
Simple Icons marks are CC0. The Android UI adapts the iOS hierarchy to Material
controls and Android navigation.

The launcher, monochrome and notification icons are vector drawables
(`res/drawable/ic_meterkat*.xml`, `ic_notification.xml`) drawn from the approved
master `Icon/meterkat.svg`: the gauge and "S." sit inside the central 66 dp safe
area of the 108 dp adaptive-icon canvas, on a solid amber background. Edit those
XML files by hand when the master changes.

Widget picker previews are pictures, `widget_preview_*.webp` in `res/drawable-nodpi`
and `res/drawable-night-nodpi`, taken from the ones `WidgetHostTest` saves. Replace
them when a widget's layout changes.
