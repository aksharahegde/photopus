# Phase 8: Export and file handling

**Goal:** exports you can trust, in every format, and no lost work when files move or disks fill up.

This is the working checklist. [plan.md](../plan.md) keeps the summary, [design.md](../design.md) §11.1 says how the sheet looks.

## What we already know

**In place since Phase 3:** a save panel that writes one JPEG, with a gain map for HDR photos. It writes to a temporary file first and refuses to replace the original.

**Checked for this plan**, on this Mac with your test photos:

| Question | Answer |
|---|---|
| Does Core Image write every format we need? | Yes: JPEG, HEIF in 8 and 10 bits, PNG, 16-bit TIFF. Each reopened with the right depth and colour profile. |
| Does HDR work outside JPEG? | Yes. HEIF in 10 bits with a gain map reopened with the same headroom as the original. |
| Can the location be removed? | Yes, and it is gone from both places a file can hold it. |
| How long does an export take? | 1.1 to 1.6 s with every effect on: 12 MP in HDR, and an enlarged 50 MP photo in SDR. 50 MP in HDR is not measured yet. |
| What does a full disk look like? | A clear system error (code 640), no broken file. A folder without permission gives code 512. |
| Does memory grow over nine photos? | No, but it stays high: between 1.2 and 3.2 GB. Clearing Core Image's caches did not help. |
| What if the photo is moved while open? | **Export fails**, and so would zooming to 100%. |
| Do 16-bit photos keep their precision? | Worst error 21 of 65,535. Not visible. |

## Three problems to solve

1. **A moved photo breaks.** The full-size image is read from the file's path when first needed. Reading the file through mapped data instead keeps working after a move, for JPEG and RAW. Edits must follow too: a bookmark finds the new place.
2. **A long export cannot be stopped halfway.** Core Image writes a file in one call. Doing it in strips would mean rendering first and encoding afterwards, with more memory and code, to save about a second.
3. **Memory stays high after an export.** The cause is not known yet.

## Decisions

| Topic | Decision | Why |
|---|---|---|
| Cancel | Closes the sheet at once. The export finishes in the background and its result is thrown away. | Exports take 1 to 2 s. Nothing reaches your folder. |
| Progress | A moving bar without a percentage, after one second | There is no honest number to show |
| HEIF | Always 10 bits | Smooth skies. The file is about twice the size of 8 bits, still close to a JPEG. |
| PNG | 8 bits | 16 bits is three times larger. TIFF is there for that. |
| Fine noise against rings | JPEG and PNG, as now for JPEG | Only 8-bit files need it |
| HDR switch | On for HDR photos. Off writes only the SDR version. | Follows the photo |
| Metadata | Keep camera, lens, exposure settings and date. Location only if you ask. Leave out everything else, such as serial number, owner and comments. | A list of what to keep cannot leak something unexpected |
| Quality | 90 by default | Ordinary choice for photos |
| Sizes | Large is 4,096 px on the long edge, Medium 2,048. Never enlarges. | Simple, and enough for screens |
| Last settings | Remembered for the whole app, except Include Location, which starts off each time | A location should never slip out by habit |
| Replacing files | The save panel asks, as in every Mac app. The original is always refused. | |
| Photo and edits file | They must be moved together while the photo is closed | See Decided with you |

## Order of work

### Step 1. Moved photos
- [x] Read the photo once, for the preview, full size, RAW and masks.
- [x] Before saving edits, find the photo's current place, and save beside it. Move the existing edits file along if it was left behind.
- [x] Update the window title after a move.
- [x] Photo deleted, or its disk removed: keep editing, and save edits in Application Support.
- [x] A photo that cannot be read any more gives a message, never a crash or an empty export.

### Step 2. Formats
- [x] One `ExportSettings` value: format, quality, profile, HDR, size, location. Saved as the last settings.
- [x] One export function for all formats, replacing `exportJPEG` and `exportTIFF`.
- [x] HDR version and gain map for JPEG and HEIF.
- [x] sRGB and Display P3 in every format.
- [x] Resize the finished picture, after the roll-off, for the SDR and HDR versions alike.
- [x] Noise after resizing, or it would be averaged away.
- [x] Final size in whole pixels, shown in the sheet by the same function that exports.

### Step 3. Metadata
- [x] Copy the listed fields from the original, RAW included.
- [x] Orientation is always normal, because the pixels are already upright.
- [x] Include Location adds GPS back. Dimmed when the photo has none.
- [x] Name Photopus as the software.

### Step 4. Export sheet
- [x] As in design §11.1, with standard controls only.
- [x] Rows that do not apply are hidden (Quality) or dimmed (HDR).
- [x] Custom size accepts whole numbers from 16 px to the photo's own long edge.
- [x] Save panel with "IMG_2041 Edited" and the right extension.
- [x] `Return` exports, `Esc` cancels.
- [x] Menu, shortcut `⇧⌘E` and the toolbar button all open it.

### Step 5. Running and failing
- [x] Export the edits as they were when you clicked. Later changes do not get in.
- [x] Progress and Cancel as decided above.
- [x] Quitting or closing the window during an export waits for it to finish.
- [x] Messages for a full disk, a folder without permission and a missing disk, worded as in design §11.4.
- [x] Refuse to replace the original of any open window, not only this one.

### Step 6. Memory
- [x] Find what stays in memory after an export: Core Image, our own kept images, or Metal.
- [x] Release our own full-size images as soon as the export ends.
- [x] Measure again: one photo, then ten in a row.

### Step 7. Check and finish
- [ ] For you: look at one photo in all four formats, in Preview and in a browser, next to the app. The tests only compare the files.
- [x] All tests below pass, together with every earlier test.
- [x] Idle GPU use is still zero.
- [x] Update plan.md, prd.md and design.md where something changed.

## Tests

**Files**
- [x] Every format, in both profiles, reopens at the right size, depth and profile.
- [x] All formats show the same picture, within a small tolerance.
- [x] HDR exports reopen with the expected headroom, and their SDR version matches the SDR export.
- [x] A resized export matches the full one, scaled down.
- [x] The match test between canvas and export runs through the new function.

**Metadata**
- [x] No location in any format, unless asked for. Checked in every place a file can hold it.
- [x] No serial number, owner or comment.
- [x] Portrait photos open upright.

**Safety**
- [x] The original is byte-for-byte unchanged after editing and exporting.
- [x] Replacing the original is refused, also through links and other names.
- [x] A full disk leaves no file, and an existing file with that name stays as it was.
- [x] A cancelled export leaves nothing behind.
- [x] A photo moved, renamed or deleted while open still exports, and its edits are saved.
- [x] Ten large exports in a row do not make memory grow.

## Results

131 tests pass. With an edited photo open and nothing happening, GPU and processor use are zero.

**Moved photos.** The file is read into memory once, when the photo opens, not mapped as planned: a mapped file can crash the app if another program rewrites it. This costs the size of the file, 2 to 11 MB for the test photos. A photo can now be moved, renamed or deleted while open, and both editing and exporting go on.

**Time and memory.** Ten 50 MP HDR photos in a row, with global edits, local edits, a vignette and a turned crop, but no blur:

| | |
|---|---|
| JPEG | 1.7 s each |
| HEIF | 1.9 s each |
| Memory after each | 2.1 to 2.2 GB, not growing |
| Highest moment | 4.2 GB |
| A few seconds after closing them | 170 MB |

The high memory was not a leak. macOS takes a few seconds to take the memory back, so nothing had to change.

**A full disk** was tried for real, with a 1 MB disk image: a clear message, and the older file with that name stayed as it was.

**Formats.** Every format and profile shows the same picture: 99% of values differ by less than 0.006.

**Not tested by hand**

- The save panel, and quitting while an export runs. Only the failing case is tested, because a good one really quits.
- How exports look in Photos and in a browser, and HDR on the phone.

## Done when

- Exports look the same in Preview, Photos and a browser as they do in the app.
- Every failure gives a message you can act on.
- The original file never changes.

## Only you can check

- **HDR on your phone.** Copy an exported HDR JPEG to it and compare with the original in the gallery. Your phone's own files describe HDR in Google's older way (`hdrgm`), and ours only in the newer standard way. If it looks flat, I add the older description too. This can be tried now, with today's Export.
- How an export looks in Photos.

## Decided with you

*Decision 1 was changed in [Phase 12](phase-12.md): edits now follow a photo that was moved while closed.*

1. **Moving a photo in Finder while it is closed.** Edits live in a file beside it, so moving only the photo leaves them behind. It stays that way. A second copy of all edits elsewhere could show up on duplicates of a photo.
2. **Cancel.** It hides the export and throws the result away, instead of really stopping it.

## Left for later, on purpose

| Item | When |
|---|---|
| Exporting several photos at once | After v1 |
| Share menu | After v1 |
| HDR in PNG and TIFF | After v1, as the PRD says |
| Choosing which metadata to keep | After v1 |
| Sharpening for a smaller size | After v1, if small exports look soft |

## Risks

| Risk | Early sign | Fallback |
|---|---|---|
| The phone shows exports without HDR | Your check above | Write `hdrgm` data into the JPEG ourselves |
| Mapped data is slower or uses more memory for large RAW files | Step 1, opening time | Map only when the path stops working |
| A photo on a network disk or card disappears while mapped, which can crash an app | Step 1 | Read such files into memory fully |
| Memory cannot be brought down because Core Image keeps it | Step 6 | Accept it if it does not grow, and write it down |
| 10-bit HEIF does not open in some apps | Step 7 | 8 bits when HDR is off |
