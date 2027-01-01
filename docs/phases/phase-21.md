# Phase 21: Auto learns your taste in its local edits

**Goal:** If you keep softening Auto's darker background, brightening its Subject edit or cooling its Sky less, Auto does that by itself on similar photos. Today Taste (Phase 16) learns only the whole-photo sliders, though Auto's local edits carry much of its look.

Done. Built, validated and reviewed.

## Research

- Personalised enhancement research (for example Kang et al., "Personalization of image enhancement", CVPR 2010, and later work on user-adaptive retouching) learns from a user's corrections *per adjustment*, not just one global setting: people differ most on how strong local contrast and subject separation should be.
- Photopus already has the machinery: kNN over the photo's facts, shrinkage while few photos agree, per-slider limits, and learning only from what the user changed relative to Auto. Local edits need the same done once for each kind of mask.

## Design

```text
Sample        + local: [mask name: offset]          for Subject, Background, Sky, Water, Land
Base          + autoEdits: what a fresh Auto sets in each of those edits, and the local nudge it added
learn()       for each Auto edit still Auto's (same mask, isAuto) in what you keep:
                 offset = kept − auto − nudge + mean           as for the whole photo
estimate()    for each mask name: weighted mean of the near samples that have it,
                 shrunk by n / (n + 2) with n = those samples, limited as the global sliders
applyAuto     adds each edit's nudge to Auto's edit of that name
```

| Question | Decision | Why |
|---|---|---|
| Which edits | Subject, Background, Sky, Water, Land | They mean the same on every photo. A Face edit's place is the photo's own |
| A deleted Auto edit | Not learned | Deleting may be about this photo, and a learned "none" would be hard to see |
| A moved or reshaped edit | Not learned | It is yours now (Phase 18) |
| Old Taste files | Still read | `local` is optional, and a sample without it says nothing about local edits |
| Limits | The same per-slider limits as the whole photo | One rule to learn |

## Order of work

- [x] `Taste`: `Sample.local`, local offsets and estimates.
- [x] `Editor.learn` and `applyAuto`: learn and nudge Auto's local edits.
- [x] Tests: learning a softer background, nudging it on a similar photo and not on a different kind; deleted and reshaped edits not learned; old files; twice is the same as once; Auto Amount.
- [x] **Validate:** a simulated taste on the test photos, as in Phase 16.
- [x] Update prd.md §3.8, plan.md and the changelog.

## Review

An independent review found no serious bugs. Fixed:

- **Fading an edit to nothing taught "none".** Dragging Background's opacity to 0 learned the opposite of Auto, at the limits, so similar photos got a background *brighter* than the photo. An edit under 5% opacity now counts as hidden, so it teaches nothing, like a deleted one.
- **Two Auto edits of one kind** (possible only in an older sidecar) piled up the nudge on every Auto. Only the first, the one Auto rewrites, is nudged or learned.
- **The stored names were the titles shown in the app,** so renaming or translating them would have lost what was learned. They are now fixed names.
- **The file grew** with an empty `local` in every sample. It is now left out when there is nothing.

Kept on purpose: opacity scales every slider it learns, so halving a portrait background's opacity is a strong signal from one gesture. That matches how Auto Amount teaches (Phase 20).

## Results

A made-up person, on the 11 test photos: they like Auto's backgrounds 0.3 EV lighter and its skies 6 warmer. Learned from 6 photos, then tried on the other 5:

| Photo | Kind | Auto's edits | Background nudge | Sky nudge |
|---|---|---|---|---|
| …095208268 | portrait | Background, Subject | +0.15 | – |
| …104339968 | landscape | Land, Water | – | (+3, no Sky edit) |
| …104822389 | landscape | Land, Sky, Water | – | +3 |
| …105809651 | landscape | Land, Water | – | (+3, no Sky edit) |
| …110514537 | landscape | Land, Sky, Water | – | +3 |

- **Each nudge stays on its own kind of photo:** no landscape got a background nudge, and no portrait a sky nudge. The nudge is half of the taste, because few photos agree.
- Tests: 219 in 43 suites and 44 in 8 suites pass.
