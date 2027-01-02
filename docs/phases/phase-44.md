# Phase 44: History you can see

**Goal:** Going back is easy to find, shows you the result before you choose it, and doesn't cost you the good changes you made since.

Planned on 2 January 2027. All three steps are built.

## Why

Undo and redo already work: every change is a named snapshot in `Editor.undoSteps`, with no limit, on ⌘Z and ⇧⌘Z. Four things are wrong with them:

1. **Nobody sees them.** They are only in the Edit menu, and in the toolbar for those who customise it. design.md §2 chose that because Photos does it.
2. **Many steps means pressing blind.** After twenty small changes, nothing says how far back the good version is.
3. **It is all or nothing.** To drop an early change, you must also undo everything after it.
4. **Previous / Next Photo loses it.** Each photo gets a fresh `Editor`, so looking at the next photo and coming back empties the history.

## What changes for the user

**One step: ↶ and ↷ in the toolbar,** always there, in one group before Auto.

- The tooltip names the step: "Undo Exposure (⌘Z)".
- After either one, however it was pressed, the badge says what happened: **Undid Exposure · Subject, +0.85 → +0.40**. It fades after 2 seconds, and the next press replaces it.

**Many steps: a History button next to them** (`clock.arrow.circlepath`, ⌥⌘Z, also Edit ▸ History…). It opens a popover with every change, newest at the top:

- **Point at a row** and the big photo shows that moment. Leave, and it shows now. Nothing changes until you click.
- **Click a row** and the photo goes there. The popover stays open, so you can try several.
- Changes you went back past stay above, dimmed. Click one to go forward again. They go only when you make a new change, as with redo today.
- The last row is **When Opened**: how the photo was when you opened it, with any edits saved earlier.
- Repeats fold into one row: **Exposure ×4, 0.00 → +0.85**. So do Auto with its Amount, and presets tried one after another. ⌘Z still goes one step at a time.

**One change from the middle: Remove This Change,** the ⊖ on a row under the pointer, also in its context menu. It takes out that change and keeps everything since:

- Example: Auto, then Temperature, then a vignette. Remove Temperature, and Auto and the vignette stay.
- The rule is one sentence: **what you changed again later stays.** If Auto set Exposure and you then moved Exposure, removing Auto leaves your Exposure.
- If everything it did has been changed since, ⊖ is dimmed, and its tooltip says "Nothing of it is left to remove".
- Point at ⊖ and the photo shows without that change, under the badge **Without Temperature**.
- Removing is itself a change at the top of the list, so ⌘Z brings it back. Removing a "Remove Temperature" row later gives "Restore Temperature".

**History lasts until you quit,** so it is still there after Previous / Next Photo or closing and reopening the window.

## Decisions

| Question | Decision | Why |
|---|---|---|
| Toolbar or menu only | Toolbar by default. Changes design.md §2, §8 | Most people look for the arrows. The reason to leave them out was to match Photos |
| List or strip of thumbnails | A list of names and values | Exposure +0.40 and +0.55 look the same at 60 pt. The big photo is the preview |
| Popover, inspector section or panel | Popover | It takes no room when unused, works from every tab, and keeps the photo visible |
| Press and hold ↶ for the list, like Safari | No, its own button | A native menu can't preview on hover, and holding is hard to discover |
| Times on rows | No | "2 minutes ago" doesn't help you pick a look |
| What removing does to a slider changed since | Leaves it | Subtracting the old amount would give numbers nobody set |
| Keep what was undone after a new change | Not now | Branches need their own UI. See Later |
| Save history in the edits file | Not now | Brush strokes in every snapshot would make the files large. Until you quit covers the common loss |

## Where the code goes

**`Model/EditorHistory.swift`** (new)

- `HistoryRow`: a name, the target and value text, and the range of steps it covers. Built from `undoSteps + redoSteps.reversed()` by folding neighbours with the same name and target, Auto with Auto Amount, and steps in a row with a `preset`. Undone and done steps never fold together.
- Target and value come from comparing `before` of the first step with `after` of the last. If exactly one slider differs, show its values. Nothing new is stored in `Step`.
- `go(toStep:)`: moves steps between the two stacks, sets `state` once and saves once.
- `remove(_ row:)`: commits `state.removing(from: before, to: after)` as "Remove Exposure".

**`EditDocumentState.removing(from:to:)`** is a merge built on one line, used per field:

```swift
func pick<T: Equatable>(_ now: T, _ before: T, _ after: T) -> T { now == after ? before : now }
```

| Part | How it merges |
|---|---|
| Sliders | Each one alone |
| Colour wheels | Each wheel whole |
| Crop, black & white style | Whole: their values only make sense together. Black & White on or off is separate |
| Lens blur | Each value alone, but mode and shape together |
| Vignette, dynamic range | Each value alone |
| Local edits, by `id` | In both: each value alone, the mask whole. Added by the step: goes if unchanged since, else stays. Deleted by the step: comes back at its old place |
| Brush strokes | Strokes the step added are taken out of the mask, even if more were painted after |
| Order of edits | Goes back only if it is still as the step left it |

`LocalEdit.mask` clears `isAuto` when set, so the mask is set first and `isAuto` after it.

**`Model/Editor.swift`**

- `undo()` and `redo()` show the badge through `showNote`.
- `previewedStep`: a state, drawn by `visibleState`, cleared with `previewedPreset` on any change, tab switch or close. `M` and a drag take priority.
- `save()` also keeps both stacks in memory by edits file, so a copy of a photo has its own. `load` takes them back only if the saved edits equal the state they end at.
- `learn()`: see the first risk.

**`UI/HistoryView.swift`** (new): the popover. Hover uses the 0.15 s rest from the preset tiles (Phase 39).

**Also:** `EditorToolbar`, `UndoCommands`, `ShortcutsView`, the badge, the Revert alert ("You can undo this until you quit Photopus."), prd.md, design.md §2, §8, §10.6, §12, and the README.

**`Model/RemovedChange.swift`** (new): the merge. Nothing of a brush stroke that was deleted comes back once more has been painted.

**Delete** is also the shortcut of Delete Edit, which rests while the list is open.

**Without its button** (a customised or hidden toolbar), ⌥⌘Z opens the list from the top right of the canvas.

## Risks

- **Auto would learn the wrong thing.** `learn()` reads how far you are from the last Auto step. Removing Auto would look like you corrected every slider to zero, the bug Phase 16's review found with Revert. Removing an Auto row must forget the sample, as Revert does, and removing a preset row must not count as taste.
- **The preset tile and Amount.** Both read the last step. A Remove step has no `preset`, so the tile is deselected. Going back to the preset's row selects it again.
- **Previewing a different crop.** The canvas fits the previewed crop, but while zoomed the position belongs to the current one. Zoomed in, the preview keeps the current crop. Mask handles and the Before & After line hide during a preview. In the Crop tab rows don't preview; clicking works.
- **Undo during a drag or stroke** keeps today's rules. Going to a row and removing do nothing meanwhile.
- **⌘Z while typing a number** still belongs to the text field. The toolbar arrows always belong to the photo.
- **Toolbar width.** Measured: all buttons fit at the 900 pt minimum.
- **Memory.** Snapshots share their brush strokes until they change, so history in memory is small. Measure with 500 strokes.

## Keyboard and VoiceOver

- In the popover, ↑ and ↓ move and preview, Return goes there, Delete removes the change, Esc closes.
- A row reads "Exposure, Subject, 0 to plus 0.85, 4 changes", with "current" or "undone", and has a "Remove This Change" action.
- The badge text is announced. (built)

## Steps

Each can ship alone.

1. [x] **Visible undo.** Toolbar arrows, tooltips, badge, and history kept until you quit.
2. [x] **History popover.** Rows, folding, preview, going to a row, keyboard, VoiceOver.
3. [x] **Remove This Change.** The merge, `learn()`, ⊖.

## Tests

`HistoryTests`:

- [x] Going to any row gives exactly that state, with one save. Going back again returns the same state.
- [x] Folding: same name and target fold; the same slider on another edit doesn't; Auto and its Amount do; presets in a row do; done and undone don't.
- [x] Removing the last row equals undoing it.
- [x] Removing a middle change keeps later ones, for each line of the merge table.
- [x] A slider changed since stays, and a row with nothing left to remove is dimmed.
- [x] Removing, then undo, gives back the exact state.
- [x] Removing Auto forgets its sample. Removing a preset teaches nothing.
- [x] History returns after Next then Previous Photo, and not if the saved edits changed elsewhere.
- [x] A preview changes neither `state` nor the steps.
- [x] `HardeningTests`: add going to a row and removing to the random actions. Every state still saves and reopens.

By hand: the toolbar at 900 pt, both arrows with a number field active, previews with lens blur on a RAW photo, VoiceOver.

## Later

- **Keep what was undone.** A new change after going back could fold the old path into one "Other version" row. Worth it if people lose work this way.
- **History after quitting,** if until you quit turns out not to be enough.
