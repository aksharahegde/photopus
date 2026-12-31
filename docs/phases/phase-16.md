# Phase 16: Auto learns your taste

**Goal:** When you keep changing what Auto did in the same way (always a little brighter, always warmer on beaches), Auto starts doing it for you on similar photos. Everything stays on the Mac.

Not started.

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
every save, while the Auto step is still in the undo history:
  sample = (features of the facts, what you kept − what Auto set), one per photo (by fingerprint)
  Taste.shared.keep(sample)  → Application Support/Photopus/Taste.json, at most 200, oldest out
next Auto, on another photo:
  the 5 nearest samples by feature distance, weighted 1 / (1 + distance)
  offset = weighted mean × n / (n + 3), n = how many are near (distance < 1)
  added only to sliders you have not set, and limited
```

**Features:** the kind of photo (portrait, subject, landscape, other: a different kind is far away), middle brightness, dark, bright, sky, water and nature shares, and whether there is a person. Nothing from the pixels themselves is kept.

**Sliders learned:** exposure, contrast, highlights, shadows, whites, blacks, temperature, tint, saturation, vibrance, clarity. Not the colour wheels, local edits, blur or crop: those depend on the photo more than on taste, and a wrong guess there is more visible.

### Decisions

| Question | Decision | Why |
|---|---|---|
| When is a sample kept? | On every save while the "Auto" step can still be undone | The latest version of the photo is what you meant. Undoing Auto means you didn't want it |
| You accepted Auto unchanged | Kept, as a zero offset | Agreement is a signal too, and pulls the offset back |
| Same photo again | Its own sample is left out | Otherwise Auto would copy your edit of this very photo |
| How far? | Limits: exposure ±0.5, temperature and tint ±10, the rest ±15 | Taste is a nudge. Auto must stay predictable |
| Can I stop it? | View ▸ Auto ▸ "Learn From My Edits" (on by default) and "Forget What Auto Learned" | It's your data. Forgetting deletes the file |
| Is Auto still deterministic? | Yes, for the same photo and the same memory | The prd promises that the same photo gets the same edits: now it's "with the same history" |

## Order of work

- [ ] `Taste`: samples, features, distance, the offset, the file, the limit of 200.
- [ ] Editor: remember Auto's sliders and facts, keep a sample on save, add the offset in `applyAuto`.
- [ ] Menu items: learn on or off, forget.
- [ ] Tests: the offset from made-up samples (one sample barely moves it, five agreeing ones do, a different kind of photo doesn't), the limits, your sliders stay, its own sample is left out, forgetting, a sample after Auto and then an edit, none after undoing Auto.
- [ ] **Validate:** a simulated user who always adds +0.3 exposure and +8 temperature to Auto's edit of landscapes. After editing 6 of the 11 test photos, Auto on the other landscapes moves at least half of the way towards that taste and the portraits change by less than a tenth of it.
- [ ] Update prd.md §3.8, the readme and the changelog.

[kang]: https://www.microsoft.com/en-us/research/wp-content/uploads/2016/12/PersonalizedEnhancement-CVPR2010.pdf
[collab]: https://www.microsoft.com/en-us/research/wp-content/uploads/2016/12/CVPR-2011a.pdf
[kosugi]: https://arxiv.org/abs/2306.09334
[instant]: https://arxiv.org/abs/2602.17044
[pertouch]: https://arxiv.org/abs/2511.12998
