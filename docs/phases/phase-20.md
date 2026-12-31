# Phase 20: Auto Amount

**Goal:** After Auto, one slider sets how strongly Auto's edit applies, from none of it to all of it. Taste is personal: some people like Auto's look at 60%, and today they have to pull a dozen sliders back by hand.

Done, except the check by hand in the app (this environment can't drive the app's interface).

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

- [x] `AutoEdit.blend(before:full:amount:)`, pure.
- [x] `Editor`: the amount for the last Auto, and setting it as an undo step.
- [x] Inspector: the Auto section with the Amount slider.
- [x] Tests: 0 is before (but for straightening), 1 is Auto, halfway is halfway; local edits and effects; Undo; the control goes after another change; Taste learns the smaller edit.
- [ ] **Validate** in the app: Auto, then 50%, on a test photo; check that undo and VoiceOver work.
- [x] Update prd.md §3.8, design.md, the readme and the changelog.

## Review

An independent review found six problems. All are fixed:

- **Arrow keys left an uncommitted change.** The slider moved without a drag ending, so nothing was saved, Auto waited forever and the next slider took the change into its own step. Each arrow press is now its own step (1%, or 10% with Shift), as for every other slider.
- **A drag cut short left its value showing.** If Revert or Open came mid-drag, the old percentage reappeared on the next Auto. The live value now goes whenever a drag ends, however it ends, and on load.
- **0% didn't bring back edits Auto had removed,** such as an earlier Sky or Face edit. They now fade back in as the amount goes down.
- **0% reset an earlier Auto edit's opacity and on/off.** Auto rebuilds the edits it keeps, so these now come back from before.
- **At 0%, vignette and lens blur stayed switched on** at no strength. They are now exactly as before.
- **An Amount change during another drag** would throw the other change away. It is now ignored.

## Results

- **0% gives back the photo as it was before Auto,** apart from straightening, which is a correction. 100% is Auto. In between, every slider is that part of the way, and new edits fade in.
- **Undo** goes back one Amount change at a time, then to the whole of Auto.
- **Taste:** keeping 50% teaches an offset of minus half of Auto's exposure, so similar photos get less.
- Tests: 214 in 41 suites and 43 in 7 suites pass.

## Known limits

- **Up to 100% only.** Lightroom's presets go to 200%, but more than Auto measured would be a guess.
- **A drag cut short by another change** becomes a step under that change's name, as it does for every slider in the app.
