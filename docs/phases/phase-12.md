# Phase 12: One folder for all edits

**Goal:** Photopus never writes anything next to your photos. All edits are in one folder of its own, and still find their photo after it is renamed or moved.

Built. It replaces "Sidecar beside the photo" from Phase 3 and decision 1 of Phase 8.

## Now

`IMG_2041.jpg` gets a file `IMG_2041.jpg.photopus` in the same folder. If that folder is read-only, the file goes to `~/Library/Application Support/Photopus/Edits` and is named by the photo's fingerprint (SHA-256 of its contents).

So the folder already exists in the code, as a fallback. This phase makes it the only place.

## What Screendrop does

Read in its source, 31 December 2026.

| Screendrop | For Photopus |
|---|---|
| Everything is in `~/Library/Application Support/Screendrop`: `History`, `Recordings`, `Library Index`, `Wallpapers` | **Take.** One folder in the place macOS intends for it, and Time Machine includes it |
| Copies each picture into `History`, then keeps the edits file next to that copy | **Leave.** Its pictures are screenshots it made itself. Yours are large, and you decide where they live |
| Because it owns the picture, it never has to search for it | **Our main problem.** Photos get renamed, moved, copied and changed outside Photopus |
| `history.json` lists everything | **Leave.** A list can disagree with the files. For recordings, Screendrop itself uses the files on disk and not the list |
| A damaged file is kept aside, and never overwritten | We already do this |
| Deleting a capture deletes its edits | We cannot know when you delete a photo. See Risks |

## The design

```text
~/Library/Application Support/Photopus/Edits/
    <fingerprint>-<place>.photopus
```

**Fingerprint** is the SHA-256 of the photo's contents, as today. **Place** is a short SHA-256 of its full path. The file also stores every full path the photo has had, and its number on disk, which stays the same when it is renamed or moved on that disk. There is no index file: the names are enough.

When a photo opens, the first match wins:

| Found in the folder | It means | Photopus |
|---|---|---|
| Same fingerprint, same place | The same photo | Opens the edits. If it was moved away, edited there and moved back, the later edits |
| Same fingerprint, other place, and nothing is there any more | Renamed or moved | Opens the edits, and saves under the new place from the next change on |
| Same fingerprint, other place, and a file of the same size is still there | A copy of the photo | Starts without edits, so two copies never change each other |
| Other fingerprint, same place | The photo was changed or replaced | Asks: Start Fresh or Apply Anyway, as today |
| Nothing | New | Starts without edits |

If several moved versions match, the one with the same number on disk is used, or else the one changed last.

**After a move the old file stays.** The old place may only look empty because a disk is not connected. The files are small: usually a few KB, and about 1 MB with 300 brush strokes.

**Why not the fingerprint alone?** It is simpler, but two copies of a photo would share their edits, and a photo changed in another app would lose its edits without a word.

## What gets better, and what gets worse

| Better | Worse |
|---|---|
| No extra files in your photo folders | Copying a photo folder to another Mac no longer takes the edits along |
| Renaming or moving a photo in Finder keeps its edits, even while Photopus is closed. Today they are left behind | Deleting a photo leaves its small edits file in the Photopus folder |
| Read-only folders, cameras and cards are no longer a special case | Someone who removes the app's data also removes the edits |
| One place to back up | |

The first point on the right is the real price. Export already gives a finished photo to pass on. If moving *editable* photos between Macs turns out to matter, "Export Edits…" can be added later.

## Order of work

### Step 1. The folder
- [x] `Sidecar`: one folder instead of `beside` and `fallback`. `current` becomes the search above.
- [x] `SourceInfo` gets `places` and `fileNumber`. They are set only while saving and removed after loading, so they never count as an edit.
- [x] Damaged and "Start Fresh" files are kept in the same folder with `.backup`, as today.
- [x] Create the folder readable only by you, because it holds the paths of your photos.
- [x] Keep the protections: size limit, regular files only, edit values checked.

### Step 2. Photos that move while open
- [x] `followPhoto` only changes the place. No edits file has to be moved any more.
- [x] Photo in the Trash, or its disk removed: keep saving under the last known place.

### Step 3. Words
- [x] Saving fails: "Unable to save changes." / "Photopus can't write to its folder in Application Support. Check that there is free space on your Mac."
- [x] `Read Me First.txt`, lines 18 and 19: where the edits are, and that moving photos is fine.
- [x] prd.md §3.7, design.md §11.4, plan.md, and a note in Phases 3 and 8 pointing here.

### Step 4. Check
- [x] All tests, including a read-only photo folder.
- [ ] For you: edit a photo, quit, move it in Finder, and open it again. Once also with the external disk.
- [x] Opening a photo is not slower with 10,000 files in the folder.

## Results

- **Three cases the first plan got wrong**, found while building:
  - Moved, edited, and moved back: the older edits left in the first place would have opened. Each file now remembers where its photo has been.
  - A folder with a photo and its copy is renamed: both would have shown the newer edits. The number on disk tells them apart. When both are moved to another disk, it cannot, and the newer edits win.
  - Only capitals in the name changed: it looked like a copy.
- **Speed:** looking through 10,000 edited photos takes about 20 ms, not on the main thread.

## Tests

- [x] Opening, editing and exporting leave the photo's folder exactly as it was.
- [x] Every row of the table above, plus: renamed while closed, moved while open, and the old place coming back.
- [x] Edits on one copy do not show on the other.
- [x] A read-only photo folder needs no special handling.
- [x] If the folder cannot be written to, the message shows and the edits stay on screen.
- [x] Existing tests that look for the file beside the photo now look in the folder. The checks for harmful files move with them.

## Existing edits

None were found: there are no `.photopus` files in the home folder of this Mac, and the app has not been published. So there is **no import** in this plan. You confirmed that the external disk "One Touch" has none either.

## Risks

| Risk | Early sign | Fallback |
|---|---|---|
| A renamed photo **and** a changed one at once (edited in another app and moved) cannot be recognised | By design | Starts fresh. The old edits file is still there |
| A copy is opened after the original was deleted | It gets the original's edits | Accept: that is most likely what you want. Revert to Original removes them |
| Files of deleted photos pile up | 1,000 photos take a few MB | Clean up later if it ever matters. Never automatically: a missing photo may be on a disk that is not connected |
| The old place is on a server that does not answer | Opening takes long | It is only checked when the photo itself is not at its known place, and off the main thread |

## Done when

- No file appears next to a photo, whatever you do.
- You can edit a photo, quit, rename it, move it to another folder, and open it with its edits.
