# Phase 13: Auto

**Goal:** one click looks at the photo and makes the edits it needs, as ordinary edits you can change, switch off or undo.

In progress: Steps 1 to 5 are built, and the look is being judged on more photos. The research, tests and sources behind it are in [auto-edit-research.md](../auto-edit-research.md). [plan.md](../plan.md) keeps the summary.

## What you will see

- An **Auto** button in the toolbar, and Image > Auto in the menu bar.
- One click, no window and no questions. The button shows a spinner while it works.
- New rows in the edit list, such as **Background** and **Subject**, or **Sky**, **Water** and **Land**. Lens Blur and Vignette switch on in Effects if they help.
- One Undo removes all of it. Hold `M` to compare, as today.
- A photo that is already fine hardly changes. If nothing needs changing, a short message says so.

## The design

```text
Photo ──► AutoLook ──► AutoFacts ──► AutoEdit.plan ──► EditDocumentState ──► one undo step
          masks,        a few         rules, no
          depth, faces  numbers       images
```

`AutoFacts` is a small struct of numbers. `AutoEdit.plan` turns those numbers and the current edits into new edits. It never touches an image, so every rule can be tested in a line or two.

### Decisions

| Question | Decision | Why |
|---|---|---|
| Rules or an AI model for the values? | Rules | In the test, Apple's language model wanted to brighten all 11 photos |
| Which photo is measured? | Always the unedited SDR one, like the masks | The same photo always gives the same answer |
| You already made edits | Keep them. Auto only fills settings that are still at zero, and only switches on an effect that was never used. If you already have a Subject edit, it adds no second one, and the same goes for every other area | Never overwrite your work |
| Auto pressed twice | Its own list edits are replaced, never doubled, even if you changed them since. Undo brings your changes back. If nothing would change, no undo step is made | Each of its edits is marked as Auto's in the saved file. A duplicate is not: it is yours |
| When does it start working? | On the click, not when a photo opens | Most photos are opened without wanting Auto |
| Crop tab | Auto is disabled there | The vignette is hidden in that tab, so you would not see the whole result |
| Crop, straighten, black & white | Never automatic | They are choices about the picture, not corrections |

### Rules for the kind of photo

The first match wins.

| Kind | When | What it gets |
|---|---|---|
| Portrait | A subject over 2% of the photo, and a face or person | Background, Subject, maybe Lens Blur, Vignette |
| Subject | A subject over 2%, and sky plus water under 35% | The same, with clarity on the subject |
| Landscape | Sky plus water over 10%, or mostly mountains, trees, grass, sand or snow | Sky, Water, Land, Vignette. With only one usable area: a two-tone grade on Global |
| Other | Anything else | Light only |

The starting values for each are in the research, section 5.3. They are where tuning starts, not the finished look.

### When lens blur is added

All of these must be true:

- There is **exactly one** subject. Lens blur keeps only the subject at the focus point sharp, so in a group it would blur everyone else.
- The subject is clearly nearer than the background (depth difference over 0.2).
- The background is not already soft (at least half as sharp as the subject).

## Order of work

Steps 1 to 3 give a working Auto for portraits and subjects, with no new model and no larger download. Landscapes follow in 4 and 5.

### Step 1. Masks without squares
Useful even if Auto is never finished.
- [x] First a test that fails on the old code: a mask edge across a very smooth gradient, compared with the same mask worked out in 32-bit. The old code was up to 82% wrong, the new one 0.05%.
- [x] `Renderer.bake` works in 32-bit when asked (`precise`), and is used wherever `SubjectMask.refine` is baked. The finished mask stays 16-bit, so it takes no more memory.
- [x] Measure before and after (debug build): refining one mask takes 4.4 ms instead of 3.0 at preview size, 6.7 instead of 4.8 at 12 MP, and 21 instead of 16 at 50 MP. That happens once per photo and size.
- [x] Lens blur refines on every step while Falloff is dragged, which went from 17 to 20 ms a frame. So a drag stays in 16-bit, back at 17 ms, and the exact edges come when it ends.

### Step 2. Look and decide
- [x] New `Model/AutoEdit.swift`: `AutoFacts`, the kind of photo, and `plan`. Light, portrait and subject only.
- [x] New `Masks/AutoLook.swift`: collects the facts. It reuses `photo.subject` and `photo.depth`, adds Vision's face and person requests, and measures brightness and sharpness on a small copy.
- [x] `SubjectMask` says how many subjects it found.
- [x] Scale the whole background treatment, and the vignette, by the size of the subject.
- [x] No clarity on people, and no value beyond the limits in the research, section 5.4.
- [x] A test that writes before/after pairs of the real photos, for judging by eye, when `PHOTOPUS_AUTO_PAIRS` names a folder. Like the photos, that folder must be outside Documents.

**First look** (11 phone photos and one RAW, by eye, small)
- The flower stands out clearly. It is the only photo that gets lens blur, as intended.
- The three portraits change very little. The close one gets a slightly greyer background, which is not clearly better.
- The boats and the houseboat count as a subject and get a duller sky and water. They need the landscape rule from Step 4.
- A dark RAW photo of an aurora is brightened gently, without losing the night.
- Looking takes 0.2 to 0.7 s in a debug build. Not measured in a release build yet.

**Portraits made stronger** (after Step 3, by eye on the three portraits, so still to be judged on more)
- The background gets darker (−0.75) but keeps its colour (−4). Before, it lost colour instead and looked grey.
- A small person now gets at least half of the treatment, not a quarter. The vignette is −28.
- The person is always lifted a little (0.1 to 0.3). More than that left a pale rim around hair, and more vibrance took the texture out of a bright dress. Both only show at 100%, so check there when tuning.
- Things that are not people keep the old values.
- **Bright backgrounds are left alone** (added when the photos for the blind comparison showed it). Studio walls and white skies turned a dirty grey. The background edit, the vignette and any darkening of the whole photo now fade out as the background gets brighter, from 1.0 to 1.8 stops above middle grey, measured where a quarter of it is brighter. Of 54 photos, 10 changed: 5 were clearly spoiled before, and none looks worse now.

### Step 3. The button
- [x] `Editor.auto()`: look in the background, then apply with one `change("Auto")`, so the menu says "Undo Auto".
- [x] While it works: a spinner, and a second click does nothing. If the photo is closed or replaced, drop the result. If you are dragging a slider or painting, wait until you let go.
- [x] Apply to the edits as they are **when it finishes**, not as they were at the click.
- [x] Mark Auto's edits in the saved file with an optional field (`isAuto`). Older files open as before.
- [x] Toolbar button and menu command, both with a label for VoiceOver. It fits at the smallest window size.
- [x] Check what people see who already customised their toolbar. The menu command is there either way.
- [x] Select Global afterwards, so no mask covers the result.
- [x] If the depth model is missing: everything except lens blur.

**Stop here and judge** (see "How to judge it"). If people prefer the original, fix the look before building landscapes.

### Step 4. Sky, water and land
- [x] Compare Apple's DETR model in 16-bit (86 MB) with its 8-bit version on the test photos. Take the smaller one if the areas look the same. **Taken: the 43 MB 8-bit palette version.** It differs from the 86 MB one on under 0.5% of the picture, and on 2.3% of the beach photo. The other 8-bit version and the 6-bit one (32 MB) differ by up to 3.7%.
- [x] `get-model.sh` downloads it too, with a fixed version and checksums. `package.sh` checks that it is in the app, and `Credits.rtf` names it.
- [x] New `Masks/AreaMasks.swift`, built like `DepthMap`: runs once per photo, on the graphics chip, and keeps the small masks. Islands under 0.5% of the photo join the area around them.
- [x] `Mask` gets `sky`, `water` and `land`. Land is everything that is neither sky nor water.
- [x] Teach the rest of the app about them:
  - `Photo.mask`, `Mask.checked`, `Mask.gradient`, `Outline.kind`, titles and symbols, `MaskHandles`.
  - `findWhatIsNeeded`, or an export right after opening would leave the edits out.
  - Every kept picture (`Below`, `FinishedKey`, `LayersKey`) remembers everything found so far, in one value (`Photo.Known`). Otherwise the window keeps showing a picture without them.
  - The recent photos on the welcome screen.
- [x] Reopening a photo with a Sky edit finds the areas again, with the same spinner and "not found" message that Subject has.
- [x] Add Edit offers **Sky** and **Water** by hand. Land only comes from Auto.
- [x] Saved files: write version 2 **only if** an edit uses one of the new masks. Version 0.9 then says "made with a newer version" for those photos and still opens all others. Without this it would call the file damaged.

**What it finds** (12 test photos)
- Sky and water are right in all photos that have them, with clean edges along hills, boats and tree trunks. No false finds over 1% in the others.
- It misses part of the white surf on a beach, and some water between branches. That comes from the model. Fix it by hand with a brush, for now.
- Finding takes 0.2 to 0.3 s in a debug build, once per photo, and only when an edit needs it.

### Step 5. Landscapes
- [x] The three-tone recipe: sky, water and land.
- [x] The two-tone recipe on Global: warm highlights, cool shadows.
- [x] Tell blue sky, cloud and sunset apart by the colour inside the sky mask. Blue gets deeper, cloud gets contrast, and a sunset gets warmer, never bluer.
- [x] Fix the known weakness first: a darker sky looked dull. Try less darkening and more vibrance.
- [x] Look along every skyline at 100% for pale rims. If there are any, reduce the difference between neighbouring areas.

**What came out** (7 landscapes, by eye)
- Of three strengths the middle one won. Little darkening (−0.2) and a lot of vibrance (+30) make a blue sky richer. The values from the research made it duller, and stronger ones pushed it towards cyan.
- The boats and the houseboat now count as part of the landscape. Portraits, the flower and the night RAW are exactly as before.
- Skylines at 100% are clean, apart from a faint glow beside the houseboat. Small patches of sky between leaves stay pale, because the model does not see them.
- A night sky gets no edit of its own: more contrast would mostly bring out noise.
- **Not judged by eye:** cloud, sunset, night, and forests or mountains without sky. The rules are tested, but none of the test photos is one of these.

### Step 6. Finish
- [x] Measure: a click with models loaded, the first click after starting the app, and the first ever.
- [x] Memory with all three models, after 20 large photos.
- [x] Update prd.md §3 and §4, design.md §8, §9.3, §11.4 and §12, the readme, `Read Me First.txt` if the size changes much, and the changelog.

**Measured** on this Mac with the Release app, from the click until the edits are in the document. Drawing them comes on top and was not timed.

| Click | Time |
|---|---|
| Models loaded, 50-megapixel photos | 0.20 to 0.26 s |
| First after starting the app | 0.35 s |
| First ever | 4.6 s, measured once |

- **First ever:** macOS prepares the models for this Mac and keeps the result. A new copy of the app had to do it again, so an update may too; that was not tested. The models are **not** loaded in advance: that would cost everyone memory, including people who never click Auto, to save one wait. The button shows a spinner meanwhile.
- **Memory,** opening, editing and closing 20 photos of 50 megapixels one after another: 0.6 to 0.7 GB before each click, with no growth from the 3rd photo to the 20th. 0.5 GB with all photos closed. The highest moment was 2.1 GB.
- **A trap when measuring:** an app started by a script and never brought to the front is slowed down by macOS after about 20 seconds, and clicks then take 0.4 to 0.6 s. The times above are from a run where the app asked macOS not to do that.

## Tests

**Rules** (fast, no photos)
- [x] Each kind of photo is recognised from its numbers, including values just either side of every limit.
- [x] A well-exposed photo gets no exposure change.
- [x] Two people: no lens blur. A soft background: no lens blur. No depth: no lens blur.
- [x] People never get clarity.
- [x] Whatever the numbers, including zero, enormous and not-a-number, every result already lies within the app's limits: `plan == plan.checked`.

**Editor**
- [x] One undo returns exactly the earlier edits, and redo brings Auto back.
- [x] Pressing Auto twice gives the same result as once, keeps the same ids, and adds no second undo step.
- [x] Your own exposure, vignette and Subject edit survive.
- [x] Closing the photo while Auto works changes nothing.

**Masks and files**
- [x] The smooth gradient from Step 1.
- [x] Sky, water and land add up to the whole photo.
- [x] Preview and export match with area edits. A Sky edit also shows after reopening, and in an export made right away.
- [x] A file with a Sky edit is version 2, one without is version 1, and old files still open.
- [x] The random edits in `HardeningTests` include the new masks.

## How to judge it

- **Photos:** at least 20 portraits and subjects before Step 4, and 30 landscapes before Step 6. The 11 test photos are all daytime phone JPEGs. Still needed: people with different skin tones, groups, backlight, indoor and night light, sunset, mountains without sky, RAW and HDR.
- **Method:** before and after side by side, in random order, without labels. For each pair: A, B or no difference.
- **Count two things:** how often Auto is preferred, and how often it made the photo **worse**.
- **By two or three people besides us,** if possible the same ones who test Phase 9.

The photos and results stay out of the repository, because it is public.

**How to run it**
1. `./scripts/compare.sh make <folder with photos> <page.html>` makes one page that holds all the pairs. It works without internet. Keep it outside the repository.
2. Send the page to each person. The order, and which side is the edited one, are different for everyone. At the end they save a small text file and send it back.
3. `./scripts/compare.sh count answers-*.txt` adds the answers up, for all photos, per kind and per person. It says whether the goal is reached and lists the photos where the original won.

The page shows both versions in SDR at up to 1800 pixels, without the photo's own metadata such as the location.

## Risks

| Risk | Early sign | Fallback |
|---|---|---|
| The look is too weak to notice, or everything looks the same | Many "no difference" answers, or teal in every photo | Tune one kind at a time. Ship only the kinds that pass |
| Skin gets an odd colour | Portraits judged worse | Take temperature off the Subject edit |
| Water and sky are outlined badly | Borders in surf or mist | Two-tone grade on Global, which needs no masks |
| The download grows too much | 8-bit does not hold up | Ship portraits only, or make landscapes a separate download |
| The first click takes several seconds | About 4 s the first time ever in the prototype | Load the models quietly once the photo is on screen |
| A new mask is forgotten in one place | It shows on the canvas but not in the export | The compiler finds most places. The tests above cover the kept pictures |

## Not in this phase

- **An Amount slider.** The Opacity slider already weakens each list edit. It would be the first thing to add if testers often say "nice, but too much".
- **Apple's language model.** It adds more than a second and needs Apple Intelligence. Only if the rules confuse scenes such as food, night or sunset.
- **Training our own model**, and anything that sends a photo elsewhere.
- **Auto for many photos at once.** There is no batch editing at all yet.

## Done when

- One click gives a finished result in under half a second on this Mac, once the models are loaded.
- In the blind comparison, people prefer Auto to the original in at least 6 of 10 photos, and find it worse in at most 1 of 10.
- Every change Auto makes is visible in the inspector, and one undo removes all of it.
- All tests pass, and nothing leaves the Mac.

## For you to decide

Each has a default, so none of them holds up Step 1.

1. **Download size.** Is up to 86 MB more acceptable for landscapes? *Default: yes, or the 8-bit version if it is good enough.*
2. **Release.** Portraits first in one version and landscapes in the next, or both together? *Default: after 1.0, both together.* **Decided: both together in 0.10,** before the blind comparison. Its results go into a later version.
3. **Test photos.** Can you collect the missing kinds listed above? *Default: I look for public domain photos.*
