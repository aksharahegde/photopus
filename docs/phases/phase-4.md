# Phase 4: Local edits

**Goal:** grade different areas of one photo differently, using subject, background and gradient masks. Brush masks follow in Phase 5.

This is the working checklist. [plan.md](../plan.md) keeps the summary, [design.md](../design.md) says how things look.

## What we already know

**Speed.** Measured before planning, on a 2560×1600 canvas in a Debug build. 60 fps needs 16.7 ms. "Cached" means the image before the last edit is kept in memory.

| Each edit uses | No local edits | 1 edit | 2 edits | 4 edits | 4 edits, cached, dragging the last |
|---|---|---|---|---|---|
| Light, color and grading | 1 ms | 2 ms | 3 ms | 5 to 6 ms | 1 ms |
| The same plus clarity | 1 ms | 5 ms | 9 ms | 16 ms | 4 ms |
| Everything, with sharpening too, also on Global | 7 ms | 14 ms | 21 ms | 36 ms | 7 ms |

- Ordinary edits are cheap. Only clarity and sharpening are expensive.
- The cache fixes dragging the last edit, but not dragging Global or an early edit, because everything after it has to be drawn again.

**A problem to solve first.** The roll-off squeezes highlights based on one brightest value for the whole photo. If a local edit brightens a face by one stop, that value doubles, and highlights **everywhere** get dimmer, including the untouched sky. The brightest value has to follow the masks, so it only rises where an edit applies.

**Masks.** Vision takes 20 to 30 ms and gives a 512 × 512 mask. The edge method was chosen in Phase 1 (research.md, "Subject masks").

## Order of work

### Step 1. Rendering local edits
- [x] A blend kernel of our own instead of `CIBlendWithMask`: edited over original, by mask × opacity. One line, and values above 1.0 and below 0 are tested to survive.
- [x] Apply enabled edits in list order, after the global grade.
- [x] Skip edits that are off, neutral or at 0 opacity.
- [x] Roll-off with a brightest value per pixel, blended by the same masks. Pixels outside every mask must not change at all.
- [x] HDR export uses the highest of these values as its target.
- [x] On RAW files, local exposure, temperature and tint are applied after decoding. Only Global's go to the decoder.

### Step 2. Masks
- [x] Linear and radial gradient kernels, drawn at any size from the saved geometry.
- [x] Radii are fractions of the long edge, not of width and height. Otherwise a rotated ellipse is skewed on photos that are not square.
- [x] Subject mask: find it in the background when a photo opens, always from the SDR version.
- [x] Refine it with the Phase 1 method, at preview size and again at full size. Keep both, shared by every Subject and Background edit.
- [x] Background is one minus the subject.
- [x] Export waits for the subject mask if it is not ready.
- [x] If a saved Subject or Background edit no longer finds a subject, it does nothing and says so. It must not grade the whole photo.

### Step 3. Speed
- [x] Keep the image before the selected edit in memory. Build it again only when something before that edit changes.
- [x] Measured at 100% zoom too. The cache is skipped there: heavy drags use the preview image, and everything else is fast enough.
- [x] If four heavy edits still miss 16.7 ms while dragging Global or an early edit, draw at half size during the drag and sharpen on release. Only when it is really too slow, so ordinary edits never look soft.
- [x] Release caches with the photo.

### Step 4. Coordinates
- [x] Move zoom and pan from the canvas view into `Editor`, so handles can follow the photo.
- [x] One conversion between canvas points and source coordinates, both ways. It accepts crop and rotation now, although crop arrives in Phase 7.

### Step 5. Editor model
- [x] The selected edit is view state: not saved, and not an undo step.
- [x] If undo or delete removes the selected edit, select Global.
- [x] Sliders, wheels and section resets work on the selected edit.
- [x] Add, rename, duplicate, reorder, turn on or off, opacity, reset, delete. Each is one undo step, with a clear name.
- [x] New names: "Subject", then "Subject 2". A duplicate gets its own identity.
- [x] A new edit is selected at once. New gradients start with a sensible position, so something is visible.

### Step 6. Edit list
- [x] An **Edits** section above Light, as in design §9.3: Global first, symbols, eye button, accent selection.
- [x] Add menu: Subject, Background, Linear Gradient, Radial Gradient. Brush joins in Phase 5.
- [x] Rename by double-click or `Return`. Reorder by dragging, with an insertion line. `Delete` removes.
- [x] Right-click: Rename, Duplicate, Turn Off, Reset, Delete.
- [x] Opacity slider under the rows, for local edits only.
- [x] Grows to six rows, then scrolls.
- [x] Arrow keys, focus and VoiceOver by hand, because the system list does not work inside a grouped form (design §9.3).
- [x] Reordering must also work without a mouse, with VoiceOver actions and menu commands.
- [x] Subject states: spinner while finding it, and the "No subject found" message. Subject and Background are dimmed in the Add menu if there is none.
- [x] **Mask** section: Feather for gradients, Invert for radial.
- [x] Dynamic Range shows only when Global is selected.

### Step 7. Handles on the canvas
- [x] Linear: centre line, two dashed feather lines, and rotation (design §10.4).
- [x] Radial: ellipse, dashed feather ellipse, four edge points, centre and rotation.
- [x] The look of design §10.2: white lines with a soft shadow, 12 pt points, 24 pt click area, the same size at any zoom.
- [x] Dragging a handle never pans the photo. Double-click still zooms elsewhere.
- [x] One undo step per drag. Handles hide while the original is shown.
- [x] Reachable and adjustable with the keyboard and VoiceOver. Thicker with Increase Contrast.

### Step 8. Mask overlay and commands
- [x] Show Mask: red at 50% for the selected edit, in View Options and the View menu, key `O`.
- [x] Shown automatically while a handle or Feather is dragged.
- [x] Works together with the HDR overlay. Never appears in an export.
- [x] Edit menu: Duplicate Edit `⌘D`, Delete Edit `Delete`. Neither may act while a name or number is being typed.
- [x] Image menu: Add Edit, Reset Selected Edit.

### Step 9. Check and finish
- [x] All tests below pass, together with every earlier test.
- [x] Speed with four local edits, at Fit and 100%, on the 50 MP photo. Idle GPU use is still zero.
- [x] Look at the inspector at 270 and 300 pt.
- [x] Update plan.md, research.md, design.md and the PRD where something changed.

## Tests

**Rendering**
- [x] Changing one edit leaves every pixel outside its mask unchanged, **including after the roll-off**.
- [x] Turning an edit off gives exactly the result of deleting it. So does 0 opacity.
- [x] Reordering changes the output only where masks overlap.
- [x] Values above 1.0 and below 0 survive the blend.
- [x] No SDR output pixel is above 1.0, and HDR output stays within its target, with four strong edits.
- [x] The preview/export match test includes four local edits, one of each mask type.
- [x] The cached image gives the same result as drawing everything again, after each kind of change.

**Masks**
- [x] Gradients have the right value at the start, middle and end, and match at preview and full size.
- [x] A rotated ellipse keeps its shape on a photo that is not square.
- [x] Subject plus Background covers every pixel exactly once.
- [x] A photo without a subject: Subject edits change nothing, and a message shows.
- [x] An export started before the subject is found still includes the mask.

**Editing**
- [x] Coordinates return to the start point through zoom, pan, crop and rotation.
- [x] Each list action is one undo step, and undo restores the order exactly.
- [x] Undoing the creation of the selected edit selects Global.
- [x] Saved local edits reopen identically.
- [x] `Delete` while typing a name removes a letter, not the edit.
- [x] The mask overlay never appears in an export.

## Done when

- The sunset portrait example works: different settings for several areas in one photo.
- Four local edits hold 60 fps at Fit, whichever edit is being dragged.
- Opposing Subject and Background edits show no obvious seam on the hair photos.
- Phase 3's checks still hold: idle GPU use is zero, and the original file never changes.

## Only you can check

- Whether edges around hair look natural when Subject and Background are graded in opposite directions.
- Whether handles are easy to grab and the edit list feels like a Mac list.
- Whether the red overlay is clear on your photos.

One gap in the test photos: there is no group of three or more people. One such photo in `TestPhotos/` would help.

## Results

**Speed.** Four local edits with everything strong, 2560×1600, Debug build, medians. 60 fps needs 16.7 ms.

| Dragging | Fit | 100%, 12 MP | 100%, 50 MP |
|---|---|---|---|
| Global | 14 ms | 12 ms | 9 ms |
| The first edit | 12 ms | 10 ms | 6 ms |
| The last edit | 9 ms | 5 ms | 2 ms |
| After release, one sharp frame | 41 ms | 63 ms | 53 ms |

With light and color only, every case is at or under 10 ms. The first frame of a drag can take 20 to 60 ms while the image below the edit is prepared.

**Problems found and fixed**

- Four edits with clarity at 100% on a 50 MP photo ran the GPU out of memory, because clarity read the whole photo at full size for every edit. It now reads the broad tones from the preview image, so only the visible part is needed.
- The preview/export test exaggerated the difference about ten times, because of how it shrank the images. Measured fairly, the mean difference is 0.0001 to 0.0025, and the limits are now stricter.
- Reading the editor inside a change crashed. Changes now work on a copy.
- Found later, in Phase 5: handles were misplaced when zoomed in on Retina screens. Fixed there.

**Subject masks.** Found in 7 of 12 test photos, in 45 to 100 ms including the edge refinement. With Subject brighter and Background darker and greyer, no seam was visible on any of the seven at reduced size.

**Not tested**

- Reordering by dragging, renaming by double-click, VoiceOver and keyboard control, by hand. The commands behind them are tested.
- A group of three or more people.

**Known limits**

- Panning and zooming with four heavy edits redraws at full quality, at about 20 fps. Look at this in Phase 9.

## Changes from the design

- "No subject found" says "Try a gradient instead", because there is no brush yet. Phase 5 changes it to match the design.
- Reordering also has menu commands, `⌥⌘↑` and `⌥⌘↓`.

## Left for later, on purpose

| Item | Phase | Until then |
|---|---|---|
| Brush edits, key `B`, brush sizes | 5 | Not in the Add menu |
| Crop interface | 7 | The coordinate conversion already supports it |
| Picking one person from a group | After v1 | Subject means everyone Vision finds. Adding it later needs a new saved-file version. |
| Combining masks (add, subtract, intersect) | After v1 | Out of scope in the PRD |

## Risks

| Risk | Early sign | Fallback |
|---|---|---|
| Four heavy edits are too slow | Step 3 measurements | Half size while dragging |
| Seams where Subject meets Background | Opposing edits on the hair photos | Adjust edge width. The brush in Phase 5 can correct the rest. |
| Preview and export masks differ at the edge | The match test | Refine once at preview size and scale up |
| Vision changes in a macOS update, so an old edit looks different | A photo looks different after updating | Accept for v1. Saving the mask with the edits would fix it, but makes files much larger. |
| The hand-built edit list feels wrong | Your check | Move the list out of the form and use the system list |
