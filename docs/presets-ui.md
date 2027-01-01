# Presets: UI

A preset is a one-click look: Vivid, Dramatic, Teal & Orange, Film, Mono. It lives at the top of the **Effects** tab and is made of ordinary edits, the same way Auto is, so everything it changes shows in the inspector and can be adjusted or undone.

The looks themselves are in [presets.md](presets.md).

## Reference

- **Photos** [Photos]: Filters is its own tab. A vertical column of thumbnails, each showing the photo with that filter, the name under it, the selected one outlined in the accent colour, and a slider to lower the strength. Filters come in families of three: Vivid, Vivid Warm, Vivid Cool. Original is the first tile.
- **Pixelmator Pro** [Apple]: presets grouped into collections (Classic Films, Cinematic, Vintage) picked from a pop-up above a grid of thumbnails.
- **Lightroom** [Adobe]: groups by Style (Cinematic, Film-Inspired, Vintage, B&W) with an Amount slider after applying.

Photopus takes the thumbnail grid and families from Photos, the group pop-up from Pixelmator Pro, and the Amount slider from Photos and Lightroom. Design rule 4 says to follow Photos; we keep our three tabs (design.md §2), so presets become the first card in Effects instead of a fourth tab.

## Layout

```text
Effects tab
┌────────────────────────────────────┐
│ Presets                 All ⌄    ↶ │  card title, group pop-up, reset (only when one is applied)
│ ┌──────┐ ┌──────┐ ┌──────┐         │
│ │      │ │      │ │ ████ │         │  thumbnails: this photo with the look
│ └──────┘ └──────┘ └──────┘         │
│ Original  Vivid   Vivid Warm       │  .caption, centred, one line
│ ┌──────┐ ┌──────┐ ┌──────┐         │
│ │      │ │      │ │      │         │
│ └──────┘ └──────┘ └──────┘         │
│ Vivid Cool Dramatic Dramatic W…    │
│ …                                  │
│ Amount                       100%  │  only while a preset is applied
│ ─────────────────────────────●     │
└────────────────────────────────────┘
┌ Lens Blur                    (●─) ┐
┌ Black & White                (●─) ┐
┌ Vignette                     (●─) ┐
```

| Part | Spec | Source |
|---|---|---|
| Place | First card of the Effects tab, above Lens Blur. Always shown; no on/off switch. | Choice |
| Grid | `LazyVGrid`, 3 columns at the 300 pt inspector width, 8 pt gaps | Choice |
| Thumbnail | Square, aspect-fill crop of the photo, 6 pt corners (the edit-row radius) | Photos |
| Name | `.caption`, centred, truncated in the middle | Photos |
| Selected | 2 pt accent outline and the name in `.primary`; others `.secondary` | Photos |
| First tile | **Original**: the photo without a preset. Choosing it removes the applied preset. | Photos |
| Group pop-up | `Picker` with `.menu` style, in the card title: All, Vivid, Dramatic, Cinematic, Film, Mood, Mono. Filters the grid. Remembered. | Pixelmator Pro |
| Families | In All, each family stays together in the order of presets.md, so the Warm and Cool variants sit beside their base | Photos |
| Amount | `AdjustmentSlider`-style row, 0–100%, value right in `.secondary`. Shown only while a preset is applied, and not for Mono presets (Black & White has no strength). | Photos, Lightroom |
| Reset | The section reset button (`arrow.uturn.backward`, tooltip "Reset Preset"), same as §9.2. Same as choosing Original. | design.md §9.2 |
| Long list | The card shows two rows, then a "Show All" button expands it. Remembered. Keeps Lens Blur and the others in reach. | Choice |

## Behaviour

**A preset is a set of changes, not a layer.** Choosing one moves the global sliders, colour wheels, Black & White and Vignette by the preset's values, exactly as if the user had moved them. This follows the PRD's rule for the existing B&W styles ("stored as plain settings the user can adjust further") and Auto's rule (ordinary edits). There is no new field in the file and no schema bump.

| Action | Result | Undo step |
|---|---|---|
| Click a thumbnail | Applies at 100%, on top of the photo as it was before any preset | "Preset Vivid" |
| Click another thumbnail | Replaces the first: starts again from the same "before" | "Preset Dramatic" |
| Click the selected thumbnail, or Original, or Reset | Back to "before" | "Remove Preset" |
| Drag Amount | Blends every value the preset moved between "before" and the full preset. Live while dragging. | One step on release: "Preset Amount" |
| Move any slider elsewhere | The preset stays applied but is no longer tracked: the selection outline, Amount and Reset go away, exactly like Auto Amount (§9.2a) | The slider's own step |
| Undo back to a preset step | Selection and Amount come back | — |

**Adding on top, not replacing.** A preset adds its values to what is already there and then limits each to its range. If the user has Exposure +0.5 and chooses Light & Airy (+0.3), Exposure becomes +0.8. Colour wheels are replaced only when the user's wheel is neutral; otherwise the user's wheel wins. This keeps a preset from wiping out edits the user made first. Local edits, Lens Blur and Crop are never touched.

**Mono presets** choose the matching Black & White style and turn Black & White on. The Style pop-up in the Black & White card then shows the same style. Choosing another preset after a Mono one turns Black & White back off, because "before" had it off.

**Vignette.** A preset with a vignette turns Vignette on at its strength only if the user had it off. If the user's vignette is on, the preset's vignette is skipped.

**Auto and presets.** Auto can run after a preset and the other way round. Both start their own "before", so Auto Amount and preset Amount never show together: the last one used wins.

## Thumbnails

- Rendered from the preview proxy, downscaled to 160 px on the long edge (80 pt at 2x), with the user's current edits minus the applied preset, plus that tile's preset at 100%. So a thumbnail always shows "what clicking gives you".
- Rendered off the main thread, one after another, when the Effects tab first shows for a photo. A grey placeholder until ready. About 21 renders of a 160 px image; measure, but expected well under a second.
- Re-rendered when the edits underneath change (300 ms after a change is committed), never during a drag. All 22 take 0.38 s on a 3000 × 2000 photo, so there is no cache beyond the tab's own.
- Crop and the vignette apply to thumbnails, so they match what clicking gives. Lens blur is left out.

## Keyboard and accessibility

| Item | Spec |
|---|---|
| Focus | The grid is one focus stop. Arrow keys move the selection and apply the preset, like Photos' filter column. |
| `Return` | Applies the focused preset (same as click) |
| `Esc` | Removes the preset when the grid has focus |
| VoiceOver | Each tile is a button: "Vivid Warm, preset". Selected adds "selected". Amount reads "Preset Amount, 80 percent", steps of 10%. |
| Reduce Transparency / Increase Contrast | Selection outline becomes 3 pt |
| Tooltip | One-line description from presets.md, e.g. "Brighter colour and contrast, a little warmer" |

## Menus

- **Image ▸ Presets ▸** submenu listing the groups and presets, with a checkmark on the applied one, and "Remove Preset". Lets keyboard users apply a look without opening Effects.
- No shortcuts for individual presets. Photos has none.

## What this does not do (yet)

- **Saving your own presets.** Needs a place on disk and a manager; add when users ask. The data shape (a `LayerAdjustment` plus B&W and vignette values) already allows it.
- **Presets on a local edit.** Effects apply to the whole photo (design.md §2). A preset could later fill a selected local edit's sliders, but not in v1.
- **Favourites and reordering.** Skip until the list grows past ~30.
- **Grain, tone curve, per-colour hue shifts.** Several film and cinematic looks want them; see presets.md, "Gaps".

## Decisions

Decided 1 January 2027: the recommendation in each case. Build plan: [phases/phase-25.md](phases/phase-25.md).


1. **Name.** "Presets" (Pixelmator Pro, Lightroom) or "Filters" (Photos). Design rule 4 says Photos' name, but "Filters" in an Effects tab reads oddly. Recommendation: Presets.
2. **Add vs replace.** Adding on top of the user's sliders (above) keeps their work but makes a preset look different on an edited photo. Replacing the global sliders makes presets predictable but destroys earlier edits. Recommendation: add.
3. **Where.** First card of Effects (above) or a fourth tab like Photos. Recommendation: Effects, to keep the three tabs.

## Sources

- [Photos filters: Vivid, Dramatic and Mono families](https://www.knowyourmobile.com/user-guides/iphone/iphone-camera-filters/)
- [Pixelmator Pro: apply colour adjustment presets](https://support.apple.com/guide/pixelmator-pro/pix20726fa4e/mac)
- [Lightroom: presets and premium categories](https://helpx.adobe.com/lightroom/desktop/edit-photos/presets.html)
- [Lightroom on the web: apply presets](https://helpx.adobe.com/lightroom/web/edit-photos/use-presets/apply-presets.html)
