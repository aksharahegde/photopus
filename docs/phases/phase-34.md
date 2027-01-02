# Phase 34: Done and Cancel for crop

**Goal:** Finishing or abandoning a crop is a visible button, not only Return and Esc.

From the UI review of 1.6, item 7. Today the crop inspector has Auto and Reset Crop. Return finishes and Esc cancels (`CanvasView.handlesKey`), but nothing on screen says so, and the inspector can be hidden.

## What changes for the user

- In the Crop tab, a glass bar at the bottom centre of the canvas holds **Cancel** and **Done**, as Photos does.
- Done goes back to the tab you came from (`finishCrop`); it is the default button, so Return still does it. Cancel puts the crop back to how it was when the tab opened, as one undo step (`cancelCrop`), and goes back too. Esc still does it.
- The bar fades in with the crop frame and is there with the inspector hidden.

## Design

| Question | Decision | Why |
|---|---|---|
| Where | Bottom centre of the canvas, 12 pt up | Photos puts Done at the top right, but our toolbar has no room and the inspector can be hidden. The badge owns the top, and the zoom indicator (Phase 33) hides in the Crop tab, so the bottom is free |
| Glass | `.glassEffect` capsule around two buttons | Controls over the photo (design.md rule 2) |
| Keys | The existing key monitor keeps Return and Esc; the buttons carry no `keyboardShortcut` | Two owners for one key would fire twice |
| Visibility | Opacity follows `editor.cropProgress`, hit-testing only at 1 | The same as the crop frame |

## Where the code goes

- `UI/CropView.swift`: `CropBar`.
- `App/EditorWindow.swift`: an overlay at `.bottom` while `editor.tab == .crop`.
- design.md §10.3.

## Tests

- Existing crop tests cover `finishCrop` and `cancelCrop`. The bar only calls them.

## What review changed

- The Crop tab fits the photo above a 56 pt strip (`Editor.cropBarRoom`), so the bar never covers the bottom handles or the turning margin.
