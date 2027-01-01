# Research: more one-click smart features

Date: 2027-01-01. Companion to [auto-edit-research.md](auto-edit-research.md) and [composition-research.md](composition-research.md). Nothing here is built yet. Each item that goes ahead gets its own phase plan first.

**The question:** Auto already fixes the light, white balance, noise, a face in shadow, highlights, straightening and the crop, and it learns from the user. What other one-click smart tools do other editors have, and which of them fit Photopus: offline, private, non-destructive, built from ordinary edits?

**How claims are marked**

- **[Documented]**: stated by the maker or in the paper itself.
- **[Reported]**: from a search summary or a third party. I did not read the original.
- **[Inference]**: my reading, not sourced.

## 1. What others ship

| App | One-click smart tools | Source |
|---|---|---|
| Lightroom | Adaptive Profiles and presets (a model reads the photo and sets tone and colour), Distraction Removal for people, Generative Remove, reflection removal, AI blemish removal, AI Denoise on non-raw photos, assisted culling | [Reported] |
| Luminar Neo | Enhance AI (about 12 controls on one slider), Relight AI (light by depth), Skin AI, Sky AI (replace), Atmosphere AI (fog by depth), Structure AI, Face AI, Body AI, Crop AI, Mask AI | [Reported] |
| Pixelmator Pro | ML Enhance, ML Super Resolution (3×), ML Denoise | [Reported] |
| Snapseed 3.13 | Dehaze, colour by range, film grain | [Reported] |
| Google Photos | Photo Unblur (motion blur and shake, with a strength slider), Portrait Light, Best Take, Magic Eraser | [Reported] |
| Apple Photos | Clean Up (object removal). In macOS 27 it mixes device and cloud models, and there is no public API for it | [Reported] |

**Pattern:** Everyone has a single Auto. What sets them apart is a handful of one-click *fixes* for a single problem: haze, blur, a distraction, skin, low resolution. Photopus has the Auto but not the fixes. [Inference]

## 2. Candidate features

Ranked by fit: value to the user, then how well it matches "offline, ordinary edits, no new model" (the fewer new models, the better).

### Tier 1: no new model, fits the current renderer

1. **Auto Dehaze.** A Dehaze slider (global and per mask), which Auto sets when it measures haze: low contrast in the distance, a raised black point, a blue-grey cast. The dark channel prior is the standard method, with a guided filter to refine it. It runs in real time on a GPU, and a recent open paper (Hazedefy, 2025) describes a light version. The depth map we already have can make it stronger in the distance. Snapseed and Lightroom both have one. [Documented] [Inference]
2. **Auto Sky.** Auto already finds the sky. Add a recipe for the sky alone: bring back highlights, add a little saturation and contrast, fix a grey sky with a slight cool shift. It is only a new recipe in `AutoEdit` on a mask we already make. [Inference]
3. **Relight by depth.** Lighten what is near and darken what is far (or the reverse), with one "Relight" slider. Luminar's Relight AI does the same from a 3D guess. This is a depth-masked exposure edit, and the depth model is already here. [Reported] [Inference]
4. **Atmosphere by depth.** Add fog or haze that gets thicker with distance: the reverse of dehaze, on the same depth map. A creative look, lower priority than 1–3. [Reported]
5. **Skin smoothing.** Find the skin (Vision face landmarks plus the colour of the skin, which `AutoLook` already measures), then soften texture at low frequency while keeping pores and edges (a frequency split). One slider, with a mask the user can see. Auto applies a small amount on close portraits only. [Inference]
6. **Eyes and teeth.** From the face landmarks: a little clarity and brightness on the eyes, and less yellow on the teeth. Small, local, easy to undo. Fits the existing face-lighting work. [Inference]
7. **Red-eye fix.** Core Image already has red-eye correction (`CIImage.autoAdjustmentFilters` with red-eye turned on). It mostly helps flash photos. It is almost free. [Documented]
8. **Pick the best of a burst.** Vision's aesthetics score (`CalculateImageAestheticsScoresRequest`) rates blur, exposure and composition, and it marks screenshots and documents as "utility". `FrameLook` already uses it. Put it to use when several similar photos are open: suggest the sharpest one, and skip Auto's look on utility images. [Documented]

### Tier 2: needs one new open model (the same route as DETR: fetched by `get-model.sh`)

9. **Remove (heal and erase).** Brush over a distraction, and it is filled in. LaMa is Apache-2.0 and already has a Core ML conversion for Mac (800×800 input). Later, one click: "remove people in the background", from the person masks we already make. This is the feature users ask for most. Note that the PRD puts cloning out of scope for v1, so it needs a decision first. [Documented] [Reported]
10. **Enlarge (super resolution).** Real-ESRGAN, BSD-3-Clause, with Core ML builds. Big photos need tiling. It belongs at export ("export at 2×"), not in the edit list, because it makes new pixels. [Reported]
11. **Unblur.** Removes camera shake and motion blur, like Google's Photo Unblur. I found no Core ML build of an open deblur model (such as NAFNet) that I could check. This needs a prototype before it goes on the plan. [Not verified]

### Tier 3: leave out for now

- **Sky replacement, Best Take, generative fill of large areas.** These make up content, so they break "your photo, only edited". Apple's own Clean Up now uses the cloud, which is a sign that large fills still need big models. [Reported] [Inference]

## 3. Suggested order

1. Dehaze (slider + Auto), then Auto Sky: they share the haze and sky measurements.
2. Relight by depth.
3. Skin, eyes, teeth and red-eye, as one "Portrait" phase.
4. Best of a burst.
5. Decide whether Remove is in scope. If it is, prototype LaMa on `TestPhotos` before writing the plan.
6. Enlarge at export.

## 4. Not verified

- Whether the LaMa Core ML conversion runs well on macOS 27, and how good its fills are.
- The aesthetics score range (−1 to 1 according to a third-party wrapper, not Apple).
- Whether there is an open deblur model with a licence we can ship.

## Sources

- [Adobe Lightroom desktop release notes](https://helpx.adobe.com/lightroom/desktop/introduction/release-notes.html)
- [What's new in Lightroom Classic](https://helpx.adobe.com/en/lightroom-classic/help/whats-new.html)
- [Luminar Neo review, ExpertPhotography](https://www.expertphotography.com/luminar-neo-review/)
- [Skylum launches Luminar Neo, Imaging Resource](https://www.imaging-resource.com/news/skylum-launches-luminar-neo/)
- [Pixelmator Pro on the App Store](https://apps.apple.com/app/pixelmator-pro/id1289583905)
- [Pixelmator ML Super Resolution, PetaPixel](https://petapixel.com/2019/12/18/pixelmators-new-ml-super-resolution-feature-is-a-real-life-enhance-tool)
- [Snapseed 3.0, 9to5Google](https://9to5google.com/2025/06/12/snapseed-3-0-update-iphone/)
- [Snapseed 3.13, Jetstream](https://jetstream.blog/?p=209776)
- [Google Photos AI editing tools](https://blog.google/products/photos/google-ai-photo-editing-features-tips/)
- [Edit a photo on Pixel: Unblur, Portrait Light, Best Take](https://support.google.com/photos/answer/9940184?hl=en-GB)
- [Apple: remove distractions in Photos on Mac](https://support.apple.com/guide/photos/pht5c38b77c5)
- [New AI photo editing in iOS 27, 9to5Mac](https://9to5mac.com/2026/06/08/new-ai-photo-editing-ios-27/)
- [He et al., Single Image Haze Removal (dark channel prior)](https://people.csail.mit.edu/kaiming/cvpr09/)
- [Hazedefy: lightweight real-time dehazing](https://arxiv.org/abs/2512.16609v1)
- [IPOL: Dehazing with Dark Channel Prior](https://www.ipol.im/pub/art/2024/530/article.pdf)
- [Scoring image aesthetics with Vision, Create with Swift](https://www.createwithswift.com/scoring-the-aesthetics-of-an-image-with-the-vision-framework/)
- [VNImageAestheticsScoresObservation.isUtility](https://developer.apple.com/tutorials/data/documentation/vision/vnimageaestheticsscoresobservation/isutility.md)
- [LaMa (upstream)](https://github.com/advimman/lama)
- [LaMa Core ML](https://huggingface.co/mlboydaisuke/LaMa-CoreML)
- [Real-ESRGAN 4× Core ML](https://huggingface.co/mlboydaisuke/Real-ESRGAN-x4-CoreML)
