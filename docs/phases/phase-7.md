# Phase 7: Crop, vignette and black & white

**Goal:** finish the PRD's effects, so that everything in PRD §3 works together on one photo.

This is the working checklist. [plan.md](../plan.md) keeps the summary, [design.md](../design.md) says how things look.

## What we already know

**Checked for this plan**, with your test photos:

| Question | Answer |
|---|---|
| Can the crop always be kept inside a turned photo? | Yes, with one short formula. 200,000 random crops and angles: none left the photo, and none was smaller than needed. |
| Does straightening soften the photo? | Yes. Turned by 1.4°, Core Image's standard method keeps 69 to 88% of the fine contrast between pixels. A bicubic one keeps 88 to 97%. |
| Does black & white need new kernels? | No. A channel mix (`CIColorMatrix`), then the existing contrast curve and colour grading. |
| Do the styles look right? | Clean matches Apple's Mono closely. Noir came out too bright and Sepia too weak, so both need tuning in Step 2. |

**How much a straightened 4:3 photo keeps**, uncropped before: 96% at 1°, 91% at 2°, 81% at 5°, 68% at 10°, 37% at 45°.

**Already in place:** the saved file has fields for all three. `CanvasMap` handles crop and rotation, tested since Phase 4, but the canvas never passes it a crop.

**Four problems to solve**

1. **Stored blur is thrown away too often.** The blur layers are kept per edit state, and the state includes crop, black & white and vignette. As it stands, dragging Vignette would blur again on every frame.
2. **The canvas assumes the whole photo is visible.** Zoom, pan, handles, the choice of preview or full size, and Actual Size all use the photo's size. They must use the cropped size.
3. **The brightness map must follow.** The roll-off uses a map of the brightest possible value per pixel. Black & white and vignette change those values, and crop moves them.
4. **Points can overlap on Effects.** A radial blur and a vignette both start in the middle, so their centre points would lie on top of each other.

## Decisions

| Topic | Decision | Why |
|---|---|---|
| Straightening | The photo turns around the middle of the crop. The crop shrinks only as far as it must. | What you framed stays in the frame |
| Turning back | Going back towards 0° restores the size the crop had before | Otherwise every try would make the photo smaller |
| Choosing a ratio | Same centre and about the same area, smaller only if it does not fit | Trying several ratios does not shrink the crop step by step |
| `Esc` in Crop | Goes back to the crop from when the tab was opened, as one undo step | Nothing can be lost |
| Zoom in Crop | Always fits. No zooming. | Simpler, and enough to frame a photo |
| Vignette in Crop | Hidden while the tab is open | It belongs to the final frame, which is still moving |
| Vignette shape | An ellipse that follows the shape of the frame | Even corners at every ratio |
| Show Original | Keeps the crop, removes everything else | The picture does not jump, so changes are easy to compare |
| Colour sliders in black & white | Not balanced against each other. More red makes red things brighter, and the photo too. | Predictable, as in other editors |
| Vignette point | Shows once you use a Vignette control, and hides when you use a Lens Blur control | Solves problem 4. Click to focus keeps working. |

## Order of work

### Step 1. Crop in the render graph
- [x] Turn, then cut, after black & white and before vignette, as in PRD §6.
- [x] Bicubic resampling when turned. No resampling at all when only cropped.
- [x] Changed, see Results: turn and canvas zoom happen in one step, so the picture is only resampled once.
- [x] Repeat the photo's edge before turning, so no half-transparent pixels appear at the border.
- [x] Round the final size to whole pixels, in one place, for canvas and export.
- [x] A broken crop in a saved file (empty, outside the photo, not a number) becomes the whole photo, not a crash.
- [x] **Problem 2:** one function gives the cropped size. Viewport, `CanvasMap`, Fit, Actual Size and the preview or full-size choice all use it.
- [x] A tight crop needs the full-size photo even at Fit.
- [x] Clarity, sharpening, blur and brushes keep the look they had before the crop. Their sizes stay relative to the whole photo.

### Step 2. Black & White
- [x] Channel mix, contrast and tint, using what exists.
- [x] Tune the five styles on the test photos next to Apple's Mono, Noir and Tonal. Each is only a set of slider values.
- [x] Noir: weights that add up to less than 1, and little or no blue, for dark skies.
- [x] Sepia: tint the highlights too.
- [x] Mixes can go below zero. Stop at black, with no invalid values.
- [x] **Problem 3:** update the brightest value for the mix and the contrast.

### Step 3. Vignette
- [x] One small kernel: strength in stops, radius, softness, centre. Applied after the crop.
- [x] At full strength darken clearly, and lighten less than that. Set both by eye.
- [x] No visible rings in a smooth sky. Add fine noise if there are.
- [x] **Problem 3:** give the brightness map the same crop and vignette. Lightening one corner must not dim the rest.

### Step 4. Speed
- [x] **Problem 1:** keep the blur layers as long as nothing up to the blur changes.
- [x] While a Black & White, Vignette or Crop control is dragged, keep the finished picture below it.
- [x] Turning in the Crop tab redraws only the turn.
- [x] Measure at Fit and 100%, on 12 and 50 MP, with four local edits and blur. Also with a tight crop.

### Step 5. Effects tab
- [x] Black & White card: Style, Red, Green, Blue, Contrast, Tint and its strength, as in design §9.7.
- [x] Changing a slider shows the style as Custom. Double-click returns to the style's own value.
- [x] Turning it on starts with Clean.
- [x] Vignette card: Strength, Radius, Softness. Turning it on starts at a gentle darkening.
- [x] Turning either off keeps its settings.
- [x] Centre point on the canvas. Double-click resets it. Arrow keys and VoiceOver move it.
- [x] **Problem 4:** show one set of points at a time, as decided above.

### Step 6. Crop tab
- [x] Crop joins the centre of the toolbar, key `C`, and the Image menu.
- [x] Inspector as in design §9.8: Straighten, Orientation, eight ratios with a checkmark, Reset Crop.
- [x] Frame with corner brackets. The rest of the photo lies under 60% black.
- [x] Drag corners and edges to resize, inside to move, outside to turn.
- [x] The frame stops at the photo's edge but keeps sliding along it.
- [x] `Shift` keeps the ratio in Freeform.
- [x] Smallest crop: 64 pixels on the short side, or the whole photo if that is smaller.
- [x] Grid of thirds while dragging, finer grid while turning.
- [x] `Return` keeps the crop and goes back to the tab you came from. `Esc` restores it.
- [x] One undo step for each drag, ratio and reset.
- [x] Ease into the crop view in 0.25 s. Afterwards return to the earlier zoom if the crop did not change, otherwise to Fit.
- [x] Every handle can be reached and moved with the keyboard and VoiceOver.

### Step 7. Check and finish
- [x] Look at all test photos with each style, a vignette both ways, and a turned crop.
- [x] Export a turned crop with everything on, and compare it with the canvas.
- [x] All tests below pass, together with every earlier test.
- [x] Idle GPU use is still zero.
- [x] Update plan.md, prd.md and design.md where something changed.

## Tests

**Crop**
- [x] No empty or half-transparent pixels at any angle, in preview and export.
- [x] Random drags, turns and ratios never leave the photo.
- [x] Turning to 20° and back to 0° gives back the same crop.
- [x] A crop without a turn keeps every pixel exactly.
- [x] Turning keeps fine detail, with the bicubic numbers above as the limit.
- [x] Export has the exact ratio, within one pixel.
- [x] A broken saved crop opens as the whole photo.

**With crop and turn on**
- [x] Brush strokes, gradients, focus clicks and handles land under the pointer, at any zoom.
- [x] Subject, gradient and brush masks stay on the same part of the photo.
- [x] Zoom, pan and Actual Size work on the cropped photo.

**Black & White**
- [x] The result is grey when Tint is zero.
- [x] Clean keeps the brightness of the photo.
- [x] Every style keeps HDR highlights within the target, without clipping them early.

**Vignette**
- [x] Centred on the crop, not on the photo.
- [x] Strength 0 changes nothing at all.
- [x] Lightening stays in range in SDR and HDR, and leaves the middle as it was.

**Together**
- [x] The preview/export match test runs with every effect in PRD §3 on, in SDR and HDR.
- [x] Dragging Vignette does not blur again.
- [x] Each control is one undo step, and everything reopens identically.

## Results

117 tests pass. With a photo open that has blur, black & white, a vignette and a turned crop, and nothing happening, GPU and processor use are zero.

**Preview and export** differ by 0.0006 on average at most, and 99% of values by less than 0.008, with every effect on, in SDR and HDR.

**Speed.** Milliseconds per canvas frame of 2560 × 1600, middle of nine frames, with four local edits, blur, black & white, a vignette and a 5° turn on. Light and heavy mean the same as in Phase 6. 60 fps needs 16.7 ms.

| Dragging | 12 MP, light | 12 MP, heavy | 50 MP, light | 50 MP, heavy |
|---|---|---|---|---|
| **Straighten, or a crop corner** | **3** | **3** | **3** | **3** |
| **Vignette or Black & White, Fit** | **14** | **14** | **14** | **14** |
| Vignette or Black & White, 100% | 22 | 7 | 25 | 3 |
| Exposure of the whole photo, Fit | 31 | 34 | 31 | 34 |
| The same, tight crop | 20 | 26 | 39 | 26 |

- The first frame of a drag takes up to about 50 ms.
- Exposure with blur on stays at about 30 fps, as in Phase 6.
- 50 MP is a 12 MP photo enlarged.

**Straightening** keeps 86 to 96% of the fine contrast between pixels, on four test photos.

**Rings in the sky.** A full vignette left steps of one 8-bit level in a clear sky, too fine to notice at normal contrast. The JPEG export now adds up to half a level of noise when blur or a vignette is on. At 16 times the contrast, only faint traces remain.

**Styles.** Tuned on all 11 photos. Noir darkens skies, Sepia is clearly warm and Silver slightly cool.

**Built differently from the plan**

- The photo is turned first, then placed on the canvas, not both in one step. That lets Vignette and Black & White reuse the turned picture. At 100% it is still resampled only once.
- The test plan now runs at most four tests at a time. With more, tests waiting for Core Image left no room for Apple's RAW decoder, and everything stopped. The app never runs that many jobs at once.

**Not tested by hand**

- Drags and keys were made-up events. VoiceOver, the pointer shapes and how the crop animation feels were not tried on screen.

## Done when

- Every effect in PRD §3 works together on one photo, and the match test covers all of them.
- Turning and resizing the crop holds 60 fps at Fit.
- You like the five styles.
- The original file never changes.

## Only you can check

- Whether the five styles are ones you would use.
- Whether cropping feels like Photos.
- Whether the vignette is right at full strength, both ways.

## Changes from the PRD and design

| Before | Now | Why |
|---|---|---|
| Contrast in black & white with `CIToneCurve` | Our own contrast curve | Exists already, and keeps values above white |
| Show Original shows the whole unedited photo | It keeps the crop | See Decisions |
| JPEG export without noise | Half a level of noise with blur or a vignette | No rings in clear skies |

## Left for later, on purpose

| Item | When |
|---|---|
| Turn by 90°, flip | After v1, as decided earlier |
| Automatic straightening | After v1 |
| Film grain, which would suit Silver | After v1. Without it, Silver is a tone and a slight cool tint. |
| Correcting perspective | After v1 |
| Zooming inside the Crop tab | After v1, if you miss it |

## Risks

| Risk | Early sign | Fallback |
|---|---|---|
| Changing the canvas to the cropped size breaks zoom or handles | Step 1, in the existing tests | Do it first, with no crop, and compare every result with today's |
| A tight crop makes every edit as slow as 100% zoom | Step 4 measurements | Preview size while dragging, as now for heavy edits |
| Bicubic turning is slow on 50 MP | Step 4 measurements | Standard method while dragging |
| Styles look good on some photos only | Step 2 | Fewer, safer styles |
| Too many handles on Effects confuse | Step 5 | Show the vignette point only while its centre is moved |
