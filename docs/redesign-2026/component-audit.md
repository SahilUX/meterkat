# Component audit status

The screenshot index is evidence for visual review, not approval to merge. Final captures and remaining exceptions are recorded below.

## Decisions

- Keep iOS native TabView, navigation bar, and Back with Meterkat tint.
- Keep Android Material NavigationBar and TopAppBar with Meterkat tint.
- Keep the Mac sidebar and toolbar exactly as on main.
- Keep changes on the feature branch pending visual review.

## Changes verified by builds

- Apple inherited marketing version is 2.8.3, with build 11 unchanged.
- iOS primary and shared destructive buttons use capsule geometry and updated press states.
- iOS display and API cost choices use the shared custom segmented control.
- iOS sheets use a raised surface and radius 28.
- Shared About uses a 96-point icon, detail version text, roomier link targets, plain external-link arrows, and a raised licence sheet.
- Apple custom fields use a 48-point filled box, radius 12, labels above, and a 3-point focus ring. Switches use a 52 by 32 amber track, with row-wide interaction.
- iOS lists have no row or section dividers. Item rows are at least 72 points and other rows at least 56. Mac custom content uses the shared field, button, switch and segment styles.
- The shared gauge tile includes the approved signature path unchanged on the 88-unit grid.
- Android buttons, switch colours, segment track, filled labelled fields, stacked scrollable confirmations, and About spacing were updated.

## Remaining differences and verification

- Mac sidebar and toolbar remain unchanged. The shared `surface` and `inkSecondary` tokens also remain unchanged because the sidebar uses them. Matching their new spec values would change the protected Mac navigation.
- The Mac System / Light / Dark preference stays. Section 1e calls for two choices, but Sahil decided on 12 December 2026 to keep all three, so this is a settled exception.
- Error notifications such as skill-save, login-item, and revoke failures still use native alerts. Custom destructive confirmations now use the standard card on iOS and a window sheet on Mac.
- The setup flow keeps its plain chevron Back, step label and Close header from main, in line with the native iOS Back decision.
- WatchOS and Wear OS device models are unavailable in the device tools. Their runtime screenshot coverage remains unavailable through that interface.
- The gallery contains viewport captures, not stitched full-page images. Scrollable content can continue below the image. Mac captures render real SwiftUI views offscreen; they do not prove native window chrome behaviour.

## Checks

The iOS scheme build, Mac scheme build, SharedTests, Android testDebugUnitTest/lintDebug/assembleDebug (rerun on the final branch on 12 December 2026), and companion unit tests passed. The iOS scheme includes Watch and widget build dependencies. No TestFlight upload or archive was run.

An independent review found three regressions. The Android field label and scrolling-dialog fixes remain. The Mac sidebar command finding became moot when the Mac navigation migration was reverted. That review did not approve the outstanding acceptance work.

## Apple integration verification

The final Apple source at `c992c3d` passed SharedTests and both Apple scheme builds. Phone custom titles are 44 on pages and 28 in sheets, body text is 16, section headings are 15, and prominent numerals are 96. Mac type sizes remain unchanged.

On the isolated iPhone simulator, Cancel preserved the fake Studio Mac client. Confirm removed Studio Mac while Home server remained. Removing the second fixture returned the list to No clients yet. No real paired client was used. All 52 final iOS images were inspected in light and dark, including the owner, device, sample dashboard, API-cost and setup pages. The device list shows its error state because the fixture points at a closed loopback address. The privacy arrow initially rendered as an emoji; it was corrected to text presentation and the affected images were refreshed. SharedTests and the iOS and Mac scheme builds passed again after that fix.

## Second independent review (12 December 2026)

A Claude Opus review of the full branch diff found no wire-format, secret or platform-availability problems, and confirmed that the Mac sidebar and toolbar files match main. Fixed from it:

- The custom confirmation ignores taps after the first, so a double tap on Remove can't run the action twice.
- iOS fields focus from taps on their padding only. Taps on the text go straight to the field, so cursor placement and selection work as before.
- The iOS detail sheet's large percentage scales down to fit instead of overflowing at large text sizes.
- Android list rows wrap the title to two lines and the detail to three, so last-active times and errors aren't cut off. The clients list shows the reachability mark again.
- The Android top bar title is announced as a heading again and ends with an ellipsis when long. The destructive button label ends with an ellipsis.

Not changed: the iOS marketing version is 2.8.3 on purpose (TASK-2026-00372). A double focus binding on the rename field was ruled out by the rename capture, which shows the field focused with the keyboard up.

After these fixes, SharedTests (270 tests), the iOS and Mac scheme builds, and Android testDebugUnitTest, lintDebug and assembleDebug passed. Checked on simulators afterwards: tapping a field's padding on iOS focuses it and opens the keyboard, and a populated Android clients list shows the amber reachability dot beside the client.

## Review fixes from Luna (12 December 2026)

- iOS Usage before pairing: "Pair your computer" is a heading at sheet-title size (28, condensed) under the hero mark again, so the page has one hero and one clear heading.
- Android Usage: "Exit sample data" is underlined again, as on main and on iOS, so it reads as a link.
- Android Clients with nothing paired uses the 1f.14 empty state: a 64 computer icon, "No clients yet" at sheet-title size, one sentence, and a pinned "Pair a client" button above the navigation bar. The + stays in the top bar. "Pair a client" opens the pairing sheet.

The affected captures (iOS dashboard, Android usage and clients, light and dark) were retaken and inspected. Android tests, lint and build and the iOS scheme build passed.

## PR review (12 December 2026)

The Claude Opus review of PR #80 approved it. Fixed from its notes: Return no longer confirms a destructive confirmation (Escape still cancels), and the VoiceOver escape gesture cancels the custom dialog. Left as recorded: the amber tint on native navigation (the 11 December decision), the Android field's TalkBack label, and the flat icon tile, which also shows in the Mac sidebar header and menu bar panel. The sidebar layout and navigation are unchanged.
