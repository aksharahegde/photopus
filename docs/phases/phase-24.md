# Phase 24: Learned white balance

## Why

Auto's white balance (Phase 15) makes two hand-made guesses, gray edge and near-greys, and acts only when they agree.
That is safe but timid. On the 11 test photos with synthetic casts it acts on 11 of 33 and removes 19% of a cast on average.
In Phase 24's first look, balanced photos read as far as −38 to −43 Temperature on one guess, because the scene's own colours (leaves, water, a warm wall) pull every hand-made estimator.
What separates the light's colour from the scene's is learned from many photos, not tuned on eleven.

## Research

- Corrected moments (Finlayson 2013): a small linear map over the answers of simple estimators (gray world, white patch, shades of gray, gray edge).
  It roughly halves gray edge's error on the standard sets, needs no network, and ships as a handful of numbers.
- FFCC (Barron 2017) is stronger, but it is a learned histogram filter with much more to ship and train. Corrected moments comes first, and FFCC only if this falls short.
- The standard sets (Gehler-Shi, NUS, Cube+) carry licences that are unclear for shipping trained weights.
  So training uses **CC0 photos from Wikimedia Commons**, limited to digital-camera photos since 2008. The assumption is that their photographers left them balanced.
  A cast multiplies each channel, which moves every estimator's log-chroma answer by exactly the cast. So the map is learned on the photos as they are, and the casts are a check, not a training input.

## Plan

1. **Features (Swift):** `WhiteLook.moments` returns each simple estimator's answer as (u, v) = (log r/g, log b/g). It runs on the same small linear pixels and skip mask as today.
2. **Train (offline):** a test that runs only when `TEST_RUNNER_PHOTOPUS_WHITE_TRAIN` is set writes the features for a folder of photos. A pure-Python least-squares fit (numpy isn't installed) outputs weights whose sum is 1 for each axis, so a cast passes straight through. The fit uses cross-validation, and the weights go into `WhiteLook`.
3. **Use:** the learned answer becomes a third guess, solved to sliders through `WhiteLook.neutral` like the others.
   `AutoEdit.white` acts when the learned guess and at least one hand-made guess agree in direction. It keeps three quarters of the smaller, and keeps the caps and the sunset rule.
4. **Validate:**
   - Held-out CC0 photos: how often Auto moves a balanced photo by 5 or more (it must stay rare).
   - `WhiteRealPhotoTests`: uncast photos stay under 5, no cast gets worse, and it acts on more than 11 of 33.
5. An independent review, then the docs and a PR.

## Out of scope

- FFCC or a network.
- Learning from the user's own white-balance changes, which Taste already does for the global sliders.

## Results

### The learned model did not carry over

- **Data:** 600 unique CC0 photos with camera metadata, dated 2008 or later. The first download was cached by the API and held only 26 unique photos; the downloader now adds a cache-buster and drops repeated titles.
- **Fit:** the map over eight estimators, with 5-fold cross-validation, reached a median error of 0.048 in log chroma. The best single estimator reached 0.067.
- **Out of set:** on the 44 test photos in this project, with the same weights, the map scored 0.103. The single estimator scored 0.081. The weights were large (±2) and fitted the CC0 mix of photos, not light in general. Ridge didn't help.
- **Best single estimator:** shades of grey with p = 16, close to white patch. It scored 0.067 on CC0 and 0.081 on the project's photos, against 0.076 and 0.108 for gray edge, the guess Auto already used. It ships as `WhiteLook.bright`: two numbers, the mean warm lean (u 0.029, v −0.018) of balanced photos' bright parts.

- **How the lean was measured:** it is the mean of the raw p = 16 answer over the 600 photos. It was taken inside `AutoFacts.look`, on the same small linear pixels and skip mask (sky, water, faces) and with the same 0.95 and 0.01 limits as `bright`. The measuring code (eight estimators, a gated test and a pure-Python fit) was removed once the learned map was dropped. To measure again, sum p = 16 in `bright` without the lean over a folder of balanced photos.
- **A known risk:** with p = 16, pixels just under 0.95 dominate. As the solver changes Temperature and Tint, a near-white wall can cross the clip one channel at a time, and the answer can then jump. When that happens the solver fails to settle and returns nil, so Auto does nothing, which is a safe failure.

### Choosing the rule

All guesses were recorded on each photo plain and with the three synthetic casts: 44 of the project's photos, and 100 CC0 photos not used for the lean. Each candidate rule was scored by:

- how many balanced photos it moves by 5 or more;
- how many casts it acts on;
- how many casts it makes worse (pushed the wrong way, over-corrected, or the other slider moved 3 or more).

| Rule | 44 project photos: moved / acted / worse | 100 CC0: moved / acted / worse |
|---|---|---|
| Edges and greys agree (before) | 2 / 40 of 132 / 7 | 26 / 121 of 300 / 41 |
| Bright and edges agree | 10 / 56 / 17 | 32 / 158 / 41 |
| Any two of the three agree | 13 / 68 / 20 | 49 / 194 / 53 |
| **All three agree (now)** | **1 / 35 / 6** | **15 / 100 / 25** |

Adding the bright guess as an *alternative* acts on more casts but moves more balanced photos, and more of its corrections go the wrong way. One example: a warm photo with a cool cast was cooled further by −8.3. As a *third vote* it is strictly safer on both sets, for acting a little less often.

The CC0 photos Auto still moves were looked at. Most are the scene's colour, not a cast: a cream wall in sunlight, a church's yellow wall. Some are real casts left by the photographer, such as a mall under warm lights. So "moved" overstates the harm somewhat, but it is the same measure for every rule.

The real-photo test (11 photos with three casts each) now acts on 9 of 33, removing 15% of each cast on average, or about 55% where it acts. Before, it acted on 11 of 33 and removed 19%. No balanced photo moves, and no cast gets worse.
The plan asked for more than 11 of 33. That target was missed on purpose, because being wrong less often matters more here than acting more often.

### Still open

- A stronger estimator (FFCC, or a small network) trained on data whose licence allows shipping the weights. Balanced-looking CC0 photos are not ground truth: some carry casts their photographers kept.
