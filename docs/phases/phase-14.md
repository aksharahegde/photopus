# Phase 14: Level, frame and grade

**Goal:** Auto also straightens a tilted horizon and proposes a better crop, using the rules photographers frame by, and grades what is left inside the frame.

Built, apart from what needs other people or other photos (marked below). The research, tests and sources are in [composition-research.md](../composition-research.md). [plan.md](../plan.md) keeps the summary.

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
| You already cropped or turned the photo | The main Auto leaves it alone. The Crop tab's Auto proposes a new one, because you asked, and keeps yours when nothing is clearly better | Never overwrite your work unasked |
| Which signal decides the angle? | The mean of the ones that agree | |
| Aesthetics score | Veto only | It ranked a strip of table and grass above the whole photo |
| Converging verticals (keystone) | Not in this phase | Needs a perspective transform the renderer lacks |
| A new model | None | Vision covers it. GeoCalib only if Step 1 shows the signals disagree too often |
| Upright edges | Only near-vertical ones | Near-horizontal edges include shorelines, which agreed with Vision's false 5° on the beach |
| Skin | A rule, not a mask: with a person in a landscape, warmth and tints on land and on the whole photo are halved | Person masks would add a request for one small effect |
| Symmetry | Measured on brightness | On the attention map, one person in the middle looked symmetrical in almost any scene |

## Order of work

### Step 1. Level
- [x] `AutoLook` adds `DetectHorizonRequest`.
- [x] The sky line from `AreaMasks`: lowest sky row per column, median-of-slopes fit, only when sky spans 60% of the width.
- [x] Edge directions: Sobel, then a structure tensor over 5 × 5 pixels, because one pixel's direction is a few degrees off. Only straight, near-upright edges count.
- [x] `AutoFrame.level`: two of three within 0.75°, angle 0.3° to 8°, else nil.
- [x] Apply with `Crop.adapted(to:)`, keeping the photo's shape.
- [ ] Collect 20 photos with a known horizon (the sea, a lake, a building) plus 10 with none. *Done when* none of the 10 is turned and at least 15 of the 20 end up within 0.5° of level by eye.

**Stop here and judge.** If the signals disagree too often, try GeoCalib before going on.

**What came out** (the 11 test photos)
- **Signs checked** three ways: turning photos by ±3° and asking Vision again, soft stripes turned by 2° (read as −1.99°), and the lake's far shore by eye.
- **No photo is turned.** That is right for 10 of them. The lake really is about 0.8° off: the sky line sees it, Vision finds no horizon, so it stays. Safety over reach.
- **The two-signal rule did its job:** the beach (Vision 5°, no sky) and a mountain ridge (sky line −7.4°, Vision nothing) are both left alone.
- **Vision's horizon is fragile:** it finds one in some photos and not after a 3° turn, in steps of about 0.1°, and always says confidence 1.0.
- **Upright edges stay quiet on all 11.** None has buildings. Not judged on real walls yet.
- [ ] The 30-photo set with known horizons. Not done: there are no such photos here yet.

### Step 2. Frame
- [x] `AutoLook` adds attention and objectness saliency, body joints, and face direction.
- [x] `AutoFrame.crops`: candidates (own shape, 4:5, 1:1, 16:9; 70 to 100%; 9 × 9 positions), inside the turned photo.
- [x] Hard limits: no cut face, joint, subject or horizon, at least 70% of the pixels and 2000 px on the long edge.
- [x] Score: thirds for the eye or subject, horizon on a third, headroom, room in front of the face, distractions at the edge, symmetry keeps it centred.
- [x] Keep the full frame unless the best beats it by the margin.
- [x] Veto: reject if the aesthetics score drops 0.15 below the full photo.
- [x] Fill the far shore in as a horizon too: without it, a crop cut away the far shore of the backwater.
- [ ] Timing: the whole of Step 2 under 50 ms after looking. Not measured in a release build. In a debug build, looking for a crop takes about 0.3 s per photo.

**What came out** (by eye, at small size)
- 6 of 11 get a crop. The flower loses half a flower cut by the left edge; the lake's horizon moves to the upper third; the mountain loses dry grass along the bottom; a houseboat loses dead sky. None looked worse to me.
- 5 keep the whole frame, including all three portraits.
- The weights were tuned on these 11 photos only. Keeping every bit of the attention map at double weight made the whole photo unbeatable; losing more than 15% of it is now a hard limit instead.

### Step 3. The Crop tab button
- [x] **Auto** in the Crop tab, with a VoiceOver label. One `change("Auto Crop")`.
- [x] If nothing changes, a short message, and no undo step.
- [x] Disabled while you drag a handle.

### Step 4. Grade inside the frame
- [x] `AutoLook.measure` takes a crop rectangle. The main Auto measures inside your crop, or inside its own straightening.
- [x] Skin limits, as a rule (see Decisions).
- [ ] Check that the 54 photos from the Phase 13 comparison look the same where nothing is cropped or turned.

### Step 5. Finish
- [ ] Blind comparison: full frame against the Crop tab's proposal, counted as in Phase 13, with "made it worse" counted separately.
- [x] Update prd.md, design.md, the readme and the changelog.

## Tests

- [x] `level`: no sky and no strong edges gives nil. Signals 2° and 2.4° give 2.2°. 2° and 4° give nil. 9° gives nil.
- [x] The beach case: Vision 5°, no sky, diagonal edges: nil.
- [x] `crop`: a centred subject in a symmetrical scene stays centred. A joint on the best line moves the edge. A horizon in the middle moves to a third. Whatever the input, including NaN and empty maps, the result passes `Crop.checked`.
- [x] Your own crop is never changed by either Auto.
- [x] One undo removes straightening and grade together.

## Deferred

- Keystone correction, with GeoCalib's pitch: after this phase, if wanted.
- A "pick anything" mask from `GenerateIterativeSegmentationRequest`: a separate small phase. It is a hand tool more than an Auto one.
- EoMT for more area classes: when its licence is confirmed.

## Known

- `./scripts/test.sh` can hang after every test has passed: the test app stays open while XCTest symbolicates a runtime issue. It happens on `main` too, so it is not from this phase. Run each group with a time limit and read the "Test run" line meanwhile.
- Auto takes 0.45 to 1 s in a debug build on these photos, up from 0.2 to 0.7 s, because it also looks for a horizon. Not measured in a release build.
