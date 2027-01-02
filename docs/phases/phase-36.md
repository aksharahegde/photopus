# Phase 36: After export, and Share

**Goal:** An export says it worked and offers Show in Finder. A photo can go straight to Messages, Mail, AirDrop or Photos with Share.

From the UI review of 1.6, item 8. Today the save panel closes and nothing else happens; there is no Share anywhere.

## What changes for the user

- When an export finishes, a glass capsule at the bottom centre of the canvas says **Exported “Fox Edited.jpg”** with a **Show in Finder** button. It goes away after 6 seconds, or at the next export. VoiceOver announces it.
- A **Share** button joins the toolbar next to Export. It offers the system's share menu (Messages, Mail, AirDrop, Photos, Notes …). The photo it shares is a JPEG of the edits as they are when you pick where it goes: full size, quality 90, Display P3, HDR kept, **location removed**, named like an export ("Fox Edited.jpg").

## Design

| Question | Decision | Why |
|---|---|---|
| Where the confirmation shows | Its own capsule at the bottom centre, not the top badge | The badge does not take clicks (design.md §10.6), and Show in Finder must. The bottom is free outside the Crop tab (Phase 34's bar is only there) |
| How long | 6 s | Long enough to reach for the button |
| Share format | Fixed: `ExportSettings()` defaults, which already leave out location | Share has no sheet to ask in. JPEG opens everywhere; location must never slip out by habit (design.md §11.1) |
| When it is written | Lazily, by the `Transferable`'s `FileRepresentation`, into a new folder in the temporary directory | Nothing is rendered unless a destination is picked. Waits for earlier exports, like `export(to:)`, because each needs a lot of memory |
| What is waited for first | `Editor.findWhatIsNeeded` (subject, sky, depth), as export does | Or the shared photo would miss a mask |
| Toolbar | One more item, `square.and.arrow.up.on.square`; Export keeps `square.and.arrow.up` | The system's Share symbol is the same as our Export; Share is the less used one. Users can remove it with Customize Toolbar |
| Export Again | Not now | Needs a remembered folder and a rule for names that exist. Show in Finder and Share cover what people do next |

## Where the code goes

- `Model/Editor.swift`: `exported: URL?`, set on success with a 6 s task; `findWhatIsNeeded` becomes internal.
- `Render/Export.swift`: `SharedPhoto: Transferable`.
- `UI/ExportedBar.swift`: the capsule.
- `App/EditorToolbar.swift`: `ShareLink`.
- `App/EditorWindow.swift`: the overlay.
- design.md §8 toolbar and §11.1.

## Tests

- `ExportTests`: after `export(to:)` succeeds, `editor.exported` is the target.
- `SharedPhoto.file()` writes a readable JPEG with no GPS data.

## Deferred

- Export Again (above).

## What review changed

- Share counts as an export: it waits its turn, quitting waits for it, and it frees the full-size images afterwards, as `export(to:)` does.
- `SharedPhoto` holds the editor and reads the edits when a destination is picked, so the toolbar and File menu aren't rebuilt on every slider step.
- Shared files from more than a day ago are removed before the next share.
- File ▸ Share is dimmed whenever the toolbar's is.
