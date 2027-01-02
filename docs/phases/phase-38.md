# Phase 38: Local edits you can find

**Goal:** Someone who opens their first photo sees that they can change just one part of it, and a mask the app can't find says so.

From the UI review of 1.6, item 5. Local edits are what Photopus is for, but the only way in is the small `+` in the Edits header, a menu of ten items. With only "Global" in the list, nothing hints they exist. Masks that were not found are dimmed in that menu with no reason.

## What changes for the user

- While the list holds only Global, a caption and six small buttons sit under it: **Subject, Background, Sky, Brush, Linear, Radial**. Each adds that edit, as the `+` menu does, and selects it. Once any local edit exists they go away; the `+` menu stays as it is.
- A button is dimmed when its mask was not found, with a tooltip saying so ("No sky found in this photo").
- In the `+` menu and Image ▸ Add Edit, a mask that was not found reads "Sky (None Found)" instead of only being dimmed.

## Design

| Question | Decision | Why |
|---|---|---|
| Which six | Subject, Background, Sky, Brush, Linear and Radial Gradient | The ones that work on most photos. Water, Plants, Buildings and Ground stay in the menu (design.md rule 5) |
| Shape | A 3 × 2 grid of small bordered buttons, symbol above a short name | Fits the 270 pt minimum inspector width |
| When | Only while there are no local edits | A hint, not a second Add menu. It comes back after the last edit is deleted |
| While still finding | Enabled | `addEdit` already shows the spinner in the row while the mask is found |
| Menu wording | "(None Found)" after the name | A dimmed item alone doesn't say why; macOS menus don't show tooltips |

## Where the code goes

- `UI/EditList.swift`: `Suggestions`, and the label in `AddEditItems`.
- design.md §9.3.

## Tests

- None: buttons call `addEdit`, which `EditingTests` covers.

## What review changed

- Checked: "(None Found)" shows in both the + menu and Image ▸ Add Edit; the suggestions go once any local edit exists.
