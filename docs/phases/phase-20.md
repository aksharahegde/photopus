# Phase 20: Auto Amount

**Goal:** After Auto, one slider sets how strongly Auto's edit applies, from none of it to all of it. Taste is personal: some people like Auto's look at 60%, and today they have to pull a dozen sliders back by hand.

Not started.

## Research

- Apple Photos puts an amount slider under its automatic Light and Color adjustments. Lightroom (Classic and the newer apps) gives presets and profiles an Amount slider, 0–200%. Both treat strength as the first thing people change after an automatic or preset look.
- An amount is a blend between the photo before and after the automatic edit, not a new set of rules. So it can never produce anything Auto itself wouldn't, and it is easy to reason about.

## Design

```text
Auto step:          before ──Auto──► full
Amount k (0…100%):  global sliders  = before + k · (full − before)      every slider, and the grades' strength
                    Auto's local edits: changed ones mix their sliders the same way; new ones get opacity k
                    vignette and lens blur intensity: mixed the same way
                    straightening: kept at any amount (it corrects, it isn't a look)
Shown:              an "Auto" section at the top of the Adjust tab, while the last step is Auto or Auto Amount
Undo:               each Amount change is its own step, "Auto Amount", so Undo goes back to full Auto
Taste:              learns from what you keep, so an amount you always choose teaches Auto to do less on similar photos
```

| Question | Decision | Why |
|---|---|---|
| Range | 0–100% | Above 100% would be guessing at more than Auto measured; Lightroom's 200% suits presets, not corrections |
| Where | A section at the top of the inspector, only after Auto | Next to the sliders it moves; out of the way otherwise |
| When it goes | After any other change | The blend is only defined against Auto's own result |
| File format | No change | The amount is in the sliders it sets |

## Order of work

- [ ] `AutoEdit.blend(before:full:amount:)`, pure.
- [ ] `Editor`: the amount for the last Auto, and setting it as an undo step.
- [ ] Inspector: the Auto section with the Amount slider.
- [ ] Tests: 0 is before (but for straightening), 1 is Auto, halfway is halfway; local edits and effects; Undo; the control goes after another change; Taste learns the smaller edit.
- [ ] **Validate** in the app: Auto, then 50%, on a test photo; check that undo and VoiceOver work.
- [ ] Update prd.md §3.8, design.md, the readme and the changelog.
