# Meterkat redesign, 2026

This redesign is a steer for the lead, not a spec. Use the recommended default on each decision tag and polish beyond the prototype. Earlier visual treatments are recommendations, not a requirement to reproduce the prototype. The Mac all-provider requirement below is mandatory.

Status: design steer updated after Sahil's review, 5 December 2026. App implementation and builds still need an explicit go.

This proposal brings Meterkat's apps into Sahil's personal brand. Meterkat owns amber. The same typography, signature marks, and shared screens must make its authorship recognisable beside his other apps.

**Merging this PR authorises design documentation only. App implementation and builds still require Sahil's explicit go.** Do not wait for another decision-tag review once implementation is authorised; use the recommended defaults and the lead's judgment. This PR contains this proposal and a clickable design prototype at `docs/prototype/index.html`, with screen exports in `docs/prototype/screens/`. It does not change app behaviour or schedule a release.

## Review changes and source baseline

The 3 December review replaces the single selected instrument and segmented bars with graphs for every reported limit on the selected provider's main screen. One Remaining / Used switch changes every graph, value, axis, projection, and spoken label together. Tapping a limit opens a bottom drawer over the same screen, without changing provider, scroll position, or graph mode.

Read the existing app before changing an interaction. `App/DashboardView.swift` already loops through every provider window, renders `UsageChartView` in graph mode, keeps refresh and next-limit warnings, and presents `WindowDetailSheet` with `.sheet(item:)`. `App/DisplaySettingsView.swift` stores one `barMode` through `store.updateSettings`. `Shared/ProviderSections.swift` pins a provider selector that supports tap and finger scrubbing. `App/ProviderPage.swift` keeps product insights below usage. Preserve its calculations, but keep API cost and token numbers in their own drawer, opened by a separate labelled button rather than mixed with plan allowances. Preserve these foundations and retain the shared value switch in Settings rather than inventing a second preference. Android's `UsageScreen.kt` already supplies window charts and a provider selector; keep Compose navigation and use its native bottom-sheet components for the revised details interaction.

This revision was checked against source on Linux. No iOS runtime or fresh installed-app screenshots were available. Browser proofs validate the design artifact, not the native applications.

## Platform review and unified updates

The prototype opens on Mac and exposes Mac, iPhone, Android, Watch, and Wear OS in a visible segmented device picker. Screen selection does not put other platforms inside a phone. Mac uses an 1100 by 760 desktop canvas: a real menu bar anchors a 360-wide popover, while the main app and Settings occupy desktop windows with title bars and side navigation. Apple Watch uses a 260 by 340 round-rect face; Wear OS uses a 320 by 320 round face. Android has its own status and system-navigation bars. iPhone retains its own frame and home indicator. The owned light content ground stays pure white; dark watch faces and native device chrome are platform exceptions.

On a phone, Fit scales the complete Mac canvas to the viewport. The visible 100% control switches to full-size inspection with horizontal and vertical scrolling. Switching back to Fit restores the complete view. Device controls stay outside the artwork and remain usable at 390 px.

TASK-2026-00459 is a design decision in Mac Updates, reachable from the platform navigation and Settings. The proposed flow presents one update-ready message and one action for both the app and the background companion on this Mac. It shows each component's progress, reconnects after both succeed, and distinguishes download failure from partial success. A partial failure keeps the successful app update and retries only the companion. The ready, progress, complete, partial-failure, and download-failure states are clickable prototype screens with sample versions. One click simulates the update; it never runs an installer or updates a companion. Release-channel support, restart handling, compatibility, and recovery remain implementation decisions to prove after approval.

## Current apps and constraints

This inventory comes from source inspection, not a fresh device or screenshot audit. Paths below are relative to the repository root. The branch's installed builds may differ. Before implementation, compare approved designs with screenshots from the release being updated.

| App or extension | Current state and source evidence |
| --- | --- |
| macOS menu bar | `Mac/MenuBarIcon.swift` draws 18 pt tall provider logos and stacks of usage bars, combined or separate. Monochrome template rendering is the default; colour is optional. `Mac/PanelView.swift` has a 320 pt popover, connection status, provider windows, used or remaining mode, bars or graphs, refresh, and window/settings actions. |
| macOS window | `Mac/DashboardView.swift` reuses provider sections, history, cost information, and pairing. `Mac/MachinesView.swift` manages other machines. `Mac/SettingsView.swift` has General, Providers, Menu Bar, iPhone pairing, and Machines tabs. Typography and controls are system-native. |
| iPhone | `App/MeterkatApp.swift` has Usage and Settings tabs. `App/DashboardView.swift` selects one provider through a persistent provider bar, shows a next-limit warning, and opens window details. `App/ProviderPage.swift` and `App/DisplaySettingsView.swift` support bars or graphs and used or remaining values. Clients, device management, provider alerts, setup guide, skill export, and versions live under Settings. Onboarding includes sample data and pairing. Grouped backgrounds, provider tints, and system fonts set the current appearance. |
| Apple Watch | `Watch/MeterkatWatchApp.swift` receives the iPhone payload through WatchConnectivity. The home list shows each provider's first window, then a provider detail lists all windows and resets. Green, orange, and red indicate usage levels. Empty and sample-data states exist. No independent companion login. |
| Android phone | Compose screens in `Android/app/src/main/java/com/sahil/meterkat/ui/` cover usage, window charts, settings, clients, devices, provider alerts, onboarding, and updates. `Theme.kt` uses coral `#D97757`, provider tints, grey grouped backgrounds, dark cards, and optional wallpaper colours. Numeric styles request tabular digits. |
| Wear OS | `Android/wear/` includes a phone-synced app, update screens, a tile, and complications. `MainActivity.kt` uses provider colours and coral on dark cards. `tile/TileLayouts.kt` and `complication/UsageComplicationService.kt` supply separate constrained layouts. This is part of the redesign, even though it is separate from the Android phone UI. |
| Home Assistant | `custom_components/meterkat/` is an integration, not a custom dashboard or frontend card. Config flow, translations, diagnostics, brand PNGs, and entity icons exist. Sensors expose used percentage, resets, status, snapshot age, projected usage, and run-out time. A problem binary sensor also reports an unreachable companion. `icons.json` already uses `mdi:gauge` for usage. |
| Apple widgets | `Widgets/MeterkatWidgetBundle.swift` defines Usage Limit, Provider Limits, Usage Overview, and All Limits. Small, medium, and large home widgets exist; iPhone also has circular, rectangular, and inline accessories. `Shared/WidgetLayouts.swift` and `Shared/WidgetText.swift` hold shared rendering. macOS compiles the same widget sources with configuration in `MacWidgets/`; it has no separate Swift view library. `Mac/WidgetBridge.swift` writes its data. |
| Watch complications | `WatchWidgets/` supports circular, corner, rectangular, and inline families, backed by the Watch's saved iPhone payload. These use their own layouts rather than the phone widget views. |
| Android widgets | `Android/app/src/main/java/com/sahil/meterkat/widget/` implements Usage Limit, Provider Limits, Usage Overview, and All Limits, with configuration and generated previews. Layout and artwork constraints differ from Compose app screens. |
| Icons | `Icon/AppIcon.icon` has a cream ground and layered head, eyes, and needles artwork. `project.yml` shares it across the Apple app targets. Android's `ic_launcher.xml` has foreground, background, and monochrome layers; `icon_colors.xml` uses cream `#F9F3E6`. HA has light and dark brand PNGs. |

The redesign preserves existing settings, pairing, cached snapshots, alerts, deep links, and widget identities. It needs no new companion fields. `/v1/*` stays additive if later work discovers a data requirement. Missing data must remain missing, never turn into a reassuring zero.

## Brand rules and reusable components

### Colour and marks

Use pure white `#FFFFFF` for app content in light mode and black `#111111` in dark mode. Do not replace white with cream or off-white. Prefer spacing and type hierarchy over boxes. Content tiles led by an image or graph have no container. The image or graph sits directly on the white light-mode ground or black dark-mode ground, with its label above or below it. Do not add a panel, padding box, fill, or outline. Spacing between items does the grouping. The approved app icon is already its own amber tile; give it no extra card.

No container is the default for graphs, ordinary rows, and content groups. A solid colour-filled block is appropriate only where a group really needs a surface: an alert, sheet, or drawer. A primary statistic does not justify a content background. Never put a coloured stripe down a card's left edge. Thin 1px outlines on rounded boxes are excluded. Provider controls follow the same rule: no outlined capsules, and only the selected provider needs a filled highlight.

The early `card-styles` prototype screen compares the same session graph in three treatments: no container, an amber filled block, and a white card with a 2px `#111111` outline and hard `8px 8px 0 #111111` shadow. No container is the default. Only this comparison proof shows graphs with filled or outlined containers, including in dark mode. The other graph and image tiles remain uncontained. Essential graph marks and focus indicators keep their contrasting strokes.

| Token | Use in Meterkat |
| --- | --- |
| Amber `#FFB000` | Product colour. Graph accents where contrast permits, selected controls and necessary alert or drawer surfaces, and app-icon tile. Black text on amber. Never amber text on white. |
| Black `#111111` | Light-mode text, graph strokes on amber, the outlined-card proof, and signature. Dark-mode ground. |
| Cobalt `#1F35C9` | Light-mode links and keyboard focus where contrast passes. Underline links. On dark ground use a white focus outline and white link text instead. |
| Pink `#FF2E88` | Decorative rings, underlines, and small accents. It is not an extra usage warning colour. Use it for decorative marks and small highlights, never a fill behind text or a primary button. |
| Lime `#C6E33A` | Optional filled "Connected" chip with black text. Never lime text on white. Use sparingly so amber remains dominant. |

Provider names and logos identify providers. Existing window charts sit directly on the content ground with contrasting strokes and readable labels. The redesign removes usage progress bars. Keep official provider logo artwork recognisable; do not recolour a logo into a new unofficial mark. Replace coloured provider headings with neutral text. Preserve old display preferences or migrate them explicitly; never silently reset a user's selected provider or used/remaining mode.

Use hand-drawn SVG strokes for decorative underlines and circles. Do not put words in a handwritten face or print text over pink fills. Primary action buttons use `#111111` with white text. Amber and lime fills always use `#111111` text. The approved icon remains unchanged; its small embedded "S." is existing artwork, not a UI text style.

Do not use eyebrow text above headings or sections. Remove decorative uppercase labels. Fold useful information into headings or normal body paragraphs. Keep the sample-data disclosure as body copy below the screen heading, never as an eyebrow.

### Type and spacing

Archivo at width 62% and weight 900 is the display face. Set the font's width axis, not a horizontal transform on rendered text. Archivo regular at width 100% is the UI face. The [Google Fonts Archivo metadata](https://raw.githubusercontent.com/google/fonts/main/ofl/archivo/METADATA.pb) confirms width 62–125 and weight 100–900. Do not use a handwritten typeface for words, including headings, notes, captions, or callouts. Use normal Archivo for all text. Hand-drawn circles, underlines, arrows, and scribbles may use decorative SVG strokes. Bundle licensed font files and notices during approved implementation; no runtime font download.

These are proposed base sizes, in pt on Apple platforms and sp on Android. They scale with the user's text settings. They are not fixed-size containers.

| Role | Phone | Mac window / popover | Watch app | Widget |
| --- | --- | --- | --- | --- |
| Window percentage, Archivo 900, width 62 | 32 on the graph list; 56 in details | 32 / 32 | 36 | 36 small; 44 medium or large |
| Screen heading, same display face | 32 | 32 / 24 | 24 | 20 when space permits |
| Section heading, Archivo regular | 20 | 18 / 15 | 17 | 16 |
| UI body, Archivo regular | 17 | 14 / 13 | 16 | 14 |
| Metadata, Archivo regular | 14 | 12 / 12 | 14 | 12 |

OS-owned menus, navigation chrome, complication text, and permission dialogs retain their native fonts. Use native numerals in an extension if its rendering API cannot support Archivo reliably. At accessibility sizes, stack labels, allow vertical growth, and replace condensed headings with regular-width Archivo if needed. Never shrink a reset time to fit a fixed row.

Use an 8-unit spacing rhythm: 16-unit phone margins, 24-unit major section gaps, and 8-unit label gaps. Start the Mac popover at its existing 320 pt width. Confirm it with large text before changing its width. Corners and control sizes follow the platform; the luggage tag is the one deliberately unusual shape.

### Every limit gets a graph

On phone, show every reported window of the selected provider on the main Usage screen: session, weekly, and model-specific limits. Mac instead shows every enabled provider together, as required below. Each limit has its own labelled number and graph at equal visual priority. Do not hide other windows behind compact percentage-only rows or require a tap to see their history. Vertical scrolling is acceptable. Do not sum allowances or assume every provider has a five-hour window.

Remove segmented meters and other usage progress bars. The graph is the usage instrument. Use a continuous actual-history line with no smoothing, a dashed projection, and a dotted even-pace reference with a text legend. Uncontained graphs use black strokes on white and white strokes on black. Graph-led content never gains a filled stat surface. The comparison screen is the sole graph-container exception. Show reported values above 100% honestly and expand the graph scale to include them. A missing history shows "Not enough history", never a fabricated trend or zero reading.

Keep Remaining / Used only in Settings > Appearance as one shared preference. Do not show the switch on main Usage screens, popovers, or limit drawers. It changes every window's value, graph, axes, prediction, and accessibility summary together. Preserve that setting across provider changes, drawer presentation, refresh, and navigation. Reuse the existing shared `barMode` setting during implementation. Removing the saved bars renderer needs an explicit migration to graphs while preserving the selected provider and value mode; do not silently reset other preferences.

Use the exact provider-logo vector paths already shipped in `Android/app/src/main/res/drawable/provider_*.xml`, matching `Shared/ProviderLogo.swift`. The pinned switcher shows those marks with accessible provider names, not text pills. The bottom Usage and Settings tabs each have an icon, label, and clear selected state at the bottom edge, following the current app's gauge and gear tabs.

A time-range switch offers 24h, 7 days, 30 days, and All time only inside the separate API cost, credits and tokens pop-up drawer, reached from its own button on Usage or from Settings. It changes that drawer's history and totals. It never appears on quota graphs, main screens, widgets, or Settings. Quota histories retain their window-specific scale. Label the selected range and show unavailable history honestly. The prototype uses explicit demonstration series, not live cost or history calculations.

Tapping any limit or the next-limit notice opens a native bottom sheet or drawer over the current Usage screen. Limit drawers contain plan-usage details only. Keep API credit costs, token counts, and their graphs in a separate API cost and tokens drawer, opened by its own labelled button on Usage. No monetary or token numbers appear beside plan allowances or in limit drawers. The API drawer shows its breakdown immediately, without an additional disclosure or button. Keep reset time, current versus even pace, recorded history, freshness, and the existing prediction explanation there. Make clear that provider-level product activity is not a share of the selected allowance, and API-rate estimates are not actual billed spend. Done, Escape, and native dismissal return to the same provider, scroll position, and mode. Detail presentations never push a new page. The prototype's indexed drawer routes are screenshot entry points that render the dashboard underneath the drawer.

Keep the existing next-limit warning only when the current calculation warrants it. Use a filled alert without a coloured left stripe. State the provider and window. Keep freshness and a short reset summary readable on the main graph cards; the drawer contains the fuller explanation. Cached or unavailable data takes priority over a pace claim. Use text and graph patterns so colour never carries meaning alone.

Widgets, watch apps, complications, and tiles keep readable values where recorded history or space does not support a graph. Do not invent a chart or add networking for decoration. Native circular gauges are platform exceptions, not segmented progress bars.

### Actions and detail presentation

Back is top-left navigation, using a chevron and "Back" or the native platform control. Never put Back in a bottom action row. Each screen has at most one primary action, with ink fill and white text, pinned full-width at the bottom outside scrolling content. Secondary actions such as Cancel are plain text or outline-free ghost controls. Button labels stay on one line, including "Confirm pairing". Keep the existing provider selector and Usage/Settings tabs pinned at the bottom of Usage. Sheets have their own pinned Done action. The safe area remains clear and focused controls stay reachable at large text sizes.

If an existing list allows reordering, keep its drag handle and native gesture. Never replace it with up and down arrows or add a new reorder system just for the redesign. Provider selection is a selection action, not reordering.

### Dark mode, contrast, and access

Keep the dark content ground `#111111`, white text, amber fills, and black text on those fills. Avoid tinting the whole screen amber. System-controlled watch faces, tinted widgets, always-on displays, menu bars, and HA themes are documented exceptions to exact ground colours.

The following opaque sRGB ratios were calculated with the WCAG relative-luminance formula. They are rounded for display, not for pass decisions.

| Pair | Ratio | Decision |
| --- | --- | --- |
| Black `#111111` on white | 18.88:1 | Body and display text |
| Black on amber | 10.31:1 | Buttons, tags, icon glyph |
| White on amber | 1.83:1 | Reject text |
| Black on lime | 12.99:1 | Optional connected chip |
| White on cobalt | 8.71:1 | Cobalt button if used; cobalt links on white also pass |
| Cobalt on black | 2.17:1 | Reject essential text and focus outlines |
| Pink on white | 3.50:1 | Decorative ring; reject small text |
| Pink on black | 5.39:1 | AA contrast alone does not approve pink text fills. Keep pink decorative; primary buttons are ink with white text |

Target at least 4.5:1 for normal text and 3:1 for qualifying large text under [WCAG contrast guidance](https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html). Target 3:1 for essential control outlines and chart marks. Recheck composited colours, disabled states, and system tinting during implementation. The table proves these pairs only, not a complete UI.

Give each instrument a combined spoken summary, for example "Claude, weekly limit, 68 percent used, resets in two days, cached ten minutes ago". Make chart data available as text. Preserve focus order, switch access, VoiceOver and TalkBack actions, and keyboard navigation. Proposed minimum touch areas are 44 pt on Apple and 48 dp on Android; inspect cramped watch layouts separately. Test 200% text scaling, bold text, increased contrast, long provider labels, and reduced motion. Values must remain readable without a chart.

### Motion

Animate a user-triggered graph mode change or number flip for 300–500 ms. A beta tag may swing once when onboarding finishes. Keep the surrounding layout still. Do not replay flourishes on background refresh, shift controls under a pointer, or animate a countdown every second. Reduced motion uses an immediate change or short opacity transition. Widgets, complications, tiles, and always-on screens use static states and platform refresh budgets.

## Proposed screens by platform

### macOS menu bar and window

**Hard requirement from Sahil, 5 December 2026: both the Mac popover and main window show all enabled providers at once. No per-provider tabs or exclusive provider selector.** Users must be able to compare providers without switching tabs. Show each provider's reported limits and freshness or unavailable status together; scrolling is acceptable when needed. The prototype's Mac provider tabs are superseded and are not an implementation reference.

Keep useful live quota information and the combined/separate setting for existing users. Use compact numeric readouts in the prototype instead of progress-bar stacks. Add the new gauge as the app-identification glyph and as the empty-state icon. Do not replace useful live quota information with a decorative app tile. The menu-bar version is monochrome and contains no "S." stamp.

In the popover, use a 24 pt display title, a labelled connection pill, the Settings value preference, and a graph for each reported window. Clicking a limit opens its detail drawer over the popover. Keep provider groups in a stable order and preserve scroll position on background refresh. Keep refresh, open-window, and Settings actions reachable in a fixed footer, plus the existing offline/start-companion recovery.

The main window lists all enabled providers and their limit graphs together, using the value preference from Settings. Machine management remains reachable. An API costs and tokens button opens a separate drawer containing monetary and token figures and their history; plan-limit drawers contain only allowance details. Do not present API-rate cost as actual billed spend. Use the shared About and Settings structure below, with Mac-only companion and menu-bar controls.

Retain AppKit status items, native menus, keyboard shortcuts, window behaviour, login-item controls, and macOS Settings access. Use exact white or black in owned content; let macOS draw window frames and menu materials.

### iPhone

Keep Usage and Settings tabs and the pinned provider selector. Usage shows the provider, the Settings value preference, and a graph with its value for every reported session, weekly, and model limit. No progress bars or percentage-only secondary-window rows remain. Tapping a graph opens the existing detail-sheet interaction with reset, pace, history, and prediction information. Keep the next-limit notice above the graphs only when the existing projection warrants it. Make the provider and window explicit in the notice.

Keep pull-to-refresh, the refresh button, navigation stacks, safe areas, native sheets, scanner permissions, sharing, pairing confirmation, and biometric prompts. The UI must preserve the existing fold-avoidance behaviour without redesigning hardware-specific navigation here. Allow a narrow layout to stack graph labels and values. Sample data has a persistent text label on every relevant screen; it never implies a live connection.

Onboarding uses the shared sequence below. All content grounds become white or black, including owned Settings content. Amber buttons have black labels; plain links are cobalt on white and white on dark.

### Apple Watch

Keep the provider list. Details open over it rather than pushing a replacement page. Give the selected provider's first instrument a 36 pt value without a segmented progress bar. Keep other providers as compact rows; show every window in provider detail. Do not add a phone-sized history chart. The status row includes sync age, sample-data status, or "Open Meterkat on iPhone" as appropriate.

Use white text on `#111111` in owned app content. Preserve Digital Crown scrolling, native navigation and focus behaviour, and the phone-sync model. Use the standard About contents and order, with watch-native scrolling and links. Keep account management on the paired phone. Watch settings contain only applicable options, not disabled copies of phone controls. Complications follow the widget rules below.

### Android phone and Wear OS

The phone uses the same all-window graphs, shared Remaining / Used setting, uncontained content, and bottom drawers as iPhone. Keep Compose, Material navigation, predictive back, system insets, native switches, scanner and permission flows, biometric protection, updater, and device revocation. Use native sheets for details. Migrate the old bars renderer explicitly to graphs, preserving the shared used/remaining preference and provider selection.

Propose the fixed brand palette as the default. If wallpaper-based colours remain an option, label it "Use system colours" and explain that the option changes app accents. Keep primary data instruments amber where the user has not explicitly chosen system recolouring. This preference decision needs Sahil's agreement because a current display option exists.

Wear OS uses the Watch type scale, dark ground, and one primary usage value without a progress bar. Keep phone attachment, cached-state messages, round-screen insets, rotary scrolling, tile selection, complications, and update recovery. The tile shows one chosen window with a value, reset, and timestamp or cached label. It does not run a looping dial animation. Use system typography in tile and complication layouts where custom-font support is insufficient.

### Home Assistant

Replace the integration's brand PNGs with the gauge identity after artwork approval. Keep `mdi:gauge` and native status icons. The config flow remains HA's own form with its translations and error messages. Keep entity unique IDs, attributes, history, and automations intact.

Offer a documented dashboard recipe later: a native gauge for one selected used sensor, a small history graph, and a status or problem tile. Use amber where card configuration allows it, with explicit units and entity names. Do not promise an identical Archivo layout or force a global theme. White and black examples can show the brand direction, while the user's HA theme owns the actual page. A custom frontend card is outside this plan and requires separate approval. HA's integration information and configuration screens substitute for shared About and Settings.

### Widgets and complications

| Placement | Proposed treatment and native exception |
| --- | --- |
| Apple small Usage Limit | One 36 pt number, provider/window label, and reset or cache age. No progress bar or invented chart. |
| Apple small Provider Limits | One leading number with compact remaining-window rows. Never hide which window owns the leading value. |
| Apple medium Usage Overview | One selected primary number, compact other-provider values, and a small chart only if layout and available history allow it. |
| Apple large All Limits | Primary instrument and a compact list of all windows with reset times. Preserve access to every provider. |
| iPhone accessories | Circular gauge, rectangular labelled value, or inline value and reset. Use system tinting, typography, and background. No stamp, hand note, or forced amber. |
| Watch complications | Preserve circular, corner, rectangular, and inline families and intent selection. Use a native static gauge or labelled value appropriate to the family, with spoken units. Respect the watch-face tint and always-on rendering. |
| macOS widgets | Reuse the Apple home-widget design and shared views. Respect desktop vibrancy and the user's monochrome/tinted mode. Keep the configured window and deep link. |
| Android home widgets | Keep all four existing widget identities, resizing, and configuration. Use one primary number without a progress bar, white or black ground in full-colour mode, readable fallback text, and refresh/configuration actions. Keep the stat and its labels uncontained; do not add an amber background panel. Custom type may need static numeric artwork; keep live text for accessibility and never rasterise the whole widget. |
| Wear tile and complications | Compact value and explicit provider/window, without a progress bar. Honour system colour and ambient limits. Keep phone-sync freshness visible. |

No extension displays a fake chart if its stored payload lacks history. Do not add networking or expand watch payloads just to decorate a widget. Background refresh and OS tinting take priority over exact colour matching.

## Shared About, Settings, onboarding, and support

Shared screens use the same information order, labels, spacing rhythm, marks, and colour roles across Sahil's apps. Native navigation and the available capabilities differ. This document defines the Meterkat instance; it does not authorise changes in other repositories or a new shared UI service.

Reach About from Settings on every app. Use the same contents in this order:

1. App icon and name.
2. Version and build.
3. One plain sentence: "Tracks your AI plan usage."
4. "Made by Sahil Saleem", linked to `https://sahilsaleem.com`.
5. Privacy policy, linked to the public `docs/privacy.md` in this repository.
6. Send feedback, using `mailto:hello@sahilsaleem.com`, never a phone number.
7. Open-source licences.
8. The GitHub mark and an outward arrow, linked to the public `SahilUX/meterkat` repository.

Meterkat may also link to `https://pay.ziina.com/sahil` after these standard rows on non-iOS platforms. Never include Ziina in an iOS build. The prototype also omits it from Apple Watch. The Mac, Android, and Wear About proofs include it. Placement is a review decision; the iOS exclusion is a requirement.

Keep the current explanation that provider credentials remain on the companion computer in help or below the standard About contents. Pairing credentials remain private. Never include them in diagnostic previews, screenshots, or support exports. Acknowledgements use Archivo for UI text; retain the approved icon artwork exactly.

Settings uses this order on phone and desktop:

| Section | Meterkat content |
| --- | --- |
| Connection | Clients or machines, default client, pairing, routes, status, last update, and device management. Mac also has companion install/start/update controls. |
| Providers and alerts | Provider visibility, per-provider notifications, and current account status. Preserve existing alert semantics. |
| Appearance and usage | The shared Remaining / Used graph mode, supported theme preference, and widget guidance. Mac adds menu-bar visibility, combined/separate readouts, and logo/colour options. |
| Platform | Mac login behaviour; Android update and biometric controls; phone-specific notification permissions. Show only supported rows. |
| Help and About | Setup guide, sample data, skill export, privacy, support, versions, and About. |

Use a single-column list on phone and a native Settings window on Mac. A common header has the title and a small amber gauge. Do not put a giant percentage on a settings screen. Destructive revoke/remove actions retain native confirmation and clear consequences.

Onboarding has a consistent sequence: introduce the instrument, explain where data stays, set up or choose a companion, pair with confirmation, then show the first reading. Keep "Try with sample data" accessible before pairing. Mac substitutes local companion setup for scanning. Watches direct the user to the paired phone. A normal Archivo body sentence can say "your numbers stay yours" only beside an accurate privacy explanation; it must not imply there is no provider communication.

Support uses the linked creator name and plain help rows. No paywall is introduced by this redesign. If Sahil later chooses paid features or donations, use the family layout with a short offer, explicit price and terms, native purchase controls, and restore/manage actions where applicable. That commercial decision is outside this approval.

## Gauge icon and export plan

The approved icon is the existing Meterkat SVG from Sahil's personal site, `public/icons/apps/meterkat.svg`. The prototype embeds that SVG unchanged. It has an amber `#FFB000` rounded tile, a black `#111111` semicircular arc, one needle and a circular hub, no tick marks, and a small handwritten black "S." at bottom-right. Do not substitute the older gauge or add a meerkat, pink ring, beta tag, or signature line.

Keep the approved SVG as the vector master. Its "S." is outlined vector artwork and needs no embedded font. Any platform conversion must preserve the approved appearance. Supply a 1024 × 1024 review PNG and light, dark, and monochrome proofs during approved implementation. Preserve amber for the normal tile in both themes. A black tile with an amber glyph is a separate, unapproved dark alternative. OS-requested tinting may replace those colours. Watch masking and optical changes require a separate proof rather than an unreviewed change to the master.

The following is an export and inspection checklist. The active SDK and its asset validation decide the required slots at implementation time, particularly for watch sizes.

| Target | Deliverables and sizes |
| --- | --- |
| iPhone and other Apple app targets | Update the existing `Icon/AppIcon.icon` layers, not hand-edited generated projects. Use an unmasked square master. Keep 1024 px marketing artwork. For any fallback raster catalog, cover 20, 29, 40, and 60 pt iPhone slots at the required 2× and 3× scales, plus any slots required by the target's device families. |
| macOS Dock, Finder, and app switcher | Same gauge and mark in Icon Composer. Inspect at 16, 32, 128, 256, and 512 pt, including 2× outputs up to 1024 px. Let the system mask the shape. |
| Apple Watch launcher | Use a square source that tolerates the circular system mask. Inspect 40–54 pt launcher proofs at 2× and the 1024 px store master; generate actual slots from the target SDK. Move the "S." inward so it survives the circle. If unreadable, bring an optical simplification to Sahil rather than silently dropping his mark. |
| Android phone and Wear launcher | Separate amber background and black vector foreground. Use a 108 × 108 dp adaptive canvas and keep both gauge and "S." within the central 66 × 66 dp safe region. Test round and squircle masks. Supply a separate monochrome silhouette, not the filled amber square, for themed icons. Export legacy 48, 72, 96, 144, and 192 px icons and a 512 px store proof. Inspect Wear's round launcher too. |
| macOS menu bar | Gauge-only template image, 18 pt high to match the existing renderer, with 18 px and 36 px raster proofs at 1× and 2×. Black alpha artwork lets macOS supply the ink. No amber tile or "S." at this size. Preserve live usage stacks as described above. |
| Notifications and complications | Separate monochrome gauge with strokes that survive small rendering. Use Android's small-notification silhouette and Apple/Wear family constraints. Never send the full tile as a notification mask. |
| Home Assistant | Replace `brand/icon.png`, `icon@2x.png`, `dark_icon.png`, and `dark_icon@2x.png`; retain the filenames. Propose 256 px and 512 px exports, then verify integration-brand requirements. Inspect both themes. |

[Apple's icon guidance](https://developer.apple.com/design/human-interface-guidelines/app-icons.md) describes layered Icon Composer assets and system masking. [Android's adaptive-icon guidance](https://developer.android.com/develop/ui/compose/system/icon_design_adaptive) defines the layers and safe region. Export proof sizes above are a review set, not a claim that every listed platform consumes every raster file.

Check the icon at actual display size, in light/dark/tinted appearances, with circular cropping, and at low resolution. Review the "S." separately. Its small size is the main legibility risk.

## Phases and effort

An agent-hour is one hour of active implementation, review, or test work. These ranges are planning estimates, not elapsed dates. They exclude Sahil's review time, platform artwork conversion, store review, and release coordination. Work can be split by platform after approval; existing data contracts stay shared.

| Phase | Proposed work and exit evidence | Agent-hours |
| --- | --- | --- |
| 0. Agree the design | Use this steer and the recommended defaults below. Polish the implementation rather than copying the prototype. Wait for an explicit implementation go; individual decision tags do not need another approval round. | 3–5 |
| 1. Prove the visual system | After go, create tokens, licensed font assets, component proofs, icon exports, and the shared-screen specification. Review light/dark, large text, condensed numerals, and monochrome proofs before broad adoption. | 8–12 |
| 2. macOS | Menu-bar glyph and existing stacks, popover, main window, Settings/About, and local setup. Native build and keyboard/accessibility checks. | 12–18 |
| 3. iPhone | Usage instrument and details, provider selection, shared screens, onboarding, pairing, alerts, and sample states. Build and SharedTests, then simulator checks. | 14–20 |
| 4. Android phone | Compose tokens and screens, native flows, adaptive and notification icons, update screens, and preserved preferences. Unit tests, lint, build, and emulator checks. | 14–20 |
| 5. Widgets and wearables | Apple shared widget views, Watch app and complications, Android widgets and previews, Wear app, tile, and complications. Validate every existing family and configuration. | 18–28 |
| 6. Home Assistant | Brand assets and native dashboard recipe. Validate config flow, translations, entity continuity, and both example themes. No custom frontend card. | 3–5 |
| 7. Regression and release preparation | Cross-platform state/accessibility matrix, installed-build continuity, visual review, and release checklist. Sahil coordinates real-device tests and authorises release separately. | 10–16 |
| Total | Includes phased review and regression work. | 82–124 |

Phases 2–4 can proceed independently once phase 1 is accepted. Phase 5 follows the approved phone and desktop instruments. Phase 6 can run independently. Do not release one platform with changed data assumptions before its paired clients are validated.

For approved implementation, run the repository's applicable real paths: companion unittest discovery if companion behaviour changes; SharedTests for `Shared/`; Mac and iPhone/Watch builds; Android `testDebugUnitTest lintDebug assembleDebug`; and the Python 3.14 HA suite for integration changes. Validate Watch App Group and Wear Data Layer delivery, widget configuration/deep links, and cache age with real payloads. Real-device checks and distribution require Sahil's coordination. This document does not authorise installs or releases.

Use a state matrix across affected screens: live, loading, offline with cache, stale provider, signed out, no plan, no windows, no history, reached limit, reset passed, sample data, and long labels. Include 0%, 100%, reported values above 100%, and both used/remaining modes. Test refresh without focus loss and preference continuity across an app update. Acceptance requires readable data in full colour and monochrome, not just a polished happy-path screen.

## Recommended defaults and risks

Take the recommended default on each decision tag and improve the finish beyond the prototype. These defaults guide the lead once implementation is authorised; they do not require another round of design sign-off.

- Provider layout: all enabled providers together in both Mac popover and window, with no provider tabs. This is Sahil's hard requirement. Phone may keep its provider selector.
- Usage and card treatment: graphs for limits, Used/Remaining in Settings, separate API costs and tokens drawer, and no containers on graph or image tiles. Choose the uncontained option on the card comparison.
- About: the standard contents reached from Settings. Place Ziina after the standard rows on supported non-iOS platforms and omit it in iOS.
- Android colours: keep the existing optional system-colour preference, with the brand palette as the default for new users.
- Icon: use the approved amber master in both themes. Keep native optical adjustments small and prove their legibility instead of adding a new dark variant.
- Platform exceptions: prefer native navigation, system chrome, widget tinting, complications, and HA controls where those improve usability.
- Updates: prefer one clear update-ready message and one confirmation for app and companion, with separate component status and recovery. Prove the update mechanics during implementation.
- Phase order and effort: use the proposed sequence as a starting point and adjust it as implementation reveals better choices. The estimates are planning guidance, not a fixed scope.

| Risk | Response and evidence needed |
| --- | --- |
| Dense percentages and condensed type become hard to read | Proof real provider labels and three-digit values with Archivo at 62%. Test at large text sizes; use regular width when required. Font rendering and bundled file support are unproven until implementation. |
| Amber disappears on white; pink looks like an alert | Use contrasting graph strokes on the content ground and black text on necessary amber surfaces. Reserve pink for authorship. Test rendered contrast, not just palette swatches. |
| A more urgent allowance is overlooked | Keep the next-limit notice and a visible graph for every reported window. Always label the provider and window. Do not auto-switch selection during refresh. |
| New styling changes the meaning of used, remaining, or pace | Reuse existing calculations, reset times, and prediction uncertainty. Test both modes and unavailable data against the same fixtures. |
| Custom fonts or artwork fail in widgets and tiles | Keep native text fallbacks, static values or supported native gauges, spoken summaries, and current timeline budgets. No new polling to support animation. |
| Tiny "S." clips or becomes noise | Review circular and adaptive masks at actual size. Obtain approval for any simplified optical variant. The approved master exists; platform optical adjustments still need review. |
| Shared screens drift across apps | Keep the information order and component specification stable, then apply separately in each app's repo. No cross-repo implementation is part of this task. |
| HA cannot match app typography and geometry | Accept native forms and user themes. Ship brand assets and a native card recipe; seek separate approval for a custom card. |
| Beta users lose configuration or device access | Keep IDs, stored tokens, widget kinds, and preference keys. Test upgrading a paired installation. Any unavoidable migration gets its own design review. |
| Scope expands into billing, networking, or a release | Keep this a visual redesign. Separate commercial choices, API changes, and release authorisation from the design decision. |

This proposal has source and arithmetic checks only. Device appearance, font rendering, and release readiness remain unproven until the approved implementation runs through those checks.
