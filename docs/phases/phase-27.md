# Phase 27: One scene map, where every part meets the next

**Goal:** Photopus splits a photo into its parts once (the subject, sky, water, trees, buildings, ground and the rest) and every detected mask reads from that one split. Neighbouring parts share the same edge, so together they cover each pixel exactly once: no band that belongs to neither part, and none that belongs to both. An edit on one part stops exactly where the next part starts.

Done for Sky, Water and Land. Built and tested; see **What building changed**, which wins where this plan and the code differ. More parts in the UI (plants, buildings, ground, people) stay deferred.

## The problem

Reported on a houseboat photo: after Auto, a light band sits between the pink-graded sky and the boat, and the edge looks smeared. The same thing happens at any border between two detected parts: subject and sky, subject and water, sky and trees, water and shore.

### Traced

Two models, each refined on its own, with nothing that makes them agree:

| Mask | Source | Edge |
|---|---|---|
| Subject, Background | Vision `GenerateForegroundInstanceMaskRequest`, 512 px | Good. Guided filter, locked to ±6 px (docs/research.md, "Subject masks") |
| Sky, Water, Land | Core ML DETR-ResNet50, one integer label per pixel on a 448 × 448 **stretched** copy | Coarse. DETR's mask head works at stride 4 and its edges are known to be blobby. It gets the same refine as Subject, whose 4 px filter and ±6 px lock can't reach an edge that far off |

- Auto stacks its edits: Subject *and* Sky *and* Water *and* Land (`AutoEdit.landscape`), each blended by its own mask (`blendEdit`).
- Around the boat, Vision's subject edge is right and DETR's sky edge is too far out. The pixels between them are "not subject" to Vision and "not sky" to DETR. They get the Background and Land edits instead of Sky, and that is the band.
- Where the errors go the other way, a strip gets both the Subject edit and the Sky edit.
- Land is `1 − sky − water`, so Sky, Water and Land already add up to 1 with each other. But nothing makes them fit the subject, and DETR's other 130 kinds of things are thrown away.

So the fix is not a better sky. It is **one split of the scene** that uses the best edge each source has, then fills the gaps between parts from the photo's own colours.

## Research

- **Soft segments that add up to 1 are what editing needs.** *Semantic Soft Segmentation* (Aksoy et al., SIGGRAPH 2018) splits a photo into soft layers, one per part, with matting-quality transitions, built from a semantic network's features plus the matting Laplacian. It is the reference result, but it takes minutes per photo. [Documented]
- **Coarse network labels + colour-aware refinement is the standard recipe.** DeepLab upsamples class scores bilinearly, then sharpens every class's edges with a dense CRF that uses colour contrast. The CRF's cost is its bilateral filtering, so later work swaps in edge-preserving filters: domain transform (Chen et al., CVPR 2016) and guided filters (Shen et al., CVPR 2017). DeepStrip (2020) compares dense CRF, joint bilateral upsampling and guided filters for boundary refinement. [Documented]
- **The guided filter approximates the matting Laplacian in closed form** (He, Sun, Tang, TPAMI 2012). Applied to each class's channel against the photo and then normalised, it upsamples a label map into soft masks that follow the photo's edges. It only finds an edge inside its window, so the window has to be as wide as the network's error. Google's *Sky Optimization* (CVPRW 2020) does this for one class on a phone, with a **confidence-weighted** guided filter, in under 0.5 s. [Documented]
- **Better models exist but aren't drop-in.** Mask2Former and OneFormer give clearly better edges than DETR (Boundary AP +2.1 over HTC++; OneFormer beats Mask2Former on ADE20K), but I found no Core ML conversion. Apple publishes **SAM 2.1** in Core ML (Tiny to Large, float16). It draws crisp masks but needs a prompt (a point or box per part), so it would sharpen parts that DETR finds rather than replace DETR. SAM 3 is under Meta's own licence and about 2 s per frame on a laptop. [Documented, sizes and speeds reported, not measured]
- **Colour decides the unknown strip.** Near any border, a pixel either looks like the part on one side or the part on the other. A local colour model of each nearby part (mean colour, weighted towards near pixels) separates roof from sky, hull from water, leaves from sky. It fails where two parts share a colour (a white wall under a white sky), and then the network's label is the better guess. [Inference]

### Apple's own models (checked in the macOS 27.3 SDK; the app already targets macOS 27)

- **Vision `GenerateIterativeSegmentationRequest`** (new in macOS 27, session 237 "What's new in image understanding") is Apple's promptable segmenter, the same idea as SAM. It takes `init(seedPoint:)`, `init(seedBox:)` or `init(seedScribbleBuffer:)`, plus `addIncludedPoint` / `addExcludedPoint`, a `qualityLevel` of `.accurate`, `.balanced` or `.fast`, and `regionOfInterest`. It returns a `PixelBufferObservation?` mask. Its model downloads on first use (`downloadAssets`, `assetStatus`), so there is nothing to bundle and no licence to check. The mask's resolution, whether it is soft, its speed, and how well it handles shapeless parts like sky and water are not documented. [Documented: SDK interface, session 237. Unmeasured]
- **Foundation Models image input** (`Attachment(image)` in a prompt, macOS 27) describes a photo in words or structured output: "a houseboat on backwaters under a clear sky". It returns **no boxes, points or masks**. Apple's session says it "tends to do well with descriptive tasks" and that "Vision remains preferable for fixed, optimized computer-vision tasks". It also needs Apple Intelligence turned on and supported hardware. So it can *name* parts but can't *place* them, and DETR already does both. [Documented]
- This is the **Grounded SAM** pattern (IDEA Research, 2024): one model finds and labels each part with a box, a promptable segmenter draws the exact edge. DETR plays the first role, and Vision's iterative request can play the second. [Documented]

## Design

**Change after looking at Apple's APIs:** Vision's iterative segmenter finds each part's edge, prompted by DETR. The colour refinement below becomes what fills the gaps and splits what Vision leaves unsure, and the fallback when Vision's model isn't downloaded yet. Measuring decides how much each does.

```text
SceneMap (new, replaces the per-area refine in AreaMasks; AreaMasks keeps finding, SceneMap splits)
  0. boundaries  (runs after 1) for each part from step 1, and each subject instance: GenerateIterativeSegmentationRequest,
                 seedBox = the part's box, included points from its sure core, excluded points from its neighbours' cores,
                 qualityLevel .accurate, on the preview photo. Its mask replaces the part's label in step 3's trimap:
                 sure where Vision is sure, unknown where it is soft or where two parts' masks overlap or neither covers.
                 Skipped (steps 1–6 alone) when `assetStatus` isn't ready; download in the background on first launch.
  1. labels      DETR's 448² labels, grouped into parts:
                   sky · water · plants (tree, grass, flower…) · ground (sand, snow, dirt, road, pavement…)
                   · buildings (house, roof, wall…, bridge, fence) · people · other
                 islands under 0.5% join their surroundings (as today)
  2. subject     Vision's refined subject mask S, as today. It wins: its edge is the best we have.
                 Everything else shares out 1 − S.
  3. trimap      per part k:  sure_k = label==k, shrunk by B   (B ≈ 2.5% of the long edge, from measuring)
                 subject core (S > 0.95, shrunk) is "sure subject", so no other part claims it
                 unknown = pixels sure for no part
  4. colour      c = the photo in log RGB or Oklab, at the preview's size (2560 px; full size for export)
                 for each part present: p_k = blur(sure_k),  μ_k = blur(c·sure_k) / p_k     (one wide Gaussian)
                 in unknown:  w_k = p_k · exp(−|c − μ_k|² / σ²), then w / Σw
                 where the best two parts' colours are too close, lean towards the label (confidence as in Liba et al.)
                 four parts per RGBA image, so each blur does four parts at once: 2 images cover 7 parts
  5. edges       guided filter on each part's channel against the photo, radius ~0.15% of the long edge
  6. add up      clamp to ≥ 0, normalise so S + Σ parts = 1 everywhere
Masks read it:   Subject = S · Background = 1 − S · Sky = sky · Water = water · Land = 1 − S − sky − water … 
                 so Subject + Sky + Water + Land = 1, and the boat's edge is also the sky's edge
Kernels          `sceneWeights` (step 4) and `sceneNormalise` (step 6)
Cached           once per photo, per size, like the masks today. Auto's measurements keep reading the small labels
```

| Question | Decision | Why |
|---|---|---|
| New model now? | **No bundled one. DETR finds and labels the parts; Vision's iterative segmenter, which the OS downloads, draws their edges** | DETR finds *what* is in the scene well; only *where each part stops* is wrong, and that is exactly what a promptable segmenter is for |
| Foundation Models for finding parts? | **No** | It names what is in a photo but gives no boxes or points, and needs Apple Intelligence on. DETR names and places. Could later name parts DETR has no label for |
| Vision's masks alone, without the colour step? | **Not assumed** | Two masks drawn one at a time can still overlap or leave a gap between them, and sky and water are shapeless, which promptable segmenters handle worse than objects. The colour step and normalising keep the split adding up to 1 whatever Vision returns |
| Who owns a disputed pixel? | **Subject's edge from Vision; between other parts, colour; where colour can't tell, the label** | Each uses the best information for that border |
| Land | **Becomes the rest, subject excluded** | So Subject, Sky, Water and Land edits can never double up or leave a gap |
| New masks in the UI (Plants, Buildings, Ground, People) | **Not in this phase** | The split makes them almost free, but they need UI and Auto recipes. See Deferred |
| `SubjectMask.refine` | **Unchanged** | Subject masks and lens blur were validated with it |
| Lens blur depth | **Unchanged** | It has its own edge handling |
| Sizes | **Relative to the long edge** | Same rule as Clarity and Noise Reduction, so preview and export match |

## What measuring changed

Measured on 1 January 2027, M4 Mac mini, macOS 27.3.1, on the two houseboat photos in `TestPhotos` (…110514537 is the reported photo's original; …092357063 is a houseboat against trees). 2560 px previews. Five methods:

| Method | Boat photo: orphan band¹ | Double-edited² | Masks add to 1 | Trees against sky (by eye) | Time on top of DETR and Vision subject |
|---|---|---|---|---|---|
| A. Today | 0.139% | 0.021% | no (up to 2) | pink spills onto leaf tips; light rim | 32 ms |
| B. Vision iterative, guided filter | 0.046% | 0.106% | no (up to 2) | clean | sky 75–118 ms, water ~70 ms |
| C. Colour scene map on DETR | 0.127% | 0 | yes | not checked | 55–77 ms |
| D. Colour scene map on Vision masks | 0.042% | 0 | yes | **worse than today:** pale sunlit leaves turn pink | B + 50 ms |
| **E. Vision iterative + subject wins + sky + water ≤ 1** | **0.059%** | **0** | **yes** | **clean** | **B + ~1 ms** |

¹ Pixels that are neither subject, sky nor water within 1% of both the subject and the sky: the band in the report. In the boat photo, almost nothing is really there.
² Subject > 0.5 and sky or water > 0.5 at the same pixel.

- **Vision's `GenerateIterativeSegmentationRequest` is the edge-finder.** Seeded with only DETR's box for the part, at `.accurate`, it returned a soft `Float32` mask at the full 2560 × 1920 input, with confidence 0.97–0.998. The model downloaded in 6.9 s the first time and was instant after that.
- **Included and excluded points add nothing.** Coverage moved by 0.1%, the confidence read 0.0 after refining, and Vision rejects more than about 11 points (`outOfBoundsError("Exceeded number of points.")`). The box alone is enough.
- **The colour step is dropped.** It added nothing over Vision on the boat (0.042% against 0.059%, the same by eye), and it made trees worse: backlit leaves are close to the sky's colour. It stays in the prototype as a fallback to revisit only if Vision's model is unavailable.
- **Subject wins and normalising are kept.** They remove every double-edited pixel that Vision alone leaves (0.106% to 0) at a cost of about 1 ms.
- **Today's refine is confirmed as the cause:** pink on leaf tips (DETR's label is too wide and the ±6 px lock keeps it there) and a light rim along the roof (too narrow there).
- **Still open:**
  - Sky seen through gaps in a tree's leaves stays unedited with Vision, because its mask is one region.
  - DETR's labels still decide *which* parts exist. On the tree photo the subject request found nothing, so no subject priority applied there.
  - No ground truth yet: the verdicts below are by eye. Labelled photos (ADE20K, Sky Optimization) are still worth a numeric check.

### All of `TestPhotos`

The same run on all 11 photos. "Differ" is the share of pixels where today's and E's sky or water masks differ by more than 0.5. The crop with the biggest difference was checked by eye, and the two biggest also on the full maps.

| Photo | DETR found | Differ | Verdict |
|---|---|---|---|
| …114601796 flower | no sky or water | – | unchanged |
| …120117602 mountain | sky 51% | 0.01% | same; the haze edge at the ridge is a little cleaner with E |
| …102314300 egrets on a beach | sea 31%, sand 68% | **12.7%** | **E far better.** Today's water is a blob that calls the shallows and the wave edge sand. E follows the shoreline |
| …173644948 café | sky 1.2% | 0.39% | same. The strip at the top is real sky: overcast, between the trees and an awning (checked at full size, and a local vision model agreed) |
| …092357063 houseboat, trees | sky 5%, river 45% | 1.06% | E better: no pink on the leaves |
| …094641245 bamboo wall | sky 0.2% (gone as an island) | – | unchanged |
| …095208268 portrait | no sky or water | – | unchanged |
| …104339968 river through trees | river 52%, sky 0.8% | **18.0%** | **E far better.** It cuts out branches, leaves, the pole and the boat; today's water is a blob around them. Some water between leaves comes out half water (30% of E's water mask is soft) |
| …104822389 lake, reeds | sky 41%, water 46% | 2.45% | same, E slightly tighter at the leaves |
| …105809651 river, tree | river 39% | 1.20% | E better: the trunk's reflection counts as water, where today calls it land |
| …110514537 houseboat (reported) | sky 41%, sea 45% | 1.00% | E better: no band at the roof rim |

- **Better on 6, the same on 2, worse on none. Three photos have no sky or water.** E never lost to today by eye.
- **Vision is fast enough:** 67–118 ms per part on top of DETR's 70 ms (190 ms the first time). It runs once per photo in the background, like the masks today.
- **Vision fixes DETR's *where*, not its *which*.** A wrong label would stay wrong. None of the 11 photos had one: the café's "sky" looked wrong at first, but it is real.
- A prototype bug is fixed: photos with water and no sky first skipped Vision.

So the design becomes: **DETR finds and boxes each part → Vision's iterative segmenter draws each part's edge → subject wins, parts scaled to add up to 1.** Steps 3 and 4 of the design above (trimap and colour) become the fallback for when Vision's model isn't downloaded yet.

## What building changed

What shipped is method E from **What measuring changed**, in `AreaMasks`:

```text
search     find the subject first (so it is known whenever sky and water are, export included)
           DETR labels → islands joined (as before)
           per area (sky, water): up to 4 patches, largest first; one GenerateIterativeSegmentationRequest per patch,
             seedBox = the patch's box, .accurate, on the 2560 px preview; masks joined
           kept only if it overlaps DETR's label by at least half (IoU ≥ 0.5)
refined    Vision's mask, stretched to the size wanted and fitted with CIGuidedFilter (radius 4 px at 2560, scaled up for export)
           or, without it, DETR's label refined as before (SubjectMask.refine)
image      Sky   = areaShare(sky, water, subject)      sky and water at most 1 together, subject keeps its edge
           Water = areaShare(water, sky, subject)
           Land  = 1 − Sky − Water                      so Subject + Sky + Water + Land edits cover each pixel once
```

- **The colour step and the trimap were not built.** Measuring showed Vision's edges did as well without them and the colour step hurt trees. The fallback, while Vision's model is missing, is today's refine, which is the simplest choice.
- **One request per patch, not one box for the whole area.** A sky split by a tree is two patches, and one box over both lets Vision pick only one. `AreaMasks.patches` finds them, up to 4.
- **Vision's `assetStatus` can't be trusted.** It said `notReady` on every photo although the model was on this Mac, so the first build silently used DETR everywhere. `downloadAssets()` returns at once when the model is there. The app now calls it once per run and waits at most 1 s. A real first download (about 7 s) goes on in the background, and photos found meanwhile use DETR's outline.
- **The overlap guard is IoU ≥ 0.5, not 0.6.** On the test photos Vision's outline overlapped DETR's by 0.66 to 0.99, lowest for sky through trees, where Vision rightly cuts around branches that DETR covered.
- **The subject is found before the areas,** so the subject keeps its edge in exports as well as on screen.
- `AutoLook` still reads DETR's small labels for its shares and the sky's colour, so Auto's decisions don't change.

Results, on the 7 test photos with sky or water:
- Subject + Sky + Water never goes above 1.0 (at most 1.0000002), and Sky + Water + Land adds up to 1 everywhere.
- By eye, with a strong Sky, Water, Subject and Land edit through the app's own renderer: the houseboat's roof edge is clean; the beach's water follows the shoreline instead of DETR's blob; the river is darkened around the trunks, leaves, pole and boat; the trees get no pink.
- `./scripts/test.sh`: 263 + 54 tests pass.

New tests in `AreaTests`: Vision's edge replaces DETR's label at both sizes, and land still takes the rest; `areaShare` never lets two areas or the subject claim the same pixel; a split sky becomes separate patches; the overlap measure; and, with `TEST_RUNNER_PHOTOPUS_TEST_PHOTOS`, everything adds up on real photos.

Still open:
- Sky seen through small gaps in leaves stays unedited.
- A slight light fringe can show at the edge of pale, backlit leaves under a strong Sky edit.

## Measuring first

A prototype, `Prototypes/scene-edges.swift`, in the style of `mask-edges.swift`, runs on the reported houseboat photo, all of `TestPhotos`, and a few photos with ground-truth labels. ADE20K validation has every part labelled; Google's Sky Optimization masks cover skies. Check each licence and use them for testing only, never bundled.

For each method:

| Measure | Pass |
|---|---|
| **Seen at a glance:** a false-colour map, one colour per part mixed by weight | Borders are thin; no halo colour around the subject |
| Wrong-owner pixels within 3% of a border (by ground truth) | at most a quarter of today's |
| Boundary F-score on part borders | better than today on every test photo |
| Solid-area error: more than 3% from a border with error over 5% | none |
| Masks add up | Subject + Sky + Water + Land = 1 ± 0.01 everywhere |
| Time on top of the models, 2560 px preview / 48 MP export | under 60 ms / under 600 ms for the colour steps; Vision's per-part time reported, and the whole split under 1.5 s, done in the background as the masks are today |

Also by eye: Auto, then Sky exposure −2 and Subject exposure +1, each at 100% cropped to the borders.

Methods to compare: today; each part's guided filter with a wider window; trimap + colour + guided filter; **Vision iterative masks alone** (box seed, box + points, at each quality level); Vision masks + colour + guided filter; the best with subject priority off, to check that subject priority matters. Also record Vision's mask size, whether it is soft, its time per part, and how it does on sky and water.

## Tests

- `SceneMapTests`, on made-up photos:
  - Blue top, orange boat with a jagged top, grey water; the sky label 15 px off the true edge. Sky ≥ 0.9 in the gap and ≤ 0.1 on the boat.
  - Subject mask on the boat, and sky + subject = 1 ± 0.01 along the whole border.
  - Boat painted the sky's colour: the border follows the label and the sky doesn't eat the boat.
  - Three parts meeting at a point: the masks still add up to 1.
- Existing Subject, lens-blur and Auto tests unchanged. Auto's shares (`f.sky`, `f.water`) move by less than 2 points on `TestPhotos`.

## Deferred

- **More parts in the UI**: Plants, Buildings, Ground and People as masks you can pick, and Auto recipes for them (greener plants, calmer buildings). It becomes a menu and recipes once the split exists. Phase 28 if wanted.
- **Tap any part**, as Subject already works with several subjects: `instance(at:)` over every part of the split.
- **SAM 2.1** (Apple's Core ML build, Tiny) in place of Vision's iterative segmenter, only if Vision's masks measure poorly. It would have to be bundled.
- **Foundation Models** to name parts DETR has no label for ("houseboat", "backwaters") in the mask menu, once more parts reach the UI.
- **A better segmentation model** (Mask2Former or OneFormer), if a Core ML conversion becomes available or can be made. It goes in `get-model.sh` like DETR.
- **A "Refine edge" brush** for the odd border the colours can't settle.

## Sources

- [Semantic Soft Segmentation, Aksoy et al. 2018](https://yaksoy.github.io/sss) · [paper](https://cdfg.mit.edu/assets/images/semantic-soft-segmentation.pdf)
- [DeepLab with dense CRF / deep structured models](https://arxiv.org/pdf/1504.01013) · [Domain transform refinement, Chen et al. 2016](https://arxiv.org/pdf/1511.03328) · [Guided-filter CRF, Shen et al. 2017](https://openaccess.thecvf.com/content_cvpr_2017/papers/Shen_Semantic_Segmentation_via_CVPR_2017_paper.pdf) · [DeepStrip boundary refinement](https://arxiv.org/pdf/2003.11670)
- [Sky Optimization, Liba et al. 2020](https://openaccess.thecvf.com/content_CVPRW_2020/papers/w31/Liba_Sky_Optimization_Semantically_Aware_Image_Processing_of_Skies_in_Low-Light_CVPRW_2020_paper.pdf) · [project page](https://google.github.io/sky-optimization)
- [DETR, Carion et al. 2020](https://arxiv.org/pdf/2005.12872) · [Mask2Former](https://arxiv.org/pdf/2112.01527) · [OneFormer](https://arxiv.org/pdf/2211.06220)
- [WWDC26 237: What's new in image understanding](https://developer.apple.com/videos/play/wwdc2026/237/) · [Grounded SAM](https://arxiv.org/pdf/2401.14159)
- [Apple's Core ML DETR](https://huggingface.co/apple/coreml-detr-semantic-segmentation) · [Apple's Core ML SAM 2.1 Tiny](https://huggingface.co/apple/coreml-sam2.1-tiny) · [SAM 2 collection](https://huggingface.co/collections/apple/core-ml-segment-anything-2)
