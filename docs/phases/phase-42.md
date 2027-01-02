# Phase 42: The previous and next photo in the folder

**Goal:** Go through a shoot one photo after another in the same window, without Open… each time.

From the UI review of 1.6, item 3. Today every photo needs Open…, a drop, the welcome grid or Open Recent, and each opens its own window.

## What changes for the user

- File ▸ **Previous Photo** (`⌘[`) and **Next Photo** (`⌘]`) open the photo before or after this one in its folder, in this window. The order is Finder's by name ("IMG_2" before "IMG_10").
- Edits are saved as you go (they already are), so nothing is lost on the way.
- The tab stays (Adjust or Effects; Crop goes back to Adjust).
- If that photo is already open in another window, that window comes forward instead, keeping one window per photo.
- At the first or last photo the badge says "This is the first photo in the folder" or "… last …".
- With Paste Edits (Phase 41), `⌘]` then `⇧⌘V` applies the same look down a folder.

## Design

| Question | Decision | Why |
|---|---|---|
| Which files | The folder's files whose type conforms to `public.image`, hidden ones left out | What Open… offers; RAW files are images too |
| Order | `localizedStandardCompare` on the name | Finder's name order |
| Wrap at the ends | No, a note instead | Wrapping from the last photo to the first hides that the shoot is done |
| Same window | The window gets a fresh `Editor` and its `url` changes; `.task(id: url)` loads it | A fresh editor can't carry the last photo's undo, masks, depth or viewport. The canvas view is kept and re-linked to the new editor |
| Already open elsewhere | `openWindow(value:)` brings it forward | Phase 20's rule: each photo has exactly one window |
| Keys | `⌘[` and `⌘]` | Back and forward in Finder, Safari and Preview |
| Folder permission | macOS may ask once to read Desktop, Documents or Downloads | Only the list of names is read; not sandboxed |
| While the export sheet is open | Disabled, as all menu commands are (`focusedSceneValue` is nil) | An export keeps running either way |

## Where the code goes

- `Model/PhotoFolder.swift`: `neighbour(of:by:)`.
- `Model/Editor.swift`: `wantsURL`, `goToNeighbour(_:)`, `static func isOpen(_:)`.
- `App/EditorWindow.swift`: swaps the editor when `wantsURL` is set.
- `UI/CanvasView.swift`: `updateNSView` re-links the view to a new editor.
- `App/PhotopusApp.swift`: the File menu items.
- design.md §12.

## Tests

- `neighbour`: in a folder with `IMG_2.jpg`, `IMG_10.jpg`, `a.txt`, `.hidden.jpg` and `z.heic`, next of `IMG_2` is `IMG_10`, next of `IMG_10` is `z.heic`, previous of `IMG_2` is nil, next of `z.heic` is nil.
- `goToNeighbour` at the end of a folder sets a note and no `wantsURL`.

## What building changed

- Finder's name order ignores case, so `b.heic` comes before `IMG_2.jpg`; the test uses `z.heic`.
- `EditorWindow`'s body grew past what the type checker handles; the canvas and its overlays moved into their own property.

## What review changed

- The next photo loads into a fresh editor before the swap, so the panel and photo don't flash, and one that can't be opened leaves the current photo in place with its message.
- The old editor leaves the list of open photos at once (`Editor.close`). Tasks still holding it made ⌘] then ⌘[ open a second window.
- Only types the system can decode count, so an SVG in the folder is skipped.
- The folder is listed off the main thread, and not in the middle of a brush stroke.
- The new editor carries the canvas size and whether the histogram is showing.
