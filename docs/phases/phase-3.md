# Phase 3: Editor shell and global grade

**Goal:** open a photo, grade it, quit, reopen it and carry on. The first version worth using daily.

This is the working checklist. [plan.md](../plan.md) keeps the summary, [design.md](../design.md) says how things look.

## Order of work

### Step 1. Check the unknowns
Each of these could change the design, so they come before any interface work.

- [x] Does double-click reach us on the system slider? If not, find the smallest workaround (design §9.1).
- [x] Do single-letter menu shortcuts (`Z`, `H`) steal typing from a number field?
- [x] Does Finder's Open With reach a window that opens per photo?
- [x] How long does a RAW exposure or temperature drag take per frame? Each step decodes the file again.

### Step 2. Editor model
- [x] One `Editor` per window: photo, edit state, view state, undo, saving.
- [x] View state (zoom, overlays, open sections) stays outside `EditDocumentState`.
- [x] Undo with plain snapshots: one step per finished drag, with names such as "Undo Exposure".
- [x] Reset one slider, one section, one wheel or the whole photo. All can be undone.

### Step 3. Saved edits

*Since [Phase 12](phase-12.md), all edits are in one folder and never beside the photo.*

- [x] Sidecar beside the photo, `IMG_2041.jpg.photopus`, JSON, written in one atomic step.
- [x] Fingerprint: SHA-256 of the whole file. No file paths are stored.
- [x] Save after every finished change, in order, off the main thread. Quitting waits for the last save.
- [x] Read-only folder: save in Application Support instead, found again by fingerprint.
- [x] Opening an unedited photo writes nothing.
- [x] Newer schema version: show the message, lock editing, never write.
- [x] Different fingerprint: Start Fresh (keeps the old file as a backup) or Apply Anyway.
- [x] Damaged sidecar: keep it as a backup, say so, start fresh.

### Step 4. Windows and opening
- [x] One window per photo. Opening the same photo again brings its window forward.
- [x] Welcome screen with Open…, and the drop outline.
- [x] Open by dialog, drag and drop, Finder's Open With, and Open Recent.
- [x] Loading: controls dimmed, spinner after 0.5 seconds. Show the embedded thumbnail first only if real photos take longer than that.
- [x] Title is the file name, with "Edited" under it when the photo has edits.
- [x] Error messages for unsupported and damaged files, worded as in design §11.4.

### Step 5. Inspector
- [x] Adjustment slider: name, editable value, neutral point, double-click and right-click reset, arrow keys with `Shift` for ten steps, VoiceOver.
- [x] Section: remembers open or closed, reset button only when something changed.
- [x] Light, Color, Color Grading, Detail, in the order and ranges of design §9.
- [x] Colour wheels: drag, `Shift`-drag, arrow keys, luminance slider, reset, larger popover.
- [x] Dynamic Range pop-up for HDR photos and RAW, with the note when the screen has no HDR.
- [x] Width 270 to 360 pt, hideable.

### Step 6. Canvas and viewing
- [x] Show Original: hold `M` or `Space`, or the toolbar button.
- [x] HDR overlay: yellow stripes over areas above 1.0, measured before the roll-off.
- [x] Preview in SDR.
- [x] Badge: "Original" or "SDR Preview".
- [x] Zoom In, Zoom Out, Actual Size, Zoom to Fit and Fit or 100% as commands.

### Step 7. Toolbar and menus
- [x] Toolbar: Show Original, View Options, Export, Inspector. Customisable, with Undo, Redo, Zoom and Revert as extras.
- [x] Every toolbar command is also in the menu bar, dimmed when it cannot be used.
- [x] Revert to Original, with its confirmation.
- [x] Basic Export: a save panel that writes one JPEG, with a gain map for HDR photos. It refuses to replace the original.

### Step 8. Check and finish
- [x] All tests below pass, together with every Phase 2 test.
- [x] Speed on a 50 MP photo, and idle GPU use.
- [x] Go through design §16 for everything built in this phase, beside Photos. Needs your eyes: glass, toolbar and accent colours cannot be captured here.
- [x] Update plan.md, research.md and design.md with results and changes.

## Tests

- [x] A sidecar round trip gives an identical state.
- [x] A newer schema version is refused and its file is unchanged byte for byte.
- [x] A different fingerprint asks first. Start Fresh keeps the old file.
- [x] A damaged sidecar is kept as a backup.
- [x] A read-only folder falls back, and the edits are found again.
- [x] The original photo is byte-for-byte unchanged after editing and saving.
- [x] A long drag gives exactly one undo step, and undo then redo returns the same state.
- [x] A drag that ends where it started gives no undo step.
- [x] The HDR overlay marks a 1.5 patch, leaves a 0.9 patch alone, and never appears in an export.
- [x] Typed values are read correctly, including signs, and clamped to the range.
- [x] Colour wheel position to hue and saturation, and back, returns the same value.

## Done when

- You can open a photo, grade it, quit, reopen it and carry on.
- Dragging any slider holds 60 fps on a 50 MP photo.
- GPU use is zero when nothing is changing.

## Only you can check

- Whether the sliders and wheels feel right.
- Zoom and pan gestures.
- An unedited photo beside Preview.
- An exported HDR JPEG on your phone.

## Left for later, on purpose

| Item | Phase | Until then |
|---|---|---|
| Edit list and Add menu | 4 | No Edits section, because it would only ever show Global |
| Show Mask, Duplicate Edit, Delete Edit, Reset Selected Edit | 4 | Not in the menus |
| Effects and Crop tabs, and keys `A`, `E`, `C` | 6, 7 | No tab control, because there is only one tab |
| Full export sheet | 8 | Basic Export |
| Exporting metadata and removing location | 8 | Checked in step 7: basic Export must not leak location |

## Results

**The unknowns**

| Question | Answer |
|---|---|
| Double-click on the system slider | Works. No wrapper needed on macOS 27. Not tested on 26, where the slider is built differently. |
| Single-letter shortcuts while typing | Typing wins. |
| Finder's Open With | Works, with one window per photo. |
| RAW exposure drag | 59 ms per step when reopening the file, 3 ms when reusing the decoder. |

**Speed.** Every adjustment strong, 2560×1600 canvas, Debug build, medians:

| Photo | Fit | 100% zoom |
|---|---|---|
| 50 MP JPEG (generated) | 8 ms | 9 to 10 ms |
| 12 MP RAW | 7 to 10 ms | 8 ms |

60 fps needs 16.7 ms. While dragging exposure, temperature or tint on a RAW file at 100%, the canvas shows the softer preview image and sharpens on release, because decoding at full size takes 17 to 25 ms.

**Problems the tests found**

- Exported JPEGs contained the photo's GPS location. Exports now carry no metadata until Phase 8 adds the choice.
- Undoing inside a double-click made macOS's `UndoManager` raise an exception and crash the app. Undo now uses plain snapshots, as the PRD describes.
- Opening a photo from Finder left extra empty windows.
- A 50 MP JPEG at 100% took 50 ms per frame, because it was decoded every time.

**Not tested**

- VoiceOver, Full Keyboard Access, toolbar customisation and Open Recent by hand.
- HDR on an HDR screen.

**For later phases**

- Full-size photos are held as 16-bit floats, so exports start from 16-bit rather than 32-bit data. Look at this in Phase 8 for 16-bit TIFF sources.
- Quitting during an export abandons it. Phase 8 adds progress and cancel.

## Changes from the design

- **No embedded thumbnail while loading.** Photos open in 0.1 to 0.4 seconds, so it would only flash.
- **The toolbar's Show Original is a click toggle.** Holding is on `M` and `Space`.

- **Read-only folders:** edits go to Application Support without asking. The design has an alert with "Choose Another Folder…". Falling back means no work is lost and there is nothing to decide. An alert appears only if both places fail.
- **Basic Export is new in this phase.** Without it the app is not usable daily, and HDR on your phone cannot be tested.
