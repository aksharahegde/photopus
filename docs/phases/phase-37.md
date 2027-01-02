# Phase 37: Which edit the sliders change

**Goal:** You always know whether a slider changes the whole photo or one local edit, even when the edit list has scrolled away.

From the UI review of 1.6, item 4. The Light, Color, Grading and Detail sliders look the same whichever edit is selected; the only sign is the highlighted row in the Edits list, which scrolls out of view. Moving Exposure on the wrong edit is easy.

## What changes for the user

- A slim row under the section buttons, above the scrolling form, names what the sliders change:
  - **Whole Photo** with `photo`, when Global is selected;
  - the edit's name with its mask symbol in the accent colour, for a local edit, with **Whole Photo** on the right to go back.
- Clicking the name opens a menu of every edit, to switch without scrolling up.
- The row stays in place while the form scrolls.

## Design

| Question | Decision | Why |
|---|---|---|
| Where | Between the section buttons and the form, outside the scroll | It must be visible at the Detail section, the farthest from the list |
| Colour | The mask symbol in the accent colour for a local edit, secondary for Global | Accent marks selection (design.md rule 3); the selected row in the list already uses it |
| The switch | A `Menu` whose label is the row | The list is still the main way; this saves a scroll |
| Words | "Whole Photo", not "Global" | Says what the sliders will do. The list keeps "Global" as the row's name |
| Crop and Effects | Not shown | Everything there is for the whole photo (design.md §2) |
| VoiceOver | "Editing Subject", with the menu's items | The same fact the eye sees |

## Where the code goes

- `UI/InspectorView.swift`: `EditingRow`, placed after the section bar's `Divider`.
- design.md §9.

## Tests

- None: it only reads `selectedID` and `outline`, which existing tests cover.

## What review changed

- Checked: the row only sets `selectedID`, as the list does, and shows only on the Adjust tab.
