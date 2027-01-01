# Phase 17: Auto knows the scene

**Goal:** Auto treats a snowfield, a night street, a plate of food, a sunset and a scanned page the way a photographer would, instead of pulling every photo towards average brightness and colour.

Built. Checked on 12 public-domain photos of the scenes and on the 11 test photos.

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
  .night    night_sky, nightclub, concert, fireworks, candle; or a night sky by measurement;
            or deep shadows (dark < −4), a dark middle (< −1) and lights (bright > 0),
            without a person and not under a daylight sky
  .snow     snow
  .food     food; or tableware at ≥ 0.6
  .sunset   sunset_sunrise; or a sunset sky by measurement
  .document document, screenshot
```

| Scene | Rule |
|---|---|
| Snow | No darkening of a bright middle. A middle under +1 goes half the way to +1 (at most +0.7). No warm highlight tone, on the photo or on the land |
| Night | Exposure lifted by at most +0.2, even on snow. Shadows aren't opened. No clarity in Auto's edits. White balance as usual: at night the two guesses rarely agree, so the lights keep their colour |
| Food | +4 temperature and +8 vibrance on sliders nobody has set, after white balance |
| Sunset | White balance never cools or tints it, as for a sunset sky |
| Document | Kind `other`: light and white balance only, with no masks, blur or vignette. A white page is never darkened, in exposure or highlights |

The rules only hold Auto back or add a little. Your own sliders stay, as they always do.

## Order of work

- [x] `AutoLook`: classify, keep only the labels Auto uses.
- [x] `AutoEdit.scenes` and the rules above.
- [x] Tests: each rule on made-up facts, any numbers, and labels below the threshold doing nothing.
- [x] **Validate:** public-domain photos of each scene (two each, from Wikimedia Commons, kept outside the repo):
  - snow ends up no darker, and not yellower;
  - night gains at most +0.2 exposure;
  - food gets warmer;
  - a document gets no local edits.
  - *Done when* those hold, and the 11 test photos get exactly the same edits as before, unless a scene is found in them and the change looks right.
- [x] Update prd.md §3.8, the readme and the changelog.

[canon]: https://www.usa.canon.com/learning/training-articles/training-articles-list/photographing-snow
[bh]: https://www.bhphotovideo.com/explora/node/100396
[dps]: https://digital-photography-school.com/6-easy-steps-post-processing-low-light-photo-lightroom/
[fs]: https://fstoppers.com/photoshop/best-way-edit-night-photos-664114

## Results

Twelve public-domain photos from Wikimedia Commons, kept outside the repo: 4 snow, 3 night, 3 food, 2 scanned pages (`SceneRealPhotoTests`).

| Photo | Before | After |
|---|---|---|
| Snow, Shipka | −0.43 EV | 0 |
| Snow, Tatras | −0.15 EV | 0 |
| Snow, Tatry and Sasse (grey snow) | 0 | +0.20 and +0.30 EV |
| Snow, all four | warm grade on the land | none |
| Night, Château Frontenac | +0.45 EV, shadows +12 | +0.20, no shadows, no clarity |
| Night, Price Building | shadows +12 | no shadows |
| Night, Quebec at blue hour | | not recognised, see below |
| Food, all three | | +4 temperature, +8 vibrance |
| Scanned page | subject + background, lens blur, vignette, −0.45 EV | light only, never darker |

On the 11 test photos no scene is found, so they keep exactly the same edits: with no scene, every rule takes the path it took before.

*Changed while building:*

- **Night isn't found by label.** Vision gives `night_sky` only 0.02 to 0.19 on floodlit streets. Night now also comes from measurement: a night sky, or deep shadows with a dark middle and lights in the frame.
- **Food:** `food` missed a set table, but `tableware` at 0.9 found it.
- **Pages:** a white page was still darkened, so documents also skip darkening.

**Review:** an independent review found four problems:
- The page still lost highlights.
- The night measurement took backlit portraits and lamp-lit rooms for night. That turned off the face's shadow lift and the white balance.
- Snow at night skipped the night limit.
- Taste learned from night photos would leak onto day photos next to them.

All four are fixed. A person or a daylight sky rules out measured night. Night no longer turns off white balance. Night beats snow. Taste's features gain one flag per scene, and samples from before count as no scene.

By eye, the snow reads whiter, the night scene stays night, and the food looks warmer.

### Known

- The blue-hour Quebec view (middle brightness 0.07) isn't taken for night. Making the measurement wider would also catch a portrait in the test set (shadows −4.0, middle 0.12). Auto barely changes that photo anyway.
- On snow, white balance can still warm a bluish photo (+4 to +6), because both guesses agree. That makes the snow more neutral, not yellow, but some people like blue snow shadows.
- Concerts, fireworks, fog and underwater are untested: there were no photos of them.
