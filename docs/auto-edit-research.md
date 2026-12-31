# Research: one-click Auto edit

Date: 2026-12-31. Companion to [prd.md](prd.md) and [research.md](research.md). Nothing here is built into the app yet. The plan for building it is [Phase 13](phases/phase-13.md), which wins where the two differ.

**The question:** how could one click look at a photo and apply the edits it needs? For example lens blur, a vignette and separate grading of subject and background for a portrait, or a two- or three-tone grade for mountains and rivers.

**How claims are marked**

- **[Documented]**: stated by the maker or in the paper itself.
- **[Reported]**: from a search summary or a third party. I did not read the original.
- **[Tested]**: I ran it on this Mac (M4, 16 GB, macOS 27.3.1) with the 11 phone photos in `TestPhotos`.
- **[Inference]**: my reading, not sourced.

## 1. Summary

**Build it as a planner, not as a new kind of filter.** Auto looks at the photo, then fills in the same `EditDocumentState` a person would: a Subject edit, a Background edit, lens blur, a vignette. Every result can be seen, changed and undone, and the renderer hardly changes.

```text
photo ──► LOOK: masks, depth, faces, sky/water, brightness      about 0.2 s
             │
             ▼
          DECIDE: portrait, subject, landscape or other; then rules set the sliders
             │
             ▼
          EditDocumentState ──► the renderer we already have ──► one undo step
```

| Question | Answer |
|---|---|
| Is it feasible on the Mac, offline? | Yes. A prototype using our own render code did all 11 photos in about 0.2 s each [Tested] |
| What is missing? | Masks for sky and water. Subject, depth, blur, vignette and colour wheels exist |
| Which model for sky and water? | Apple's Core ML version of DETR: Apache-2.0, 86 MB, about 58 ms [Documented] [Tested] |
| Should an AI model choose the slider values? | Not at first. Rules based on measurements are faster, repeatable and easy to correct |
| Is the look good enough today? | **Not yet.** It makes sensible choices and causes little damage, but the landscape results are timid. Tuning the look is most of the remaining work |

## 2. How others do it

### 2.1 Apps

| App | What it does | Worth taking |
|---|---|---|
| **Lightroom, adaptive presets** | Finds up to eight areas (sky, mountains, water, snow, vegetation, natural ground, artificial ground, architecture), gives each its own mask and settings, and adds an Amount slider. The masks stay editable. [Documented][lr] | The closest match to this request: **fixed recipes on detected areas** |
| **Photomator, ML Enhance** | A model trained on millions of before/after pairs sets light, white balance, saturation and colour balance. The changes show on the normal sliders and can be adjusted. [Documented][px] | Show the result on the normal sliders |
| **Lightroom, Auto Tone** | A trained model sets the slider values. [Reported][at] | Same idea, for the whole photo only |
| **Luminar, Enhance AI** | One slider drives about a dozen controls. [Reported][lum] | One Amount slider |
| **Apple, `autoAdjustmentFilters`** | Returns ready-made filters: face balance, vibrance, tone curve, highlights and shadows. [Documented][ci] (a 2016 page) | Little. They are separate filters, not our sliders, and know nothing about areas |

All of the first four end in ordinary, adjustable settings. None of the pages I read describe replacing the pixels with a generated picture.

### 2.2 Research

| Work | Idea | Finding that matters here |
|---|---|---|
| **ATune** (Adobe, November 2026) [Documented][atune] | Measures 13 things (brightness, contrast, haze, colourfulness…), predicts how each should change, then searches for slider values that get there | People rated its edits level with Claude Opus 5 (50.5%) and above GPT-6 Astra (54.3%). But it is **global only**, and takes a median of **42 s** per photo |
| **MonetGPT** (2025) [Documented][monet] | Fine-tunes a 7B image-and-text model to choose edits | Ordinary models "perform poorly when queried directly" for this. Global edits only |
| **JarvisArt** (2025) [Documented][jarvis] | A 7B model that drives Lightroom, including masks | Shows that masks plus sliders can be planned by a model. 7B is far too large to ship with a small app |
| **RetouchLLM** (2025) [Documented][rllm] | A model writes edit code, looks at the result and repeats, up to 10 times | Needs reference photos, and takes up to two minutes |
| **RSFNet** (2023) [Documented][rsf] | A small network predicts areas and filter settings together, in about 8 to 12 ms on a server GPU | The best technical fit, but the code is **GPL-3.0** and it was trained on FiveK, whose licence allows **research use**. Not usable in our MIT app as it is |
| **One photographer's Lightroom history** (2026) [Documented][pers] | Compared 3,193 edits | Predicting exposure from the photo alone was off by about 0.6 stops. A few edits from the same shoot helped far more. **There is no single right answer to aim for** |

**What this means**

1. The best global method measures the photo first and chooses second. We can do the same with rules. [Inference]
2. Most of this work edits the whole photo. The local part you asked for is better covered by the Lightroom approach. [Inference]
3. Taste varies, so the result must be easy to weaken or change.

### 2.3 What editors do by hand

**Portraits.** Brighten the subject, darken and mute the background, keep the subject slightly warm and the background slightly cool, and lower clarity on skin. [Documented][dark] The guide gives directions but no numbers. Bad mask edges and heavy settings are the usual giveaways. [Reported]

**Landscapes.** Warm highlights with cool shadows is the common two-tone grade. [Reported][split] Matching a photo's colours to harmony templates is a known method, but a later paper notes that it can fail on scenery and portraits, because some things must keep their real colour. [Reported][harm] So: nudge colours, do not replace them.

## 3. What Photopus already has

| Needed | Status |
|---|---|
| Subject and background masks | ✅ `SubjectMask`, 13 to 16 ms once warm |
| Depth, focus on the subject, lens blur | ✅ `DepthMap`, `LensBlur` |
| Grading per area, with three colour wheels | ✅ `LocalEdit` with `LayerAdjustment` |
| Vignette | ✅ |
| Undo in one step | ✅ `Editor.change("Auto") { … }` |
| Saving | ✅, with a new schema version (section 6) |
| **Sky, water and land masks** | ❌ The one real gap |
| **Measuring the photo and choosing** | ❌ New, but small |

macOS does not fill the gap. Its Vision framework has no request for sky or water: I listed every request in the macOS 27.3 SDK. Core Image can read a sky matte stored inside a photo, but only if the camera saved one. [Tested]

## 4. What I tested

All on this Mac, offline. The timings are for these 11 photos only.

### 4.1 Finding out what is in the photo

| Tool | Time | Result |
|---|---|---|
| Vision labels (`ClassifyImageRequest`) | 6 ms | Useful but patchy. The close portrait gave "people" and "sari", the flower only "plant" and "foliage" |
| Vision faces | 5 ms | 3 of 3 found, no false ones |
| Vision aesthetics score | 2 to 3 ms | Ranged from 0.43 to 0.78. Says nothing about *what* to change |
| **DETR areas** (Core ML) | 58 ms | Good outlines of sky, water, hills and trees. Missed most of the white surf on a beach |
| **Apple's on-device language model**, with the photo attached | 1.1 to 1.6 s | Sensible scene type for all 11. One clear mistake: it saw sky in a beach photo that has none |

**The language model must not choose numbers.** I also asked it for an exposure change. It wanted to *brighten* all 11 photos, by 0.5 to 1.5 stops. Every photo it called "harsh sun" got at least 0.5, and most got 1.5. The photos were already well exposed, so this would have made them too bright.

### 4.2 The prototype

I compiled Photopus's own render code outside the project, added sky, water and land masks, and wrote a few dozen lines of rules.

| | Result |
|---|---|
| Looking at the photo: all masks, depth, faces, measurements | 0.18 to 0.22 s. The first photo after a start took 0.4 s, and 4 s the very first time, while macOS prepared the models |
| Drawing the result at preview size | 4 to 56 ms |
| Kind of photo chosen | Sensible for all 11: 3 portraits, 1 subject (a flower), 7 landscapes. **Without the language model** |
| Lens blur | Added to 1 photo, the flower. Correctly skipped a portrait whose background was already soft, and two where the depth map showed no background behind the person |

By eye:

- **Good:** the flower clearly stands out. Sky and water got their own grade without visible borders in the parts I enlarged.
- **Weak:** the landscapes change little. A darker sky sometimes looks duller, not richer.
- **Wrong at first:** darkening the background by a fixed amount dulled photos in which the background *is* the picture, such as a small person in front of a mural. Scaling it by the size of the subject fixed most of that.

### 4.3 A bug to avoid

Pale squares appeared in the sky, just above the horizon. The cause: `SubjectMask.refine` uses `CIGuidedFilter`, and `Renderer.bake` runs it in 16-bit precision. In a smooth sky or on water that is not accurate enough, and the mask was off by up to 100% in places. Running the same filter in 32-bit removed the squares. [Tested]

**Today's subject masks look fine:** on the 7 photos with a subject the largest difference was 6%. A subject in front of a very smooth background could still be affected, so switching that one step to 32-bit is worth doing whether or not Auto is built.

## 5. Recommended design

### 5.1 Look

| Measure | From | Used for |
|---|---|---|
| Is there a person? | Vision faces and human shapes | Portrait or not |
| Subject size | Subject mask | How strongly to treat the background |
| Subject brightness minus background brightness | Mask and photo | How much to lift the subject |
| Depth of subject minus depth of background | Mask and depth map | Whether lens blur makes sense |
| Sharpness of background against subject | Mask and photo | Whether it is already blurred |
| Share of sky and water | DETR | Landscape or not, and which areas to grade |
| Dark, middle and bright levels | Photo | Exposure, highlights, shadows |

### 5.2 Decide

| Kind | When |
|---|---|
| **Portrait** | A subject over 2% of the photo, and a person |
| **Subject** (flower, animal, object) | A subject over 2%, no person, and sky plus water under 35% |
| **Landscape** | Otherwise, if sky plus water is over 10% |
| **Other** | Everything else. Only the light is corrected |

A mountain or forest photo without sky or water currently lands in "Other". Adding DETR's mountain, tree and grass classes to the landscape rule should fix that. Not tested.

### 5.3 Recipes

These are the values from the prototype: **a starting point, not a finished look**. Colour wheels are given as hue / strength, both 0 to 1.

**All photos.** Leave exposure alone unless the middle brightness is more than 1 stop below or 1.2 stops above middle grey. Then correct half the difference, by at most +0.7 or −0.5. Highlights −15 if the bright parts are near white, shadows +12 if the dark parts are very dark.

**Portrait or subject**

| Edit | Settings |
|---|---|
| Background | Exposure −0.35, highlights −20, saturation −12, all multiplied by *k*. Temperature −6. Shadow wheel teal 0.53 / 0.12 |
| Subject | Exposure 0 to +0.35, more when it is darker than the background. Shadows +10, temperature +4, vibrance +6. Clarity +15, **never on people** |
| Lens blur | Strength 30, focus on the subject. Only if the depth difference is over 0.2 and the background is at least half as sharp as the subject |
| Vignette | −12 |

*k* is subject size ÷ 15%, kept between 0.25 and 1. Try applying it to temperature, the shadow wheel and the vignette as well.

**Landscape, three tones**

| Area | Settings |
|---|---|
| Sky | Exposure −0.3, highlights −25, vibrance +15. Middle tones blue 0.58 / 0.08, highlights warm 0.10 / 0.10 |
| Water | Contrast +12, vibrance +10, clarity +10. Middle tones teal 0.50 / 0.12, shadows blue 0.55 / 0.15 |
| Land | Shadows +18, vibrance +12, clarity +15, temperature +7. Highlights warm 0.11 / 0.15 |
| Whole photo | Vignette −8 |

**Landscape, two tones.** When there is only one area, or the area masks look unreliable: warm highlights and teal shadows on Global, no masks. Not tested.

**To tune first:** the sky. Try less darkening and more vibrance, and treat blue sky, cloud and sunset differently. A sunset should be warmed, not pushed towards blue.

### 5.4 Safety rules

1. **Doing little is a good result.** A photo that is already fine should hardly change.
2. Limit every value. Auto never goes near the end of a slider.
3. Ignore areas under 4% of the photo, and islands under 0.5% within the area masks.
4. Never blur a background that is already soft, or when the depth map shows no distance.
5. Skin: no clarity, no strong tint.
6. No automatic crop, straightening or black & white. Those are decisions about the picture, not corrections.

### 5.5 How it should feel

- One **Auto** button in the toolbar. It opens no window and asks no questions.
- Each step appears in the edit list as an ordinary edit, named "Sky", "Water", "Land", "Subject" or "Background".
- One undo removes everything. Pressing Auto again replaces its own edits and never adds a second set.
- If the photo already has edits, keep them. Auto adds its own, and leaves alone any setting that was already changed.
- An **Amount** slider, as in Lightroom, is the most useful addition after that. Opacity already does this for local edits, but Global, lens blur and vignette need their values scaled.

## 6. What changes in the code

| Where | Change |
|---|---|
| `EditState.swift` | Mask cases for sky, water and land. **Raise the schema version to 2**, so an older Photopus says the file is newer instead of calling it damaged |
| New `AreaMasks.swift` | Runs DETR once per photo and keeps the result, like `DepthMap` |
| `SubjectMask.refine` / `Renderer.bake` | Refine masks in 32-bit (section 4.3) |
| New `AutoEdit.swift` | A plain function from measurements to `EditDocumentState`. No images inside, so it is easy to test |
| `Photo.mask`, `EditorEdits.swift`, `Gradients.swift`, `Outline.swift` | Handle the new masks: title, symbol, drawing |
| `EditorToolbar.swift`, menu | The button |
| `scripts/get-model.sh` | Download DETR, with a pinned version and checksums. Its licence must be mentioned as for the depth model |

Sky and Water would then also be useful as masks people can pick by hand, like Subject.

**Price:** the app grows by about 86 MB, more than the 50 MB depth model. The model page also lists 8-bit and 6-bit versions, which should be smaller. I did not test them. [Documented][detr]

## 7. Options compared

| Option | Offline | Speed | Local edits | Verdict |
|---|---|---|---|---|
| **A. Rules on measurements** | Yes | 0.2 s | Yes | **Start here** |
| B. A plus Apple's language model for the scene | Yes | plus 1.1 to 1.6 s | Yes | Later, if rules confuse scenes such as sunset, food or night. It needs Apple Intelligence switched on, so A must work without it. It picks a recipe by name and never sets a number |
| C. Our own trained model | Yes | Fast | Possible | Only with training photos we may use. FiveK is for research. ATune's way, damaging good photos and learning to repair them, needs no expert edits, but it used 10 million photos |
| D. A cloud model | No | 3.3 s in ATune's comparison | Possible | **No.** It breaks the promise that nothing leaves your Mac |
| E. Generating a new picture | Varies | Slow | – | **No.** It can change faces and invent detail, and leaves nothing to adjust |

NVIDIA's SegFormer is often suggested for sky and water, but its official weights are for non-commercial use. [Reported][seg] DETR avoids that question.

## 8. Order of work

1. **Mask precision.** The 32-bit fix, with a test on a smooth gradient. Useful by itself.
2. **Portrait and subject.** Needs no new model and no new masks. *Done when* 20 varied portraits look at least as good as before to you, and none look worse.
3. **Sky, Water and Land masks**, also for picking by hand.
4. **Landscape recipes**, tuned on at least 30 photos: blue sky, cloud, sunset, mountains, river, sea, forest.
5. **Amount slider**, and Apple's language model only if step 4 shows it is needed.

**How to judge it:** show before and after in random order, without labels, and count which one people prefer. Also count "made it worse" separately, because one ruined photo costs more trust than five good ones earn.

## 9. Risks

| Risk | Early sign | Answer |
|---|---|---|
| All photos end up with the same look | Teal and orange everywhere | Small values, chosen by measurement |
| Pale rims where sky meets trees or roofs | Zoom in on the skyline at 100% | 32-bit refining, and less difference between neighbouring areas |
| Wrong areas, such as white surf | A visible border in water | Compare neighbours: if two areas are alike, treat them as one |
| Photos from phones are already processed | Auto makes them too strong | Rule 1 in section 5.4 |
| The first run takes about 4 s | A pause after the first click | Load the models in the background, and show progress |

## 10. Not verified

- RAW, HDR and night photos, groups of people, and photos from other cameras. All 11 tests were daytime phone JPEGs, most of them in good light.
- Skin tones. Only one person with a clear face close up was in the set, so test a wide range before release.
- Whether anyone but me finds the results better. I judged them from small previews and a few enlarged parts.
- Full-size export of the new masks, and memory use with a third model.
- Patents around automatic retouching.
- ATune says it will release its code. The list I read does not mention the trained model.

The prototype was temporary and is not in the repository, and neither are the test photos or results, because they show private people.

## Sources

**Apps:** [Lightroom adaptive landscape presets][lr] · [Lightroom Auto Tone][at] · [Photomator ML Enhance][px] · [Luminar Enhance AI][lum] · [Darkroom portrait guide][dark]

**Apple:** [Core Image auto adjustment][ci] · [Prompting with images][fm] · [WWDC26: Foundation Models][wwdc] · [DETR for Core ML][detr] · macOS 27.3 SDK on this Mac

**Research:** [ATune][atune] · [MonetGPT][monet] · [JarvisArt][jarvis] · [RetouchLLM][rllm] · [RSFNet][rsf], [its code][rsfc] · [Personalisation in Lightroom][pers] · [Colour harmonisation][harm] · [MIT-Adobe FiveK][fivek]

**Other:** [Split toning for landscapes][split] · [SegFormer][seg]

[lr]: https://www.adobe.com/learn/lightroom-cc/web/adaptive-landscape-presets-lightroom-mobile
[at]: https://developer.adobe.com/firefly-services/docs/lightroom/guides/auto-tone/
[px]: https://support.pixelmator.com/photomator-user-guide/ai-editing-tools/ml-enhance
[lum]: https://support.skylum.com/editing-tools/essential-tools/enhance-ai
[dark]: https://darkroom.co/help/guide/portrait-editing
[ci]: https://developer.apple.com/library/ios/documentation/GraphicsImaging/Conceptual/CoreImaging/ci_autoadjustment/ci_autoadjustmentSAVE.html
[fm]: https://developer.apple.com/documentation/FoundationModels/analyzing-images-with-multimodal-prompting
[wwdc]: https://developer.apple.com/videos/play/wwdc2026/241/
[detr]: https://huggingface.co/apple/coreml-detr-semantic-segmentation
[atune]: https://arxiv.org/abs/2611.16236
[monet]: https://arxiv.org/abs/2505.06176
[jarvis]: https://arxiv.org/abs/2506.17612
[rllm]: https://arxiv.org/abs/2510.08054
[rsf]: https://arxiv.org/abs/2303.08682
[rsfc]: https://github.com/Vicky0522/RSFNet
[pers]: https://arxiv.org/abs/2611.29307
[harm]: https://www.microsoft.com/en-us/research/wp-content/uploads/2006/07/harmonization.pdf
[fivek]: https://data.csail.mit.edu/graphics/fivek/
[split]: https://northlandscapes.com/articles/what-is-split-toning-and-how-to-use-it-in-lightroom
[seg]: https://huggingface.co/nvidia/segformer-b0-finetuned-ade-512-512
