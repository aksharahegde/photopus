# Phase 32: Haze that grows with distance

**Goal:** Negative Dehaze (adding haze) uses the depth map, so haze thickens with real distance: the far hills fade, the near rocks stay clear. The added haze takes its colour from the far part of the photo, blue over a valley and warm at sunset, instead of always grey. Positive Dehaze renders exactly as it does today.

Done. Built and tested; see **What building changed**, which wins where this plan and the code differ. From the backlog ("Haze"): Phase 26's deferred **Atmosphere by depth** and **A coloured airlight**.

## Why

- Today negative Dehaze mixes towards the airlight by the dark channel's haze. That stands in for distance, but it is really "how pale is this patch". A white wall in front gets as much haze as the far ridge, and a dark far forest gets almost none. Adding haze to a clear photo, which is when people reach for it, finds almost no haze to grow from.
- The depth map is already there: Depth Anything V2 runs once per photo for Lens Blur and Auto's haze measure.
- The added haze is always grey. Real atmosphere takes the colour of the sky near the horizon: blue in the day, gold at sunset. Grey haze over a sunset looks like fog on the lens.
- Phase 26 chose a grey airlight for **removing** haze on purpose (casts stay with Temperature and Tint, and Auto's white balance would correct the cast twice). That reasoning still holds, so positive Dehaze doesn't change.

## What changes for the user

- The Dehaze slider is the same, −100 to +100, in Detail, for the whole photo and in local edits. Nothing new in the UI.
- **Below 0**, when the depth map is found:
  - the haze follows distance: near things barely change, far things fade towards the haze colour, the sky becomes the haze;
  - the haze is tinted by the far part of the photo, half way between grey and that colour, at the same brightness as today's grey.
- The first time a photo gets negative Dehaze, the depth map is found (as for Lens Blur, about a second on first use); until then, and on a Mac without the depth model, it works as today's dark-channel haze, with the tint.
- **Above 0:** exactly as today.
- **Files:** no new setting, so no new schema. A saved edit with negative Dehaze looks different in 1.6: haze by distance instead of by paleness. Photopus 1.5 opens 1.6 files and draws them the old way.
- Auto, taste and presets are unaffected: Auto only ever sets positive Dehaze (it keeps a negative value you set, which then gets the new look), and taste never takes it below zero (`tasteNeverTakesItBelowZero`). Describe an Edit's "more haze" sets negative Dehaze and gets the new look.

## Design

```text
RenderGraph.build / apply / adjust   + depth: CIImage?  (DepthMap.Found.small, 0 far … 1 near), default nil
dehazed(image, base:, depth:, amount:)
  amount > 0:  unchanged, depth ignored
  amount < 0:  haze(base, depth:) gives
                 d      = with depth: hazeByDepth(depth stretched to small.extent) = 1 − e^(−β·(1/max(depth, ε) − 1))
                          without:    dark / A, as today
                 coefficients = guided filter of d against log brightness (hazeMoments with a constant 1 as its
                          airlight in the depth case, so d isn't divided by A; hazeCoefficients as today)
                 far    = CIAreaAverage of hazeWeight(small, d) = (rgb·d², d²), clamped to extent like the airlight
               dehaze kernel, negative branch:
                 c   = far.rgb / far.a, its brightness made equal to A, then mixed half way with grey A
                 J   = I·t + c·(1 − t),   t = 1 − 0.95·|amount|·d
Renderer.sharp   passes photo.depth.found?.small to build and to apply
Editor           finds depth when an edit adds haze; export waits for it
```

| Question | Decision | Why |
|---|---|---|
| How haze grows with distance | `d = 1 − e^(−β·z)`, `z = 1/max(depth, ε) − 1`, β tuned by eye (start 0.3), ε = 0.02 | Depth Anything gives relative **inverse** depth, stretched 0…1 per photo with the nearest point at 1. `1/depth − 1` is then a relative distance: 0 at the nearest point, 1 at half its disparity, large far away. Without it, everything past the foreground reads as equally far. `1 − e^(−βz)` is the haze model's own `1 − t` |
| Edges | The same guided filter as today, with `d` in place of the dark channel | The depth map is about 518 px and soft at edges. The filter against log brightness makes the haze follow the photo's edges, at full size, with code that already exists |
| Airlight brightness | Today's `A` | Adding haze shouldn't get brighter or darker than it does today. Only the tint is new |
| Airlight colour | The `d²`-weighted average colour of the 640 px copy, half way to grey | With depth that is mostly the sky and the far land, the colour haze takes in real air. `d²` keeps the soft depth edges from bleeding near colours in. Half way keeps a saturated sunset from turning everything orange. One `CIAreaAverage`, no read back. Rgb is clamped to 0…1 before weighting, so `(rgb·w, w)` is valid premultiplied colour and the average's rgb/alpha is the weighted mean |
| Tint without depth | Yes, weighted by the dark-channel `d` | The same code, and pale far patches are still a fair guess at the haze colour |
| Positive Dehaze | Grey, no depth, and no extra work | Phase 26's reasoning stands. `haze` takes the depth path and the far average only when the amount is negative. A test pins that positive renders the same with and without a depth map |
| Local edits | Same depth, same airlight from the whole photo | As Phase 26: a small mask mustn't pick its own airlight |
| Preview and export | Both get the same depth and the same 640 px guide | Export waits for depth (below). The depth map is the unedited photo's, the same at every size |
| Depth arriving late | Preview redraws when it is found | `Photo.known` already includes depth, so cached pictures and the finished key are outdated when it arrives, and the canvas observes `editor.depth` |
| Schema | No change | No new field. Older versions read the same value and draw it the old way, which is acceptable for a look change |

### Kernels (Adjust.metal)

- `hazeByDepth(depth, beta)` → `1 − exp(−beta · (1 / max(depth.r, 0.02) − 1))` in all channels.
- `hazeWeight(s, d)` → `w = d.r²`, `float4(clamp(s.rgb, 0, 1) · w, w)`, for the weighted average.
- `dehaze` gains a `far` sample. The positive branch is unchanged, reading only `airlight.r`. The negative branch uses the tinted airlight; when `far.a` is about 0 (nothing far), it falls back to grey.

### Where the code goes

- `Render/RenderGraph.swift`: the `depth` parameter through `build`, `apply`, `adjust`, `dehazed` and `haze`, at every call: `build`'s two `adjust`s and its `apply`, `apply`'s `one` for the image and for the guide, and Clarity's guide `adjust`. Missing one makes preview and export differ. `haze` stretches the depth to `small.extent` non-uniformly (the model squashes the photo into its own shape), as `LensBlurRender.fit` does, and returns the far colour too.
- `Render/Kernels.swift`: load the two kernels.
- `Render/Renderer.swift`: `sharp` passes `photo.depth.found?.small` to `build` and to the cached path's `apply`. Orientation matches: depth comes from `plain`, the same uncropped, turned-upright decode as `source`; crop comes later.
- `Model/EditState.swift`: `EditDocumentState.addsHaze`: global Dehaze below 0, or any local edit that is enabled, has opacity above 0 and Dehaze below 0 (what `apply` draws, so a hidden edit doesn't make export wait).
- `Model/EditorBlur.swift`: `findDepth`'s guard also passes when `state.addsHaze`. Load and Apply Anyway already call it. `Model/Editor.swift`: the `state` `didSet` calls `findDepth()` every time (its `depth == .unknown` guard makes that free); `findWhatIsNeeded` waits for depth when `addsHaze`. That one function serves export, its preparation and the kept picture, so no other wait is needed.
- `PhotopusTests/HazeTests.swift`: tests below; `HazeStrip` becomes `async`, waits for depth and shows −80, −40, 0, 30, 60, 100.
- Docs: PRD Dehaze line, design.md if it mentions how negative haze works, README's Bring out detail row if needed, CHANGELOG, Phase 26's Known limits and Deferred point here.

## Tests

Depth is a made-up ramp in every test (the depth model isn't in git, so CI has none): an image for `RenderGraph`, and `photo.depth.set(values, w, h, guide:)` for the renderer.

- **Grows with distance:** a flat colourful scene with a depth ramp (near at the bottom, far at the top). At −80, how far each row moved towards the airlight grows from bottom to top, and the nearest tenth moves less than a fifth as much as the farthest tenth.
- **Not by paleness:** a pale wall near and a dark forest far. With depth, the forest moves towards the airlight more than the wall.
- **Takes the far colour:** a grey-ish scene whose far rows are blue sky. At −100, in a far row, the output's blue over red is higher than that of `I·t + A·(1 − t)` with the grey `A` (worked out from the same `t`), and its brightness is within 5% of it.
- **Positive unchanged:** `adjust(scene, +60, depth: ramp)` equals `adjust(scene, +60, depth: nil)` pixel for pixel.
- **Without depth still adds haze:** the existing `negativeAddsHaze` passes.
- **Preview and export match** with depth set: a new test beside `previewAndExportMatch` (which keeps its +80), with a global −40 and a local −50 edit, on the fixture with a ramp set as its depth.
- **Editor:** setting a global Dehaze of −30 starts finding depth (`editor.depth` leaves `.unknown`) on the Adjust tab; a positive one doesn't.
- Full suite, and the haze strip by eye on the 11 test photos at −40 and −80: far hills fade, near stays clear, no halo at the horizon, the tint reads as air not as a cast. γ and the half-way mix are set here.

## Risks

| Risk | Early sign | Fallback |
|---|---|---|
| Depth edges show as halos around near things against the sky | A bright rim round a tree on the strip | A larger `epsilon` or blur in the guided filter for the depth case |
| A photo with no real depth (a wall, a close-up) gets uneven haze | The depth map stretches any small difference to 0…1 | The same as Lens Blur lives with; the slider is the user's choice |
| The tint picks up a coloured near object when little is far | A red car turning the haze pink | Weight by `d²`, or mix less of it |

## Deferred

- **A coloured airlight for removing haze.** Only with a way to keep Auto's white balance from correcting the cast twice.
- **Auto adding haze.** Nothing asks for it.

## What building changed

- β stays at 0.3 after the strip: on the houseboat photo the near water stays clear while the boat and trees fade; on the lake the far shore goes first; a bamboo wall stays clear while the trees above it fade. No halos at the horizon or round the subject.
- The half-way tint reads as air: warm over the backwaters, blue over the lake.
- Without depth, the far average is weighted by the opened dark channel itself (its scale cancels in rgb / alpha), not by dark / A.
- The "not by paleness" test also checks that the old dark-channel haze ranks the wall above the forest, so it shows why depth matters.

## What review changed

- A flat depth map (one distance, or the model failed) is all zeros, which reads as far: every pixel got full haze. `DepthMap.Found.isFlat` now makes added haze fall back to the dark channel.
- The tinted airlight is scaled down if a saturated far colour would push a channel past 1.
- `Renderer.sharp` reads the depth when drawing, after `cached` notes what is known, so depth arriving in between can't be kept as known without it.
- Tests: the far-colour test checks the brightness against the model within 5%; the preview test also draws from the kept picture (as when dragging a local edit); a flat map gives no depth.

## What proofreading changed

- Depth is inverse depth, so haze grows with `1/depth − 1`, not `1 − depth`, which read the whole midground as far.
- `hazeMoments` divides by the airlight; the depth case passes a constant 1.
- The 1×1 far colour is clamped to extent, or the tint would never show and the grey fallback would hide it.
- The far average weighs by `d²`; the depth path and the average run only for negative amounts.
- Every `adjust` and `apply` call gets the depth; the depth is stretched to `small.extent`, not to 640 px.
- Tests use a made-up depth, keep the +80 preview test, and check the tint against the model instead of a grey render that no longer exists.
- `addsHaze` counts only what is drawn; `findDepth` is called from `didSet` every time.
