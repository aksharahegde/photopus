# Research: seeing more, then straightening, cropping and grading

Date: 2027-01-01. Follows [auto-edit-research.md](auto-edit-research.md). Nothing here is built yet. The plan for building it is [Phase 14](phases/phase-14.md), which wins where the two differ.

**The question:** is there a more powerful way to find what is in a photo, and could Auto use it to straighten, crop and grade the way a photographer frames a picture?

Claims are marked as in the earlier research: **[Documented]**, **[Reported]**, **[Tested]** (this Mac, M4, macOS 27.3, the 11 photos in `TestPhotos`), **[Inference]**.

## 1. Summary

**Most of the extra seeing is already in macOS.** The 27.3 SDK has horizon, saliency, body pose, face angle and a new tap-to-segment request. Together they give Auto what it lacks for framing: where the horizon is, where the eye goes, and where a person's joints are. No new model is needed to start. [Tested]

**Neither signal can be trusted alone.** Vision found a 5° horizon in a beach photo that has none: the shoreline runs diagonally, as it should. Every horizon it reported came with confidence 1.00, so confidence says nothing. Apple's aesthetics score catches a crop that ruins a photo, but it scored a strip of table and grass above the whole photo. [Tested]

So framing is built like the rest of Auto: **measure, then rules**. A straightening needs two signals that agree. A crop is chosen by composition rules and only vetoed by the score.

```text
LOOK (once, ~0.1 s more)
  existing: subject, depth, sky/water/land, faces, light
  new:      horizon · edge directions · saliency · body joints · face direction
     │
     ▼
1 LEVEL      turn only if two signals agree, 0.3° to 8°
2 FRAME      candidate crops in the turned frame → composition rules → aesthetics veto
3 MEASURE    light and colour again, inside the chosen crop only
4 LIGHT      exposure, highlights, shadows (as in Phase 13)
5 GRADE      global, then per area: sky, water, land, subject, background
6 FINISH     lens blur, vignette (already centred on the crop)
```

| Question | Answer |
|---|---|
| A more powerful detector? | Vision's built-in requests first. SAM 2.1 (Apple's Core ML version, Apache-2.0) is not needed: Vision's new iterative segmentation does the same job with no download in the app |
| A better model for areas? | Keep DETR. EoMT reads better on paper, but its licence is unconfirmed |
| Straighten automatically? | Only when two signals agree. Otherwise propose it in the Crop tab |
| Crop automatically? | **Propose, do not apply.** Phase 13 decided that a crop is a choice about the picture. An **Auto** button in the Crop tab, like Apple Photos, keeps that promise |
| Does an AI model pick the crop? | No. Cropper (Google, CVPR 2025) uses a large model and several rounds. Rules on the signals above are fast and repeatable |

## 2. Finding what is in the photo

### 2.1 Already in macOS (the 27.3 SDK on this Mac)

| Request | Gives | Use | Time |
|---|---|---|---|
| `DetectHorizonRequest` | One angle | Straightening, as one of two signals | 20 to 40 ms [Tested] |
| `GenerateAttentionBasedSaliencyImageRequest` | Heat map, one box | Where the eye goes; what a crop must keep | ~25 ms [Tested] |
| `GenerateObjectnessBasedSaliencyImageRequest` | Heat map, up to 3 boxes | Objects that are not "the subject"; distractions at the edge | with the above |
| `DetectHumanBodyPoseRequest` | Joints | Never crop at a wrist, elbow, knee or ankle | found the 1 full person [Tested] |
| `DetectFaceLandmarksRequest` / face yaw | Eyes, face direction | Eye line on the upper third; room in front of the face | 5 ms (faces, Phase 13) |
| `GeneratePersonInstanceMaskRequest` | One mask per person | Skin protection when grading; groups | not tested |
| `GenerateIterativeSegmentationRequest` (new in 27) | Mask from a point, box or scribble | A "pick anything" mask by hand; Auto could seed it with the saliency box | not tested. Its model is a download macOS manages [Documented][wwdc237] |
| `CalculateImageAestheticsScoresRequest` | One score | Veto for bad crops (section 4.2) | ~6 ms [Tested] |
| `DetectLensSmudgeRequest` | Smudge | Not for editing | |

Apple documents saliency for exactly this use: crop to the attention box, or to the union of the object boxes. [Documented][sal]

### 2.2 Models outside macOS

| Model | What | Licence | Verdict |
|---|---|---|---|
| **SAM 2.1** (Apple's Core ML version) | Mask from a point or box | Apache-2.0 [Documented][sam] | Not needed now. Vision's iterative segmentation does the same without adding to the app |
| **GeoCalib** (ETH, ECCV 2024) | Roll, pitch and focal length from one photo | Apache-2.0 [Reported][geo] | Best straightening signal on paper, and it also sees tilted verticals. Needs a Core ML conversion. Add only if the two signals below disagree too often |
| **Perspective Fields** (CVPR 2023) | Up direction per pixel | not checked | GeoCalib builds on it |
| **EoMT** (2025) | Panoptic and semantic areas, 59.5 mIoU on ADE20K | **Unconfirmed**; one third-party copy says MIT [Reported][eomt] | Would give more classes than DETR (snow, sand, buildings). Revisit when the licence is clear |
| **RF-DETR Seg** | Objects with masks | Apache-2.0 for N to L [Reported][rfdetr] | Objects, not areas. Nothing here needs it |
| **Grounding DINO, Florence-2** | Find anything from a word | Apache / MIT [Reported] | Too large for a small app. The on-device language model already names the scene (Phase 13 research §4.1) |
| **YOLO (Ultralytics)** | Objects | AGPL | Not usable in an MIT app |

macOS 27 also has **Core AI**, a new runtime beside Core ML. Reports disagree on whether it replaces Core ML, and parts are still preliminary. Core ML still ships, so stay on it. [Reported][coreai]

## 3. Straightening

### 3.1 What I tested

| Photo | Vision says | By eye |
|---|---|---|
| Egrets on a beach, from above | 5.0° | **Wrong.** No horizon. The shoreline is diagonal and should stay so |
| Backwater through trees | 3.9° | The far shore is close to level. 3.9° is too much |
| Houseboat | 1.9° | The roof slopes a little, but the boat is at an angle, so its lines converge |
| Person at a mural | −1.1° | The banner slopes a little. Plausible |
| 5 others | none | Correct: no horizon to find |

Confidence was 1.00 every time. [Tested]

### 3.2 Two signals that must agree

1. **Vision's horizon.**
2. **The sky line,** from the DETR masks we already have: for each column, the lowest sky pixel. A robust straight-line fit (median of slopes) gives an angle. Used only when the sky spans at least 60% of the width. **The beach is skipped because it has no sky.** [Inference]
3. **Edge directions,** for buildings and rooms: a histogram of the direction of strong edges, from Sobel on a small copy. Peaks near 0° and 90° give the tilt. Classic and about 40 lines with `vImage`. [Inference]

**Rule:** turn by the mean when two of the three agree within 0.75°, and the angle is between 0.3° and 8°. Below 0.3° nobody sees it. Above 8° it is probably meant, a Dutch angle. Otherwise change nothing in the main Auto, and only propose it in the Crop tab.

**Cost:** turning shrinks the frame. For a 4:3 photo at 2° the largest crop keeps 91% of the area, and at 5° it keeps 81%. `Crop.adapted(to:)` already works this out. [Inference, from the geometry]

**Not covered:** converging verticals (keystone). That needs a perspective transform the renderer does not have, and GeoCalib's pitch. Later, if wanted.

## 4. Cropping

### 4.1 What photographers do

| Rule | In numbers | Source |
|---|---|---|
| Subject or eye off centre, on a third | Eye or subject centre near a power point (⅓, ⅔) | [Reported][thirds] |
| Horizon not through the middle | On the upper or lower third line | [Reported][thirds] |
| **Never remove a horizon** that was in the frame | Horizon stays inside the crop | [Reported][adorama] |
| Room above the head | Top of head 4 to 12% below the top edge, unless it is a tight face crop | [Reported][crop] |
| Room in front of the face | More space on the side the face turns to | [Reported][crop] |
| **Never cut at a joint** | No edge within a small band of a wrist, elbow, knee or ankle | [Reported][crop] |
| Keep the subject whole | No edge through the subject mask, or clearly through it (more than 20% off) | [Inference] |
| Remove distractions at the edge | A bright or salient patch touching an edge is a reason to crop it out | [Inference] |
| Symmetry wins over thirds | A symmetrical scene stays centred | [Inference] |
| Do not crop too much | Keep at least 70% of the pixels, and at least 2000 px on the long edge | [Reported][iphoto] |

All sources stress that these are guidelines, not laws. **So the best result is often no crop at all.**

### 4.2 How to choose

GAIC's idea, a grid of candidate crops that are then scored, fits well. [Reported][crop-papers]

- **Candidates:** the photo's own shape, plus 4:5, 1:1 and 16:9 when the subject suits them. Scales from 70% to 100%, positions on a 9 × 9 grid. A few hundred rectangles, all inside the turned photo (`Crop.contains`).
- **Hard limits:** throw out any candidate that cuts a face or a joint, cuts the subject, removes the horizon, or keeps under 70% of the pixels.
- **Score:** a weighted sum of the rules in 4.1, using saliency for where the eye goes and the subject mask for what must stay.
- **Keep the full frame** unless the best crop beats it clearly, by a margin to tune.
- **Veto:** Vision's aesthetics score on the best few. Reject a crop that scores 0.15 below the full photo. Do not rank by it.

Why only a veto: on the 11 photos, crops that cut the subject fell to −0.65 to −0.87. That is useful. But a 20% strip of table and grass scored 0.72 against 0.50 for the whole mural photo, and a corner of trees beat the whole houseboat. [Tested]

Scoring a few hundred rectangles is arithmetic on small maps that are already there: well under 10 ms. [Inference]

## 5. Grading after framing

The Phase 13 grading stays. Two changes:

1. **Measure inside the crop.** Cropping out a blown sky or a dark corner changes what the light needs. So the light and colour are measured again in the chosen frame. [Inference]
2. **Protect skin.** Inside the person masks, limit temperature, tint and the colour wheels, so skin never moves far off its natural hue. The Darkroom guide and the Phase 13 research both name strong tints on skin as a giveaway. [Reported]

Scene looks (golden hour, overcast, night, food, buildings) stay as Phase 13 has them, chosen from colour inside the masks. The language model is still only a later option for naming scenes the rules mix up.

## 6. Not verified

- Whether 0.75° agreement is the right tolerance. It needs photos with a known true horizon.
- The edge-direction signal is not built or tested.
- Whether the crop rules beat the full frame for anyone but me. Use the blind comparison from Phase 13.
- GeoCalib's size after conversion, and its speed.
- The licence of EoMT and the terms of `GenerateIterativeSegmentationRequest`'s download.
- All tests were the 11 daytime phone JPEGs, as before.

The test programs were temporary and are not in the repository.

## Sources

**Apple:** [Cropping images using saliency][sal] · [DetectHorizonRequest][hz] · [WWDC26: What's new in image understanding][wwdc237] · [SAM 2.1 for Core ML][sam] · macOS 27.3 SDK on this Mac

**Research:** [GeoCalib][geo] · [Perspective Fields][pf] · [Cropper][cropper] · [AesCrop][aescrop] · [EoMT][eomt] · [RF-DETR][rfdetr]

**Photography:** [Rule of thirds, PetaPixel][thirds] · [Cropping landscapes, Adorama][adorama] · [Cropping portraits, Imagen][crop] · [Cropping without losing quality][iphoto]

**Other:** [Core AI and Core ML, heise][coreai]

[sal]: https://developer.apple.com/documentation/vision/cropping-images-using-saliency
[hz]: https://developer.apple.com/documentation/vision/detecthorizonrequest
[wwdc237]: https://developer.apple.com/videos/play/wwdc2026/237/
[sam]: https://huggingface.co/apple/coreml-sam2.1-tiny
[geo]: https://github.com/cvg/GeoCalib
[pf]: https://arxiv.org/abs/2212.03239
[cropper]: https://arxiv.org/abs/2408.07790
[aescrop]: https://arxiv.org/abs/2510.22528
[crop-papers]: https://arxiv.org/abs/2408.07790
[eomt]: https://github.com/tue-mps/eomt
[rfdetr]: https://arxiv.org/abs/2511.09554
[thirds]: https://petapixel.com/rule-of-thirds/
[adorama]: https://www.adorama.com/alc/how-to-crop-landscape-photos
[crop]: https://imagen-ai.com/valuable-tips/beginner-image-cropping-for-portrait-photographers/
[iphoto]: https://www.iphotography.com/blog/cropping-photographs/
[coreai]: https://www.heise.de/en/news/Goodbye-Core-ML-Apple-plans-new-AI-framework-11195395.html
