# Phase 6: Lens blur

**Goal:** blur the background like a large camera lens would, from depth in Auto mode or from a shape you place yourself.

This is the working checklist. [plan.md](../plan.md) keeps the summary, [design.md](../design.md) says how things look.

## What we already know

**The method is chosen.** Phase 1 compared several. The winner is our own gather kernel, which uses depth and the subject mask together (research.md, "Lens blur"). The prototype is `Prototypes/lens-blur.swift`.

**New measurements** for this plan, on an M4 Mac mini. "Radius" is a fraction of the long edge. The prototype photos used 2%.

| Blur step alone, 2560 px preview | Radius 2% | Radius 4% |
|---|---|---|
| 48 samples | 5.6 ms | 6.0 ms |
| 96 samples | 8.1 ms | 8.8 ms |
| 192 samples | 12.9 ms | 14.5 ms |

| Where the gather runs | 12 MP | 50 MP | Mean difference from the preview |
|---|---|---|---|
| At half the output size | 21 ms | 92 ms | 0.0015 to 0.0025 |
| **Always at 1,280 px** | **12 ms** | **32 ms** | **0.0010 to 0.0011** |

- **Gather at 1,280 px for every output size.** It is faster, and preview and export match better. Sharp areas still come from the full-size photo. Slightly blurred areas may lose detail at 100% zoom, so Step 3 checks that by eye.
- **More samples when still.** At 4% radius, 96 samples leave faint dots and stripes. Use fewer while dragging and more for the still image and export.

**The depth model.** 48 MB, about 22 ms per photo.

| Runs on | First load ever on a Mac | Later loads | Each photo |
|---|---|---|---|
| Neural Engine | 5.8 s | 28 ms | 22 ms |
| GPU | 0.3 s, then 2.1 s for the first photo | under 1 ms | 36 ms |

The 5.8 seconds are macOS preparing the model for the Neural Engine. It happens the first time only, but may return after a macOS update.

**Two problems to solve**

1. **Focusing on the background looks wrong.** The prototype was built for a sharp subject. When the subject is the blurred part, it keeps a firm edge and looks like a soft cut-out. A real lens spreads a near, blurred object over what is behind it.
2. **Highlights can move out of their area.** The roll-off uses a map of the brightest possible value for each pixel, made from the masks of the local edits (Phase 4). Blur spreads bright light past those masks, where the map is too low, and it would be clipped.

## Order of work

### Step 1. Depth
- [x] Add the model to the app. It stays out of git, so the app must also build and run without it, with Auto turned off and a message.
- [x] Write down where to download it and where to put it.
- [x] Make the depth map once per photo in the background, always from the unedited SDR photo, and keep it like the subject mask.
- [x] Scale it to 0…1 using its own range. A completely flat result means no blur, not a division by zero.
- [x] Load the model when the Effects tab first opens, not when the app starts.
- [x] Measure which is better on first use: Neural Engine, or GPU.
- [x] Export waits for depth if it is not ready, as it does for the subject.

### Step 2. Blur amount
- [x] Focus depth is read at the focus point, averaged over a small area so one odd pixel does not matter.
- [x] Amount is the distance from the focus depth, minus a sharp zone, then falloff.
- [x] Work it out on the small depth map, close gaps, then refine it to the photo's edges. This order fixed the edge specks in Phase 1.
- [x] If the focus point is on a subject, that subject stays fully sharp. Use only the subject under the point, so other people further away can blur.
- [x] Radial: sharp inside the ellipse. Linear: a sharp band with blur on both sides. Neither uses depth or the subject.

### Step 3. The blur
- [x] Gather kernel at 1,280 px, with sharp areas composited from the photo at output size.
- [x] Strength is a fraction of the long edge: 0 to 100 gives a radius of 0 to 4%, so 50 matches the prototype.
- [x] Highlight Boost makes bright spots count more, so they become discs. It must never create a value brighter than its neighbours.
- [x] **Problem 1:** let near, blurred objects spread over sharper areas behind them, with a soft edge.
- [x] Remove dots and stripes at full strength: more samples when still, or a different pattern per pixel.
- [x] Outside the photo's edge, repeat the edge, so borders do not darken.
- [x] Compare the 1,280 px gather with a larger one at 100% zoom by eye. Raise it if areas with little blur look soft or blocky.
- [x] **Problem 2:** grow the brightness map by the blur radius before the roll-off.
- [x] Runs after local edits, as PRD §6 says.

### Step 4. Speed
- [x] While a blur control is dragged, keep the image before the blur in memory and redo only the blur.
- [x] While an adjustment is dragged with blur on, use fewer samples, and half size if still too slow. Reuse Phase 4's rule by giving blur its own cost.
- [x] Measure at Fit and 100%, on 12 and 50 MP, with four local edits.
- [x] At 100% zoom, only the visible part and one blur radius around it is drawn.
- [x] Free the depth and blur images with the photo.

### Step 5. Effects tab
- [x] Adjust and Effects in the toolbar's centre, keys `A` and `E`. Crop joins in Phase 7.
- [x] Lens Blur card as in design §9.7: switch, Focus (Auto, Radial, Linear), Strength, Falloff, Highlight Boost, Show Depth.
- [x] Turning it on starts at Strength 50 in Auto, with the focus on the subject if there is one, otherwise in the middle.
- [x] Spinner beside Show Depth and dimmed sliders while depth is being made. Radial and Linear work meanwhile.
- [x] A message if depth cannot be made.
- [x] Turning it off keeps the settings.
- [x] Each change is one undo step with a clear name.
- [x] Black & White and Vignette cards come in Phase 7. No empty cards until then.

### Step 6. Canvas
- [x] Auto: a click sets the focus. A drag still pans, and a double-click still zooms and does not leave a changed focus behind.
- [x] 44 pt focus frame that pulses once. No pulse with Reduce Motion.
- [x] Hint "Click to change focus", fading after 3 seconds.
- [x] Radial and Linear reuse the Phase 4 handles. Falloff replaces Feather.
- [x] Handles and brush of the selected edit show only on Adjust, blur controls only on Effects. Keys `[` and `]` do not act on Effects, and `B` switches to Adjust first, because it adds a brush edit.
- [x] Show Depth: the depth map in greys, near is bright. Never in an export.
- [x] Focus can be moved with the arrow keys and VoiceOver. Built, not tried with VoiceOver itself.

### Step 7. Check and finish
- [x] Add the model's Apache-2.0 licence to the app.
- [x] Look at all test photos: focus on the subject, on the background, and at full strength.
- [x] All tests below pass, together with every earlier test.
- [x] Idle GPU use is still zero.
- [x] Update plan.md, prd.md, design.md and research.md where something changed.

## Tests

**Blur**
- [x] Off, or Strength 0, changes nothing at all.
- [x] The focused area is identical to the photo without blur.
- [x] A sharp white subject on black leaves no glow in the background, the failure found in Phase 1.
- [x] A near, blurred object spreads over a sharp background.
- [x] A small bright light becomes an even disc of the right size.
- [x] A flat grey photo stays the same grey, including at the borders.
- [x] No SDR value above 1.0, and HDR stays within its target, with bright local edits and full Highlight Boost.
- [x] The preview/export match test includes blur, in all three modes.

**Depth**
- [x] A flat depth map gives no blur and no invalid values.
- [x] Portrait photos have depth the right way up.
- [x] An export started before depth is ready still has the blur.
- [x] Without the model, the app opens, Radial and Linear work, and Auto explains itself.

**Editing**
- [x] A click sets the focus under the pointer at any zoom, on Retina and ordinary screens.
- [x] One undo step for each click, drag and switch.
- [x] Saved blur settings reopen identically.
- [x] The kept image follows every change before the blur.
- [x] Only the focused subject stays sharp among several.
- [x] The handles match where the blur starts and is full.

## Results

96 tests pass, with and without the depth model in the app. With a blurred photo open and nothing happening, GPU and processor use are zero.

**Depth runs on the GPU, always.** A new launch needs 53 ms to load the model, 136 ms for the first photo and 36 ms after that. The Neural Engine saves 14 ms per photo, which is not worth its 6 second first use.

**Two layers.** What is in front of the focus and what is behind it are blurred separately, then put together with the sharp photo. This solved problem 1: near objects now melt over the background. Both layers are always made at 1,280 px and kept, so zooming does not blur again.

**Preview and export** differ by 0.0006 on average at most, and 99% of values by less than 0.007, in all three modes.

**Speed.** Milliseconds per canvas frame of 2560 × 1600, middle of nine frames. "Heavy" means every slider in use on the photo and on four local edits. Light means light and colour sliders only. Other work on the Mac makes these vary.

| Dragging | 12 MP, light | 12 MP, heavy | 50 MP, light | 50 MP, heavy |
|---|---|---|---|---|
| **Strength, Fit** | **10** | **11** | **11** | **11** |
| Strength, 100% | 16 | 10 | 21 | 11 |
| Falloff, Fit | 17 | 17 | 17 | 17 |
| Exposure of the whole photo, Fit | 20 | 32 | 20 | 32 |
| Exposure of the last edit, Fit | 11 | 14 | 11 | 14 |

- 60 fps needs 16.7 ms. Strength holds it at Fit. Exposure of the whole photo with blur on runs at about 30 to 50 fps.
- While dragging, the blur is made at 960 px with 48 samples, which looks slightly grainy. Letting go redraws it at 1,280 px with 192 samples, which takes 70 to 300 ms once.
- Panning at 100% with everything heavy is about 17 fps. That is the local edits, not the blur, and belongs to Phase 9.
- 50 MP is a 12 MP photo enlarged.

**Seen on the test photos**

- Hair, petals and birds' legs are clean. With two birds, only the one in focus is sharp.
- At full strength, faint outlines of near leaves can remain.
- Things at the same distance as the subject stay sharp, as with a real lens. On the flower photo that includes a few leaves in a corner.

**Not tested by hand**

- Clicks were made-up events. The hint, pulse, Reduce Motion and VoiceOver were not tried on screen.
- No photo with small lights at night, and none with three or more people.

## Done when

- You approve the results on the test photos.
- Bright lights become clean discs, not grey smudges.
- Dragging Strength holds 60 fps at Fit.
- The original file never changes.

## Only you can check

- Whether the blur looks like a real lens, next to a portrait from your phone.
- Whether clicking to focus picks what you meant.
- Whether 0 to 100 feels like the right range for Strength.

**Photo wanted:** a night scene with small lights, in `TestPhotos/`. It is the best test for discs, and there is none yet. Until then I test with generated lights.

## Changes from the PRD and design

| Before | Now | Why |
|---|---|---|
| Read depth from iPhone Portrait photos, with `CIDepthBlurEffect` | Not in version 1 | There is no such photo to test with, and the depth model handles those photos too |
| Fill the subject area, then blur | Gather kernel | Decided in Phase 1. The PRD still lists both. |
| Spinner beside Focus | Beside Show Depth | At the narrowest inspector there is no room beside Focus |

## Left for later, on purpose

| Item | When |
|---|---|
| Depth from iPhone Portrait files | When there is a sample photo |
| Painting corrections onto the depth map | After v1 |
| Lens shapes other than a circle | After v1 |

## Risks

| Risk | Early sign | Fallback |
|---|---|---|
| Near objects still look cut out when the background is in focus | Step 3, on the flower photo | Blur the near part separately and lay it on top |
| Blur and four heavy edits are too slow together | Step 4 measurements | Half size while dragging |
| Depth is wrong on glass, mirrors or thin objects | Show Depth | Radial and Linear |
| The first use waits about 6 seconds | Measured above | Use the GPU for the first photo, and the Neural Engine after that |
| Finding one subject among several is unreliable | Photos with two people | Keep every subject sharp |
| The model makes the app 48 MB larger | Known | Accept |
