# Phase plan

Builds the app described in [prd.md](prd.md). Technical reasons for the choices are in [research.md](research.md).

## How the plan works

- **Each phase gets its own detailed plan first**, in `docs/phases/`, checked against the PRD and design.md so nothing is missed. This file keeps the overview.
- **Riskiest first.** Lens blur and mask edges could force design changes, so they are prototyped before the app is built.
- **Every phase ends with something you can try.** "Done when" lists what must be true before moving on.
- **Core before interface.** The render engine works and is tested before the inspector is built on it.
- Sizes (S, M, L) are relative, not dates.

| Phase | Result | Size | Needs |
|---|---|---|---|
| 0. Setup | Empty app builds and runs | S | You: install Xcode |
| 1. Prototypes | Lens blur and mask methods chosen | M | 0, your test photos |
| 2. Render core | A photo opens, renders, and exports to match | L | 0 |
| 3. Editor shell and global grade | A usable basic editor with undo and saved edits | L | 2 |
| 4. Local edits | Edit list with subject, background and gradient masks | L | 1, 3 |
| 5. Brush | Paint and erase masks | M | 4 |
| 6. Lens blur | Depth, radial and linear blur | L | 1, 4 |
| 7. Crop, vignette, black & white | All remaining effects | M | 4 |
| 8. Export and file handling | Full export dialog, robust sidecars | M | 3 |
| 9. Hardening and release | Fast, accessible, signed build | M | All |
| 10. Speed | No frozen window, exports ready at Save | M | 8, 9 |

Phases 1 and 2 can overlap. So can 5, 6, 7 and 8 once their needs are met.

```text
0 ─┬─► 1 ───────────┬─► 6 ─┐
   │                │      │
   └─► 2 ─► 3 ─┬─► 4 ─┬► 5 ┤
               │      └► 7 ┼─► 9
               └─► 8 ──────┘
```

## Code layout

One Xcode project with an app target and a test target. No separate packages or plugin layers until something needs them.

```text
Photopus/
├── App/         app entry, window, menu commands
├── Model/       EditDocumentState, LocalEdit, undo, sidecar
├── Render/      state → CIImage graph, contexts, output step
├── Kernels/     .metal files (Core Image kernels marked `[[stitchable]]`)
├── Masks/       Vision, depth, gradients, brush rasteriser
└── UI/          canvas, inspector, edit list, export dialog
PhotopusTests/
Prototypes/      throwaway Phase 1 code, never imported by the app
```

One rule matters most: **the graph builder is a plain function.** It takes the edit state, source image, cached masks and render scale, and returns a `CIImage`. Preview, export and tests all call the same function. That is what keeps them matching.

---

## Phase 0: Setup

**Goal:** an empty app that builds, runs and is under version control.

**You**
- [x] Install Xcode. Done: Xcode 27.3, plus the separate Metal compiler download (`xcodebuild -downloadComponent MetalToolchain`).
- [x] Collect about 10 test photos (list below) and put them in `TestPhotos/`. 11 added. Still missing: a night scene with small lights, a group of three or more, a close-up of glass, a RAW file and a 50 MP photo.

**Tasks**
- [x] Create a git repository with a `.gitignore`. Keep test photos and the depth model out of git.
- [x] Create the project: macOS 27 deployment target (26 until Phase 9), `arm64` only, Swift 6 language mode.
- [x] Add one trivial Core Image kernel to prove the Metal build settings work. It is `[[stitchable]]`, linked with `-framework CoreImage`, so it needs no `.ci.metal` build rules and can share a library with ordinary Metal shaders.
- [x] Add one passing test. It also checks that values above 1.0 survive the kernel.
- [x] Leave the App Sandbox off and turn the hardened runtime on. The app is a direct download, so it needs notarisation but not sandboxing.
- [x] Inspect the test photos and record what the phone's files contain. Results are in research.md under "Prototype results".

**Test photos**

These come from a Nothing Phone (4a) Pro. Copy the original files over USB or as files; messaging apps recompress photos and strip data. What the first 11 files showed:

- **Depth:** the portrait-mode photo has a depth map and the unblurred original inside it (Google's `GDepth` and `GImage` format). ImageIO does not read them, so using them would need a small parser. Ordinary photos have no depth.
- **HDR gain map:** all 11 have one, in Google's `hdrgm` format only. macOS reads it.
- **Size:** 12 MP (4096 × 3072).
- **RAW:** none supplied, so still unknown. Apple's supported camera list on this Mac has no Nothing entry.
- **Location:** every file contains GPS data, so the export option to remove it matters.

| Photo | Tests |
|---|---|
| Portrait with loose hair, plain background | Mask edges |
| Portrait with loose hair, busy background | Mask edges, blur smear |
| Glass, bottle or spectacles | Transparent edges |
| Night scene with small bright lights | Bokeh |
| Portrait-mode photo from the phone, original file | What it contains; blur added on top of the phone's own blur |
| Group of three or more people | Vision instances |
| Pet or object, no people | Subject masking beyond people |
| Landscape with sky | Gradients, no clear subject |
| RAW (DNG) with bright highlights, if the phone offers it; otherwise any camera's RAW sample | Decode, highlight roll-off |
| Full 50 MP photo | Memory and speed |

**Run the tests**

```sh
xcodebuild test -scheme Photopus -destination 'platform=macOS,arch=arm64' -derivedDataPath build/debug -collect-test-diagnostics never
```

Keep the last option. Without it, a failing test stalled for more than three minutes here; with it, the failure shows in about three seconds.

**Done when**
- The app opens an empty window, and the test passes from the command line.
- The trivial kernel renders correctly.

---

## Phase 1: Prototypes

**Goal:** choose the lens blur and mask methods using real photos. This code is thrown away. Only the decisions and any finished kernel move on.

### 1A. Mask edges

- [x] Run `GenerateForegroundInstanceMaskRequest` on every test photo. Record time and mask resolution.
- [x] Upsample each low-res mask four ways: plain scaling, `CIGuidedFilter`, `CIEdgePreserveUpsample`, and Vision's own scaled mask.
- [x] Save side-by-side crops of hair and glass at 100%.
- [x] Try a strong grade through each mask, such as exposure −2 on the background. Halos show up under strong edits.
- [x] Note what Vision returns when there is no clear subject.

### 1B. Lens blur

- [x] Convert or download the 16-bit Depth Anything V2 Small model. Record load time, run time and output range.
- [x] Confirm which direction its values run, near to far.
- [x] Upsample depth with the method chosen in 1A.
- [x] Build three versions:
  1. `CIMaskedVariableBlur` alone, as the baseline.
  2. Fill the subject area from its surroundings, blur, then composite the sharp subject on top.
  3. A custom Metal gather kernel that ignores in-focus neighbours.
- [x] Time each on a 2560 px proxy.
- [x] Time the chosen method at full size: 31 ms at 12 MP.
- [x] Fix the specks along the edges of near objects.

**Decide together:** I show the comparisons and you pick what looks right. Image quality is your call, not something a test can settle.

**Done when**
- One mask method and one blur method are chosen and recorded in `research.md`.
- The blur shows no visible glow around the subject on the hair photos.
- The chosen blur runs within about 8 ms on the proxy, leaving half a 60 fps frame for everything else.

**If it fails:** ship v1 with radial and linear blur only, and move automatic depth blur to a later version. Nothing else depends on it.

---

## Phase 2: Render core

**Goal:** open a photo, apply a grade in code, and get a matching preview and export. Minimal interface.

**Model**
- [x] `EditDocumentState`, `LayerAdjustment`, `LocalEdit`, `BrushStroke` as in PRD §4.
- [x] Neutral defaults that produce an unchanged image.

**Loading**
- [x] Standard images through Core Image, respecting orientation and embedded colour profile.
- [x] RAW through `CIRAWFilter`, with exposure, temperature and tint set at decode.
- [x] A screen-sized proxy, using `scaleFactor` for RAW.
- [x] Clear errors for unsupported or damaged files.

**Graph builder**
- [x] All eight pipeline stages from PRD §6, with unbuilt stages passing the image through.
- [x] Sizes relative to the photo's long edge. No separate render scale parameter was needed.
- [x] Skip any stage at its neutral setting.

**Adjustments**
- [x] Saturation, vibrance, temperature and tint using built-in filters.
- [x] Custom kernels: one for exposure, contrast, highlights, shadows, whites and blacks, one for three-way grading. Contrast lives in the tone kernel so one curve can predict the brightest value for the roll-off.
- [x] Clarity as an edge-aware base/detail split, not a wide unsharp mask. Then sharpening.

**Output**
- [x] Preview and export contexts as in PRD §2.2.
- [x] The roll-off kernel with a target headroom, plus clamp. Used by canvas, SDR export and HDR export.
- [x] Load HDR photos with `expandToHDR`.
- [x] HDR canvas that follows the screen's headroom, including moving the window between screens.
- [x] A basic HDR JPEG export, enough for testing.
- [x] `MTKView` canvas with fit, zoom and pan.
- [x] Visible-region rendering from the full source when zoomed past the proxy.
- [x] A basic export to 16-bit TIFF, enough for testing.

**Tests**
- [x] Neutral state leaves the image unchanged within rounding, before the roll-off.
- [x] Preview and downscaled export match within tolerance, with every adjustment at a strong value.
- [x] Values above 1.0 survive to the output step at strong settings, not just neutral ones.
- [x] No SDR output pixel is above 1.0, below 0, or NaN. HDR output never exceeds its target headroom.
- [x] The roll-off leaves midtones unchanged for both SDR and HDR photos.
- [x] HDR round trip: export, reopen, compare highlights and the SDR version.

**Done when**
- All tests pass on a JPEG, a HEIF, an HDR photo and a RAW file.
- An HDR photo looks right on an HDR screen (see HDR checking below).
- A hard-coded grade renders on the proxy in under 8 ms.
- An SDR photo with no edits looks the same as in Preview. 

**Result.** 20 tests pass on JPEG, HEIF, HDR JPEG, a phone photo and a Nikon RAW. With every adjustment strong, a 2560×1600 canvas takes about 7 to 8 ms (Release, build plus GPU), so the target is met with almost no room left. Numbers are in research.md. Still to be judged by eye: the HDR look, and an unedited photo beside Preview.

Real-photo tests need a folder outside Documents, because macOS asks for permission there:

```
TEST_RUNNER_PHOTOPUS_TEST_PHOTOS=/path/to/photos xcodebuild test -scheme Photopus \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/debug -collect-test-diagnostics never
```

For Release timings add `-configuration Release ENABLE_TESTABILITY=YES ENABLE_HARDENED_RUNTIME=NO`.

**HDR checking.** This Mac mini's monitor reports no HDR headroom, so HDR brightness cannot be seen here. The numeric tests cover correctness, but someone has to judge the look on a real HDR screen:

- **Phone:** copy an exported HDR JPEG to the phone and compare it with the original in its gallery. Our export contains ISO gain-map data but not Google's older `hdrgm` data, so first confirm the phone shows it as HDR.
- **HDR Mac:** run the app on a MacBook Pro or an HDR monitor. Needed at least once before release, because the phone cannot test the live canvas.

---

## Phase 3: Editor shell and global grade

**Goal:** a small but genuinely usable editor. This is the first version worth using daily.

**Detailed plan:** [phases/phase-3.md](phases/phase-3.md)

- [x] Check first that double-click reset works on the system slider. If not, wrap `NSSlider` (design.md §9.1).
- [x] Three-zone dark window, toolbar and hideable inspector following [design.md](design.md). The Adjust, Effects and Crop tabs appear once Phases 6 and 7 fill the other two.
- [x] Menu bar commands and shortcuts for everything built so far, including Undo and Redo.
- [x] One reusable slider: number readout, centre detent, double-click reset, keyboard control.
- [x] Light, Color, Detail and three-way grading sections, wired to the global grade.
- [x] Undo and redo, one step per finished drag.
- [x] HDR/SDR setting per photo, and an SDR preview toggle. Explain in the interface when the screen cannot show HDR.
- [x] HDR overlay: a toggle marking areas above 1.0, measured on the graded image before the roll-off. Updates live while dragging, and works on SDR screens.
- [x] Show the original by holding `M` or `Space`, or with the toolbar button.
- [x] Reset one slider, one section or the whole photo.
- [x] Open by dialog, drag and drop, and Finder's Open With.
- [x] Sidecar save and load, with schema version and source fingerprint.
- [x] Autosave after each finished change, off the main thread.

**Tests**
- [x] Sidecar round trip gives an identical state.
- [x] An unknown future schema version is refused with a message and never overwritten.
- [x] A mismatched fingerprint warns instead of applying the edits.
- [x] A long drag creates exactly one undo step.
- [x] The HDR overlay marks a 1.5 patch and leaves a 0.9 patch alone, and never appears in an export.

**Done when**
- You can open a photo, grade it, quit, reopen it and carry on.
- Dragging any slider holds 60 fps on a 50 MP photo.
- GPU use is zero when nothing is changing.

---

## Phase 4: Local edits

**Goal:** the edit list, with every mask type except brush.

**Detailed plan:** [phases/phase-4.md](phases/phase-4.md)

- [x] Edit list: Global pinned first, then local edits, with an Add menu.
- [x] Select, rename, duplicate, reorder, turn on/off, opacity, delete.
- [x] The Adjust tab's sections follow the selected edit.
- [x] Subject mask generated in the background on open, with a small spinner. Uses the Phase 1 method.
- [x] Background mask as the inverse.
- [x] Clear message when no subject is found; other mask types stay available.
- [x] Linear and radial gradients with canvas handles.
- [x] One shared conversion between canvas and source-image coordinates, ready for crop and rotation.
- [x] Mask overlay: a toggle, plus automatic display while dragging handles.
- [x] Keep the image before the selected edit in memory. Measured: it cuts four heavy edits from 35 ms to 7 ms when dragging the last one.
- [x] Make the roll-off's brightest value follow the masks, so brightening one area never dims highlights elsewhere.

**Tests**
- [x] Changing one edit does not affect pixels outside its mask.
- [x] Turning an edit off gives exactly the result of deleting it.
- [x] Reordering changes output only where masks overlap.
- [x] Coordinate conversion returns to the start point through rotation, crop and zoom.
- [x] The preview/export match test now includes four local edits.

**Done when**
- The sunset portrait example works: different settings for several areas in one photo.
- Four local edits hold 60 fps on the proxy.
- Opposing Subject and Background edits show no obvious seam on the hair photos.

---

## Phase 5: Brush

**Goal:** paint and erase masks that survive undo, reopening and export.

**Detailed plan:** [phases/phase-5.md](phases/phase-5.md)

- [x] Stroke capture in source coordinates.
- [x] Strokes drawn as smooth lines into an `.r16Float` texture.
- [x] Size, hardness and opacity controls. Brush size is set in screen points, so zooming in paints finer.
- [x] `[` and `]` for size, `Option` to erase.
- [x] Cursor ring showing size and hardness.
- [x] A stroke that crosses itself must not build up beyond its opacity.
- [x] Draw only the current stroke while painting. Rebuild from strokes after undo.
- [x] Rebuild strokes at export resolution.
- [x] Free every mask that is not on screen.

**Tests**
- [x] A mask rebuilt from strokes matches the live-painted one.
- [x] The same strokes at proxy and full size match within tolerance.
- [x] Undo after ten strokes gives exactly the nine-stroke mask.

**Done when**
- Painting feels immediate at 60 fps with a large soft brush.
- A photo with hundreds of strokes opens without a noticeable delay. If not, cache the finished mask beside the sidecar.

---

## Phase 6: Lens blur

**Goal:** turn the Phase 1 winner into a finished feature.

**Detailed plan:** [phases/phase-6.md](phases/phase-6.md)

- [x] Run the depth model once per photo and cache the result.
- [x] Moved to after v1: read embedded depth from iPhone Portrait files. There is no sample to test with, and the depth model handles those photos too.
- [x] Start the depth model when the Effects tab is opened, so it is often ready before use.
- [x] Click to focus, with a visible focus point.
- [x] Strength, falloff and highlight boost.
- [x] Radial and linear modes, reusing the Phase 4 handles.
- [x] A depth map view for checking focus.
- [x] Lower-quality blur while dragging and full quality on release, only if speed requires it.
- [x] Include the model's Apache-2.0 licence text in the app.

**The model is not in git.** To build with Auto focus, run `scripts/get-model.sh`. It puts `DepthAnythingV2SmallF16.mlpackage` from [huggingface.co/apple/coreml-depth-anything-v2-small](https://huggingface.co/apple/coreml-depth-anything-v2-small) in `Photopus/Models/`. Without it the app builds and works, and Auto says it is not available.

**Tests**
- [x] Strength 0 changes nothing.
- [x] The area at the focus depth stays sharp.
- [x] The preview/export match test covers blur, which is the effect most sensitive to size.

**Done when**
- You approve the results on all the test photos.
- Bright lights blur into clean discs, not grey smudges.
- Dragging strength holds 60 fps on the proxy.

---

## Phase 7: Crop, vignette and black & white

**Goal:** complete the PRD's effects.

**Detailed plan:** [phases/phase-7.md](phases/phase-7.md)

**Crop**
- [x] All aspect ratios and orientation flip, corner and edge handles, thirds grid.
- [x] Straighten to ±45°, automatically keeping the crop inside the photo.
- [x] Show the full image while the crop tool is open and restore the previous zoom afterwards.

**Vignette**
- [x] Custom kernel: darken, lighten, radius, softness, centre offset, measured from the cropped frame.

**Black & White**
- [x] Channel mixer, contrast curve, tint and split tone.
- [x] The five presets, stored as plain settings the user can adjust further.

**Tests**
- [x] Crop never includes empty corners at any angle.
- [x] The vignette stays centred after cropping.
- [x] Lightening keeps values within a sensible limit.
- [x] Masks stay aligned with the photo after crop and rotation.

**Done when**
- Every effect in PRD §3 works together on one photo, and the match test covers all of them.

---

## Phase 8: Export and file handling

**Goal:** reliable output and saved work.

**Detailed plan:** [phases/phase-8.md](phases/phase-8.md)

- [x] Export dialog: JPEG, HEIF, PNG, 16-bit TIFF; quality; Display P3 or sRGB; maximum dimension.
- [x] HDR toggle for JPEG and HEIF, writing the SDR version plus an ISO gain map. Disabled for PNG and TIFF.
- [x] Correct colour profile embedded in every format.
- [x] Copy camera metadata, with an option to remove location.
- [x] Progress and cancel for large exports.
- [x] Write to a temporary file, then move it into place, so a failed export never leaves a broken file.
- [x] Never overwrite the original photo.
- [x] Handle a moved photo, a read-only folder and a full disk with clear messages.

**Tests**
- [x] Each format reopens at the right size, bit depth and profile.
- [x] HDR exports reopen with the expected headroom, and their SDR version matches the SDR export.
- [x] The original file is byte-for-byte unchanged after editing and exporting.
- [x] Exporting ten large files in a row leaves memory where it started.

**Done when**
- Exports look the same in Preview, Photos and a browser as they do in the app.

---

## Phase 9: Hardening and release

**Goal:** something you can hand to another person.

**Detailed plan:** [phases/phase-9.md](phases/phase-9.md)

- [x] Profile every slider at 24 MP and 50 MP. Fix whatever misses 60 fps.
- [x] Memory check: open and edit 20 large files in sequence.
- [x] By eye, on your list: VoiceOver labels, full keyboard control, and reduced motion and transparency support.
- [x] Empty, loading and error states.
- [x] App icon, and a final check of menus and shortcuts.
- [x] Work through the review checklist in design.md §16, side by side with Photos.
- [x] Require macOS 27, because 26 could never be tested.
- [x] Try it on the oldest Apple Silicon Mac available.
- [x] Package as a DMG with a local signature. There is no Apple Developer membership, so it is not notarised, and the first start needs Open Anyway in System Settings.
- [x] Download the DMG on a different Mac and confirm it opens by following the Read Me.
- [x] Two or three people edit their own photos while you watch.

**Done when**
- Every acceptance criterion in PRD §7 is measured and met.
- No data loss or crash during the outside testing.

---

## Phase 10: Ten times faster where people wait

**Goal:** the window never freezes, and an export is finished almost as soon as the file has a name.

**Detailed plan and results:** [phases/phase-10.md](phases/phase-10.md)

- [x] Decode a photo once for the canvas, subject and depth.
- [x] Draw a quick picture at once and the final one in the background.
- [x] Start an export when its sheet opens.
- [x] Compress PNG on all processor cores.

---

## Phase 11: A new welcome screen

**Goal:** the first thing people see looks like Photopus, and recent photos are right there to go back to.

**Detailed plan and results:** [phases/phase-11.md](phases/phase-11.md)

- [x] The octopus from the icon, with an iris that opens.
- [x] Recent photos with pictures that show the edits.

---

## Phase 12: One folder for all edits

**Goal:** Photopus never writes anything next to your photos, and edits still find their photo after it is renamed or moved.

**Detailed plan and results:** [phases/phase-12.md](phases/phase-12.md)

- [x] All edits in Application Support, found by the photo's contents and place.
- [x] Copies of a photo keep separate edits.

---

## Phase 13: Auto

**Goal:** one click looks at the photo and makes the edits it needs, as ordinary edits you can change or undo.

**Detailed plan:** [phases/phase-13.md](phases/phase-13.md). **Research:** [auto-edit-research.md](auto-edit-research.md)

- [x] Masks worked out in 32-bit, so smooth skies stay clean.
- [x] Auto for portraits and single subjects, with lens blur and a vignette where they help.
- [x] Sky and Water masks, and two- or three-tone grading for landscapes.
- [x] People prefer the result in a blind comparison.

---

## Phase 14: Level, frame and grade

**Goal:** Auto straightens a tilted horizon, the Crop tab proposes a crop by photographers' rules, and grading is measured inside the frame.

**Detailed plan:** [phases/phase-14.md](phases/phase-14.md). **Research:** [composition-research.md](composition-research.md)

- [x] Straighten only when two signals agree.
- [x] Auto in the Crop tab: candidate crops, composition rules, aesthetics veto.
- [x] Grade measured inside the crop, with limits on skin.
- [ ] People prefer the proposed crop in a blind comparison.

---

## Phase 15: Auto white balance

**Goal:** Auto removes a clear colour cast and leaves photos with good colour and deliberate warmth alone.

**Detailed plan:** [phases/phase-15.md](phases/phase-15.md)

- [x] Two guesses at the light's colour, without sky, water and faces, solved for the sliders through their own filter.
- [x] Acts only where both guesses agree; never cools a sunset; your sliders stay.
- [x] Casts added to the test photos get better and never worse, and photos without a cast stay as they are.
- [ ] Tried on photos with real casts (indoor bulbs, shade) from other people.

---

## Phase 16: Auto learns your taste

**Goal:** When you keep changing Auto's edits the same way, Auto starts doing it on similar photos, on the Mac only.

**Detailed plan:** [phases/phase-16.md](phases/phase-16.md)

- [x] A sample per photo: how far your whole-photo sliders ended up from Auto's, kept while Auto can be undone.
- [x] The next Auto nudges the sliders you haven't set, by the nearest similar photos, shrunk while few agree and limited.
- [x] On by default, with Learn and Forget in the Image menu.
- [ ] Used by people on their own photos for a few weeks.

---

## Phase 17: Auto knows the scene

**Goal:** Snow stays bright, night stays dark, food gets warmer, and a page gets its light fixed and nothing else.

**Detailed plan:** [phases/phase-17.md](phases/phase-17.md)

- [x] Vision's on-device classifier, and measurements for night.
- [x] Rules for snow, night, food, sunsets and documents.
- [x] Public-domain photos of each scene behave as they should, and the 11 test photos are unchanged.
- [ ] Photos of more scenes (concerts, fireworks, fog, underwater).

---

## Phase 18: Auto lights the face

**Goal:** A face in shadow gets lifted on its own, and a face in even light is never lightened, whatever the skin tone.

**Detailed plan:** [phases/phase-18.md](phases/phase-18.md)

- [x] Face brightness, and how much darker one half of the face is than the other.
- [x] A soft "Face" edit for a shadow across the face (1 EV between its halves), or a face darker than the darkest skin could be in the light around it.
- [x] Faces in even light get none, whatever the skin tone or the background (a white wall included). 5 of 6 faces with a shadow across them are lifted.
- [ ] Real backlit portraits, and a check by people with darker skin tones. A face evenly in shade is mostly left to the Subject edit.

---

## Phase 20: Auto Amount

**Goal:** One slider after Auto sets how strongly its edit applies.

**Detailed plan:** [phases/phase-20.md](phases/phase-20.md)

- [x] A pure blend between the photo before Auto and Auto's result: sliders, local edits, effects. Straightening stays.
- [x] Amount slider at the top of the Adjust tab while the last step is Auto; each change is an undo step.
- [x] Taste learns from the amount you keep.
- [ ] Checked by hand in the app.

---

## Phase 21: Auto learns your taste in its local edits

**Goal:** Taste covers Auto's Subject, Background, Sky, Water and Land edits, not just the whole-photo sliders.

**Detailed plan:** [phases/phase-21.md](phases/phase-21.md)

- [x] Each sample keeps how far you moved each of Auto's local edits; old Taste files still open.
- [x] The next Auto nudges its edit of the same name, shrunk by how many similar photos had it.
- [x] Simulated taste on the test photos: the portrait's background gets +0.15 of +0.3, landscape skies +3 of +6; nothing crosses over.

---

## Phase 22: Noise Reduction

**Goal:** A Noise Reduction slider, set by Auto from measured noise.

**Detailed plan:** [phases/phase-22.md](phases/phase-22.md)

- [x] Slider in Detail: an edge-preserving filter on brightness plus colour smoothing, sized to the photo. Files using it say schema 3.
- [x] Auto measures noise at full size, in brightness and colour, and acts only on colour-speckled noise.
- [x] Clean test photos get none. Three noisy ones get 32–79, losing 23–60% of their brightness noise and 66–100% of their colour noise.

---

## Phase 23: Checking face lighting on darker skin

**Goal:** Check Phase 18's fairness promise on real portraits of people with very dark skin.

**Detailed plan and results:** [phases/phase-23.md](phases/phase-23.md)

- [x] 10 portraits: no Face edit on any original.
- [x] Evenly lit dark skin measured down to −2.66 EV, so the level margin went from 2.5 to 3 EV below the light around the face.
- [ ] Real backlit portraits, and a check by people with darker skin tones.

---

## Phase 24: A third white-balance guess

**Goal:** White balance that is wrong less often, tried first as a model trained on CC0 photos.

**Detailed plan and results:** [phases/phase-24.md](phases/phase-24.md)

- [x] A model trained on 600 CC0 Commons photos did well on its own kind of photo but worse than one simple guess on others, so it was dropped.
- [x] That guess, the brightest things taken as white, became a third vote. Auto now changes white balance only when all three agree.
- [x] On 100 CC0 photos it wrongly moved 15 balanced photos instead of 26 and made 25 casts worse instead of 41. It also acts on fewer casts: 100 of 300 instead of 121.

---

## Phase 25: Presets

**Goal:** One-click looks in the Effects tab, as ordinary edits with an Amount slider.

**Detailed plan:** [phases/phase-25.md](phases/phase-25.md) · looks: [presets.md](presets.md) · interface: [presets-ui.md](presets-ui.md)

- [x] 21 presets in six groups (Vivid, Dramatic, Cinematic, Film, Mood, Mono), added to the user's sliders. No file format change.
- [x] Presets card first in Effects: thumbnail grid, group pop-up, Amount, Reset, and an Image menu.
- [x] Taste ignores presets chosen after Auto.
- [ ] Tuned by eye on the test photos, with a skin check.

---

## Phase 26: Dehaze

**Goal:** A Dehaze slider (−100…100, whole photo and local edits), set by Auto when it measures haze.

**Detailed plan and results:** [phases/phase-26.md](phases/phase-26.md) · research: [intelligent-features-research.md](intelligent-features-research.md)

- [x] Dark channel prior with a guided filter, worked out at 640 px like Clarity. Grey airlight, so it leaves colour casts to white balance. Schema 4.
- [x] Auto measures haze as far land minus near land, with the depth map, and acts only on landscapes and other photos past 0.2, from 25 up to 60, and keeps the brightness within 0.2 EV.
- [x] Validated on 30 photos: every clear one, fog over everything and pale sand get 0. At 60 the far haze drops 46%.

---

## Risks

| Risk | Phase | Early sign | Fallback |
|---|---|---|---|
| Lens blur glows around subjects | 1 | Hair photos | Manual blur only |
| Mask edges poor on hair | 1 | Halos under strong edits | Best available method, plus the brush for separate correction edits |
| Preview and export differ | 2 | The match test | It runs from Phase 2 onward, so problems show when introduced |
| Many local edits are slow | 4 | Under 60 fps at four | Cache stages; combine adjustments into one kernel |
| Roll-off dulls photos | 2 | Midtone test, compare with Preview | Adjust where the highlight curve begins |
| HDR cannot be checked on this Mac's monitor | 2, 9 | Already known | Numeric tests, the phone, and borrowing an HDR Mac |
| Exported HDR shows as SDR on some Android phones | 2 | Test on your phone | Add `hdrgm` metadata to the export |
| Phone's RAW files do not open | 0 | `CIRAWFilter` returns nothing | Support JPEG/HEIF from the phone and RAW from cameras Apple supports |
| Photo folder is read-only, so sidecars cannot be saved | 3 | Save fails beside the photo | Store edits in an app-managed folder |

## Open decisions

None at the moment.

**Decided**

- Direct download, not the Mac App Store. Without notarising, because there is no paid membership (31 December 2026).
- Lens blur uses our own gather kernel at half size, together with the subject mask (option B in research.md).
- The interface follows design.md: standard Apple controls, and Adjust, Effects and Crop tabs.
- HDR is in v1: opening, editing, viewing and exporting.
- The HDR overlay is in v1, built in Phase 3.
- Copy/paste of edits and the histogram are deferred until after v1.
- 90° rotation is deferred until after v1. Photos still open the right way up, because orientation data in the file is respected.

## Next step

Version 1.0 is done: every phase is built and checked, including your list and the outside testers. Next, after 1.0: the deferred features under Decided (copy and paste of edits, the histogram, 90° rotation), reading embedded depth from iPhone Portrait files, and tuning Auto from the blind comparison's answers.
