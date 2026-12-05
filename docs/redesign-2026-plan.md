# Meterkat redesign 2026: build plan

The lead's plan for building `docs/redesign-2026.md` in every client. Task TASK-2026-00462, with TASK-2026-00459 (the update flow) folded in. The doc and `docs/prototype/` are a steer. This plan takes the recommended default on every decision tag and adds the choices below.

## Fixed inputs

- Mac popover and Mac window show every enabled provider at once. Neither has provider tabs or an exclusive selector. This is Sahil's hard requirement. The iPhone and Android phone keep their pinned provider selector.
- H brand: white `#FFFFFF` ground (`#111111` in dark mode), one accent (amber `#FFB000`, always with black text) and Archivo. No off-white or cream, eyebrows, handwritten words, thin outlines, white text on amber or coloured left stripes.
- About uses the standard order and keeps the existing `support@sahilsaleem.com` feedback address and the privacy link. Ziina appears only on Mac, Android and Wear, never on iOS or watchOS.
- One update flow for the app and the companion (00459).
- Wire format: no `/v1/*` change is planned. If one turns up, it is additive only, the stage is beta, and the matching client changes go in the same PR.

## Lead decisions (defaults the doc leaves open)

1. **One accent only.** The brief says "Meterkat's one accent colour", so cobalt, pink and lime from the doc's palette are dropped:
   - Links are underlined ink: `#111111` on white, white on black.
   - Focus rings are the system's.
   - "Connected" is ink text with a filled amber dot.
2. **Fonts: bundled static instances.** Instance the OFL variable font `Archivo[wdth,wght].ttf` with fontTools into four static files:
   - Display: wdth 62, wght 900.
   - UI: wdth 100 at wght 400, 500 and 600.

   Static files behave the same in SwiftUI, widget extensions, Compose, Glance and Wear. They need no variation-axis APIs, and the user's text size still scales them. The licence (`OFL.txt`) goes next to the font files and is listed in Open-source licences. OS chrome, complications and tiles keep the system font.
3. **The graph is the instrument.** Every window is drawn the same way:
   - The actual history is a solid unsmoothed line, the projection is dashed and even pace is dotted. A one-line text legend explains them.
   - The scale grows to show readings over 100%.
   - With no history the graph shows "Not enough history", never a flat zero.
   - Both modes reuse `UsageProjection` and `PaceHint` unchanged.
4. **Bars-to-graphs migration.** The saved `panelStyle`/bars renderer migrates once to graphs. `barMode` (used or remaining) and the selected provider are kept as they are. Every client has a test that proves it.
5. **The update flow** (00459, Mac). Sahil chose Sparkle on 2026-12-05.
   - Sparkle 2 comes in through Swift Package Manager in `project.yml`.
   - The appcast is EdDSA-signed and hosted on GitHub Releases. `appcast.xml` is a release asset, and the feed URL is `releases/latest/download/appcast.xml`.
   - `release.yml` creates every release as a pre-release, so `scripts/release-mac.sh` marks the newest Mac release as GitHub's latest (`gh release edit --prerelease=false --latest`) after uploading the DMG and appcast.
   - `scripts/release-mac.sh` signs the DMG with `sign_update` and writes the appcast. The private EdDSA key stays in the login keychain on the release Mac and goes in no file, task or PR. It needs a backup like the Android keystore.
   - A custom `SPUUserDriver` in SwiftUI replaces Sparkle's stock dialog. It shows one message in plain words ("A new version of Meterkat is ready") with the release's "What's new" sentence, plus one button: **Update**. That sentence is the required `--notes` text of `scripts/release-mac.sh`, never GitHub's generated release body.
   - After Sparkle installs the app and relaunches it, the new app updates the companion from its bundled copy straight away, in the same flow. The flow shows two steps (App, Companion) with progress.
   - If the companion step fails, the app update stays and only the companion step is retried.
   - A download failure leaves everything as it was.
   - Homebrew installs: the cask gets `auto_updates true`, so `brew upgrade` doesn't fight Sparkle.

   Android and Wear keep their existing updater module and get the same plain-words copy and layout. The iPhone app updates through TestFlight or the App Store and has no updater.
6. **Mac popover layout.** It stays 320 pt wide and scrolls:
   - Providers keep their stable order.
   - Each provider shows its logo, its name in neutral text and its freshness.
   - Each window gets a compact graph with its value in the Archivo display face.
   - Clicking a window opens its detail over the popover.
   - The fixed footer holds Refresh, Open Meterkat and Settings, plus the offline recovery.
   - The menu bar keeps its live readouts (combined or separate). The gauge glyph replaces the app's identification mark and the empty-state icon.
7. **Mac window layout.**
   - A sidebar holds Usage, Machines and Settings, with About reached from Settings.
   - Usage is a single scroll with every provider as a section. Each section shows its windows' graphs in an adaptive grid (2–4 columns by width), then an "API costs and tokens" button that opens a sheet.
   - The `ProviderBar` page switcher is removed from the Mac window.

## Phases (one PR each, shipped through normal releases)

| # | Phase | Main paths | Checks | Ships as |
|---|---|---|---|---|
| 1 | Visual system: fonts, tokens (`Shared/Brand.swift`, Android `Theme.kt`), the graph component, spoken summaries, bars-to-graphs migration, shared About view, approved icon exports (Apple `Icon/AppIcon.icon`, Android adaptive and monochrome, menu-bar template) | `Shared/`, `Icon/`, `project.yml`, `Android/app/src/main/res/` | SharedTests, Android unit tests and lint, render proofs light/dark/large text | Merged; ships with phase 2 |
| 2 | macOS: menu bar glyph, popover and window with all providers, detail sheet, API cost sheet, Settings, About, setup, unified update flow (00459) | `Mac/`, `Shared/`, `scripts/release-mac.sh`, cask | Mac build, `--render-panel` / `--render-window` light/dark, run on BigMac, update tested end to end from the previous release to a test release | v2.7.0: DMG, cask, APKs (version bump only) |
| 3 | iPhone: Usage with all-window graphs, limit sheet, API cost sheet, Settings order, onboarding, pairing, About, sample and cached states | `App/`, `Shared/` | SharedTests, iPhone build, Simlock simulator walk-through and screenshots (state matrix) | TestFlight internal build |
| 4 | Android phone: Compose theme (brand default, "Use system colours" kept as an option), Usage, native bottom sheets, Settings, onboarding, update screens, adaptive icon | `Android/app/` | `testDebugUnitTest lintDebug assembleDebug`, emulator screenshots | v2.8.0 APKs |
| 5 | Widgets and wearables: Apple widgets (iOS and macOS), iPhone accessories, Watch app and complications, Android widgets, Wear app, tile and complications | `Widgets/`, `Shared/WidgetLayouts.swift`, `Watch/`, `WatchWidgets/`, `Android/app/.../widget/`, `Android/wear/` | Widget and complication previews per family, Watch and Wear simulators, Glance previews | v2.9.0 + TestFlight |
| 6 | Home Assistant: gauge brand PNGs (same filenames), dashboard recipe in the README | `custom_components/meterkat/brand/`, docs | HA suite (Python 3.14) | HA `version` bump |
| 7 | Regression and report: state matrix on every platform, upgrade continuity (settings, pairing, widgets), screenshots, one `needs_sahil` device-test task for Sahil and both testers | all | everything above | Final report to Luna |

Phases 3 and 4 can run in parallel after phase 2 merges. They touch different code, except that `Shared/` is owned by whichever phase lands first. Phase 6 can run at any time.

## Who builds what

The lead briefs workers with the charter templates, one worktree and branch per phase. Claude writes the heavy UI work: Sonnet for most of it, Opus for the Mac window and updater. Codex terra takes self-contained pieces such as the font instancing script, the HA assets and the Android widget restyle. A fresh Claude reviewer reviews every PR, and Codex adds a second review for the updater, which is risky because it replaces the app binary. The usage guard watches claude, openai and copilot throughout.

## Off limits in this run

App Store or Play review submission, and external TestFlight testers. Installs on Sahil's or the testers' devices go through one `needs_sahil` task at the end.
