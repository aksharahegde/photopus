# Phase 40: Before and after, side by side

**Goal:** Compare one area of the photo before and after, with a divider you drag across it.

From the UI review of 1.6, item 6. The Show Original button uses the split-view symbol (`square.split.2x1`) but swaps the whole picture, so comparing skin or a sky means flipping back and forth.

## What changes for the user

- The toolbar's **Before & After** button (the same symbol, same place) now splits the photo: the left of a vertical divider shows the original, the right shows the edits. `Y` or View ▸ Before & After does the same.
- Drag the divider, by its round handle or anywhere on the line, to move it. It starts in the middle.
- Small **Before** and **After** labels sit either side of the divider, below the badge.
- Holding `M` still shows the whole original, and the badge still says Original. View ▸ Show Original is still there.
- Zoom and pan move both sides together. The mask overlay and the HDR overlay show only on the After side.
- The Crop tab turns the split off; it shows the whole photo for cropping.

## Design

| Question | Decision | Why |
|---|---|---|
| Which side is before | Left | Reading order, and Lightroom, Pixelmator Pro and Photos' own compare all do so |
| State | `Editor.split: Double?`, the divider's place as a fraction of the canvas width; nil is off. View state, never saved | Like `showsOriginal` |
| Drawing | The canvas composes the original too, with the same viewport, and puts it over the edits cropped to the left of the divider | One picture, so the two sides line up to the pixel at any zoom |
| The original | `Editor.originalState`: the untouched state with the edits' crop and dynamic range, as `showsOriginal` already uses | The crop stays, so the two sides match |
| Its cost | Drawn as a quick picture (`isDragging`), never kept in full | No adjustments, so it is already cheap; it must not evict the edits' kept picture |
| Divider | SwiftUI over the canvas: a 1.5 pt white line with a soft shadow and a 24 pt round glass handle, a 20 pt wide drag area | Handles are content (design.md §10.2); the handle is a control, so it gets glass |
| Key | `Y` | Lightroom's key for the split; free here |
| VoiceOver | The divider is an adjustable element, "Before and After Divider", moved in tenths | Nothing needs a mouse |

## Where the code goes

- `Model/Editor.swift`: `split`, `originalState` (from `visibleState`'s Original branch); `tab` to Crop clears `split`.
- `UI/CanvasView.swift`: `split` and `original` on the view; `draw` composes the before picture; `static func splitting(_:_:at:)`.
- `UI/SplitDivider.swift`: the divider, labels and its drag.
- `App/EditorToolbar.swift`, `App/PhotopusApp.swift`: the toggle and View ▸ Before & After (`Y`).
- `App/EditorWindow.swift`: the overlay.
- design.md §8, §10.1, §12; Phase 35's shortcut list.

## Tests

- `CanvasTests`: compose a photo with Exposure +2 and its original, split at the middle; a pixel left of the middle equals the original's, right of it the edited one's.
- `EditorTests`-style: `originalState` keeps the crop; choosing the Crop tab clears `split`.

## What review changed

- One condition, `Editor.drawnSplit`, decides where the split shows, for the canvas and the divider alike: not over the original, the depth map or the Crop tab. The divider used to show over the depth map.
- The divider sits under the handles, so a gradient or focus handle on the line still moves. Its labels stay on screen near the edges.
- RAW: the preview cache keeps three versions and moves one to the front when used, so the original isn't decoded again on every other frame of an Exposure or white balance drag.
- **Known limit:** zoomed in on a RAW file whose Exposure or white balance changed, the Before side is the preview enlarged, a little softer than the After side.
