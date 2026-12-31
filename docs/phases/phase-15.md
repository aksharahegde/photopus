# Phase 15: Auto white balance

**Goal:** Auto removes a clear colour cast, such as the orange of indoor bulbs or the blue of shade, and leaves photos with good colour and deliberate warmth alone.

Built. The validation is done on test photos with casts added; photos with real casts from other people are still to try.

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
  gray edge (p = 6)      ──► the light's colour ──► solve for Temperature and Tint, through the app's own filter
  the nearly grey pixels ──► the light's colour ──► solve the same way
AutoFacts.whites (one per guess that found an answer)
AutoEdit.white: only when both guesses agree, then ¾ of the smaller,
                when the sliders are untouched and the sky is not a sunset
```

*Changed while building:* the plan had gray edge alone, applying half of it above a threshold. On the 11 test photos, which the phones had already balanced, gray edge alone asked for −60 (a yellow flower among leaves), −39 (a mountain), −43 (a houseboat), +22/−36 (a lake): the scene's colour, not the light's. No threshold separates those from a real cast of 20. A second guess that is fooled by different things, the nearly grey pixels, fixed it: Auto acts only where the two agree in direction and both are within ±30.

Solved through `CITemperatureAndTint`, the filter the sliders use, rather than with a formula: the slider is in mireds and the filter is not linear, so a formula would drift.

### Decisions

| Question | Decision | Why |
|---|---|---|
| How much? | Three quarters of the smaller of the two guesses, limited to ±15 temperature and ±10 tint | Doing little is a good result. The smaller guess is already cautious, so half of it removed too little |
| When? | Both guesses agree in direction, neither is past ±30 on either slider, and the change is at least 3 temperature or 6 tint | A guess past 30 was always the scene's colour on the test photos. The phones had balanced them |
| Sunset sky | Never cooled or tinted | Its colour is the picture |
| Your own Temperature or Tint | Left alone | As for every other setting |
| Faces | Left out of the estimate | Skin is warm and would make Auto cool the photo, turning people blue |

## Order of work

- [x] `AutoLook`: the estimate, inside the frame, without sky, water, clipped pixels and faces.
- [x] Solve for the sliders through `CITemperatureAndTint`.
- [x] `AutoEdit.white`: apply three quarters of the agreed guess, with the limits and the sunset rule.
- [x] **Validate with known casts:** add a cast to each test photo with the app's own sliders (temperature ±20, tint ±12), run Auto, and measure how much of the cast it removes. *Done when* it removes at least 40% of every cast on average and never makes one worse, and the photos without a cast change by under 5 temperature.
- [x] Tests: rules (threshold, limits, sunset, your sliders), the estimator on made-up pictures, and the cast test on real photos when they are there.
- [x] Update prd.md §3.8, the readme and the changelog.

## Results

`WhiteRealPhotoTests` adds three casts to each of the 11 test photos through the app's own sliders: temperature +20, −20, and tint +12. That is 33 casts.

| | Result | Target |
|---|---|---|
| Photos without a cast | None changed | Under 5 temperature |
| Casts made worse | None | None |
| Casts Auto acted on | 11 of 33, removing 58% of each on average | |
| All 33 casts | 19% removed on average | At least 40% ❌ |

The 40% target is missed on purpose. On 22 of the 33 casts the guesses disagree or one is past 30, so Auto does nothing, and doing nothing is never worse. Acting on more of them meant changing photos that had no cast, such as making the lake warmer or the houseboat bluer. For a phone JPEG that the camera already balanced, a wrong correction is worse than a missed one.

Where it acts, it removes a little over half the cast, as Auto does for light.

Speed: the solver tries the sliders up to a dozen times for each guess on the 512-pixel copy. The renders take 2 ms each. The guesses are plain Swift loops: 5 ms a pair when optimised, against 170 ms in a debug build, so Auto is about 0.1 s slower in the app and up to 1 s slower in tests. A solve that runs past the sliders' range stops early, and the second guess is skipped when the first is already out of the band. Measuring at half size was faster still, but made gray edge noisy enough to change two photos without a cast, so it stays at 512.

### Known

- Only 11 photos, all from phones. Photos with real casts (indoor bulbs, shade, fluorescent light) from other people are the real test.
- Both guesses are hand-made. A learned estimator such as FFCC would act on more photos, but it needs training data per camera.

[mw]: https://www.mathworks.com/help/images/comparison-of-auto-white-balance-algorithms.html
[gij]: https://ivi.fnwi.uva.nl/isis/publications/2009/GijsenijJOSA2009/GijsenijJOSA2009.pdf
[ntire]: https://arxiv.org/pdf/1908.02076v2.pdf
[skin]: https://www.mdpi.com/2227-7080/13/6/232
[ci]: https://developer.apple.com/library/archive/documentation/GraphicsImaging/Conceptual/CoreImaging/ci_autoadjustment/ci_autoadjustmentSAVE.html
[jpeg]: https://arxiv.org/pdf/2512.09383
