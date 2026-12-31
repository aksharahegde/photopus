# Phase 17: Auto knows the scene

**Goal:** Auto treats a snowfield, a night street, a plate of food, a sunset and a scanned page the way a photographer would, instead of pulling every photo towards average brightness and colour.

Not started.

## The problem

Auto's light rule takes any photo halfway towards middle grey. That's right for most photos and wrong for some scenes:

| Scene | What Auto does now | What it should do |
|---|---|---|
| Snow | Darkens it: the bright middle reads as overexposed. The warm highlight tone makes snow yellow | Keep snow bright. A camera already renders it too grey: photographers add +0.7 to +2 EV [Canon][canon], [B&H][bh] |
| Night | Lifts it up to +0.7 EV and opens the shadows, which brings out noise. White balance removes the colour of street lights | Keep it dark enough to read as night. Don't lift the shadows or add clarity, because noise lives there. Keep the lights' colour [dPS][dps], [Fstoppers][fs] |
| Food | Nothing special | A little warmth and colour: food looks better warm |
| Sunset without a segmented sky | Can cool it | Never cool it |
| Document, screenshot | Can blur the background and add a vignette | Fix the light only |

## Research: knowing the scene

Vision's `ClassifyImageRequest` runs on the Mac and knows 1,303 labels, among them `snow`, `night_sky`, `nightclub`, `concert`, `fireworks`, `candle`, `food`, `sunset_sunrise`, `document` and `screenshot`. On the 11 test photos its top labels are right: lake, beach, sari, foliage, palm tree and boat. It costs one request on the 1024-pixel copy that Auto already makes for faces.

## Design

```text
AutoLook: ClassifyImageRequest on the small copy → AutoFacts.labels, only the identifiers below
AutoEdit.scenes(f) → Set<Scene>, at confidence ≥ 0.5
  .night    night_sky, nightclub, concert, fireworks, candle; or a night sky by measurement
  .snow     snow
  .food     food
  .sunset   sunset_sunrise; or a sunset sky by measurement
  .document document, screenshot
```

| Scene | Rule |
|---|---|
| Snow | No darkening of a bright middle. A middle under +1 goes half the way to +1 (at most +0.7). No warm highlight tone, on the photo or on the land |
| Night | Exposure lifted by at most +0.2. Shadows aren't opened. No clarity in Auto's edits. No white balance |
| Food | +4 temperature and +8 vibrance on sliders nobody has set, after white balance |
| Sunset | White balance never cools or tints it, as for a sunset sky |
| Document | Kind `other`: light and white balance only, with no masks, blur or vignette |

The rules only hold Auto back or add a little. Your own sliders stay, as they always do.

## Order of work

- [ ] `AutoLook`: classify, keep only the labels Auto uses.
- [ ] `AutoEdit.scenes` and the rules above.
- [ ] Tests: each rule on made-up facts, any numbers, and labels below the threshold doing nothing.
- [ ] **Validate:** public-domain photos of each scene (two each, from Wikimedia Commons, kept outside the repo):
  - snow ends up no darker, and not yellower;
  - night gains at most +0.2 exposure;
  - food gets warmer;
  - a document gets no local edits.
  - *Done when* those hold, and the 11 test photos get exactly the same edits as before, unless a scene is found in them and the change looks right.
- [ ] Update prd.md §3.8, the readme and the changelog.

[canon]: https://www.usa.canon.com/learning/training-articles/training-articles-list/photographing-snow
[bh]: https://www.bhphotovideo.com/explora/node/100396
[dps]: https://digital-photography-school.com/6-easy-steps-post-processing-low-light-photo-lightroom/
[fs]: https://fstoppers.com/photoshop/best-way-edit-night-photos-664114
