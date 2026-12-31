# Phase 5: Brush

**Goal:** paint and erase a mask by hand, for areas that Subject and gradients cannot reach. Strokes survive undo, reopening and export.

This is the working checklist. [plan.md](../plan.md) keeps the summary, [design.md](../design.md) says how things look.

## What we already know

**Drawing.** A stroke can be drawn as round-ended line segments instead of many overlapping stamps. Each pixel takes its value from the distance to the line, and the strongest value wins. This gives smooth edges at any size, needs no stamp spacing, and cannot build up within one stroke.

**Speed.** Measured in a small test program, drawing masks only. Radius is a fraction of the long edge. 60 fps needs 16.7 ms.

| Drawing | Preview, 2560 px | Full size, 8160 px (50 MP) |
|---|---|---|
| Stroke of 200 segments, radius 3% | 0.6 ms | 0.7 ms |
| Stroke of 1,000 segments, radius 10% | 2.2 ms | 12 ms |
| 300 strokes of 200 segments, radius 1% | 10 ms | 45 ms |
| 300 strokes of 200 segments, radius 3% | 26 ms | 248 ms |

- The whole current stroke can be redrawn on every mouse movement. Live painting and rebuilding can then share the same code. The 12 ms case is a very wide brush at 100% zoom, and leaves little time for grading.
- 300 strokes are rebuilt fast enough at opening, so saving a finished mask beside the edits file looks unnecessary.
- The test does not include copying the finished strokes, grading the photo or showing the result. Step 2 measures those.

**File size.** 300 strokes of 200 points take 4.2 MB in today's format. With points rounded to 5 digits and no indentation they take 1 MB. Five digits is under 0.1 pixel at 50 MP.

**Memory.** One mask takes about 10 MB at preview size and 100 MB at 50 MP. Four brush edits at 100% zoom need about 400 MB, plus one more mask while painting.

## Order of work

### Step 1. Drawing strokes
- [x] First check that ordinary drawing shaders can live in the same shader library as the Core Image kernels. The test compiled them separately.
- [x] Draw a list of strokes into an `.r16Float` texture at any size.
- [x] Paint adds towards 1, erase reduces towards 0, each limited by the stroke's opacity.
- [x] Hardness sets where the soft edge begins. At 100%, keep about one pixel of smoothing.
- [x] A single click paints a dot.
- [x] An edit without strokes changes nothing.

### Step 2. Live painting
- [x] Keep the finished strokes as one mask, and redraw only the current stroke over it.
- [x] Hold the current stroke outside the saved state until the mouse is released, then add it as one undo step.
- [x] Reuse Phase 4's drag path: the image below the edit stays in memory, and heavy edits draw at half size.
- [x] Measure the full frame with a large soft brush, at Fit and 100%, on 12 and 50 MP, with four local edits.
- [x] If a long stroke is too slow, draw only its new segments. Not needed: see Results.

### Step 3. Keeping masks in memory
- [x] One mask per brush edit, matched to its strokes, so undo and redo can never show an old one.
- [x] Add one stroke to the existing mask after painting. Rebuild from all strokes after undo.
- [x] Full-size masks only while zoomed in, freed on zooming out together with the full-size photo.
- [x] Free every mask the last frame did not use. This replaces freeing them only when memory is tight.
- [x] Export builds its own mask at full size and frees it afterwards.

### Step 4. Mouse input
- [x] Convert each point to photo coordinates, including crop and rotation.
- [x] Turn off mouse coalescing while painting, so fast curves stay round.
- [x] Skip points closer together than a small part of the brush size.
- [x] Size is chosen in screen points and saved as a fraction of the photo, so zooming in paints finer.
- [x] In Brush, dragging paints. Two-finger scroll, pinch and `Space` + drag still move the photo.
- [x] Double-click does not zoom while a brush edit is selected.
- [x] No painting while the original is shown or the edit is turned off.
- [x] Undo does nothing during a stroke. The stroke always goes to the edit it began on. If the window loses focus, the stroke is finished and kept.

### Step 5. Cursor
- [x] A ring of the brush's actual size, with an inner ring for hardness.
- [x] Hold `Option` to erase. The cursor shows a minus.
- [x] Below 6 pt, a crosshair.
- [x] It follows zoom and size changes at once, and is visible on light and dark photos.

### Step 6. Controls
- [x] Add menu: Brush, with `paintbrush.pointed.fill`. Key `B`, unless a name or number is being typed.
- [x] `B` does nothing if the selected edit is already an empty brush, so it cannot fill the list with empty edits.
- [x] Mask section: Paint / Erase, Size, Hardness, Brush Opacity.
- [x] `[` and `]` change the size.
- [x] These settings belong to the app, not the photo. They are remembered between launches and are not undo steps.
- [x] Changing them affects the next stroke only, never strokes already painted.
- [x] Restore the designed text: "No subject found. Try a brush or gradient instead."

### Step 7. Mask overlay
- [x] Shown while painting, then faded out over 0.6 seconds, unless Show Mask is on.
- [x] No GPU use once the fade is finished.
- [x] With Reduce Motion, it disappears without a fade.

### Step 8. Saving
- [x] Round points to 5 digits when the stroke ends, not while saving. The open photo and the saved one are then identical.
- [x] Save without indentation. Existing edits files still open.
- [x] Measure opening and saving with 300 strokes.

### Step 9. Check and finish
- [x] All tests below pass, together with every earlier test.
- [x] Update plan.md, prd.md, design.md and research.md where something changed.

## Tests

**Drawing**
- [x] A mask painted live is the same as one rebuilt from its strokes.
- [x] The same strokes match at preview and full size, within a tolerance.
- [x] A stroke that crosses itself never goes above its opacity. Two separate strokes do build up.
- [x] Erasing at 100% removes paint completely. Erasing an empty mask changes nothing.
- [x] Undo after ten strokes gives exactly the nine-stroke mask.
- [x] A brush keeps its round shape on a photo that is not square.

**Editing**
- [x] One stroke is one undo step, named "Undo Brush Stroke".
- [x] A stroke lands under the cursor at any zoom, and with crop and rotation.
- [x] The same screen size gives a smaller brush when zoomed in.
- [x] `Option` erases, `Space` + drag pans, and neither leaves the wrong mode behind.
- [x] `B`, `[` and `]` typed in a name go into the name.
- [x] Duplicating a brush edit and painting on the copy leaves the first unchanged.

**Saving and export**
- [x] Strokes reopen identically, and files saved by Phase 4 still open.
- [x] The preview/export match test includes a brush edit.
- [x] Export without opening at 100% first includes the brush.
- [x] Memory returns to its earlier level after zooming out.

## Done when

- Painting holds 60 fps with a large soft brush and four local edits.
- A photo with 300 strokes opens without a noticeable delay.
- Idle GPU use is still zero, and the original file never changes.

## Only you can check

- Whether painting feels immediate, with both a mouse and a trackpad.
- Whether soft edges look natural, and Hardness behaves as you expect.
- Whether the cursor ring is clear on your photos.

## Results

**Speed.** Whole canvas frames while painting with a 400 pt soft brush, 2560×1600, Debug build. Four local edits, one of them a brush with 20 strokes. 60 fps needs 16.7 ms.

| Every edit uses | Zoom | 12 MP, median / worst | 50 MP, median / worst |
|---|---|---|---|
| Light and color | Fit | 4 / 6 ms | 4 / 6 ms |
| Light and color | 100% | 9 / 12 ms | 12 / 18 ms |
| Everything | Fit | 9 / 11 ms | 9 / 12 ms |
| Everything | 100% | 4 / 5 ms | 2 / 3 ms |

- The first frame of a stroke can take up to about 35 ms with heavy edits, or 60 ms the first time after opening.
- "Everything" is faster at 100% because it paints on the preview image and sharpens when the mask has faded.
- The 50 MP photo is a 12 MP one enlarged. There is no real 50 MP photo in the test folder.

**300 strokes of 200 points.** The mask takes 42 ms at preview size and 300 ms at 50 MP. The file is 1 MB, takes 40 ms to write in the background and 26 ms to read. No separate mask file is needed.

**Phase 4 problems found and fixed**

- On Retina screens, gradient handles were in the wrong place when zoomed in. The canvas counts in pixels and the handles in points, and the conversion ignored the difference.
- Show Mask at Fit made a full-size mask for every frame. It now uses the preview size.

**Not tested by hand**

- The feel of the pointer. The ring was checked as a picture, and mouse input with made-up events.
- Hiding the system pointer over the photo, and Reduce Motion.

## Changes from the PRD and design

| Before | Now | Why |
|---|---|---|
| Stamps drawn by a compute shader | Line segments drawn by an ordinary render pass | Smoother, simpler, and cannot build up |
| Draw only new stamps while painting | Redraw the current stroke | Fast in the test, and shares its code with rebuilding. Step 2 confirms it. |
| Refine the edges of brush masks when the stroke ends | Not in version 1 | It would move edges you placed yourself, and the design has no control for it |

## Left for later, on purpose

| Item | When |
|---|---|
| Brush that follows edges in the photo | After v1, with its own switch |
| Pen pressure | After v1 |
| Straight lines with `Shift` | After v1 |
| Painting on a Subject or gradient mask | After v1, together with combining masks |

## Risks

| Risk | Early sign | Fallback |
|---|---|---|
| Drawing shaders do not work in the Core Image library | Step 1 | Put them in a second library |
| Core Image shows an old mask after the texture changes | The mask lags one stroke behind | Make a new image for every change |
| Long strokes with a wide brush are slow at 100% | Step 2 measurements | Draw only new segments |
| Several full-size masks use too much memory | Memory check at 50 MP | Limit mask size and scale up. Soft edges hide the difference. |
| Fast strokes look angular | Quick circles with a small brush | Smooth the path between points |
