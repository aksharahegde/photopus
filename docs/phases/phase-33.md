# Phase 33: Zoom level on the canvas

**Goal:** You can always see how far in you are, and jump to Fit, 50%, 100% or 200% from the same place.

From the UI review of 1.6 (smaller items): nothing on the canvas says the zoom level. The View menu zooms, but the only feedback is the photo's size.

## What changes for the user

- A small glass capsule at the bottom left of the canvas shows the zoom: `Fit · 23%` at Fit, `100%` at actual size, `240%` when zoomed in.
- Clicking it opens a menu: Zoom to Fit (9), 50%, Actual Size (0), 200%, each with its key where one exists.
- Hidden without a photo and in the Crop tab, which always fits.
- 100% means one photo pixel per screen pixel, as Actual Size already does (`Viewport.zoom == 1`).

## Design

| Question | Decision | Why |
|---|---|---|
| Where the number comes from | SwiftUI works it out: `viewport.zoom ?? Viewport.fitScale(visibleSize, canvas × displayScale, margin × displayScale)` | The same sum the canvas uses, with no new state for the canvas to write back. The canvas is in pixels, the overlay in points, so both sizes go through `displayScale` |
| Where | Bottom left | The top holds the badge and Describe an Edit; the bottom right would sit beside the inspector's edge |
| Glass | Yes, `.glassEffect(.regular, in: .capsule)` like the badge | Rule 2 of design.md: glass is for controls over the photo |
| Rounding | Whole percent; below 10%, one decimal | A 100 MP photo at Fit is about 4% |
| Increased contrast | A 1 pt outline, as the badge has | Same as §10.6 |

## Where the code goes

- `Model/Viewport.swift`: `static func percent(_ scale: CGFloat) -> String`, the formatting, so it is testable.
- `UI/ZoomIndicator.swift`: the capsule and its menu. Calls `editor.canvas?.zoomToFit()` and `animateZoom(to:)`.
- `App/EditorWindow.swift`: an overlay at `.bottomLeading`.
- design.md §10.1: the indicator.

## Tests

- `Viewport.percent`: 1 → "100%", 0.2345 → "23%", 0.042 → "4.2%", 2.4 → "240%".

## Deferred

- Typing a zoom level. The menu and keys cover it.

## What review changed

- The canvas does write back its size (`Editor.canvasSize`, `canvasBacking`), only when they change: SwiftUI can't know the drawable size. `updateNSView` never reads them, so there is no update loop.
- After Previous or Next Photo (Phase 42) the new editor gets the size at once, or the capsule read "Fit · 0.1%".
- The menu's keys are in the titles ("Zoom to Fit (⌘9)"): as shortcuts they would have two owners with the View menu.
- The padding is inside the menu's label, so the whole capsule opens it.
