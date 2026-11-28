# Wear OS complication and tile previews

PNG renders of the Wear OS complications and the tile. They did **not** run on a watch or a Wear
emulator. The complication slots are drawn by a test helper from the real `ComplicationData` the
service returns; a watch face draws them differently. The tile goes through the ProtoLayout
renderer inside Robolectric.

Regenerate them with:

```sh
cd Android
./gradlew :wear:testDebugUnitTest \
  -PmeterkatRenders="$PWD/../docs/wear-previews" \
  -Pandroid.nonTransitiveRClass=false
```

The second flag is only for the tile renders: the renderer needs transitive R classes on the unit-test
classpath. Plain `testDebugUnitTest` skips the three tile renders and still runs everything else.

| File | Shows |
| --- | --- |
| `complications-fresh.png` | Ring, short text and long text with current data |
| `complications-stale.png` | The same with data older than three hours (`old`, "6h ago") |
| `complications-no-data.png` | The same before the phone has sent anything |
| `tile-fresh.png`, `tile-stale.png`, `tile-no-data.png` | The tile in the same three states |
