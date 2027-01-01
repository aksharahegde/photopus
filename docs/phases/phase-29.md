# Phase 29: Scan with AI

**Goal:** **Image ▸ Scan with AI** sends the open photo once to the vision model set in Settings (Phase 28). From the answer, Photopus knows the photo better in two ways:
- **Scene parts:** sky and water that DETR missed get found, and sky or water that isn't really there gets dropped. Vision draws the edges either way (Phase 27).
- **Auto advice:** the model says what kind of photo it is, which scenes it shows and what the sky is like. Auto weighs that with what it measured itself.

Scanning is only ever started by the user. Without a provider, or without a scan, nothing changes.

Measured on 2 January 2027, not built: see **What measuring changed**. Builds on Phase 27 (the scene map) and Phase 28 (the provider and its client). The user chose on 1 January 2027: scene parts and Auto advice; the scan runs only when asked; any provider, with a warning when it is remote.

## Why

- DETR finds sky and water well, but it can't tell when it is wrong. The café photo's bright strip looked like a false sky, although this time it was real. DETR also misses water it doesn't recognise. A vision model judges the whole photo, with any words.
- Auto decides the kind of photo (portrait, subject, landscape, other) and its scenes (night, snow, food, sunset, document) from measurements plus Vision's classifier labels. Some photos sit on the line: a boat on a lake is "subject" or "landscape" depending on how much sky and water there is. A model that looks at the photo as a whole is a second opinion on exactly those calls.
- Measured in Phase 27: a local 9B model (`mimo-v2.6` in Ollama) named and boxed every part of the test photos, and judged correctly that the café photo has sky. It took 13 s warm and 48 s cold, so it must be something the user asks for.

## What changes for the user

- **Image ▸ Scan with AI** (⌘⇧I), after Auto in the menu.
  - Enabled when a photo is open and a provider is set.
  - With no provider, it reads **Scan with AI…** and opens Settings ▸ AI.
- **While it scans:** a small "Scanning with AI…" bar with a Cancel button sits at the top of the inspector, where Auto shows it is working. Editing carries on meanwhile, and Esc cancels.
- **The first scan with a remote provider asks first:** "Send this photo to api.openai.com? It is sent at most 1024 pixels, without location. Your edits stay on this Mac." with **Send** and **Cancel**, and a "Don't ask again for api.openai.com" checkbox. A local provider never asks.
- **When it's done:**
  - If the photo has Sky, Water or Land edits, or edits made by Auto, they update at once: Auto's edits are recalculated with the advice, as clicking Auto again does. Your own edits are never changed, except that their masks may follow better outlines.
  - A short note under the bar says what changed, for example: "Found water DETR missed. Auto now treats this as a landscape." If nothing changed: "The scan agreed with what Photopus found."
- **If it fails:** the client's message from Phase 28 ("Can't reach the provider. Is Ollama running?", "This model can't read pictures…") appears in the same place, with **Try Again**.
- **Scanned once, kept.** The answer is saved for that photo, so reopening it, exporting it, or undoing and redoing never scans again. **Scan Again** in the menu replaces it.

## Design

### The question

One request, asking for strict JSON:

```json
{
  "parts": [
    {"name": "sky", "kind": "sky", "box": [x1, y1, x2, y2], "confidence": 0.95},
    {"name": "houseboat", "kind": "other", "box": [...], "confidence": 0.9}
  ],
  "has_sky": true,
  "has_water": true,
  "photo_kind": {"value": "landscape", "confidence": 0.8},
  "scenes": {"night": 0.0, "snow": 0.0, "food": 0.0, "sunset": 0.1, "document": 0.0},
  "sky": {"value": "blue", "confidence": 0.9}
}
```

- `kind` is one of `sky, water, plants, ground, buildings, people, other`. Boxes are 0–1000 of the width and height, top-left origin: the convention Qwen-family models are trained on. They are converted to `NormalizedRect`, y up.
- `photo_kind` is one of `portrait, subject, landscape, other`. `sky` is one of `blue, cloud, sunset, night, none`.
- The prompt gives each word's meaning in one line, using Auto's own definitions ("subject: one clear subject that isn't a person, such as a flower or a boat close up").
- The photo is sent whole, not cropped, because the masks cover the whole photo. It is the unedited SDR copy, at most 1024 px, as a JPEG without metadata (`AIClient.jpeg`).

### Reading the answer

`AIScan` is a plain `Codable` struct. It is decoded leniently: missing fields become "don't know", unknown words and boxes outside 0–1000 are dropped, and confidences are clamped to 0–1. A reply with no usable field counts as "The model's answer wasn't the JSON Photopus asked for."

### Scene parts

`AreaMasks` gains `apply(scan)`. It reruns only the drawing step of Phase 27, so the DETR labels stay as they were.

| DETR | The scan | What happens |
|---|---|---|
| has sky | `has_sky: false`, confidence of no sky ≥ 0.8 | Sky dropped; its pixels become land. Same for water |
| no sky | sky part with a box, confidence ≥ 0.7 | Vision draws it from the scan's box. Kept if Vision's mask covers at least half the box and at most 1.5 times its area, so Vision doesn't grab the whole photo |
| has sky | sky part whose box has no DETR sky in it | Added the same way, as another patch (the sky in a window that DETR saw as wall) |
| otherwise | | unchanged |

- The thresholds are starting values, to be checked on the test photos (see Measuring).
- Shares (`f.sky`, `f.water`) are measured again from the new masks, so Auto sees the corrected areas.
- Parts other than sky and water (plants, buildings, people…) are kept in the scan but not used yet. They are what a later phase needs for more masks in Add Edit.

### Auto advice

`AutoFacts` gains `advice: AIScan.Advice?`. `AutoEdit` uses it in three places, and only when it is confident:

| Fact | Today | With advice |
|---|---|---|
| Scenes | `labels[...] ≥ 0.5` from Vision's classifier, plus measurements | The advice's score joins the labels as the same label names (`night_sky`, `snow`, `food`, `sunset_sunrise`, `document`), taking the larger score. A scene turns on at 0.5 from either source. Measurements still turn night on as today |
| Sky kind | from the sky's measured colour and brightness | The advice wins only at confidence ≥ 0.8 **and** when the measured colour sits near a boundary (\|skyBlue\| < 0.3). A clearly blue sky is never called a sunset |
| Kind | rules on subject, person and sky and water shares | The advice wins only at confidence ≥ 0.8 **and** only between neighbours the rules confuse: subject ↔ landscape, and other ↔ landscape. Never portrait ↔ anything: faces and people are measured, and skin rules depend on them |

So Auto's rules stay numbers in, edits out, and every use of advice gets a unit test with made-up facts.

### Kept where

- `~/Library/Application Support/Photopus/Scans/<fingerprint>.json`, next to `Edits`: the scan, the provider's host and model, and the date. It is keyed by the photo's fingerprint, like the edits, so a renamed photo keeps its scan.
- **Not in the `.photopus` edits file.** The schema doesn't change, and a file opened without the scan renders the same as before Phase 29.
- Masks and Auto read the scan when the photo opens, so the screen and exports always match, with or without a provider set now.
- "Forget AI Scans" goes in Settings ▸ AI and deletes the folder.

### Where the code goes

```text
Photopus/AI/AIScan.swift         the prompt, the Codable answer and its lenient decoding, conversion of boxes
Photopus/AI/ScanStore.swift      load / save / forget, by fingerprint
Photopus/Masks/AreaMasks.swift   apply(scan): drop or add sky and water, draw added ones with Vision from the scan's boxes
Photopus/Model/AutoEdit.swift    advice in scenes, sky kind and kind, as above
Photopus/Masks/AutoLook.swift    facts.advice from the stored scan
Photopus/Model/EditorScan.swift  scan(), cancel, the remote confirmation, state for the bar, re-running Auto's edits
Photopus/UI/…                    the bar and note in the inspector, the menu items, Forget AI Scans in Settings
```

## Measuring first

Before building the UI, a harness (`Prototypes/ai-scan.swift`, reusing `AIClient` the way Phase 28's live check did) runs the scan with `mimo-v2.6` and `bonsai-2` on all 11 test photos and records:

| Measure | Pass |
|---|---|
| Valid JSON on the first try | 11 of 11 with at least one model |
| `has_sky` / `has_water` agrees with DETR, or is right where they disagree (checked by eye) | no photo made worse |
| Boxes for sky and water overlap Vision's final masks | IoU ≥ 0.5 on most |
| `photo_kind` against Auto's kind today, by eye where they differ | right more often than wrong where they differ; never portrait ↔ other |
| Time, warm and cold | reported. The bar shows elapsed seconds past 5 s |

The thresholds in the tables above get set from this. If the models disagree with each other often, advice needs a higher confidence, or is dropped for that fact.

## What measuring changed

`Prototypes/ai-scan.swift` ran the real prompt (`AIScan.prompt`) through the app's own `AIClient` with Ollama, on the 11 test photos. Auto's facts came from the app (`AutoFacts.look`).

**Speed.** The first run took 25–135 s a photo. Ollama's OpenAI-style endpoint lets a thinking model think unless it is told not to. `reasoning_effort: "none"` stops it, for the same answers: 15–30 s a photo, cold start included. `AIClient.ask` now sends it, and leaves it out when a provider refuses it, as it already did for `response_format`. That also makes Settings' Test faster.

**The prompt.** On the first run mimo-v2.6 called a glass of water on the café table water (0.95), and bonsai-2 called the same glass food (1.0). Saying a drink is not water, and food is not just a drink, fixed both. Saying sky means open sky, not specks between leaves, didn't fix the bamboo photo.

**Answers with the final prompt:**

| Photo | DETR sky / water | mimo-v2.6 sky / water | bonsai-2 sky / water | Auto's kind | mimo's kind |
|---|---|---|---|---|---|
| flower | 0 / 0 | 0.00 / 0.00 | 0.00 / 0.00 | subject | subject 0.95 |
| tea hills | 51% / 0 | 0.99 / 0.00 | 0.99 / 0.00 | landscape | landscape 0.98 |
| beach | 0 / 30% | 0.00 / 0.98 | **0.92** / 0.98 | landscape | landscape 0.95 |
| café | 1% / 0 | **0.05** / 0.00 | **0.00** / 0.00 | portrait | subject 0.85 |
| houseboat, morning | 5% / 44% | 0.98 / 0.99 | 0.99 / 0.99 | landscape | landscape 0.98 |
| bamboo wall | 0 / 0 | **0.99** / 0.00 | **0.94** / 0.00 | portrait | portrait 0.99 |
| portrait | 0 / 0 | 0.02 / 0.00 | 0.00 / 0.00 | portrait | portrait 0.98 |
| lake through trees | 0 / 52% | 0.05 / 0.99 | 0.90 / 0.98 | landscape | landscape 0.99 |
| shore | 41% / 45% | 0.99 / 0.99 | 0.99 / 0.99 | landscape | landscape 0.98 |
| canal | 0 / 39% | 0.05 / 0.95 | 0.00 / 0.99 | landscape | landscape 0.95 |
| houseboat | 41% / 45% | 0.99 / 0.99 | 0.99 / 0.99 | landscape | landscape 0.99 |

Bold: the model is wrong, or would do harm if Photopus followed it.

- **Water:** both models agree with DETR on all 11. Nothing to correct.
- **Sky:** where mimo disagrees with DETR, it is wrong or harmful every time:
  - **Café:** DETR's 1% is a real strip of overcast sky. Dropping the sky (the veto) would lose it.
  - **Bamboo wall:** the sky shows only as specks between leaves. mimo's sky box is the whole top third, trees and roof included. Adding the sky from that box would edit leaves.
  - **Lake through trees:** a thin strip of sky at the top. DETR misses it, and so does mimo with the final prompt; only the first prompt found it.
  - bonsai-2 also claims sky on the beach, which has none.
- **Kind:** mimo agrees with Auto on 10 of 11. The 11th is the café, where it says subject for a photo of a person, and the plan never lets advice move a portrait.
- **Sky kind and scenes:** they agree with Auto on every photo (blue where there is sky; no night, snow, food, sunset or document).
- **Boxes** are rough: a "bamboo wall" box covers the whole photo. They can seed Vision for a large, clear part, but can't fix a thin one.

**So on these photos, Scan with AI as planned would change nothing useful.** Its only effects would be to lose the café's sky and risk pink leaves on the bamboo photo. DETR with Vision's edges (Phase 27) already gets every large part right. The cases left (a thin strip of sky, sky between leaves) are exactly where a 9B model and its rough boxes are weakest too. The test photos have no borderline kind, where Auto's rules and a model might usefully disagree.

**Building stops here until there are photos the scan fixes.** What stays:
- `AIClient` sends `reasoning_effort: "none"`;
- `AIScan` (the prompt and its reader) and the measuring script are kept for a later try with more photos, or with a larger model.

## Tests

- `AIScanTests`:
  - lenient decoding: a full answer, missing fields, unknown words, boxes out of range, confidences over 1, boxes with y1 > y2 swapped;
  - box conversion to `NormalizedRect`, y up;
  - the prompt asks for every field the decoder reads.
- `ScanStoreTests`: round trip by fingerprint; forgetting; a damaged file counts as no scan.
- `AreaTests`: with a made-up scan,
  - `has_sky: false` at 0.9 removes a DETR sky, and land takes it;
  - an added sky part draws through the Vision path and is refused when it floods the photo;
  - no scan means exactly today's masks.
- `AutoTests`:
  - advice turns a scene on at 0.5 and not at 0.4;
  - sky-kind advice is ignored when the measured sky is clearly blue;
  - kind advice moves subject ↔ landscape at 0.8 and never touches portrait;
  - with no advice, every existing Auto test is unchanged.
- `AITests`:
  - a scan with the provider Off sends nothing and opens Settings instead;
  - a remote provider without "Don't ask again" asks before sending;
  - cancelling mid-request leaves the edits untouched.
- By hand, with Ollama: scan the houseboat, the beach and the café. Check the note, that Auto's edits update, that reopening doesn't scan again, and that export matches the screen.

## Deferred

- **More masks in Add Edit** from the scan's other parts: Plants, Buildings, Ground, People, each drawn by Vision from the scan's boxes. The scan already keeps them. That needs menu, naming and Auto recipes, so it is a phase of its own.
- **Scanning every photo automatically** when a fast local model is set. It stays on demand until a provider answers in about a second.
- **Apple's Foundation Models** as a built-in provider, for the advice half only, since it gives no boxes.
- **Tapping a part** on the canvas to make an edit for it.
