# Phase 16: Auto learns your taste

**Goal:** When you keep changing what Auto did in the same way (always a little brighter, always warmer on beaches), Auto starts doing it for you on similar photos. Everything stays on the Mac.

Built. Tested on made-up samples and a simulated person over the 11 test photos; real use over weeks is still to come.

## Research

| Work | What | What we take |
|---|---|---|
| Kang, Kapoor, Lischinski, *Personalization of Image Enhancement* (CVPR 2010) [paper][kang] | The user edits a set of training photos. A new photo gets the edit of the most similar one | **Nearest neighbours over measured features.** Different people do prefer different edits |
| Kapoor et al., *Collaborative Personalization* (IJCV 2014) [paper][collab] | Users fall into clusters of taste | Not taken: needs other people's data |
| Kosugi & Yamasaki, *Personalized Image Enhancement* (2023) [paper][kosugi] | A few dozen preferred photos per user, content-aware rather than one style for every photo | **Taste depends on the photo**, so learn it per kind of photo, not one global offset |
| InstantRetouch (2026) [paper][instant] | Retrieves the K most similar reference pairs for each new photo, no fine-tuning | **Top-K retrieval, weighted by similarity** |
| PerTouch (AAAI 2026) [paper][pertouch] | Keeps a memory of the user's edits per kind of scene | Same idea: a small memory, kept by scene |

Two points shape the design:

1. **Learn from what you do, not from a questionnaire.** The best signal is the difference between what Auto set and what you kept.
2. **A few examples are noisy.** One photo you made bright for a reason is not a taste. Shrink the learned offset towards zero until several similar photos agree.

## Design

```text
Auto runs on a photo → the editor remembers Auto's whole-photo sliders and the photo's facts
every save, while the Auto step is still in the undo history and not reverted:
  sample = (features of the facts, what you kept − what Auto set by itself), one per photo (by fingerprint),
           only on sliders that were free before Auto; a nudge you kept counts as the unshrunk mean
  Taste.shared.keep(sample)  → Application Support/Photopus/Taste.json, at most 200, oldest out
next Auto, on another photo:
  the 5 nearest samples by feature distance, weighted 1 / (1 + distance)
  offset = weighted mean × n / (n + 2), n = how many are near (distance < 1)
  added only to sliders you have not set, and limited
```

**Features:** the kind of photo (portrait, subject, landscape, other: a different kind is 1 away, too far to count), middle and bright brightness, and at half weight the depth of the shadows and the sky, water and nature shares, and whether there is a person. Nothing from the pixels themselves is kept.

**Sliders learned:** exposure, contrast, highlights, shadows, whites, blacks, temperature, tint, saturation, vibrance, clarity. Not the colour wheels, local edits, blur or crop: those depend on the photo more than on taste, and a wrong guess there is more visible.

### Decisions

| Question | Decision | Why |
|---|---|---|
| When is a sample kept? | On every save while the "Auto" step can still be undone, and has not been followed by Revert to Original | The latest version of the photo is what you meant. Undoing Auto or reverting means you didn't want it: the sample is forgotten |
| Sliders you set before Auto | Not learned | They are yours, maybe from before Auto existed. Temperature and Tint go together, as in Auto's white balance |
| A nudge you keep as it is | Counts as what the similar photos said, unshrunk | Counting the shrunk nudge would make Auto forget a taste the happier you are with it |
| Two Autos on one photo | What each learns from is kept with its undo step | Undoing the second goes back to learning from the first |
| You accepted Auto unchanged, without a nudge | Kept, as a zero offset | Agreement is a signal too, and pulls the offset back |
| Same photo again | Its own sample is left out | Otherwise Auto would copy your edit of this very photo |
| How far? | Limits: exposure ±0.5, temperature and tint ±10, the rest ±15 | Taste is a nudge. Auto must stay predictable |
| Can I stop it? | Image ▸ "Auto Learns From My Edits" (on by default) and "Forget What Auto Learned", next to Auto | It's your data. Forgetting deletes the file, and an Auto from before it isn't learned again |
| Is Auto still deterministic? | Yes, for the same photo and the same memory | The prd promises that the same photo gets the same edits: now it's "with the same history" |

## Order of work

- [x] `Taste`: samples, features, distance, the offset, the file, the limit of 200.
- [x] Editor: remember Auto's sliders and facts, keep a sample on save, add the offset in `applyAuto`.
- [x] Menu items: learn on or off, forget.
- [x] Tests: the offset from made-up samples (one sample barely moves it, five agreeing ones do, a different kind of photo doesn't), the limits, your sliders stay, its own sample is left out, forgetting, a sample after Auto and then an edit, none after undoing Auto.
- [x] **Validate:** a simulated user who always adds +0.3 exposure and +8 temperature to Auto's edit of landscapes. After editing 6 of the 11 test photos, Auto on the other landscapes moves at least half of the way towards that taste and the portraits change by less than a tenth of it.
- [x] Update prd.md §3.8, the readme and the changelog.

[kang]: https://www.microsoft.com/en-us/research/wp-content/uploads/2016/12/PersonalizedEnhancement-CVPR2010.pdf
[collab]: https://www.microsoft.com/en-us/research/wp-content/uploads/2016/12/CVPR-2011a.pdf
[kosugi]: https://arxiv.org/abs/2306.09334
[instant]: https://arxiv.org/abs/2602.17044
[pertouch]: https://arxiv.org/abs/2511.12998

## Results

**Simulated person** (`TasteRealPhotoTests`): likes landscapes +0.3 exposure and +8 temperature, and accepts Auto on everything else. They edit the first 6 test photos, 3 of them landscapes.

| Photo | Kind | Auto adds | Target |
|---|---|---|---|
| 104339968, 104822389, 105809651, 110514537 | landscape | +0.18 exposure, +4.8 temperature (60%) | at least half ✅ |
| 095208268 | portrait | nothing | under a tenth ✅ |

*Changed while building:* with the shadows and the sky/water mix at full weight, two landscapes found only one similar landscape and moved a third of the way. Those measurements say little about taste, so they count half. The shrink is n/(n + 2) rather than n/(n + 3): with n/(n + 3), three agreeing photos moved it only half the way.

**Rules** (`TasteRuleTests`, `TasteEditorTests`): one photo moves Auto a third of the way and five agreeing photos 70%. Another kind of photo learns nothing, and the photo itself is left out. The limits hold for any numbers. Sliders set before Auto aren't learned. Keeping the nudge 20 times doesn't make the taste fade. Undo, redo, Revert to Original, a second Auto and Forget all do what the table says. Auto twice is still the same as once.

**Review:** an independent review found that Revert to Original was learned as "the opposite of Auto". It also found that keeping a nudge made the taste fade, that sliders set before Auto were learned (including a false temperature when only Tint was set), that a second Auto left the wrong base after undo, and that Forget was undone by the next edit. All are fixed and tested.

### Known

- Samples from earlier sessions can't be taken back: once the app quits, the undo history that ties a sample to Auto is gone. Reverting a photo next week leaves its sample. Forget What Auto Learned clears everything.
- One extreme photo can dominate its neighbourhood up to the limits. A median would be more robust once there are many samples.
- It learns only the whole-photo sliders. Taste in local edits (a brighter face, a darker sky) is the next step.
