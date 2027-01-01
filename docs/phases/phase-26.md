# Phase 26: Dehaze, and Auto knows when to use it

**Goal:** A Dehaze slider in Detail, for the whole photo and in local edits. Auto measures haze and sets it, so a washed-out mountain, a city in smog or a misty lake gets its depth and colour back, while a clear photo, a portrait, snow and fog that is the point are left alone.

Not started. From [intelligent-features-research.md](../intelligent-features-research.md), item 1.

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

- [ ] `LayerAdjustment.dehaze` (stored as optional `haze` like `denoise`), `checked`, schema 4 in `Sidecar`.
- [ ] Kernels: dark channel, guided coefficients for two signals (the ones there now are for one), and the dehaze step. `RenderGraph` wiring.
- [ ] The slider in Detail. Amount, Taste and the canvas cost list know it.
- [ ] `AutoLook.haze`, then the `AutoEdit` rule with exposure compensation.
- [ ] Tests:
  - the measure: a made-up clear image reads low, and the same image with `A·(1 − t)` added reads high;
  - the round trip: haze added with known `t` and `A`, then removed at 100, comes back within 10% in the middle tones;
  - at 0 the output is the input, and the sign of the slider matches its direction (positive lowers the dark channel);
  - preview and export match;
  - a hard edge shows no halo wider than 2 px at 100;
  - old files open, and new files say schema 4 only when they use it;
  - Auto leaves portraits, snow, night, documents and clear photos at 0, and keeps a value the user set.
- [ ] **Measure** `haze` on the 11 test photos, the Phase 24 CC0 set, and 20 or more hazy CC0 photos from Wikimedia Commons (mountains, smog, mist over water, haze over a valley). Set the threshold and the curve from that.
- [ ] **Validate.** *Done when:*
  - every clear photo gets 0;
  - the hazy photos get some, and lose at least 40% of their measured haze;
  - the middle brightness moves less than 0.25 EV;
  - by eye at full size: no banding or extra noise in the sky, no dark halos at the horizon, and white buildings don't go grey.
- [ ] Update prd.md (§3.2 Detail, §6), design.md (§9.5 and the slider range table), the readme, the changelog and plan.md.

## Deferred

- **Auto Sky** (research item 2) is Phase 27. It uses the haze and sky measures from this phase.
- **Dehaze in presets:** only after the open Phase 25 step (tuning by eye) is done, so the two tunings don't mix.
- **Atmosphere by depth** (research item 4): negative Dehaze covers most of it. A version that uses the depth model waits until someone asks for it.
- **A coloured airlight:** only if validation shows grey leaves a cast that white balance doesn't fix.

## Risks

| Risk | Early sign | Fallback |
|---|---|---|
| White and grey areas (snow, walls, overcast sky) go dark | The Commons city and snow photos | Auto skips snow; `ω` falls where the dark channel is close to `A` across a wide area |
| Noise or banding in the sky | 100% crops of clear blue sky at 100 | Raise `t₀`; Auto's cap of 40 |
| Auto's light and Dehaze both move brightness and fight | Middle brightness moves more than 0.25 EV in validation | Compensate by rendering the small copy instead of predicting |
| Fog that is the point gets removed | Misty lake and forest photos | A lower cap when Vision says fog or mist |
