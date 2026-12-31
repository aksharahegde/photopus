# Phase 18: Auto lights the face

**Goal:** In a portrait where the face is in shadow (backlit, under a hat, against a bright window), Auto lifts the face itself, the way a photographer dodges it, and leaves faces in even light alone, whatever the skin tone.

Not started.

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

- [ ] `AutoLook`: face light for each face.
- [ ] `AutoEdit`: the Face edits, replaced on the next Auto like Auto's other edits.
- [ ] Tests: no edit in even light, for faces from very light to very dark skin; an edit in shadow, with its limits; night; several faces; idempotent; any numbers.
- [ ] **Validate:** the 11 test photos, plus public-domain backlit portraits.
  - *Done when* backlit faces are lifted and look natural by eye;
  - faces in even light get no Face edit;
  - and on portraits of people with different skin tones in even light, no face edit appears.
- [ ] Update prd.md §3.8, the readme and the changelog.
