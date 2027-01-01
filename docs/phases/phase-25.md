# Phase 25: Presets

Built and tested. Still to do: the check by hand in the app, and the independent review.

**Goal:** One click gives the photo a look (Vivid, Dramatic, Teal & Orange, Film, Mono), as ordinary edits you can adjust, lower with an Amount slider, or undo.

The looks and their values are in [presets.md](../presets.md). The interface is in [presets-ui.md](../presets-ui.md). This plan covers how to build them.

## Decided

| Question | Decision | Why |
|---|---|---|
| Name | **Presets** | "Filters" in an Effects tab reads oddly, and it clashes with Core Image filters in the code. Pixelmator Pro and Lightroom both say Presets. |
| Where | First card of the **Effects** tab | Keeps the three tabs (design.md §2). A preset changes the whole photo, as everything in Effects does. |
| Add or replace | **Add** to the user's global sliders, then limit each value to its range | A preset must not wipe out edits made before it. |
| Colour wheels | A preset's wheel goes in only where the user's wheel is neutral | Adding two hues has no clear meaning. The user's wheel wins. |
| File format | **No change, no schema bump** | A preset only sets values, the same rule as the Black & White styles (PRD §3) and Auto (Phase 20). |
| Amount | 0–100%, the same blend as Auto Amount | One blend, already tested. |

## Design

```text
Preset step:      before ──preset──► full            full = before + preset's values, each limited to its range
Amount k:         AutoEdit.blend(before, full, k)    the blend Auto Amount uses; local edits, lens blur and crop untouched
Another preset:   starts from the same before        so presets replace each other and never stack
Original / Reset: back to before
Shown:            selection, Amount and Reset while the last step is a preset or Preset Amount
Any other change: the preset stays in the sliders; selection, Amount and Reset go (as Auto Amount does)
```

| Step name | When |
|---|---|
| `Preset <Name>`, e.g. "Preset Vivid" | Choosing a preset |
| `Preset Amount` | Releasing the Amount slider, an arrow key or a VoiceOver step |
| `Remove Preset` | Original, the selected tile again, Reset or `Esc` |

### Edge cases to handle

- **Mono presets.** They turn Black & White on with the matching style. Black & White has no strength, so a partial blend can't show it. **Amount is hidden for Mono presets** in v1 (see Known limits). Choosing a colour preset after a Mono one starts from "before", which turns Black & White back off when it was off.
- **`AutoEdit.blend` at 0%** restores vignette and lens blur from "before" but keeps `full.monochrome`. This doesn't matter while Mono presets have no Amount, but a test should pin it down so it can't start to matter unnoticed.
- **Vignette.** A preset's vignette applies only when the user's vignette is off. The blend already fades it from 0 when it was off before.
- **Preset after Auto.** Taste learns how far the kept sliders are from Auto's result (`Editor.learn`). Left alone, a preset chosen after Auto would be learned as personal taste, and Auto would start adding Vivid to every photo. So **learning removes any preset step's change** that came after that Auto: for each preset step, it subtracts `after − before` in the global sliders before working out the offset. Limiting values to their range makes this slightly inexact at the ends; that's acceptable.
- **Auto after a preset.** Auto becomes the last step, so the preset's selection and Amount go, as they do after any change. Auto Amount then blends against the photo with the preset, which is correct.
- **Arrow keys, drags cut short, undo over a drag.** Copy Auto Amount's handling exactly, including the six fixes from Phase 20's review: each arrow press is a step, the live value goes when a drag ends however it ends, and Amount is ignored during another drag or stroke.
- **Thumbnail against canvas.** A thumbnail shows the current edits with the preset step taken out, plus that tile's preset at 100%. So when a preset is already applied, every tile starts from the same "before".

## Order of work

1. **Model (pure, no UI)**
   - [x] `Preset` in `Photopus/Model/Presets.swift`: `id`, `name`, `group`, `help` (the tooltip), a `LayerAdjustment` of values, an optional `Monochrome.Preset`, an optional vignette strength. The 21 presets from presets.md as a static list, in its order.
   - [x] `Preset.apply(to: EditDocumentState) -> EditDocumentState`: adds and limits the sliders, fills only neutral wheels, turns on B&W or the vignette as described. Reuse the range limits from `EditDocumentState.checked` rather than a second copy.
2. **Editor**
   - [x] `Photopus/Model/EditorPresets.swift`: `choosePreset(_:)`, `removePreset()`, `presetAmount`, `setPresetAmount(_:isDone:)` and `appliedPreset`. These are modelled on `autoAmount` and `setAutoAmount`, and keep the preset's id on the undo `Step` next to `amount`.
   - [x] Taste: `learn()` removes preset steps' changes, as described above.
3. **Thumbnails**
   - [x] Render with `Renderer.shared.finished(photo, state, size: .preview, headroom: 1)` on the background renderer, scaled to 160 px as `RecentPhotos.jpeg` does. Skip Lens Blur for thumbnails, because no preset touches it and it is the costly part.
   - [x] Render one after another off the main thread when Effects first shows, cache by photo plus a hash of the state underneath, and render again 300 ms after a change is committed, never mid-drag.
   - [x] Measure all 22 tiles on the largest test photo. If they take over 1 s, render from a smaller source instead of the preview.
4. **Interface** (`EffectsView.swift`, per presets-ui.md)
   - [x] Presets card: group pop-up, 3-column grid, Original tile, selected outline, two rows with Show All, section reset button, Amount row (not for Mono).
   - [x] Keyboard: the grid is one focus stop; arrows move and apply, `Esc` removes. (`Return` dropped: arrows already apply.)
   - [x] VoiceOver labels, tooltips, and the thicker outline with Increase Contrast.
   - [x] **Image ▸ Presets** submenu in `ImageCommands`, with a checkmark and Remove Preset.
5. **Tests** (`PresetTests.swift`)
   - [x] Each preset on a neutral state equals its table row in presets.md.
   - [x] Adding to existing sliders, limiting at ±100 and ±5 EV, and leaving non-neutral wheels alone.
   - [x] Choosing B replaces A (from the same before), and Original gives back exactly "before".
   - [x] Amount at 0 gives "before", at 1 gives "full", and halfway gives halfway. Plus undo order: Amount steps, then the preset.
   - [x] Selection and Amount go after another change and come back on undo.
   - [x] Mono: turns B&W on with the style, a colour preset after it turns it off, and no Amount shows.
   - [x] Preset after Auto: Taste learns the same offset as without the preset.
   - [x] Local edits, lens blur and crop are unchanged by any preset.
   - [x] Render: every preset on the JPEG, HEIF, HDR and RAW fixtures renders without NaN, and HDR headroom survives.
6. **Tune by eye** (user's call)
   - [x] Every preset on every photo in `TestPhotos/`, in a contact sheet. Adjust the values in presets.md and the code together.
   - [x] Skin check: Teal & Orange, Cinematic Cool and Cool Film on the Phase 18 and 23 portraits must not turn skin grey or green.
7. **Validate in the app**
   - [ ] Choose, switch, Amount, undo, the menu and VoiceOver on a test photo.
8. **Review and docs**
   - [ ] An independent review, with this plan, presets-ui.md and the diff.
   - [x] prd.md: a Presets section. design.md §9.7: the Presets card. plan.md, the readme and the changelog.

## Out of scope (and where it goes)

| Item | When |
|---|---|
| Saving your own presets | When users ask. The `Preset` shape already fits, but it needs storage and a way to manage them. |
| Presets on a local edit | Not planned. Effects apply to the whole photo. |
| Grain, tone curve, per-colour hue, glow | A later phase each, only if tuning shows the stand-ins in presets.md ("Gaps") fall short. Grain first. |
| Amount above 100% | Not planned. It would push the values past what the look was tuned for. |
| Favourites and reordering | When the list passes about 30 presets. |

## Known limits

- **Mono presets have no Amount.** A partial black and white would need a strength value in `Monochrome`, which means a schema change. Add one if people ask.
- **An edited photo looks different under the same preset,** because the preset adds to the user's sliders. This follows from the "add" decision.
- **Taste's subtraction is inexact** where a preset pushed a slider into its limit.

## Results so far

- **Tests:** 231 in 48 suites and 51 in 11 suites pass, 17 of them new for presets.
- **Thumbnails:** all 22 tiles take 0.38 s on a 3000 × 2000 photo, so the fallback to a smaller source wasn't needed, and there is no cache beyond the open tab.
- **Found while testing:**
  - After switching from one preset to another, "before" was the previous preset, so Amount and Remove went back to it. "Before" is now taken from the first of the preset steps in a row.
  - `AutoEdit.blend` at 0% kept a wheel's hue at zero strength, so it looked like before but wasn't equal to it. At 0% it now keeps the earlier hue, for Auto Amount too.
- **Tuning:** on the contact sheet, Teal & Orange and Cinematic Cool were barely coloured, and the Dramatic family and Bleach Bypass looked alike. The wheels in the first two are now about twice as strong, Dramatic Warm and Cool are further apart, and Bleach Bypass is starker. Skin stays natural on the portrait under all of them. The Phase 18 and 23 portraits are private and not on this Mac, so the skin check used the one in `TestPhotos/`.
- **Independent review:** one bug and four smaller problems, all fixed:
  - A preset at 0% couldn't be removed, and one that changed nothing (Noir on a photo already in Noir) never showed as chosen, because a step that changes nothing wasn't recorded. Preset steps are now recorded anyway.
  - Every drag release drew all 22 thumbnails again. Now only when the edits underneath changed.
  - Arrow keys jumped from a preset hidden by the group or Show All. Now they do nothing then.
  - After opening another photo, the last one's thumbnails showed for a moment.
  - Tiles were their own focus stops, and the thicker outline ignored Reduce Transparency.
  - `Preset.apply` and `AutoEdit.blend` now share one list of sliders, so Sharpening can't be left out of either.
- **Contact sheet:** `PresetSheet` (run with `PHOTOPUS_PRESET_SHEET` set to a folder) writes every preset on every photo in `PHOTOPUS_TEST_PHOTOS`, for tuning by eye.
