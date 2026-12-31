# Phase 15: Auto white balance

**Goal:** Auto removes a clear colour cast, such as the orange of indoor bulbs or the blue of shade, and leaves photos with good colour and deliberate warmth alone.

Not started.

## Research

| Method | What | Verdict |
|---|---|---|
| Gray world | The average colour is grey | Fails when one colour fills the photo: foliage, water, a red wall [Documented][mw] |
| Shades of gray, **gray edge** | One family: Minkowski norms of pixels, or of their edges. Gray edge assumes the average *edge* is grey | Gray edge suffers less from big areas of one colour, because a flat area has no edges. No training. **Taken** [Documented][gij] |
| FFCC, deep models | Learned per camera | About 1° median error against 2 to 3° for the classical ones, but need training data per camera, on RAW [Reported][ntire] |
| Skin as the reference | Faces have a known colour | Skin varies widely and sits close to the white locus, and balancing a face to its background turns it blue [Reported][skin] |
| Core Image `CIFaceBalance` | Apple's skin-tone filter from `autoAdjustmentFilters` | A separate filter, not our sliders, and undocumented [Reported][ci] |

Two things matter more than the method:

1. **Phone JPEGs are already balanced** by the camera, which knew far more. Correcting after rendering is harder than on RAW [Reported][jpeg]. So: correct only a clear cast, and only half of it, as Phase 13 does for light.
2. **Some casts are meant.** A sunset or golden hour should stay warm. Auto already tells a sunset sky apart (Phase 13).

## Design

```text
small copy, inside the frame
  leave out: sky, water, clipped or nearly black pixels, faces
  gray edge (p = 6) ──► the light's colour
  solve for the Temperature and Tint that make it grey, through the app's own filter
AutoFacts.whiteTemperature / whiteTint
AutoEdit.light: half of it, when the cast is clear, the sliders are untouched and the sky is not a sunset
```

Solved through `CITemperatureAndTint`, the filter the sliders use, rather than with a formula: the slider is in mireds and the filter is not linear, so a formula would drift.

### Decisions

| Question | Decision | Why |
|---|---|---|
| How much? | Half of the estimate, limited to ±15 temperature and ±10 tint | Doing little is a good result. The estimate is off by a few degrees on real scenes |
| When? | Only above a threshold, tuned so the 11 test photos change little or not at all | They were balanced by the phone |
| Sunset sky | Never cooled | Its warmth is the picture |
| Your own Temperature or Tint | Left alone | As for every other setting |
| Faces | Left out of the estimate | Skin is warm and would make Auto cool the photo, turning people blue |

## Order of work

- [ ] `AutoLook`: the estimate, inside the frame, without sky, water, clipped pixels and faces.
- [ ] Solve for the sliders through `CITemperatureAndTint`.
- [ ] `AutoEdit.light`: apply half, with the limits and the sunset rule.
- [ ] **Validate with known casts:** add a cast to each test photo with the app's own sliders (temperature ±20, tint ±12), run Auto, and measure how much of the cast it removes. *Done when* it removes at least 40% of every cast on average and never makes one worse, and the photos without a cast change by under 5 temperature.
- [ ] Tests: rules (threshold, limits, sunset, your sliders), the estimator on made-up pictures, and the cast test on real photos when they are there.
- [ ] Update prd.md §3.8, the readme and the changelog.

[mw]: https://www.mathworks.com/help/images/comparison-of-auto-white-balance-algorithms.html
[gij]: https://ivi.fnwi.uva.nl/isis/publications/2009/GijsenijJOSA2009/GijsenijJOSA2009.pdf
[ntire]: https://arxiv.org/pdf/1908.02076v2.pdf
[skin]: https://www.mdpi.com/2227-7080/13/6/232
[ci]: https://developer.apple.com/library/archive/documentation/GraphicsImaging/Conceptual/CoreImaging/ci_autoadjustment/ci_autoadjustmentSAVE.html
[jpeg]: https://arxiv.org/pdf/2512.09383
