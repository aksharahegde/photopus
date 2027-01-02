# Phase 41: Copy and paste edits, and your own presets

**Goal:** A look made on one photo goes onto the next in two keystrokes, and a look you like becomes a preset.

From the UI review of 1.6, item 2, and deferred since 1.0 (`docs/plan.md`, "Copy/paste of edits … deferred until after v1"). Each photo has its own window and the presets are all built in, so twenty photos from one shoot means building the look twenty times.

## What changes for the user

**Copy and paste**

- Edit ▸ **Copy Edits** (`⇧⌘C`) copies this photo's edits: the whole-photo sliders and wheels, every local edit (masks included), Lens Blur, Black & White and Vignette. Not the crop, which belongs to one photo's framing, nor HDR or Standard, which depends on the photo.
- Edit ▸ **Paste Edits** (`⇧⌘V`) in another window replaces those same edits with the copied ones, as one undo step, "Paste Edits". Subject, Sky and the other found masks are found again on this photo; brushes and gradients keep their place as fractions of the photo.
- With nothing copied, Paste Edits says "No edits to paste" in the badge.
- It goes through the system pasteboard, so it works across windows and survives closing the first photo.

**Your presets**

- **Save as Preset…** in the Presets card's first row (a `plus`) and in Image ▸ Presets asks for a name and keeps the whole-photo sliders and wheels, the Vignette strength if it is on, and the Black & White style if one is chosen, like the built-in presets.
- They appear in a **Mine** group, after the built-in ones, with their own tiles. They apply like any preset, with Amount.
- Right-click a tile of yours for **Delete Preset**.

## Design

| Question | Decision | Why |
|---|---|---|
| What is copied | `CopiedEdits`: `globalAdjustments`, `localEdits`, `lensBlur`, `monochrome`, `vignette` | Everything about the look and nothing about this photo's framing (crop) or file (source, dynamic range) |
| Where | `NSPasteboard.general`, type `com.photopus.edits`, JSON | Across windows, no app state to keep; a user can't confuse it with text |
| Safety | Pasted edits go through `EditDocumentState.checked` | The pasteboard is another app's input, like a file (CONTRIBUTING "Check values read from a file") |
| Local edits | New ids; `isAuto` cleared | Two windows must not share ids; Auto must not replace what you pasted |
| Enabling the menu item | Always enabled with a photo; an empty pasteboard gives a note | SwiftUI menu items don't re-check the pasteboard when the menu opens |
| Saved presets | `UserDefaults` key `presets.mine`, a JSON list of name, sliders, vignette and Black & White style | A handful of small values; no files to manage |
| `Preset.all` | Stays the built-in 21; `Preset.mine` and `Preset.shown` (both) are new; `named` looks in both | Tests and docs rely on the built-in list |
| Ids | `mine.<UUID>`, with the name shown separately | A name can match a built-in one or another of yours |
| Deleting one that is applied | Its undo steps keep the id, which then names nothing: it simply stops showing as chosen | No state to repair |
| Rename | Not now | Delete and save again |

## Where the code goes

- `Model/Presets.swift`: `displayName`, `Group.mine`, `Preset.mine`, `Preset.shown`, `Preset.save`, `Preset.delete`.
- `Model/CopiedEdits.swift`: the copied value, `Editor.copyEdits()` and `pasteEdits()`.
- `UI/PresetsView.swift`: the `plus`, the name alert, Delete Preset, groups from `Preset.shown`, pictures for new ones.
- `App/PhotopusApp.swift`: the Edit and Image menu items.
- design.md §9.7 and §12.

## Tests

- Copy in one editor, paste in another: globals, local edits (new ids), blur, black & white and vignette match; the crop doesn't; one undo step brings the old edits back.
- Pasting out-of-range values clamps them.
- A saved preset from a state applies back to a fresh state with those sliders; deleting removes it. Against a test `UserDefaults` suite, never the real one.

## What review changed

- A paste ends what Auto learns from this photo, as Revert does: a pasted look is another photo's, not a correction to Auto.
- Saved presets that can't be read (from a newer version, say) are never overwritten, and a failed encode writes nothing.
- The store is passed in (`in: defaults`) rather than swapped in a global, so the test can't race others.
