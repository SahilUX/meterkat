# App icon clearance

Run `python3 docs/app-icon/render.py` with Pillow, CairoSVG and libcairo
installed. `--output /tmp/meterkat-icons` also writes masked 1024 and 60 px
previews. The checker reads the actual Apple positions and Android vectors;
it fails below 3% signature clearance. The iOS mask path is from
[SahilUX/loophole](https://github.com/SahilUX/loophole/blob/main/docs/app-icon/ios-mask-1024.path).

The foreground scales around its centre; the background stays full-bleed.
iOS uses 0.88 and Watch uses 0.73. Mac retains its original bundle, including
its existing signature placement. Android phone and Wear use 0.52 on the
108 grid, with the signature in its canonical 88-grid position. The phone
splash has a separate drawable preserving its previous visual size.

Separate Apple bundles are intentional. Icon Composer accepted an experimental
`position-specializations` array with platform/value entries, but its rendered
exports did not apply those platform transforms. Explicit `position` values in
separate bundles do render correctly. `project.yml` selects each bundle.

For compiler previews, use Xcode's Icon Composer executable (the `ictool` in
`Developer/usr/bin` exposes a different interface):

```sh
"/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" \
  Icon/iOS/AppIcon.icon --export-image --output-file /tmp/ios.png \
  --platform iOS --rendition Default --width 1024 --height 1024 --scale 1
```

Use `Icon/watchOS/AppIcon.icon` with platform `watchOS`, and the original
`Icon/AppIcon.icon` with platform `macOS`. Check Default, Dark and tinted
renditions; positions are shared across appearances. Apply the corresponding
mask and inspect both 1024 and 60 px. Generated PNGs belong outside the repo.

Validated with unsigned Meterkat (iOS Simulator, including Watch),
MeterkatWatch (watchOS Simulator), and MeterkatMac builds. The actual 1024 px
AppIcon renditions were extracted from the built apps' Assets.car using
CoreUI's CUICatalog icon lookup and its image accessor. Each was masked and
inspected at 1024 and 60 px: the signature and dot remain whole. Mac's input
bundle is byte-for-byte unchanged. Android unit tests, lint and debug assembly
passed for phone and Wear. The splash drawable is byte-for-byte the former
phone foreground, preserving its existing splash size. No device installation
was needed.
