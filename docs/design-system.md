# Meterkat design system (2026)

The build spec every client follows. It refines `docs/redesign-2026.md` (the steer) with the lead's decisions from `docs/redesign-2026-plan.md`. Where the two disagree, this file wins.

## Colour

The UI has one accent, amber. Provider logo colours are the only exception; they do not colour text, headings, graphs, or controls.

| Token | Light | Dark | Use |
|---|---|---|---|
| `ground` | `#FFFFFF` | `#111111` | Every owned content background. Never cream, off-white or grey grouped backgrounds. |
| `ink` | `#111111` | `#FFFFFF` | Text, graph strokes, icons, primary button fill. |
| `inkSecondary` | `#5C5C5C` | `#A3A3A3` | Metadata, axis labels, captions. Both pass 4.5:1 on their ground. |
| `inkFaint` | `#111111` at 10% | `#FFFFFF` at 14% | Graph gridlines and baselines only. Never an outline around a box. |
| `amber` | `#FFB000` | `#FFB000` | Selected provider, the selected navigation item on the Mac (sidebar, Settings tab row; ink text), alert and notice fills, the "now" point on graphs, the area under the actual line (28% light, 34% dark), the app icon. |
| `onAmber` | `#111111` | `#111111` | Text and icons on amber. White on amber is forbidden. |
| `surface` | `#F2F2F2` | `#1E1E1E` | Apple control wells and tracks, and the preserved Mac sidebar panel. |
| `raised` | `#FFFFFF` | `#1E1E1E` | Apple sheets and dialogs. |
| `danger` | `#C8102E` | `#FF6B7D` | Destructive controls, with white content in light mode and ink content in dark mode. |

Rules:

- Body text stays ink. Native iOS and Android navigation uses amber tint under the 11 December decision.
- Content has no box, so it gets no outline of any weight.
- No coloured left stripe on anything.
- Provider tints are no longer used for text, headings or graph lines. Provider logos use their brand colours, with light and dark variants that pass 3:1 against the ground. Monochrome marks stay in ink. A selected logo is ink on its amber square. Provider logos sit only on `ground`, never on `surface` (Claude's coral is 2.79:1 on `#F2F2F2`). Full-colour widgets use the same colours; system-accented and tinted widgets keep system tinting.
- Standard About links are plain ink rows. Custom fields and controls use the standard focus ring, on the Mac's sidebar and Settings tabs too.
- Status:
  - Error: text plus an SF Symbol or Material icon in ink, never colour alone.
  - Warning: an amber fill with ink text.
  - Connected: an amber dot and the word "Connected".

## Type

The fonts are static Archivo cuts in `Shared/Fonts/` (Apple) and `res/font/` (Android, Wear). `scripts/make-fonts.py` makes them. The licence is `Shared/Fonts/OFL.txt`.

| Role | Face | Phone | Mac window / popover | Watch | Widget |
|---|---|---|---|---|---|
| `number` (window %) | ArchivoExtraCondensed-Black | 40 on graph list, 96 in detail | 36 / 30 | 36 | 36 small, 44 medium/large |
| `title` (screen heading) | ArchivoExtraCondensed-Black | 44 on pages, 28 in sheets | 32 / 24 | 24 | 20 |
| `section` | Archivo-SemiBold | 15 | 17 / 15 | 17 | 15 |
| `body` | Archivo-Regular | 16 | 14 / 13 | 16 | 14 |
| `label` (buttons, row titles) | Archivo-Medium | 17 | 14 / 13 | 16 | 14 |
| `meta` | Archivo-Regular | 14 | 12 / 11 | 14 | 12 |

- Every size scales with Dynamic Type or `sp`, using `relativeTo:` the nearest text style on Apple.
- Numbers use tabular figures (`.monospacedDigit()` or `fontFeatureSettings = "tnum"`).
- At accessibility sizes, the condensed `title` falls back to Archivo-SemiBold so long words fit.
- OS chrome keeps the system font: menus, navigation bar titles the system draws, alerts, complications and tiles.
- There are no eyebrows, no uppercase decorative labels and no handwritten faces.

## Spacing and shape

- The base unit is 8: phone margins 16, gaps between major sections 24, label gaps 8.
- Corners follow the platform. Amber notices and selected-provider chips use a 12 pt continuous corner. Primary buttons use the platform's large button shape.
- Grouping comes from whitespace and type. Lists have no dividers unless the platform list supplies them.

## The usage graph

This is the instrument for every window, on every surface large enough for a graph. Widgets that are too small, complications and tiles show the number alone.

- **Layout:**
  - The header row has the window name (`section`) on the left and the value (`number`) on the right, baseline-aligned.
  - The chart sits under the header with no container, background or border.
  - Under the chart is one `meta` line: "Resets Sun 09:00 · in 3d 21h", then freshness when it is stale or cached.
- **Plot:**
  - **Actual:** a solid ink line, 2.5 pt with round joins and no smoothing, over an amber area fill.
  - **Projection:** a dashed ink line, 1.5 pt, dash pattern [5, 4].
  - **Even pace:** a dotted `inkSecondary` line, 1.5 pt, dash pattern [0.5, 4] with round caps.
  - **Now:** an amber circle with radius 4.5 and a 2 pt ink ring.
  - **Gridlines:** 0% and 100% only, in `inkFaint`. Axis labels in `meta`: "100%" and "0%" on the leading edge, and the window start, "Now" and the reset time along the bottom.
- **Over 100%:**
  - The y scale grows to include the highest value. The 100% line is labelled "Limit".
  - The stretch past the limit is drawn in the same ink. A projection stops rising at the limit and stays there until the reset. Colour never carries the meaning on its own.
- **Remaining mode:** the plot flips so it runs from 100% down to 0%. The value shows remaining, and the spoken summary says "remaining".
- **Edge cases:**
  - No history: show the `meta` text "Not enough history yet" in place of the chart, at the same height. Never draw a flat zero.
  - Reset passed: "This window has reset. Pull to refresh."
- **Legend:** shown once per screen, not per graph, as "Solid: so far · Dashed: forecast · Dotted: even pace", in `meta`.
- **Accessibility:** each graph is one element whose label is the spoken summary, for example "Claude, weekly limit, 68 percent used, resets in 3 days, updated 10 minutes ago". On Apple, chart data is exposed through `accessibilityChartDescriptor`.
- **Interaction:** tapping or clicking the graph or its header opens that window's detail sheet. On the Mac, hovering over the plot reads past values, and so does a press-and-drag sideways, with a light trackpad tick per step and a stronger one at Now. Nothing ticks when the pointer enters a graph, or when the page scrolls or the data refreshes under a still pointer. With the graph focused, Left and Right read values in steps of 1% of it (10% with Shift), Home and End go to its ends, and Escape stops reading.

There are no progress bars or segmented meters anywhere. The `UsageStyle` bars/graphs choice is gone, and saved `bars` migrates once to graphs (see Migration).

## Components

- **Screen header:**
  - The `title` "Meterkat" or a screen name. On phone, the selected provider's name sits under it in `section`.
  - Sample data adds the body line "Sample data. Pair a computer to see yours." under the header on every screen that shows data.
- **Provider selector** (phone only; on iPhone Duo it sits in the right-hand vertical bar instead, as a scrolling column above the tabs, in every pose where that bar exists):
  - A row of provider logos, 44 pt targets, pinned above the tab bar.
  - The selected logo sits on an amber rounded square with an ink logo. The others use their brand colours with no capsules.
  - Each logo carries its provider name as its accessible label.
- **Next-limit notice:** an amber filled block with ink text, a 12 pt corner, 16 pt padding and no stripe. It names the provider and window, for example "Claude session will run out before it resets, around 13:20." Tapping it opens that window's detail.
- **Primary button:** an ink fill with `ground`-coloured text on one line, full width and pinned at the bottom (bottom-trailing in Mac windows and sheets). There is at most one per screen, and only flows and forms have one.
- **Secondary action:** plain `label` text in ink, with no outline, fill or box.
- **Edit icon:** a pen beside the thing it changes, for example the rename pen beside a client's name. 44 pt target, accessible label "Rename <name>".
- **Destructive button:** a `danger` fill with white text and a trash icon, alone at the very bottom of the page, and a confirmation naming the thing ("Remove Studio Mac?") before it acts. At most one per page; a second destructive action moves one level deeper. On an iPhone page inside the tab bar it is pinned above the bar (`pinnedDestructiveAction`), never a last list row that the floating bar covers; in a sheet it is the last row (`DestructiveRow`). Apple: `DestructiveAction` in `Shared/Brand.swift`. Android: `DestructiveAction` in `ui/Components.kt`.
- **Add:** a + icon at the top right of a list page (the Duo's side bar on iPhone Duo, the window header on the Mac).
- **Connection status:**
  - Live: an amber dot and "Connected".
  - Cached: "Cached · 12 min ago" in `inkSecondary`.
  - Offline: "Can't reach the companion" in ink with an icon.
- **Detail sheet:**
  - Uses the native sheet: SwiftUI `.sheet` with medium and large detents on iPhone, a sheet or popover on Mac, `ModalBottomSheet` on Android.
  - Contents: the `number` at detail size, the full graph with axis labels, then the reset time, current pace against even pace, the prediction explanation and freshness.
  - A pinned Done button closes it.
  - No money or token figures appear here.
- **API costs and tokens sheet:**
  - Opened from its own labelled button ("API costs and tokens") at the end of a provider's graphs.
  - Holds the range switch (24h, 7 days, 30 days, All time), cost at API rates and token stats.
  - States in body text that these are estimates at API rates, not what was billed.

## Page rules

Every page follows section 1e, "Page rules", of the shared brand system in `SahilUX/sahilsaleem.com` (`docs/redesign/design.md`). Sahil's complaint about 2.8.2 was "it all looks like it gets the same priority. no cta. no hierarchy". In short:

1. **One CTA.** A flow or form (pair, save, continue) has one filled primary button pinned at the bottom. A list page has none; it adds an item with a + at the top right.
2. **Hierarchy.** One hero and a large `title`; main content at full weight; secondary information and actions in `meta` and `inkSecondary`, lower down or one level deeper. A page where everything has the same weight fails.
3. **Lists.** One roomy row per item: name, status, one line of detail. Details and actions live on the item's own page or a sheet, never inline. No swipe-only actions and no stacks of controls in a row.
4. **Actions by kind.** Edit is a pen beside the thing. Destructive actions are the red trash button alone at the bottom, then a confirmation. Neutral actions are plain text. Never a row of same-looking buttons.
5. **Brand colours only.** No "Use system colors" option anywhere. Light, Dark and System appearance are fine, since both themes are the brand palette.
6. **Brand styling for custom content**, with native navigation as specified below. iPhone pages lay out for iPhone Duo (`App/FoldAvoidance.swift`). One Settings entry point per app.

Clients, the reference page: Settings > Clients lists one row per client with + at the top right ("Pair a client"). A client's page has its name as the hero with the rename pen beside it, muted status, neutral actions as plain text (Devices or Get owner access, Edit connection, Test connection, Make default; Edit connection also holds Replace pairing) and "Remove client" alone at the bottom. Mac: Machines works the same way, and each paired device has its own page with "Revoke" at the bottom.

`docs/audit-2.8.3/index.html` has the before and after screenshots of the 2.8.3 audit.

## About (identical order everywhere)

1. App icon (approved amber gauge) and "Meterkat" in `title`.
2. "Version 2.7.0 (build 12)".
3. "Tracks your AI plan usage."
4. "Made by Sahil Saleem", linking to `https://sahilsaleem.com`.
5. "Privacy policy", linking to `https://sahilsaleem.com/apps/meterkat/privacy`.
6. "Send feedback", linking to `mailto:support@sahilsaleem.com?subject=Meterkat%20feedback`.
7. "Open-source licences", listing Archivo (OFL 1.1) and Meterkat itself (AGPL-3.0).
8. "Source code on GitHub ↗", linking to `https://github.com/SahilUX/meterkat`.
9. Android and Wear only: a tip link to `https://pay.ziina.com/sahil`. Android shows it as "Support my work ↗"; Wear keeps "Leave a tip ↗". Never in iOS, watchOS or Mac builds (the Mac's was removed in 2.8.3).

Below the list goes one body paragraph: "The companion sends each provider sign-in only to its own provider. Meterkat's apps only read usage numbers from it." On the Apple platforms a `meta` line follows it: "Meterkat is not affiliated with or endorsed by the AI providers it shows. Their names and logos belong to them."

## Settings order

1. Connection.
2. Providers and alerts.
3. Appearance: Remaining or Used, theme, and the Mac menu-bar options.
4. Platform: only the rows that apply.
5. Help and About.

The Remaining/Used switch lives only here.

## Migration (stored preferences)

- `barMode` (used or remaining) is kept exactly.
- `panelStyle`, or Android's equivalent bars/graphs preference: on first launch of the redesign, set it to graphs once and record the key `designMigration2026 = 1`.
- The selected provider, hidden providers, alert settings, pairing, widget kinds and intents are untouched.
- Android: `Use system colours` (wallpaper colours) was removed in 2.8.2. The app and widgets always use the brand palette, and a saved value is discarded.

## Icon

- `Icon/meterkat.svg` is the approved master: an amber `#FFB000` tile, an ink arc, one needle and a hub, and a small "S.".
- Platform exports keep it unchanged, except that the "S." moves inward where a circular mask would clip it.
- The menu bar uses the gauge only (arc, needle and hub) as a template image.
- A provider with several shown accounts has each one's number in a filled circle (`AccountBadge`): on the logo in the iPhone's provider bar, after the provider's name on the Mac. In the menu bar icon it stands beside the logo, 12 pt wide, with the digit cut out of the circle so a template image can show it. One account: no number, and nothing moves.

## Native navigation decision, 11 December 2026

The iPhone and iPad keep native TabView, navigation bars, and Back, with Meterkat accent tint. Android keeps Material NavigationBar and TopAppBar with the accent. The Mac sidebar and toolbar stay unchanged pending visual review, apart from their focus ring. Custom content controls follow the standard component reference. Shared sidebar colours and Mac type sizes are preserved so content work does not change Mac navigation.

On the Mac, Tab and Shift-Tab reach every control in reading order: the sidebar, the header, then the page. This works whether or not "Keyboard navigation" is on in macOS, which only gives standard buttons a Tab stop when it is on. Give a control `keyButtonStyle(_:ring:)` instead of `buttonStyle(_:)`, or `keyboardStop(…)` if it isn't a button, and its ring follows its shape. Rings show while the keyboard is in use and never after a click. Space presses the focused control, and so does Return, except in a sheet or detail with a default button (Done, Save): there Return presses that one, as macOS does. The arrow keys move inside the sidebar, the Settings tabs, segmented controls and lists of rows, and Option-Up and Option-Down reorder the providers in Settings. Escape stops a graph reading first, then closes sheets, popovers and a graph's detail, and focus goes back to what opened it.

A Mac page that scrolls has a rail in its left margin: short grey ticks 10 pt apart, one per section (`railSection(_:id:)` inside a `RailScrollView`). The current section's tick is longest and brightest and its neighbours taper off; with the pointer over the rail, the tick under it is the longest and a label names its section. A click or a drag jumps there. The rail is one keyboard stop, where Up, Down, Home and End jump, and VoiceOver adjusts it like a slider. The provider's API costs sheet has one too; a limit's detail, which has no titled sections, and the menu bar panel don't. It is hidden when the page fits, plays no haptics, and jumps without animation when Reduce Motion is on.

Custom field wells are at least 48 high with radius 12 and a visible label above. Switch tracks are 52 by 32. Segmented controls use a radius-14 track, 4 padding, 44-high choices, and radius-10 selection. Confirmations use a raised card up to 340 wide, radius 24, one filled action, and a separate Cancel. About uses a 96-point drawn tile and a licence sheet.

The colour table above records the Apple tokens retained for Mac navigation compatibility. Android custom controls use the updated standard surface and muted values. Native error alerts and the existing Mac System theme choice remain exceptions recorded in the audit.
