# Research: Snapseed's features and architecture, against our PRD

Date: 2026-12-31. Companion to [prd.md](prd.md). Target when written: macOS 26+. Since Phase 9 it is macOS 27+.

**How claims are marked**

- **[Documented]**: stated by Google, Apple or the project's own docs.
- **[Reported]**: press, reviews or third-party app analysis.
- **[Tested]**: I ran it on this Mac (M4, 16 GB, macOS 27.3.1). Synthetic images, not real photos.
- **[Inference]**: my reading, not sourced.

## 1. Summary

The PRD's core stack (Core Image, Metal, Vision, Core ML, replayed edit graph) is sound. Snapseed's published design supports the same broad shape: on-device ML, low-res masks upsampled to image size, and edits that stay editable after saving.

Seven things needed to change in the PRD before code is written. **All are now in the PRD.** The first three affect the data model or the core pipeline and are the expensive ones to retrofit.

| # | PRD section | Problem | Change |
|---|---|---|---|
| 1 | §4 | Brush mask is only a `hasManualStrokeData` flag, so undo and the JSON sidecar cannot restore a painted mask | Store strokes as data and treat the texture as a cache |
| 2 | §2.3 | Blur, clarity and sharpen radii are in pixels, so a proxy preview and a full-size export will not match | Store radii relative to image size; render the visible region at real resolution when zoomed in |
| 3 | §3.1 | `CIGuidedFilter` did nothing to a mask that was already full size | Feed it the low-res Vision mask, with the photo as guide |
| 4 | §3.3 | `CIMaskedVariableBlur` smears a sharp subject into the blurred background | Prototype this first; plan for a custom kernel |
| 5 | §3.3 | `CIBokehBlur` has no mask input, so it cannot follow a depth map by itself | Same prototype |
| 6 | §3.6, §3.2 | `CIPhotoEffect*` and `CIColorCurves` clip values above 1.0 by default | Use a colour matrix plus our own curve |
| 7 | §3.5 | `CIVignetteEffect` lightening blows out: 0.5 grey became 6.8 near the edge | Use a small custom vignette |

The main product question, fixed mask slots or a list of local edits, was settled in favour of the list (section 5).

## 2. How Snapseed handles each feature

Google's help centre still describes the older interface in places. The current App Store listing is newer, so where they differ I say so.

### 2.1 Version context

- 3.0 (June 2025) redesigned the iOS app. [Reported][9to5]
- Object Brush arrived on iOS in October 2025. [Documented][gseg]
- 4.0 (May 2026) brought the redesign to Android, plus one-touch masking and batch editing. [Reported][pvc]
- 4.1 (August 2026) widened RAW support and added undo/redo while editing. [Reported][jet]

### 2.2 Edit stack

This is Snapseed's defining idea. [Documented][stacks]

- Every tool you apply becomes an entry in an ordered list.
- Any entry can be reopened, changed, deleted, or have a new one inserted before or after it.
- Order matters, and the user controls it. Google's example: Frames before Lens Blur gives a blurred frame, Frames after gives a sharp one. [Documented][start]
- A stack can be copied to another photo, either replacing or inserting.
- On iOS, **Save** keeps the stack with the original image, **Save a copy** puts it on a duplicate, and **Export** flattens it. [Documented][save]

**PRD comparison:** ours is a fixed pipeline with one slot per effect. That is simpler and more predictable, but a user cannot apply two different grades to two brush areas.

### 2.3 Masking

Snapseed has four ways to limit an edit:

| Method | How it works | In our PRD? |
|---|---|---|
| Subject / background | One tap isolates either. [Documented][app] | Yes |
| Object Brush | Tap or scribble on any object; add and subtract to refine. [Documented][gseg] | No |
| Stack brush | Paint any existing edit in or out, with adjustable opacity and 0 as eraser. Strokes show in orange. [Documented][stacks] | Partly: one brush layer with its own grade |
| Selective (control points) | Place a point, pinch to set its size, then adjust brightness, contrast and saturation. Area shows as a red overlay. [Documented][selective] | No |

Two details worth copying:

- **Brush size follows zoom.** The finger stays the same size and you zoom the photo to paint finer. [Documented][stacks] On a Mac, defining brush size in screen points gives the same behaviour. [Inference]
- **The mask overlay appears while you change the area.** Our ruby overlay toggle should also show automatically during painting and handle drags.

Snapseed's help pages describe no linear or radial gradient mask for grading, so our Area mask goes further than anything I found documented.

### 2.4 Light, colour and detail

- The older Tune Image tool has Brightness, Contrast, Saturation, Ambiance, Shadows, Highlights and Warmth. [Documented][tune]
- The current app adds Curves, HSL, Dehaze, and a **Color Grade** tool that tints shadows, midtones and highlights with wheels. [Documented][app] Our three-way grading is directly comparable.
- **Structure** is separate from Sharpening. Google says it raises texture without affecting object edges. [Documented][details] Our Clarity slider needs that edge-aware property; a plain large-radius unsharp mask will create halos. [Inference]
- There is a live histogram during tuning. [Documented][histogram] Our PRD has none.

### 2.5 Lens blur

- The help page describes linear or elliptical focus, pinch to resize and rotate, selectable highlight shape, and three sliders: Blur Strength, Transition, Vignette Strength. [Documented][lens]
- The current listing describes blur **by depth**, with a **Bokeh Boost** for highlights. [Documented][app]

PRD §3.3 covers both generations. Its Falloff control is Snapseed's Transition.

### 2.6 Crop, vignette, monochrome

- **Crop:** aspect ratios, edge dragging, repositioning. [Documented][crop] Straighten and 90° rotation are also there. [Documented][app] The PRD has ±45° straighten but no 90° rotate. Its "orientation flip" only swaps the aspect ratio. 90° rotation is deferred until after v1.
- **Vignette:** a draggable centre, a pinch for size, and separate **Outer** and **Inner Brightness**. [Documented][vignette] Our centre offset matches. Inner brightness is missing.
- **Black & White:** presets, colour filter simulation, Brightness, Contrast, Grain. [Documented][bw] **Noir** adds Wash and Filter Strength. [Documented][noir] Our channel mixer covers the colour filters; offering them as red/orange/yellow/green buttons is friendlier than three weights. Grain is missing, and our "Silver/Film" preset will look thin without it.

### 2.7 Compare, zoom and UX lessons

- Press and hold shows the original, both inside a tool and on the main screen. [Documented][start] Matches our plan. The two are worth separating: inside a tool, compare against "before this tool".
- Pinch is overloaded: it resizes the effect when the on-image dot is active and zooms otherwise. Google needed a help page to explain it. [Documented][zoom] On a Mac we can avoid this: pinch always zooms, handles always resize.
- The redesign drew complaints about lost familiarity, animations, and a finger covering the controls. [Reported][pvc] [App Store reviews][app] Reasonable lessons for us: sliders stay put, and nothing animates over the photo.

## 3. Snapseed's architecture

### 3.1 What is known

**Google has not published Snapseed's overall rendering architecture**, and I found no reliable source for it. Several articles describe Vulkan pipelines or a "neural engine" without evidence; I have ignored them. Three parts are well sourced.

**Object Brush (2025).** From Google Research. [Documented][gseg]

```text
photo ──► heavy image encoder (once per photo) ──► cached features
                                                        │
tap / stroke ──► light decoder (each gesture) ◄─────────┘
                        │
                  768×768 mask
                        │  on gesture end only
                        ▼
      edge-preserving joint bilateral upsample (max 4K)
```

- The encoder runs as soon as the user seems likely to mask, which hides its cost.
- The decoder takes 7.4 ms on an iPhone 16 Pro. The interactive budget is 20 ms.
- Models are 8-bit and run on the GPU through LiteRT and MediaPipe.
- The 4K cap exists so the mask fits in one GPU buffer.

**Control points (2013).** A paper by the Nik/Google team. [Documented][nik]

- Each pixel gets a strength based on its distance from the point in space, brightness and colour. No segmentation is involved.
- The generic form blends the original and filtered image through that strength map, so it works with any filter.
- They recommend a denoised copy of the photo for computing the strengths, otherwise noise shows up in the mask.
- For speed: process only visible tiles (512×512 is typical), and filter at the requested resolution instead of full size.
- The paper says the technique is patented as U Point. I did not check patent status. Get that checked before building anything similar.

**RAW (2026).** App analysis reports that Android's RAW decoding uses LibRaw in a separate isolated process. [Reported][jet] We get system RAW decoding from Apple, so this does not apply.

### 3.2 What to borrow

| Snapseed technique | Use in our app |
|---|---|
| Heavy model once, light work per gesture | Run Vision and depth once per photo and cache. Already in the PRD |
| Hide latency by starting early | Subject mask on open; start depth when the Lens Blur section expands |
| Low-res mask, edge-aware upsample | The correct way to use `CIGuidedFilter` (section 4.2) |
| Upsample only when the gesture ends | Paint with a cheap mask, refine on mouse up |
| Filter at display resolution | Proxy preview, with the radius fix in section 4.1 |

### 3.3 Other editors

**darktable** solves preview versus export with separate pipelines for export, thumbnails and the editing view. The editing view processes only visible pixels. Its manual warns that this can make the view differ from the export, especially for sharpening and local contrast, and offers a slower high-quality mode as the fix. [Documented][dt] We will hit the same problem.

**RapidRAW** is the closest open-source relative: Rust, WGSL shaders on the GPU, and `.rrdata` sidecars. [Reported][rrl] Its changelog shows it later added an edge-aware filter for AI masks, Depth Anything V2 depth masks, visible-region rendering, mask intersection, and the removal of its mask limit. [Documented][rr] It is AGPL-3.0, so read it for ideas and do not copy code into a closed app.

## 4. Architecture findings for our PRD

### 4.1 Preview and export will not match as written

A 20 px blur on a 2,560 px proxy is a much stronger effect than 20 px on an 8,064 px original. This affects blur, clarity, sharpening, mask feathering and guided-filter radius.

- Store every spatial value as a fraction of the image's long edge, and convert to pixels at render time.
- When zoom exceeds the proxy's resolution, render the visible region from the full-size source. Otherwise 100% zoom shows an upscaled proxy, and sharpening cannot be judged.
- Add one automated check: render the same edit both ways, downscale the export, and compare within a tolerance.

### 4.2 Mask refinement

`CIGuidedFilter` exists at runtime but is missing from Apple's typed Swift filter list, so it must be created by name. [Tested]

I gave it a mask whose edge was 4 px away from the real edge in the photo:

| Input mask | Result |
|---|---|
| Same size as the photo, four radius/epsilon settings | Unchanged. No refinement at all |
| 1/8 size | Upsampled to full size, with the edge moved onto the real one |

- Use `generateMaskForInstances`, which Apple's header describes as the low-res, un-upscaled mask. The alternative, `generateScaledMaskForImage`, is already high-res and leaves the filter nothing to do. [Documented in SDK]
- The output overshot, reaching −0.33 and staying slightly below 0 further out. Clamp to 0–1 before blending. [Tested]
- `CIEdgePreserveUpsample` handled the same case without meaningful overshoot and has a typed API. Compare both on real hair. [Tested]
- Use only the newer Swift `GenerateForegroundInstanceMaskRequest`, available since macOS 15. The older `VN` version in the PRD is not needed. [Documented in SDK]
- Vision returns separate numbered instances. Letting the user click one person in a group is a cheap addition.

### 4.3 Lens blur is the riskiest feature

- **Smearing.** With a white subject kept sharp and a black background blurred at radius 20, the background read 0.47 at 2 px from the edge and still 0.17 at 20 px. In a photo that is a glow around the subject. [Tested]
- **Bokeh.** `CIBokehBlur` takes one radius for the whole image and has no mask input. [Documented in SDK]
- **Portrait filter.** `CIDepthBlurEffect` takes a disparity image, an aperture and facial landmarks. It suits iPhone Portrait files, as the PRD says, not general photos.
- **Depth model.** Apple's Depth Anything V2 Small is Apache-2.0, 49.8 MB in 16-bit form, and takes 24.6 ms on an M3 Max and 32.8 ms on an M1 Max. [Documented][hf] Running it once per photo is not a concern.
- **Depth resolution.** The model card evaluates at 518×396, so depth needs the same edge-aware upsampling as masks.
- **Focus.** Click-to-focus should blur by distance from the clicked depth: `abs(depth − focusDepth)`, minus a sharp zone, then falloff. Using raw depth as the blur mask can only focus at one extreme.

**Recommendation:** spend the first prototype here. Try a background-only blur (fill the subject area before blurring, then composite the sharp subject on top). If that is not good enough, write a custom Metal gather kernel that ignores in-focus neighbours.

### 4.4 HDR and colour

I passed a colour of (4.0, 2.0, 0.5) through the PRD's filters at default or neutral settings: [Tested]

| Behaviour | Filters |
|---|---|
| Kept values above 1.0 | Exposure, Temperature/Tint, Highlight/Shadow, Vibrance, ColorControls, ToneCurve, ColorPolynomial, UnsharpMask, MaskedVariableBlur, BokehBlur, VignetteEffect |
| Clipped them | `CIPhotoEffectMono`, `Noir`, `Tonal`, and `CIColorCurves` with its default 0–1 domain |

- The photo effects have an extrapolate option that kept highlights in my test. Still, a matrix plus our own curve is more controllable.
- This tested neutral settings only. Recheck at strong slider values.
- **HDR is in v1 (decided).** HDR and SDR previews are each matched with their own export.
- **HDR export works.** I gave Core Image an SDR version and an HDR version of a test image. JPEG and HEIF both saved an ISO gain map, and reopening returned the highlights at 3.998 against an original of 4.0. [Tested]
- **Android compatibility is open.** The JPEG had ISO gain-map data but no `hdrgm` metadata, which Google's Ultra HDR format defines. [Tested] [Documented][uhdr] Whether the phone shows our files as HDR needs a real check.
- **Apple's tone mapping darkens HDR photos.** `CISystemToneMap`, mapping to SDR, left ordinary SDR images alone. With content headroom 4, it turned 0.2 into 0.126 and 1.0 into 0.567. [Tested] Use our own curve that leaves midtones alone.
- **This Mac cannot display HDR.** Its 1080p monitor reports a maximum headroom of 1.0. [Tested]
- **RAW is not linear by default.** `CIRAWFilter.boostAmount` defaults to 1, a full tone curve; 0 gives a linear response. [Documented in SDK] Start with the default because it looks right to users, and record the choice in the sidecar.
- For RAW files, apply exposure and white balance in `CIRAWFilter`, not after decoding. It exposes both, and also `scaleFactor` for making the proxy. [Documented in SDK]

### 4.5 Rendering setup

| PRD decision | Verdict |
|---|---|
| Two contexts, caching on for preview and off for export | Good. Apple advises caching off for *video* because each frame differs; a still photo under a moving slider is the opposite case. [Documented][wwdc20] |
| Preview context shares the view's Metal queue | Good. Apple recommends this to avoid stalls between queues. [Documented][wwdc20] |
| `enableSetNeedsDisplay = true` | Good. The header says it also pauses the render loop |
| Raised memory limit for export | Measure first. The header warns that larger values may increase memory use, which works against §7 |

Missing from the PRD: set `framebufferOnly = false` on the view so Core Image can use Metal compute, and give the render destination a *block* returning the texture so work can start before the previous frame finishes. [Documented][wwdc20]

**Speed on this M4** [Tested]. Median of 12 renders, noise image, caching off:

| Graph | 2560×1707 proxy | 8064×6048 (48 MP) |
|---|---|---|
| Global grade (4 filters) | 1.1 ms | 170 ms |
| Plus 4 masked grades | 4.5 ms | 159 ms |
| Plus variable blur | 7.9 ms | 253 ms |

A 120 fps frame is 8.3 ms and a 60 fps frame is 16.7 ms. The proxy approach therefore looks viable at 60 fps, with 120 fps tight. This excludes clarity, three-way grading, the guided filter, display and UI work. The 48 MP figures probably include re-uploading the source image, which would explain why the first two are so close; treat them as rough. They do confirm that full-size live preview is not realistic.

### 4.6 Data model

- **Brush strokes.** Store a list of strokes: normalised points, size, hardness, opacity, paint or erase. This makes undo, the sidecar and export-resolution replay all work. Rasterise into the `.r16Float` texture as a cache.
- **Combining masks.** §3.1 says masks are combinable, but §4 has no field for it. In the pipeline, overlapping masks simply stack their grades. Either say so, or add an add/subtract/intersect operation.
- **View state.** `activeMaskTarget` and `maskCacheFlags` are UI and cache state. Inside the snapshot, switching tabs would create an undo step. Move both out.
- **Undo grouping.** Record one step per completed drag, not per slider tick.
- **Sidecar.** Add a schema version, and a fingerprint of the source file so an edit is not applied to the wrong photo. Avoid relying on an absolute `fileURL`, which breaks when the file moves.
- **Sandboxing.** Not needed: the app is a direct download (decided), so it can write sidecars beside photos. Keep an app-managed folder as fallback for read-only locations.

### 4.7 Pipeline order

The PRD's order is sensible. Two notes:

- Masks live in source-image coordinates because crop comes last. Canvas handles therefore need the inverse of the crop and rotation transform. Build that mapping once and use it for brush, gradient and focus point.
- Subject and Background masks are inverses, so their soft edges both apply partial grades. Strong opposing edits may show a seam. Test early.

### 4.8 What the macOS 26 target gives us

All of these need macOS 26 and are in the installed SDK. No availability checks or fallbacks are needed.

| Addition | Use |
|---|---|
| `CISystemToneMap` | Reference for comparison only. It darkens midtones in HDR photos (section 4.4) |
| `insertingTiledIntermediate()` | Cache a stage in tiles, for example everything before the slider being dragged. Works even with context caching off |
| `CIRAWFilter.isHighlightRecoveryEnabled` | RAW highlight recovery, on by default where supported |
| `CISignedDistanceGradientFromRedMask` | Distance from a mask edge. Useful for growing, shrinking or feathering a mask, and possibly for limiting blur smear |
| `CIToneCurve.extrapolate` | Tone curves that handle values above 1.0 explicitly |
| `CIRenderDestination.captureTraceURL` | GPU traces for performance work |
| SwiftUI `glassEffect` and `Slider(neutralValue:)` | Floating toolbars, and the centre detent for bipolar sliders |

- **Tone mapping test.** An input of (4.0, 2.0, 0.5) mapped for a standard display came out at 1.12 in red, slightly above 1.0 in our working space. Keep a final clamp. [Tested]
- **Glass stays off the photo surround.** It picks up colour from what is behind it, which works against the PRD's neutral grey for judging colour. Use it on floating toolbars only. [Inference]
- **Intel.** macOS 26 is the last version that runs on Intel Macs, and only a few models. [Reported][intel] **Decided:** Apple Silicon only, so there is one architecture to build and test.
- **What does not change.** Nothing here fixes the lens blur smearing, the brush data model or the preview/export mismatch. Section 1 still stands.

## 5. Fixed slots or an edit list?

**Decided 2026-12-31: the list.** The PRD now uses it. The comparison below is kept for the record.

| | Fixed slots (PRD today) | Snapseed-style list |
|---|---|---|
| Undo, sidecar, UI | Simple | More work |
| Multiple brush or gradient areas | No | Yes |
| User-controlled order | No | Yes |
| Performance | Bounded | Grows with each edit |

**Recommendation: a middle option.** Keep the global pipeline order fixed, but replace the four mask-specific fields with one array:

```text
localAdjustments: [LocalAdjustment]
  id
  mask: subject | background | brush(strokes) | linear(...) | radial(...)
  adjustments: LayerAdjustment
  opacity, isEnabled
```

This is less code than four parallel fields, the render step becomes a loop, and several brush areas come for free. The v1 interface can still show the same five pills. RapidRAW removed its mask limit after shipping, which suggests users do reach it.

## 6. Feature gaps

| Snapseed has | Suggestion |
|---|---|
| Copy/paste edits between photos | Deferred until after v1 (decided). Cheap to add later because the state is `Codable` |
| 90° rotation | Deferred until after v1 (decided) |
| Histogram | Deferred until after v1 (decided) |
| Film grain | Consider for v1 with the monochrome presets |
| Curves, HSL, Dehaze | Later |
| Object Brush | Later. Click-to-pick a Vision instance covers part of it |
| Control points | Skip. Patent question, and AI masks cover most uses |
| Healing, text, LUTs, camera, batch | Skip. Mostly outside the PRD's scope |

## 7. Suggested order of work

1. **Lens blur prototype** on 10 real photos with hair, glass and lights. It is the most likely feature to need custom work.
2. **Mask prototype:** Vision low-res mask, both upsamplers, side by side.
3. **Render core:** state to image graph, with relative radii and the preview/export comparison check.
4. Then the interface.

## 8. Not verified

- Snapseed's rendering engine, colour precision and working colour space. No reliable source.
- How Snapseed's one-touch subject mask and depth blur work inside. Google has only documented Object Brush.
- I did not use the Snapseed app itself; feature descriptions come from Google's pages and reviews.
- Mask, blur and depth quality on real photos.
- U Point patent status.
- What Nothing Phone (4a) Pro files contain: depth, DNG and HDR gain maps. Apple's list of 917 supported RAW cameras on this Mac has no Nothing entry. [Tested]

## Prototype results

Tested on 31 December 2026 on an M4 Mac mini with macOS 27.3.1 and 11 photos from a Nothing Phone (4a) Pro. The code is in `Prototypes/`.

### Subject masks

- Vision took about 20 to 30 ms per photo after the first run. Its mask is always 512 × 512.
- It found a subject in 7 of 11 photos, including a flower, birds and a houseboat. In the other 4 it returned `nil`, so that is the "no subject" case.

| Upsampling method | Result |
|---|---|
| Plain scaling | Jagged edges |
| Vision's scaled mask | Smooth, but cuts straight through loose hair |
| `CIEdgePreserveUpsample` | Same as Vision's |
| `CIGuidedFilter`, epsilon 0.0001 | Follows hair, but makes holes in solid areas |
| **`CIGuidedFilter`, radius 4, epsilon 0.001, locked** | **Follows hair, with no damage to solid areas** |

"Locked" means the result is clamped between a slightly shrunk and a slightly grown copy of Vision's mask (6 px at 512 px), so only the edge can change. It is needed: without it, one photo still had errors of up to 87% in solid areas. With it, none of the 8 masks tested had an error above 5%.

### Depth model

- Depth Anything V2 Small, 16-bit: 48 MB, 518 × 392 input, about 22 ms per run. Loading took about 50 ms, and 5.5 s in one run that was probably the first compile.
- Larger values are nearer. Scale each result to its own minimum and maximum.
- Portrait photos were stretched to the landscape input and still gave good depth.
- It treats flat walls as flat, so a person close to a wall gets little background blur.

### Lens blur

Times are for the blur step alone on a 2560 px proxy.

| Method | Time | Result |
|---|---|---|
| `CIMaskedVariableBlur` with depth only | 4 ms | Hair smears and the raised hand goes soft. Rejected. |
| A: fill the subject area, then `CIMaskedVariableBlur` | 8 to 9 ms | Clean hair, but highlights blur into soft smudges |
| B: own gather kernel, half size, 96 samples | 8 to 11 ms | Clean hair and round highlight discs, closest to the phone |
| B with 48 samples | 6 to 8 ms | Faint ripple in smooth areas |
| B at full proxy size, 96 samples | 18 to 23 ms | No visible gain over half size |

What made the difference in A and B was using the subject mask as well as depth: the whole subject stays sharp, and the background is blurred without any subject colour.

**Edge specks, fixed:** near objects first had thin sharp lines along their edges. Between a near object and a far background, smoothed depth passes through the focus distance, so a sliver looks in focus. The fix is to work out the blur amount on the small depth map, close gaps in it (3 px), and only then refine it to full size. The cost is that very thin objects in focus can soften slightly.

**Sample count:** 48 and 64 samples show a faint ripple in smooth areas. Use 96 for the still image and export, and 48 only while dragging if speed needs it. At full 12 MP size, 96 samples took 31 ms with the gather at half size.

**Final version (Phase 6):** the gather runs at 1,280 px for every output size, in two layers, with 48 samples while dragging and 192 otherwise. See [phases/phase-6.md](phases/phase-6.md).

### Render core

Phase 2 measurements, every adjustment at a strong value.

| Photo | Fit | 100% zoom | Preview against export: mean / 99% |
|---|---|---|---|
| Phone JPEG, 12 MP | 7.8 ms | 7.7 ms | 0.0030 / 0.029 |
| HDR JPEG (generated) | 8.0 ms | 7.5 ms | 0.0009 / 0.017 |
| Nikon RAW | 7.1 ms | 8.0 ms | 0.0040 / 0.032 |

- The last column was measured with a flawed method that exaggerated it. Corrected in Phase 4: means of 0.0001 to 0.0025, 99% at 0.0007 to 0.020.
- Times are medians for a 2560×1600 canvas in Release, including building and encoding. Without clarity it is about 5 ms, without sharpening about 4 ms.
- Our one-pass sharpening kernel replaced `CIUnsharpMask`, and a plain downsample replaced the blur before clarity. Together they cut about 4 ms.
- RAW at 100% took 48 ms while it was decoded every frame. The decoded photo now stays in memory: 8 bytes per pixel, about 100 MB at 12 MP. Changing exposure or white balance on a RAW file still decodes again.
- An idle window with a photo open used no GPU time over 10 seconds.
- Core Image tone-maps lazily loaded HDR files when the destination is SDR, so HDR photos are decoded into memory before export.

## Sources

**Google:** [Object Brush segmentation][gseg] · [Control points paper (2013)][nik] · [Ultra HDR image format][uhdr] · [App Store listing][app] · Help: [Stacks][stacks], [Getting started][start], [Save and export][save], [Tune Image][tune], [Details][details], [Selective][selective], [Lens Blur][lens], [Crop][crop], [Vignette][vignette], [Black & White][bw], [Noir][noir], [Histogram][histogram], [Zoom conflicts][zoom]

**Apple:** [WWDC20: Optimize the Core Image pipeline][wwdc20] · [Depth Anything V2 Core ML model card][hf] · macOS SDK headers installed on this Mac (Core Image, Vision, MetalKit)

**Other editors:** [darktable pixelpipe][dt] · [RapidRAW repository][rr] · [RapidRAW overview, LinuxLinks][rrl]

**Press:** [TechRadar on Intel support][intel] · [9to5Google on 3.0][9to5] · [ProVideo Coalition on 4.0][pvc] · [Jetstream on 4.1][jet]

[gseg]: https://research.google/blog/introducing-interactive-on-device-segmentation-in-snapseed/
[nik]: https://research.google.com/pubs/archive/41338.pdf
[app]: https://apps.apple.com/us/app/snapseed-photo-editor/id439438619
[stacks]: https://support.google.com/snapseed/answer/6155543?hl=en
[start]: https://support.google.com/snapseed/answer/6155517?hl=en
[save]: https://support.google.com/snapseed/answer/6155519?hl=en
[tune]: https://support.google.com/snapseed/answer/6157802?hl=en
[details]: https://support.google.com/snapseed/answer/6157856?hl=en
[selective]: https://support.google.com/snapseed/answer/6157827?hl=en
[lens]: https://support.google.com/snapseed/answer/6158242?hl=en
[crop]: https://support.google.com/snapseed/answer/6157587?hl=en
[vignette]: https://support.google.com/snapseed/answer/6181707?hl=en
[bw]: https://support.google.com/snapseed/answer/6158232?hl=en
[noir]: https://support.google.com/snapseed/answer/6158206?hl=en
[histogram]: https://support.google.com/snapseed/answer/6155548?hl=en
[zoom]: https://support.google.com/snapseed/answer/6182780?hl=en
[wwdc20]: https://developer.apple.com/videos/play/wwdc2020/10008/
[hf]: https://huggingface.co/apple/coreml-depth-anything-v2-small
[dt]: https://docs.darktable.org/usermanual/stable/en/darkroom/pixelpipe/the-pixelpipe-and-module-order/
[rr]: https://github.com/CyberTimon/RapidRAW
[rrl]: https://www.linuxlinks.com/rapidraw-non-destructive-gpu-accelerated-raw-image-editor/
[9to5]: https://9to5google.com/2025/06/12/snapseed-3-0-update-iphone/
[pvc]: https://www.provideocoalition.com/google-launches-snapseed-4-0-for-android/
[uhdr]: https://developer.android.com/media/platform/hdr-image-format
[jet]: https://jetstream.blog/en/android-ios-snapseed-v4-1-release/
[intel]: https://www.techradar.com/computing/mac-os/its-official-your-intel-mac-wont-get-macos-27-with-macos-tahoe-26-marking-the-end-of-an-era
