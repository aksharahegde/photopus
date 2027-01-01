# Phase 30: Plants, Buildings and Ground masks

**Goal:** Add Edit gets three new masks: **Plants**, **Buildings** and **Ground**. Each covers that part of the photo with the same exact edges as Sky and Water (Phase 27). With Subject, Sky and Water, they add up to at most 1 at every pixel, so no pixel gets two of them at full strength.

Done. Built and tested; see **What building changed**, which wins where this plan and the code differ. From the Phase 27 backlog ("More parts in the UI"). People and Auto recipes for the new parts stay deferred (see the end).

## Why

- Phase 27 made one scene map, but only Sky, Water and Land reach the UI. DETR already labels trees, grass, roofs, walls, roads, sand and rock on every photo it looks at. Phase 27 then throws all of that into "land".
- People ask for exactly these: greener trees without a green sky, a calmer white wall, a warmer beach. Today that takes a brush.
- The hard part, exact edges, is done. Vision's segmenter draws any part from a box, and the priority rules already keep parts apart.

## What changes for the user

- **Add Edit** (the + menu and Image ▸ Add Edit) lists, after Water: **Plants** (leaf), **Buildings** (building), **Ground** (road). As with Sky and Water, an item is disabled when the photo has none of that part.
- The new edit behaves like a Sky edit:
  - it shows "Finding plants…" until found, and "No plants found" if the photo has none;
  - it can be renamed, duplicated, reset, turned off and deleted;
  - it exports with the same edges.
- **What each covers**, from DETR's labels:

| Mask | DETR labels |
|---|---|
| Plants | tree, grass, flower, potted plant |
| Buildings | house, building, roof, the five kinds of wall, door, the two kinds of window, stairs, bridge, tent |
| Ground | sand, snow, dirt, gravel, rock, mountain, road, pavement, railroad, platform, playing field, the two kinds of floor, rug |

- **Land is unchanged:** everything that is neither sky nor water, as Auto uses it today. So Land still covers plants, buildings and ground: a Plants edit on a photo Auto edited adds to Auto's Land edit on the trees. That is what a user adding a Plants edit expects: a change on top.
- **Files:** an edits file with one of these masks says version 5, so Photopus 1.3 says "made by a newer version" instead of failing to read it. A file without them stays at the version it has today.

## Design

### Areas

`AreaMasks` labels each DETR pixel with one of six areas instead of three:

```text
0 sky   1 water   2 plants   3 buildings   4 ground   5 the rest of the land
```

- **Sky and water must not change.** Islands (patches under 0.5% of the photo) are first joined exactly as now, on sky / water / land. Sky and water are drawn from this pass's labels. Then land's parts get their own island pass, which only looks at land neighbours. Otherwise a small house on the horizon, now its own patch, could join the sky around it.
  - Land pixels from pass 1 keep their part. Where pass 1 turned a sky or water island into land, they start as 5, the rest of the land.
  - `withoutIslands` counts neighbours in 3 slots today. It takes the number of areas, and which areas to leave alone.
- Shares: `share(.plants)` and the others count the final labels. `share(.land)` stays 1 − sky − water.
- `natureShare` doesn't change (the same seven labels).

### Edges

- **The same `draw` as sky and water:** up to 4 patches per part, one `GenerateIterativeSegmentationRequest(seedBox:)` each at `.accurate`, joined.
- Kept only at agreement ≥ 0.5 with DETR. Otherwise DETR's label is refined (`SubjectMask.refine`).
- `Found`'s `small`, `drawn`, `preview` and `full` grow from 2 to 5 entries; `set` and `releaseFull` follow.
- **Memory:** a part's mask needs all five refined masks. At export of a 48 MP photo that is five r16 masks of about 100 MB each, instead of two. `releaseFull` frees them after the export, as today.
- **Time, measured before deciding:** up to 12 more Vision requests of about 100 ms. Areas are only looked for when an edit or Auto needs them, but Auto waits for them. Measured as the extra `search` time, with Vision's model already downloaded.
  - If the median is under 300 ms and the worst under 600 ms on the 11 test photos, all parts are drawn in `search`.
  - Otherwise the land parts are drawn only when a Plants, Buildings or Ground edit first needs them. `Photo.Known` would then gain `parts`, so kept pictures know when they're out of date.

### Priority

Each land part's mask:

```text
part_k = n_k × clamp(land − subject)
n_k    = own_k, divided by own_plants + own_buildings + own_ground where that is over 1
```

- One new Metal kernel, `partShare(own, otherA, otherB, land, subject)`, next to `areaShare`. It clamps its inputs as `areaShare` does.
- `image()` takes its size from any found mask (today only sky or water). Otherwise a Plants mask on a photo without sky or water would be all white.
- **Sky and water come first:** where a part's edge overlaps a soft sky edge, the sky keeps it. It is not shared out, as Phase 27 does between sky and water. That is what keeps sky and water exactly as they are.
- `land` is today's `landMask(sky, water)`, and sky and water already give way to the subject. So `land − subject` is what is left for the land parts, and:
  - Subject + Sky + Water + Plants + Buildings + Ground ≤ 1 everywhere;
  - so no pixel gets two of them at full strength. Soft edges can still share a pixel, as Sky and Water do today.
- Pixels none of the three claims (a fence, a car, a table) belong to none of them, and still to Land.
- **The subject wins,** as it does against sky: a Plants edit doesn't tint the person standing in front of the trees.

### Code

- `Mask` gains `.plants`, `.buildings`, `.ground`:
  - titles; symbols `leaf.fill`, `building.2.fill` and `road.lanes`; `needsAreas`;
  - the switches in `EditState.checked`, `Outline.kind` and `Gradients.gradient`;
  - **`AreaMasks`'s private `Mask.area`, cases 2 to 4.** It has `default: nil`, so the compiler wouldn't catch a missing case: the new masks would have no share, and the menu items would always be disabled.
- The doc comment on `Photo.mask` names the new parts.
- `HardeningTests`' random edits include the new masks.
- `Taste.key` gives them no key: only Auto's edits are learned, and Auto doesn't make these yet.
- `Sidecar.save`: version 5 when an edit uses one, checked **last**, because each check overwrites the one before. Before the Dehaze check, a Plants edit with Dehaze would save as 4, and 1.3 would call the file damaged instead of newer. `newestSchemaVersion` becomes 5.
- `AddEditItems`: three items after Water.
- Editing, export and the canvas already go through `Photo.mask` → `areas.image`. It gets the new cases.

## Tests

- **Labels:** every label in the table maps to its part, and sky and water keep 187 and 148, 155, 178.
- **Islands:** sky and water come out exactly as before on a made-up map where a small roof touches the sky. On the real photos, sky and water shares match Phase 27's.
- **Priority:** with made-up masks, the new parts plus sky, water and the subject add up to at most 1. A photo without sky or water still gets a real Plants mask, not a white one. On the real photos, subject + sky + water + plants + buildings + ground ≤ 1.01.
- **Files:** a Plants edit saves as version 5 and opens again, also together with Dehaze. A file at version 6 still says newer.
- **Add Edit:** Plants is disabled on a photo without plants. Adding it, undoing and redoing works as for Sky.
- **Time:** the extra drawing time on the test photos, for the decision above.
- **By eye:** Plants, Buildings and Ground on the houseboat, the tea hills, the bamboo wall and the beach, exported.

## What building changed

- **The parts are drawn only when needed.** Drawing them in `search` added 0.18 to 0.66 s (median 0.37 s) to every area search on the 11 test photos, over both limits. So `search` draws sky and water as before, and `findParts` draws plants, buildings and ground the first time an edit needs them, in 0.13 to 0.45 s.
  - Until then a part's mask is nil, so its edit shows that it is still looking, as a Sky edit does while areas are found.
  - `Photo.Known` gained `parts`; `Editor` gained `parts` and `isLookingForParts`, the canvas redraws on it, and export waits for the parts when an edit uses them.
- Areas are numbered 0 sky, 1 water, 2 the rest of the land, 3 plants, 4 buildings, 5 ground. So a map of 0, 1 and 2, as Phase 27's tests make, means what it did.
- **On the real photos:** everything adds up to at most 1.0000002. Areas are found as fast as before (0.58 to 1.07 s).
- **By eye:**
  - plants follow the trees and stop at the sky and water;
  - the houseboats, which DETR calls buildings, stay the subject's;
  - the beach's dry sand is Ground. The wet sand is neither Ground nor Water, as DETR and Vision disagree there;
  - the tea hills' forested mountain is Ground, because DETR calls it mountain;
  - DETR gives the bamboo wall no wall label, so it is in no part.

## What proofreading changed

A fresh proofread against the code, before building, found these. All are in the plan above and in the code.

- `AreaMasks`'s private `Mask.area` switch has a `default: nil`, so the compiler wouldn't have flagged the new cases: the menu items would always have been disabled. They are listed and added.
- `image()` took its size from the sky and water masks only, so a Plants mask on a photo without either would have been all white. It now takes any found mask, and has a `partShare` branch (`aPartWithoutSkyOrWaterIsNotWhite`).
- `withoutIslands` counted neighbours in three slots and would have crashed on six labels. It has six and a `leaving:` parameter; pass 1 stays exactly as before, and land keeps its part after it.
- Sidecar's version checks overwrite each other, so version 5 is checked last; otherwise a Plants edit with Dehaze would have saved as 4 (`filesWithPartsSayFive`).
- The two-slot storage in `Found` (drawn, preview, full, `releaseFull`) grows to six.
- Stated openly: sky and water take precedence over the parts, the masks add up to at most 1 rather than never overlapping, and Land still covers the parts, so a Plants edit adds to Auto's Land edit.
- The time limit names the median and the worst case, with the model already downloaded. Measuring then moved the parts to a lazy `findParts`.
- Exact SF Symbol names, the files the `kind` and `gradient` switches live in, clamped `partShare` inputs, the new masks in `HardeningTests`, and `Photo.mask`'s doc comment.

## Deferred

- **People:** Vision's person instance masks would give every person exactly, but Subject already covers people in most photos. Only if asked.
- **Auto recipes** for the new parts (greener plants, calmer buildings): they change Auto's look on every landscape, so they need their own tuning by eye.
- **Tap a part** on the canvas to make its edit.
- **Naming parts DETR has no label for** (Foundation Models, Phase 31).
