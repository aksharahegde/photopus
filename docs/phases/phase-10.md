# Phase 10: Ten times faster where people wait

**Goal:** the window never freezes, and an export is finished almost as soon as the file has a name.

This is the working checklist. [plan.md](../plan.md) keeps the summary. Phase 9 made dragging and panning fast enough. This phase is about everything else people wait for.

## Where the time goes

Release build, M4, 16 GB. Milliseconds. "Edited" means the whole photo and four local edits with every slider in use, and lens blur where named.

| What you do | 12 MP | 50 MP | Why it takes that long | 10x possible? |
|---|---|---|---|---|
| Zoom in, first frame | 23 to 96 | 134 to 179 | The window waits while the whole file is decoded | **Yes** |
| Let go of a slider, undo, click a new focus, with blur | 32 to 48 | 33 to 40 | The window waits for the final quality | **Yes** |
| The same with four heavy edits, no blur | 23 to 42 | 41 | The same | Partly |
| Export an edited HDR photo as JPEG | 694 to 892 | not measured | Every edit is worked out twice, once for SDR and once for HDR, and only after Save | **Yes** |
| Export an edited photo as JPEG | not measured | 754 to 1147 | It starts only after Save | **Yes** |
| Export as PNG | 519 to 848 | 1660 to 3090 | macOS compresses PNG on one processor core | **Yes** |
| Find the subject at 50 MP | | 150 | 125 of it decodes the photo a second time | 5x |
| Work out depth at 50 MP | | 165 | The same, a third time | 4x |
| Drag a slider, four heavy edits | 14 | 14 | Real work, already under 16.7 | No |
| Open a photo | 55 to 90 | 130 | Decoding | No |
| Start the app | 410 | | macOS setting up the window | No |

**Tried and dropped**
- Working out Clarity from a much smaller picture saves about 15%. Not worth the change in look.
- Asking macOS for a simpler PNG filter: 505 down to 305 ms, not enough.

**Tried and kept**
- JPEG from an already finished picture: 25 ms for HDR and 10 for SDR.
- PNG on all cores: 43 ms instead of 505, and the file is the same size (13.2 MB against 13.1).

## The three ideas

1. **The window only ever draws something quick.** If the final picture is not ready, it shows the quality used while dragging, and the final one replaces it as soon as it is done in the background. Phase 9 does this for panning. Now everything does.
2. **Start before you are asked.** Opening the export sheet starts the work. Choosing a format and a name takes seconds, and the edits need less than one.
3. **Do nothing twice.** One decoded picture for the canvas, subject and depth. One edited picture for SDR and HDR.

## Order of work

### Step 1. Share the decoded photo
- [x] Subject and depth use the preview picture that opening already made, when it is the same one.
- [x] The full-size subject mask uses the full-size photo already in memory.

### Step 2. A window that never waits
- [x] Background work gets its own low-priority line to the graphics chip, so it does not hold up what is on screen.
- [x] Keep a finished picture at Fit too, not only when zoomed in.
- [x] While it is being made, draw the dragging quality. Cheap edits skip all this, because the quick picture is already the final one.
- [x] Letting go of a slider shows exactly what was there during the drag until the final picture arrives. No flash.
- [x] Zooming in enlarges the preview until the full-size picture is ready.
- [x] Only one picture is made at a time. A newer change replaces the one that is waiting.
- [x] No lock may be held during long work if the window also needs it.

### Step 3. Exports that are ready before Save
- [x] Work out the edits once, up to but not including the brightness limit, which is the only step where SDR and HDR differ.
- [x] Start when the export sheet opens. Save during that time waits for the same work and does not repeat it.
- [x] Free the memory when the sheet closes or the export ends.
- [x] Exports without a sheet use the same path.

### Step 4. PNG on all cores
- [x] Compress the photo in strips, all at once, and join them into one normal PNG.
- [x] macOS still writes the header, colour profile and metadata, so nothing about privacy changes.

### Step 5. Measure and check
- [x] Repeat every measurement above.
- [x] All tests, the idle check, and memory after 20 large photos.

## Results

Release build, the same Mac and photos as the first table. Milliseconds, as a range over repeated runs. "First" runs are slower, because macOS prepares its graphics code then.

| What you do | Before | Now | Faster |
|---|---|---|---|
| Zoom in, light edits, 12 MP | 23 to 34 | 2 to 3 | about 10x |
| Zoom in, light edits, 50 MP | 134 to 138 | 2 | 60x |
| Zoom in, four heavy edits, 12 MP | 30 to 96 | 6 to 13 | 5 to 9x |
| Zoom in, four heavy edits, 50 MP | 177 to 179 | 12 | 15x |
| Let go of a blur slider | 32 to 45 | 4 to 5 | 7 to 10x |
| Undo with blur | 32 to 49 | 12 to 30 | 2 to 3x |
| Click a new focus, or turn on blur | 39 to 62 | 19 to 34 | 2x |
| Next change at Fit, four heavy edits | 23 to 42 | 9 to 15 | 3x |
| **After Save**, edited HDR photo as JPEG, 12 MP | 694 to 892 | 43 to 100 | 9 to 16x |
| **After Save**, edited photo as JPEG, 50 MP | 754 to 1147 | 44 to 51 | 17 to 22x |
| **After Save**, edited photo as PNG, 12 MP | 735 to 848 | 71 to 97 | 9 to 10x |
| **After Save**, edited photo as PNG, 50 MP | 2803 to 3090 | 235 to 283 | 11x |
| **After Save**, edited photo as HEIF | 827 to 1293 | 156 to 290 | 5x |
| Find the subject, 50 MP | 150 | 24 to 28 | 6x |
| Work out depth, 50 MP | 165 | 41 to 44 | 4x |

- **"After Save" assumes the sheet was open long enough** to work out the edits: 0.15 to 0.23 s at 12 MP and 0.5 to 0.7 s at 50 MP. Someone faster than that waits for the rest of it.
- **The final picture still takes its time**, but in the background: 0.1 to 0.2 s at 12 MP and 0.5 s at 50 MP. That is about 40% longer than before at 50 MP, because it now gives way to what is on screen.
- **Dragging while it is being made** is not slowed down: 1 ms light and 8 to 16 ms heavy, the same as without.
- **Memory:** 20 large photos in a row took 3.4 to 4.5 GB while exporting (4.2 to 5.3 before) and 167 MB after resting (262 before).
- **142 tests pass**, and the packaged app still uses no graphics time when idle.

**Still over 16.7 ms**, so one or two dropped frames: clicking a new focus, turning on blur, undoing a RAW exposure change with blur on, and the first heavy change after opening a photo.

**Worth a look by eye:** right after zooming in, the photo is slightly soft for a moment and then turns sharp. It used to freeze instead.

## Later: the window's own work

The figures above time the picture only. The rest of the window also works on the main thread, and that was the larger part. Main-thread time for each step of a drag, Release build, M4, middle of 50 steps, 1280 × 1000 window, 6 MP photo. Repeated runs differ by 1 to 2 ms:

| Contrast slider | Before | Now |
|---|---|---|
| All sections open | 22 ms | 10 ms |
| All sections open, three local edits, one selected | 29 ms | 9 to 10 ms |
| All sections open, four local edits, 300 brush strokes | 28 ms | 10 ms |

- **Cause:** `Editor.state` is one value, so every view that read any part of it was worked out again for every step: all sliders and wheels, the list of edits, the toolbar and the menus.
- **`Outline`** holds what those views need and rarely changes. Views read it instead of `state` where they can.
- **Sliders and wheels** are drawn again only when their own value changes.
- **The panel's size** no longer depends on its rows, which macOS measured again each time.
- **What is left** is SwiftUI checking the open rows. A 120 Hz screen allows 8.3 ms, so it can still miss frames there with every section open. The next step would be one observable object for each slider.

## Tests

- [x] The final picture on the canvas is the same as before, for every kind of edit.
- [x] A finished picture never shows after something changed. Phase 9's test, now also at Fit.
- [x] With the final picture not ready, the canvas draws without decoding the full photo.
- [x] An export prepared in advance equals one made from nothing. A change after preparing is in the file.
- [x] A PNG opens in macOS with the same pixels, size, colour profile and metadata as one written by macOS, for odd sizes too.
- [x] Cancelling still leaves nothing behind.

## Done when

- No frame in the table above keeps the window waiting longer than 16.7 ms, or it is written down here.
- After Save, an edited 12 MP photo is written in under 80 ms as JPEG or PNG.

## Risks

| Risk | Early sign | Fallback |
|---|---|---|
| Background work slows down dragging | Measure a drag while it runs | Make the picture in strips, or wait a moment before starting |
| The change from quick to final is visible | By eye | It was visible before too, after a freeze |
| Memory: the prepared picture takes 100 MB at 12 MP and 400 MB at 50 MP | 20 large photos in a row | Prepare only photos up to a certain size |
| Half precision instead of full for the prepared picture | Export tests | The decoded photo is already stored that way |
| Our own PNG writer makes a file some app rejects | The test, and opening it with other tools | Go back to macOS for PNG |
