# Component audit status

The audit is incomplete. The screenshot index is evidence for visual review, not approval to merge.

## Decisions

- Keep iOS native TabView, navigation bar, and Back with Meterkat tint.
- Keep Android Material NavigationBar and TopAppBar with Meterkat tint.
- Keep the Mac sidebar and toolbar exactly as on main.
- Stop before opening a PR so Sahil can inspect the images through Luna.

## Changes verified by builds

- Apple inherited marketing version is 2.8.3, with build 11 unchanged.
- iOS primary and shared destructive buttons use capsule geometry and updated press states.
- iOS display and API cost choices use the shared custom segmented control.
- iOS sheets use a raised surface and radius 28.
- Shared About uses a 96-point icon, detail version text, roomier link targets, and updated spacing.
- The shared gauge tile includes the approved signature path unchanged on the 88-unit grid.
- Android buttons, switch colours, segment track, filled labelled fields, stacked scrollable confirmations, and About spacing were updated.

## Remaining differences

- iOS lists still have native separators and some rows do not meet the 72-point standard.
- Pair-client fields and Mac fields still use older underline or rounded-border treatments.
- Apple destructive confirmations still use the system confirmation dialog.
- Shared colour and typography tables still need a full comparison with section 1f. Changing shared tokens must preserve the Mac navigation decision.
- About licence presentation, link details, icon variants, and support-link rules need completion.
- Watch and Wear custom components need the remaining audit. Device tools offer no watchOS or Wear models, so their runtime screenshots cannot be produced through the available device interface.
- Paired-client, device-management, keyboard, large-text, and destructive-confirmation screenshot states are not covered by the current gallery.

## Checks

The iOS scheme build, Mac scheme build, SharedTests, Android testDebugUnitTest/lintDebug/assembleDebug, and companion unit tests passed. The iOS scheme includes Watch and widget build dependencies. No TestFlight upload or archive was run.

An independent second Codex review found three regressions. The Android field label and scrolling-dialog fixes remain. The Mac sidebar command finding became moot when the Mac navigation migration was reverted. That review did not approve the outstanding acceptance work.
