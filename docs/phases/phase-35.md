# Phase 35: Keyboard shortcuts you can find

**Goal:** Every shortcut can be found from the menu bar, and the toolbar's tooltips name their keys.

From the UI review of 1.6, item 9. Photopus has many single-letter keys (A, E, C, B, O, H, Z, M, `[` `]`, Space), but `CommandGroup(replacing: .help) {}` removes the Help menu, so nothing lists them. Only "Show Original (hold M)" names its key.

## What changes for the user

- The Help menu is back with one item, **Keyboard Shortcuts** (`⌘/`). It opens a small window listing every shortcut in groups: Tools, Edits, Viewing, Canvas, File.
- Toolbar tooltips name their key: "Adjust (A), Effects (E) or Crop (C)", "Export (⇧⌘E)".

## Design

| Question | Decision | Why |
|---|---|---|
| A help book | No, a plain window | There is still no help book; a window of shortcuts is what is missing. `⌘/` is the common key for it (Slack, Google apps, many Mac apps) |
| Search field in the Help menu | macOS adds it to any Help menu | Free, and it finds menu items |
| The list | One static table in `ShortcutsView`, the same rows as design.md §12 | A single place; design.md §12 is already the source of truth |
| Window | `Window` scene, `.windowResizability(.contentSize)`, dark like the editor | One copy, whatever window asked for it |

## Where the code goes

- `UI/ShortcutsView.swift`: the table.
- `App/PhotopusApp.swift`: the `Window` scene and the Help menu item.
- `App/EditorToolbar.swift`: tooltips.
- design.md §12: Help ▸ Keyboard Shortcuts `⌘/`.

## Tests

- None: a static list. Checked by opening it.

## Deferred

- Remapping keys.

The list already names the keys Phases 41 (copy and paste edits), 42 (previous and next photo) and 43 (clipping) add.

## What review changed

- Checked: every key in the window is registered, and none has two owners. ⌘/ doesn't clash with the Help menu's search (⇧⌘/).
