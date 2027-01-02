# Phase 39: Preview a preset by pointing at it

**Goal:** Browsing presets is free. Resting the pointer on a tile shows that look on the big photo; clicking applies it.

From the UI review of 1.6, item 10. Today a tile applies on click (or arrow key), so trying ten looks adds ten undo steps and resets the Amount each time.

## What changes for the user

- Rest the pointer on a preset tile for a moment (0.15 s) and the canvas shows the photo with that preset, at full strength, from the same starting point as the tile (`presetBase`). The badge says **Previewing Vivid**. Resting on Original shows the photo without the applied preset.
- Moving off the grid shows the photo as it really is. Nothing changes in the edits or undo until you click.
- Holding M still shows the original.

## Design

| Question | Decision | Why |
|---|---|---|
| State | `Editor.previewedPreset: String?`, a preset id, `""` for Original; never saved, never undone | View state, like `showsOriginal` |
| What the canvas draws | `visibleState` uses `Preset.apply(to: presetBase)` while it is set, keeping the crop | The same picture the tile shows, at full size. Lens blur stays on, unlike the tile, because the big photo has it |
| Delay | 0.15 s of rest, in the card | Sweeping across the grid must not flash every look |
| Not while | Painting, a drag, or showing the original | The live change and M take priority |
| Cleared | Leaving a tile, leaving the Effects tab, closing the card | A preview must never outlive the pointer |
| Keyboard | Arrow keys still apply, as in Photos | Unchanged |

## Where the code goes

- `Model/Editor.swift`: `previewedPreset`, in `visibleState`; cleared in `tab`'s `didSet`.
- `UI/PresetsView.swift`: `onHover` on each tile, with the delay.
- `App/EditorWindow.swift`: the badge text.
- design.md §9.7 and §10.6.

## Tests

- `PresetTests`: with `previewedPreset = "Vivid"`, `visibleState.globalAdjustments` equals Vivid applied to the base, and `state` and `undoSteps` are unchanged. `""` over an applied preset gives the base.

## What review changed

- Any change to the edits ends the preview, so → , Esc or ⌘Z with the pointer resting on a tile no longer keeps showing the old look.
- Leaving the grid, its gaps included, ends the preview at once; moving from tile to tile still waits 0.15 s.
