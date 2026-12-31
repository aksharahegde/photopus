# Phase 14: Level, frame and grade

**Goal:** Auto also straightens a tilted horizon and proposes a better crop, using the rules photographers frame by, and grades what is left inside the frame.

Not started. The research, tests and sources are in [composition-research.md](../composition-research.md). [plan.md](../plan.md) keeps the summary.

## What you will see

- **Auto** in the toolbar works as before, and also **straightens** a photo when it is sure the horizon is tilted. It never crops.
- **Auto** in the Crop tab, as in Apple Photos: proposes a straightening and a crop, shown at once with the normal handles. One click, one undo, change anything by hand.
- If the frame is already good, the Crop tab's Auto says so and changes nothing.

## The design

```text
Photo ──► AutoLook (+ horizon, edges, saliency, joints, face direction)
              │
              ▼
          AutoFrame.level ──► AutoFrame.crop ──► AutoLook.measure(in: crop) ──► AutoEdit.plan
          two signals agree    candidates,        light and colour inside      Phase 13 rules,
          0.3° to 8°           rules, veto        the frame                    plus skin limits
```

`AutoFrame` is like `AutoEdit`: plain functions from numbers and small maps to a `Crop`. No images inside, so every rule is a one- or two-line test.

### Decisions

| Question | Decision | Why |
|---|---|---|
| Does the main Auto crop? | **No.** Only the Crop tab's Auto | Phase 13: a crop is a choice about the picture. Proposing it keeps that promise |
| Does the main Auto straighten? | Yes, but only when two signals agree | A level horizon is a correction, not a taste. One signal alone tilted the beach by 5° |
| You already cropped or turned the photo | Neither Auto touches the crop | Never overwrite your work |
| Which signal decides the angle? | The mean of the ones that agree | |
| Aesthetics score | Veto only | It ranked a strip of table and grass above the whole photo |
| Converging verticals (keystone) | Not in this phase | Needs a perspective transform the renderer lacks |
| A new model | None | Vision covers it. GeoCalib only if Step 1 shows the signals disagree too often |

## Order of work

### Step 1. Level
- [ ] `AutoLook` adds `DetectHorizonRequest`.
- [ ] The sky line from `AreaMasks`: lowest sky row per column, median-of-slopes fit, only when sky spans 60% of the width.
- [ ] Edge directions: Sobel on the small copy, histogram of strong edges, peak near 0° or 90°.
- [ ] `AutoFrame.level`: two of three within 0.75°, angle 0.3° to 8°, else nil.
- [ ] Apply with `Crop.adapted(to:)`, keeping the photo's shape.
- [ ] Collect 20 photos with a known horizon (the sea, a lake, a building) plus 10 with none. *Done when* none of the 10 is turned and at least 15 of the 20 end up within 0.5° of level by eye.

**Stop here and judge.** If the signals disagree too often, try GeoCalib before going on.

### Step 2. Frame
- [ ] `AutoLook` adds attention and objectness saliency, body joints, and face direction.
- [ ] `AutoFrame.crop`: candidates (own shape, 4:5, 1:1, 16:9; 70 to 100%; 9 × 9 positions), inside the turned photo.
- [ ] Hard limits: no cut face, joint, subject or horizon, at least 70% of the pixels and 2000 px on the long edge.
- [ ] Score: thirds for the eye or subject, horizon on a third, headroom, room in front of the face, distractions at the edge, symmetry keeps it centred.
- [ ] Keep the full frame unless the best beats it by the margin.
- [ ] Veto: reject if the aesthetics score drops 0.15 below the full photo.
- [ ] Timing: the whole of Step 2 under 50 ms after looking.

### Step 3. The Crop tab button
- [ ] **Auto** in the Crop tab, with a VoiceOver label. One `change("Auto Crop")`.
- [ ] If nothing changes, a short message, and no undo step.
- [ ] Disabled while you drag a handle.

### Step 4. Grade inside the frame
- [ ] `AutoLook.measure` takes a crop rectangle. The main Auto measures inside your crop, or inside its own straightening.
- [ ] Skin limits: in person masks, cap temperature, tint and wheel strength.
- [ ] Check that the 54 photos from the Phase 13 comparison look the same where nothing is cropped or turned.

### Step 5. Finish
- [ ] Blind comparison: full frame against the Crop tab's proposal, counted as in Phase 13, with "made it worse" counted separately.
- [ ] Update prd.md, design.md, the readme and the changelog.

## Tests

- [ ] `level`: no sky and no strong edges gives nil. Signals 2° and 2.4° give 2.2°. 2° and 4° give nil. 9° gives nil.
- [ ] The beach case: Vision 5°, no sky, diagonal edges: nil.
- [ ] `crop`: a centred subject in a symmetrical scene stays centred. A joint on the best line moves the edge. A horizon in the middle moves to a third. Whatever the input, including NaN and empty maps, the result passes `Crop.checked`.
- [ ] Your own crop is never changed by either Auto.
- [ ] One undo removes straightening and grade together.

## Deferred

- Keystone correction, with GeoCalib's pitch: after this phase, if wanted.
- A "pick anything" mask from `GenerateIterativeSegmentationRequest`: a separate small phase. It is a hand tool more than an Auto one.
- EoMT for more area classes: when its licence is confirmed.
