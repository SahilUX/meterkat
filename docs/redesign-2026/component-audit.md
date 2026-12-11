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
- Shared About uses a 96-point icon, detail version text, roomier link targets, and updated spacing.
- The shared gauge tile includes the approved signature path unchanged on the 88-unit grid.
- Android buttons, switch colours, segment track, filled labelled fields, stacked scrollable confirmations, and About spacing were updated.

## Remaining differences and verification

- Mac sidebar and toolbar remain unchanged. The shared `surface` and `inkSecondary` tokens also remain unchanged because the sidebar uses them. Matching their new spec values would change the protected Mac navigation.
- The existing Mac System / Light / Dark preference is retained to avoid changing behaviour. Section 1e calls for two choices, so that conflict needs a product decision.
- Error notifications such as skill-save, login-item, and revoke failures still use native alerts. Custom destructive confirmations now use the standard card on iOS and a window sheet on Mac.
- WatchOS and Wear OS device models are unavailable in the device tools. Their runtime screenshot coverage remains unavailable through that interface.
- Final screenshot coverage and dialog runtime verification are in progress. Current gallery images may be superseded by the final captures.

## Checks

The iOS scheme build, Mac scheme build, SharedTests, Android testDebugUnitTest/lintDebug/assembleDebug, and companion unit tests passed. The iOS scheme includes Watch and widget build dependencies. No TestFlight upload or archive was run.

An independent review found three regressions. The Android field label and scrolling-dialog fixes remain. The Mac sidebar command finding became moot when the Mac navigation migration was reverted. That review did not approve the outstanding acceptance work.

## Apple integration verification

The final Apple source at `c992c3d` passed SharedTests and both Apple scheme builds. Phone custom titles are 44 on pages and 28 in sheets, body text is 16, section headings are 15, and prominent numerals are 96. Mac type sizes remain unchanged.

On the isolated iPhone simulator, Cancel preserved the fake Studio Mac client. Confirm removed Studio Mac while Home server remained. Removing the second fixture returned the list to No clients yet. No real paired client was used. Final image regeneration is in progress after the type changes.
