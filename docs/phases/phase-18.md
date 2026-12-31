# Phase 18: Auto lights the face

**Goal:** In a portrait where the face is in shadow (backlit, under a hat, against a bright window), Auto lifts the face itself, the way a photographer dodges it, and leaves faces in even light alone, whatever the skin tone.

Done. Built, validated and reviewed. The review changed the rule: see *What the review changed*.

## The problem

Auto's Subject edit lifts the whole person by at most +0.3 EV. A backlit face is often 2 to 3 EV darker than the scene, so it stays muddy. A photographer would dodge the face: lighten it locally with a soft edge, and open its shadows.

## Research and the one risk

- Dodging the face is the standard portrait fix: a soft local lift, a little shadow recovery, nothing on the background.
- **Skin tone must not be "corrected".** Skin reflectance runs from about 0.1 to 0.45, roughly ±1 EV around middle grey. A rule that pulls faces towards one brightness would lighten darker skin, which is the classic failure of automatic exposure on people. So the rule doesn't look at how bright the skin is. It looks at **how much darker the face is than the scene**, with a margin wider than the whole range of skin tones.

## Design

```text
AutoLook: for each face Vision found (up to 3, at least 0.2% of the photo):
  light = log2(mean luminance in the middle of the box / 0.18)   ← like `middle`
AutoFacts.faces: [(box, light)]
AutoEdit, portraits only: for each face
  excess = (middle − 1.5) − light            how far it is in shadow, beyond any skin tone
  excess > 0 → a "Face" edit: radial gradient over the face, soft edge,
               exposure = excess / 2, at most +0.4; shadows +12
```

| Question | Decision | Why |
|---|---|---|
| Mask | Radial gradient, 1.4 × the face box wide and 1.8 × tall, feather 0.6 | Covers hair and neck without a visible edge. It's an ordinary edit that you can move or delete |
| Threshold | 1.5 EV below the scene's middle | Wider than skin's ±1 EV, so even light never triggers it |
| How far | Half the excess, at most +0.4 EV | Auto goes half the way, as it does for light |
| Night | No Face edit | At night a dark face is the scene, and lifting it shows noise |
| Several faces | One edit each, up to 3 | Each face is lit differently |

## Order of work

- [x] `AutoLook`: face light for each face.
- [x] `AutoEdit`: the Face edits, replaced on the next Auto like Auto's other edits.
- [x] Tests: no edit in even light, for faces from very light to very dark skin; an edit in shadow, with its limits; night; several faces; idempotent; any numbers.
- [x] **Validate:** the 11 test photos, plus public-domain backlit portraits.
  - *Done when* backlit faces are lifted and look natural by eye;
  - faces in even light get no Face edit;
  - and on portraits of people with different skin tones in even light, no face edit appears.
- [x] Update prd.md §3.8, the readme and the changelog.

## What the review changed

The design above compared the face with the scene around it, with a 1.5 EV margin. The review showed that this is not fair to darker skin:

- Evenly lit skin runs from about −2.1 EV (L* 25) to +1.2 EV (L* 70), not ±1 EV, and the eyes and brows in the box pull it lower.
- The scene around the face is its *reflectance*, not the light on it. Against a white wall (+2.2 EV) the rule lifted every skin darker than L* 61, so most people but the lightest got the full +0.4 EV.

Brightness alone can't tell less light from darker skin. The rule is now:

```text
AutoLook, each face:   light  = mean of the middle half of the box
                       shade  = largest difference between its top and bottom halves, or left and right
                       around = median of the rest, without sky, water, faces and near-white; nil if under 5%
AutoEdit:              excess = max(shade − 1,                       ← the same skin against itself
                                    min(around, 0) − 2.5 − light)    ← darker than the darkest skin could be here
                       excess ≥ 0.2 → Face edit: exposure excess / 2 (at most +0.4), shadows 12 × min(excess / 0.8, 1)
```

The review also found, and these are fixed:

- **Shadows +12 jumped in at the threshold.** It now grows with the excess, and an excess under 0.2 makes no edit.
- **Moving Auto's Face edit didn't make it yours.** The next Auto replaced it. Now any change to an edit's mask clears `isAuto`, and Auto adds no Face edit over a face the user has dodged with their own radial edit.
- **A crop inside the face** made `aroundFaces` a made-up 0 EV. It is now nil when under 5% of the photo is left.
- **A face outside the crop** got an invisible edit. It no longer does.
- **Three edits were all called "Face".** They are now "Face", "Face 2", "Face 3".
- **The tests didn't test the claim.** They now try skin from +1.2 to −2.4 EV against surrounds of 0, 1, 2.2, 2.5 and 4 EV.

## Results

Every face was shaded by 2 EV with the app's own edits, then exported, looked at again and planned:

| Photo | Even light: shade (EV) | Face edit | Half shaded: shade | Lift | Even shade: lift |
|---|---|---|---|---|---|
| back-hipster | 0.10 | none | 1.46 | +0.23 | 0 |
| even-bowler | 0.29 | none | 1.74 | +0.37 | 0 |
| even-chicago (darker skin) | 0.41 | none | 1.43 | +0.21 | 0 |
| even-chinese | 0.64 | none | 1.09 | 0 | 0 |
| even-indian | 0.53 | none | 1.49 | +0.24 | 0 |
| test portrait | 0.48 | none | 2.01 | +0.40 | 0 |

- **No face in even light gets a Face edit.** The largest half-to-half difference in even light is 0.64 EV, against a threshold of 1.
- **5 of 6 faces with a shadow across them are lifted.**
- **No face evenly in shade is lifted.** That is the cost of fairness: such a face is only darker, and darker skin is too. The Subject edit still lifts the whole person (+0.3 EV at most), and a face darker than about −2.5 EV below its surroundings is still caught.
- Tests: 209 in 40 suites and 41 in 6 suites pass.

## Known limits

- **A face evenly in shade, as when backlit,** is mostly not dodged (see above).
- **Deliberate side light** (Rembrandt or split lighting) looks like a shadow across the face and is lifted by up to +0.4 EV, which softens it. Delete the Face edit to keep the drama.
- Real backlit portraits and a check by people with darker skin tones are still to do.
