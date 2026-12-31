# Phase 22: Noise Reduction, and Auto knows when to use it

**Goal:** A Noise Reduction slider in Detail. Auto measures how noisy the photo is and sets it, so a night shot or a dim room lifted by Auto comes out clean instead of grainy, while a clean photo keeps all its detail.

Not started.

## The problem

Photopus has Sharpening and Clarity but nothing to remove noise. Auto lifts dark photos by up to +0.7 EV and opens shadows, and that brings out noise. At night Auto already holds back (Phase 17), but it can't clean the noise that is there.

## Research

- **Measuring noise.** Immerkær's fast noise estimation ("Fast Noise Variance Estimation", CVIU 1996) convolves the image with a 3×3 mask that cancels any locally linear surface. What is left is mostly noise. Using the median of the absolute response instead of the mean (the MAD estimator, as in Donoho's wavelet denoising) keeps edges and texture from counting as noise. It must run on pixels at their real size: shrinking a photo averages its noise away.
- **Removing it.** Edge-preserving filters (bilateral, guided filter by He et al., non-local means) smooth flat areas and keep edges. The guided filter is fast, has no halos and is already in the app for Clarity, on log brightness. Noise is removed separately for brightness and colour: colour noise (blotches of magenta and green) can be blurred much more, because the eye sees colour detail at a lower resolution. Lightroom and Capture One split their sliders the same way.
- Photos from phones are usually denoised in the camera already, so Auto must leave most of them alone.

## Design

```text
LayerAdjustment   + noiseReduction 0…100   (stored only when not 0, so older files stay the same)
RenderGraph       first step of `adjust`:
                    brightness: guided filter on log brightness, radius 0.06% of the long edge,
                                epsilon grows with the amount
                    colour:     the colour of a blur 3× as wide, mixed in by the amount
                  every size relative to the long edge, so preview and export match
AutoLook          noise = MAD of Immerkær's response on log brightness, in a full-size crop from the middle
AutoEdit          noiseReduction = from the noise, only past a threshold that clean photos stay under;
                  at night a little more, since nothing else there cleans it
Sidecar           a file that uses it says schema 3, so an older Photopus refuses it rather than dropping it
```

| Question | Decision | Why |
|---|---|---|
| One slider or two | One, brightness and colour together | Auto sets one number; a second slider can come when people ask |
| Where in the chain | First, before white balance and tone | Noise is cleanest to remove before curves stretch it |
| Local edits | Yes, it's in the same adjustment stack | A dark background can be cleaned without softening the face |
| Measuring at full size | A 768 px crop from the middle | Fast, and shrinking would hide the noise |

## Order of work

- [ ] `LayerAdjustment.noiseReduction`, `checked`, schema 3 in `Sidecar`.
- [ ] Kernel and `RenderGraph`; the slider in Detail; Auto Amount, Taste and the canvas cost list know it.
- [ ] `AutoLook` noise measure, `AutoEdit` rule.
- [ ] Tests:
  - the measure on a clean image and on the same image with known noise added;
  - the filter lowers measured noise and keeps a hard edge;
  - preview and export match;
  - old files open, and new files say schema 3 only when they use it;
  - Auto leaves clean photos alone.
- [ ] **Validate:** the 11 test photos, the night photos, and noisy high-ISO photos from Wikimedia Commons.
  - *Done when* clean photos get none;
  - noisy ones get some, and lose at least 40% of their measured noise;
  - and edges lose at most 15% of their contrast.
- [ ] Update prd.md, design.md, the readme and the changelog.
