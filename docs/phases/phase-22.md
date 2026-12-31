# Phase 22: Noise Reduction, and Auto knows when to use it

**Goal:** A Noise Reduction slider in Detail. Auto measures how noisy the photo is and sets it, so a night shot or a dim room lifted by Auto comes out clean instead of grainy, while a clean photo keeps all its detail.

Done. Built, validated and reviewed.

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

- [x] `LayerAdjustment.noiseReduction`, `checked`, schema 3 in `Sidecar`.
- [x] Kernel and `RenderGraph`; the slider in Detail; Auto Amount, Taste and the canvas cost list know it.
- [x] `AutoLook` noise measure, `AutoEdit` rule.
- [x] Tests:
  - the measure on a clean image and on the same image with known noise added;
  - the filter lowers measured noise and keeps a hard edge;
  - preview and export match;
  - old files open, and new files say schema 3 only when they use it;
  - Auto leaves clean photos alone.
- [x] **Validate:** the 11 test photos, the night photos, and noisy high-ISO photos from Wikimedia Commons.
  - *Done when* clean photos get none;
  - noisy ones get some, and lose at least 40% of their measured noise;
  - and edges lose at most 15% of their contrast.
- [x] Update prd.md, design.md, the readme and the changelog.

## What measuring taught

Brightness noise alone couldn't tell noise from texture. The fabric in one phone photo read 0.076 stops, the same as a camera JPEG at ISO 12800 (0.04–0.085). Looking at the crops settled it: a sensor's noise is speckled with colour, while texture is brightness alone. So Auto measures colour noise too (log red and blue against green) and acts only when it is at least 0.02.

| Photos | Colour noise |
|---|---|
| 11 test photos, 12 scene photos, 7 face photos (fabric, paper, foliage, night streets included) | at most 0.009 |
| Camera JPEGs at ISO 12800 cleaned in the camera | 0.009–0.016 (left alone) |
| ISO 12800 portrait (camera JPEG), aurora at night, ISO 12800 without in-camera cleaning | 0.05–0.55 |

## Review

An independent review found six problems. Fixed:

- **The outlier clamp greyed black text and dimmed stars.** It compared each pixel with a linear blur, which bright pixels pull up. It now uses the local mean of log brightness, and its reach widens at low amounts. A test keeps a thin black line and a two-pixel star.
- **Colour bled across edges** above 50, from a wide blur. Colour is now mixed only away from edges, found on a lightly blurred copy so noise doesn't count as an edge. A test keeps red up to 3 px from green.
- **Deep shadows could get bright specks,** from two different floors on brightness. There is now one floor.
- **Taste could take Noise Reduction below 0** on clean photos. That would also have marked their files schema 3. It is now kept at 0 or above, and never nudged onto local edits.
- **The cache hint was on the input,** not on the expensive result. It now caches the cleaned image, so dragging the sliders after it doesn't re-run three full-size blurs.
- **0 and "not set" compared as different.** Only code building the value directly could hit this, and loading normalises it, so it was left as it is.

## Results

| Photo | Auto | Brightness noise | Colour noise |
|---|---|---|---|
| ISO 12800 portrait, camera JPEG | 34 | 0.085 → 0.034 (−60%) | 0.25 → 0.10 (−60%) |
| ISO 12800, no in-camera cleaning | 79 | 0.43 → 0.24 (−44%) | 0.55 → 0.08 (−86%) |
| Aurora at night | 32 | 0.047 → 0.037 (−23%, before the review fixes) | 0.050 → 0.017 (−66%) |
| All 30 clean photos | 0 | – | – |

- **By eye**, on 400 px crops at full size: the ISO 12800 portrait comes out clean with its eyelid edge intact. The frame without in-camera cleaning loses its colour speckles and black specks, with fine grain left.
- **Made-up images:** the measure reads known noise within 15%. At 60 the filter removes more than 40% of it and keeps over 90% of a hard edge.
- Tests: 226 in 46 suites and 46 in 9 suites pass.

## Known limits

- **Black-and-white photos** have no colour noise, so Auto never denoises them. The slider still works.
- **RAW files** are measured after the RAW decoder's own noise reduction, so Auto seldom acts on them.
- **Phone night shots** whose colour noise the phone already cleaned get nothing from Auto, even with brightness grain.
- **One crop from the middle** stands for the whole photo.
