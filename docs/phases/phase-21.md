# Phase 21: Auto learns your taste in its local edits

**Goal:** If you keep softening Auto's darker background, brightening its Subject edit or cooling its Sky less, Auto does that by itself on similar photos. Today Taste (Phase 16) learns only the whole-photo sliders, though Auto's local edits carry much of its look.

Not started.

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

- [ ] `Taste`: `Sample.local`, local offsets and estimates.
- [ ] `Editor.learn` and `applyAuto`: learn and nudge Auto's local edits.
- [ ] Tests: learning a softer background, nudging it on a similar photo and not on a different kind; deleted and reshaped edits not learned; old files; twice is the same as once; Auto Amount.
- [ ] **Validate:** a simulated taste on the test photos, as in Phase 16.
- [ ] Update prd.md §3.8, plan.md and the changelog.
