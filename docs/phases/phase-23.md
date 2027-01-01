# Phase 23: Checking face lighting on darker skin

**Goal:** Check Phase 18's promise, that Auto never lightens a face in even light whatever the skin tone, on real portraits of people with very dark skin. Fix the rule if the photos show it is too close to the edge.

Done.

## Why

Phase 18 was checked on seven face photos, with only one person with darker skin. Its second rule lifts a face that is darker than "the darkest skin could be" in the light around it. That number came from published skin reflectance (L* 25, about −2.1 EV), not from photos.

## What was done

Ten portraits of people with dark skin, in daylight or studio light, from Wikimedia Commons (CC0, CC BY and CC BY-SA). They are kept outside the repository with the other test photos. `FaceRealPhotoTests` was run on them: the originals must get no Face edit, and copies are shaded by 2 EV with the app's own edits.

## What the photos showed

| Photo | Face | Around the face | Face edit on the original |
|---|---|---|---|
| Woman at a festival, bright background | −2.66 EV | −0.64 | none |
| Woman under a tree, in daylight | −2.34 EV | −0.27 | none |
| Eight others | −0.39 to +1.45 EV | −0.86 to +1.99 | none |

**Evenly lit, well-exposed dark skin measured down to −2.66 EV,** half a stop below the −2.1 EV the rule assumed. The eyes, brows and shadows in the face box make a face read darker than skin alone. No photo got a Face edit, but only because the clothes and skin around these faces were dark too. In front of a white wall (reference 0 EV), the −2.66 face would have had an excess of 0.16, just 0.04 under the 0.2 that makes an edit.

## The fix

The margin is now **3 EV** below the light around the face (it was 2.5). A face in front of a white wall now has to read −3.2 EV or darker to be lifted. The rule tests now try skin down to −2.9 EV against surrounds of up to 4 EV.

**The cost** is that a light-skinned face in moderate, even shade is lifted less often. The first rule, a shadow across the face, is unchanged and doesn't depend on skin tone.

## Results after the fix

| Photos | Originals with a Face edit | Half shaded by 2 EV, lifted | Evenly shaded by 2 EV, lifted |
|---|---|---|---|
| 10 new portraits, dark skin | 0 of 8 seen as portraits | 4 of 8 | 2 of 8 (the two darkest, now at −4.3 and −4.6 EV) |
| Phase 18's 7 face photos | 0 of 5 | 4 of 5 | 0 of 5 |
| Test portrait | 0 of 1 | 1 of 1 | 0 of 1 |

- **Half shadows are caught less often on the new portraits** (4 of 8, against 5 of 6 before). In those the measured difference between halves came out at 0.8–1.15 EV, around the 1 EV threshold. This errs towards doing nothing, the safe side.
- Tests: 226 in 46 suites and 46 in 9 suites pass.

## Still open

- **Real backlit portraits.** Commons searches for backlit, contre-jour and silhouette portraits found none usable.
- **A check by people with darker skin tones** of how the lifted faces look.
