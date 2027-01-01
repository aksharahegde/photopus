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
