# Phase 26: Dehaze, and Auto knows when to use it

**Goal:** A Dehaze slider in Detail, for the whole photo and in local edits. Auto measures haze and sets it, so a washed-out mountain, a city in smog or a misty lake gets its depth and colour back, while a clear photo, a portrait, snow and fog that is the point are left alone.

Done. Built and validated. From [intelligent-features-research.md](../intelligent-features-research.md), item 1. Where this plan and the code differ, **What measuring changed** below wins.

## The problem

Haze lifts the blacks and greys out the far part of a photo. Today the only way to fight it is Contrast, Blacks and Clarity, which change the near part as much as the far part, and that is too much. Auto sees a hazy landscape as "normal light, a bit flat" and gives it the landscape recipe, which can't reach the haze. Lightroom, Snapseed (3.13) and Luminar all have a Dehaze slider.

## Research

- **The model.** A hazy pixel is `I = J·t + A·(1 − t)`: the clear scene `J`, let through by `t` (the transmission, lower further away), plus airlight `A`, the colour of the haze. It holds for linear light, and the app works in linear light. [Documented: He et al.]
- **Dark channel prior** (He, Sun, Tang, CVPR 2009). In clear outdoor photos, nearly every small patch has some pixel that is dark in at least one channel (shadows, colourful things, dark things). So the patch minimum over R, G and B, the *dark channel*, is near 0 in clear areas, and haze is what raises it. This gives `t = 1 − ω · dark(I / A)`. `A` comes from the brightest 0.1% of the dark channel, and `ω` < 1 leaves a little haze so far things still look far. [Documented]
- **Refinement.** The patch minimum gives blocky `t`. The guided filter (He, Sun, Tang, 2010) makes it follow the photo's edges at little cost. The app already uses guided filters for Clarity and Noise Reduction. [Documented]
- **Speed.** Without soft matting, it takes about 0.2 s per megapixel on a CPU. Simplified GPU versions run in real time (Hazedefy 2025; a 2017 CUDA version ran at 37 fps at 640×480). [Documented]
- **Where it fails.** White or grey things the colour of the haze (snow, white walls, overcast sky) look like haze and get darkened. Large areas of sky with a low `t` bring out noise and banding, which is why `t` has a floor `t₀` (0.1 in the paper, 0.05 in Hazedefy). [Documented]
- **Negative dehaze** (Lightroom's "add haze") is the same model run the other way: mix towards `A` by the same `t`. Since `t` follows distance, the added haze thickens with distance. [Inference]

## Design

```text
LayerAdjustment   + dehaze −100…100          stored only when not 0, so older files stay the same
RenderGraph       in `adjust`, after noise reduction, before white balance and tone:
                    on a 640 px copy (the guide, like Clarity), so preview and export match and it stays cheap:
                      A       = grey, the mean of the brightest 0.1% of the dark channel      → 1×1 image, no read back
                      dark    = min(R,G,B)/A, then a minimum over 15 px (CIMorphologyMinimum)
                      t       = 1 − ω·dark, ω = 0.95·|amount|
                      guided-filter coefficients of t against log brightness, blurred
                    upsample the coefficients, apply at full size with the full-size brightness as guide
                    amount > 0:  J = (I − A)/max(t, t₀) + A,   t₀ = 0.1
                    amount < 0:  J = I·t + A·(1 − t)
AutoLook          haze = the median of dark(I/A) over the land (no sky, water or faces), on the 512 px copy
AutoEdit          dehaze = from haze, only past a threshold that clear photos stay under; landscape and other only
Sidecar           a file that uses it says schema 4
```

| Question | Decision | Why |
|---|---|---|
| Grey or coloured `A` | **Grey** (brightness only) | A coloured `A` also removes the haze's blue cast, and Auto's white balance is measured on the unedited photo, so the two would correct the same cast twice. Casts stay with Temperature and Tint |
| Where in the chain | After Noise Reduction, before white balance and tone | The haze model is in linear light, before curves bend it. Dividing by `t` boosts noise, so noise is cleaned first |
| Size it works at | Fixed 640 px, then the guided filter brings it to full size | Same approach as Clarity: the 15 px patch means the same thing at every export size, and the full-size step keeps edges sharp |
| Range | −100…100 | Negative adds haze that thickens with distance, with no depth model needed. It covers most of item 4 (Atmosphere) in the research |
| Section | Detail, after Clarity | It is a kind of local contrast. Lightroom puts Dehaze next to Clarity too |
| Brightness | Not compensated in the kernel | The slider means what it says, as in Lightroom. Auto compensates for the darkening itself (below) |
| Local edits | Yes, it's in the same adjustment stack | Dehaze the far land or the water without touching a face. `A` is always measured on the whole photo, so a small mask doesn't pick a wrong airlight |
| HDR | `dark` uses values clamped to 0…1. `J` may go above 1 | The roll-off already handles highlights |

### Auto's rule

- Only for the kinds **landscape** and **other**. Not for portraits (it makes skin hard), night (it only boosts noise), snow (the prior breaks on white), or documents.
- **Sunset:** half as much, because a glow in the air is part of the look.
- Never set on a photo where the user has already set Dehaze, the same as every other slider.
- The amount grows with `haze` past the threshold, up to at most 40. The numbers come from measuring, not guessing (below).
- **Brightness:** removing airlight darkens the photo. Auto's exposure rule gets the expected drop added, worked out from `haze` and the amount, so the middle of the photo stays where Auto's light rule wants it. Checked in validation.

### What follows from the new slider

These are the same places Phase 22 had to touch:

- `LayerAdjustment.sliders`, so Amount (Phase 20), presets and the reset button know it.
- `Taste.sliders` with a limit of 10. Kept at 0 or above on the whole photo and never nudged onto local edits, the same as Noise Reduction, so learning can't mark clean photos schema 4.
- The list in `CanvasView` of slow adjustments.
- `checked`, which limits it to −100…100.

## Order of work

- [x] `LayerAdjustment.dehaze` (stored as optional `haze` like `denoise`), `checked`, schema 4 in `Sidecar`.
- [x] Kernels: dark channel, guided coefficients for two signals (the ones there now are for one), and the dehaze step. `RenderGraph` wiring.
- [x] The slider in Detail. Amount, Taste and the canvas cost list know it.
- [x] `AutoLook.haze`, then the `AutoEdit` rule with exposure compensation.
- [x] Tests:
  - the measure: a made-up clear image reads low, and the same image with `A·(1 − t)` added reads high;
  - the round trip: haze added with known `t` and `A`, then removed at 100, comes back within 10% in the middle tones;
  - at 0 the output is the input, and the sign of the slider matches its direction (positive lowers the dark channel);
  - preview and export match;
  - a hard edge shows no halo wider than 2 px at 100;
  - old files open, and new files say schema 4 only when they use it;
  - Auto leaves portraits, snow, night, documents and clear photos at 0, and keeps a value the user set.
- [x] **Measure** `haze` on the 11 test photos, the Phase 24 CC0 set, and 20 or more hazy CC0 photos from Wikimedia Commons (mountains, smog, mist over water, haze over a valley). Set the threshold and the curve from that.
- [x] **Validate.** *Done when:*
  - every clear photo gets 0;
  - the hazy photos get some, and lose at least 40% of their measured haze;
  - the middle brightness moves less than 0.25 EV;
  - by eye at full size: no banding or extra noise in the sky, no dark halos at the horizon, and white buildings don't go grey.
- [x] Update prd.md (§3.2 Detail, §6), design.md (§9.5 and the slider range table), the readme, the changelog and plan.md.

## What measuring changed

- **An opening, not just a minimum.** The 15 px minimum pushed a dark area's low haze 7 px into its bright neighbour, which showed as a halo a test caught. A maximum of the same size after it (a morphological opening) puts large areas' edges back, and small bright things still don't count as haze. The guided filter's epsilon went from 0.0625 to 0.01 stops², which removed a dark band at hard edges.
- **Haze is far minus near, from the depth map.** The median dark channel over the land confused three different things. The egrets on pale sand read 0.30 and would have got 31. A misty lake where fog is the point read 0.37. And Victoria Harbour in thick haze read 0.07, because its crisp near buildings pulled the median down. Haze grows with distance, so Auto now compares the dark channel on the far third of the land with the near third. Pale sand and fog over everything read the same near and far. Without a depth map, Auto leaves Dehaze alone.
- **Stronger.** At 30 the slider is hardly visible, at 60 it looks right, and at 100 it goes garish, as Lightroom's does. So Auto goes from 25 at the threshold up to 60, instead of at most 40.
- **Threshold 0.2.** The 11 project photos read 0–0.18, and the clearly hazy ones 0.21–0.34. Light smog (0.13–0.15) overlaps clear photos, so it is left alone.
- **"Lose 40% of the haze" only holds at the cap.** It follows from the model: at 60 (ω = 0.57) the far land loses about 45%, and at 30 about 15%. So the measure for smaller amounts is that the change is visible and the brightness holds.

## Results

30 photos: the 11 project photos and 19 public-domain or CC0 photos from Wikimedia Commons (haze, smog, fog, overcast), kept outside the repo. Land haze is measured again on Auto's result, the way Auto would see it.

| Photo | Haze | Auto | Land haze | Middle |
|---|---|---|---|---|
| Victoria Harbour, low visibility | 0.31 | 60 (+0.34 EV) | 0.45 → 0.24 (−46%) | −0.18 EV |
| Mountain path in mist | 0.29 | 57 (+0.50 EV) | 0.39 → 0.28 (−29%) | +0.16 EV |
| Smog over Tokyo from a tower | 0.23 | 34 | 0.22 → 0.17 (−23%) | −0.10 EV |
| Hazy coast at sunset | 0.34 | 30 (half) | 0.40 → 0.35 (−14%) | 0 |
| Hazy hills | 0.21 | 29 | 0.26 → 0.23 (−11%) | −0.04 EV |
| Forest at sunset | 0.26 | 23 (half) | 0.31 → 0.26 (−14%) | 0 |
| The other 24: all project photos, fog over everything, sun through overcast, light smog, portraits, a night forest | ≤ 0.21 | 0 | – | – |

- **By eye:** Victoria Harbour's skyline and water get their colour back. The Tokyo skyline comes out of the smog band. The misty path keeps its mist, with the trees in it a little clearer and the photo 0.16 EV brighter. Nothing shows halos or sky banding at Auto's amounts.
- **Made-up images:** a test scene with known haze reads near 0 clear and over 0.25 hazy, and its airlight within 0.02. At 100 the haze drops by more than 40%, and the red of a stripe comes back. A hard edge keeps each side within 15% of its flat value 3 px away. Preview and export match by the same measure as `EffectsTests`.
- `HazeStrip` (run with `PHOTOPUS_HAZE_STRIP` set to a folder) writes each photo in `PHOTOPUS_TEST_PHOTOS` at −50, 0, 30, 60 and 100, for tuning by eye.

## Known limits

- **Without a depth map** (when the depth model isn't installed), Auto never dehazes. The slider still works.
- **Mist that is the mood** but grows with distance, like the mountain path, still gets Dehaze. Amount or the slider takes it back.
- **Exposure compensation is a guess** from the haze and the middle brightness, off by up to about 0.18 EV either way on these photos.
- **Light smog** reads like a clear photo and gets nothing.
- **Highlights brighter than the haze**, such as the sun's glow in it, can clip at high amounts instead of rolling off: the peak the roll-off plans for only knows the tone curve. Allowing for Dehaze there would dim every photo's highlights.
- **A grey airlight** leaves the blue of a hazy sky, which turns more saturated at high amounts. (Adding haze has a tinted airlight since Phase 32.)

## Deferred

- **Auto Sky** (research item 2) is Phase 27. It uses the haze and sky measures from this phase.
- **Dehaze in presets:** only after the open Phase 25 step (tuning by eye) is done, so the two tunings don't mix.
- **Atmosphere by depth** (research item 4): done in [Phase 32](phase-32.md).
- **A coloured airlight:** for adding haze, done in [Phase 32](phase-32.md). For removing it, still only if validation shows grey leaves a cast that white balance doesn't fix.

## Risks

| Risk | Early sign | Fallback |
|---|---|---|
| White and grey areas (snow, walls, overcast sky) go dark | The Commons city and snow photos | Auto skips snow; `ω` falls where the dark channel is close to `A` across a wide area |
| Noise or banding in the sky | 100% crops of clear blue sky at 100 | Raise `t₀`; Auto's cap of 40 |
| Auto's light and Dehaze both move brightness and fight | Middle brightness moves more than 0.25 EV in validation | Compensate by rendering the small copy instead of predicting |
| Fog that is the point gets removed | Misty lake and forest photos | A lower cap when Vision says fog or mist |
