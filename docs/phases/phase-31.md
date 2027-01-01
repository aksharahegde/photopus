# Phase 31: Describe an edit

**Goal:** **Image ▸ Describe an Edit…** lets you type what you want, such as "make the sky bluer and the trees greener" or "darken the background a lot". Apple's on-device Foundation Models turns the words into ordinary edits: slider changes for the whole photo, and Sky, Plants, Background and other edits for the parts you named. Everything it does is one undo step, made of sliders you can move after.

Done. Built and tested; see **What building changed**, which wins where this plan and the code differ. From the backlog ("Apple's Foundation Models"). This is the use that measuring picked, see **Why**.

## Why

- **Phase 29 settled what Foundation Models shouldn't do:** judging the photo for Auto changed nothing on the test photos. And it can't place parts, because it gives no boxes.
- **What it is good at is words.** A photographer knows what they want, but not always which of 20 sliders does it, or that trees need a Plants edit. Saying it is faster than finding it.
- **Phase 30 gives it places to act.** Subject, Background, Sky, Water, Plants, Buildings and Ground are all masks the words can name.
- **It stays private and free.** The model runs on the Mac, and only the words go to it, never the photo. There is nothing to set up and no provider needed.

Measured before planning (`SystemLanguageModel.default` on this Mac, macOS 27.3):

| Approach | Result |
|---|---|
| Free slider numbers (`exposure: Double?`, `temperature: Int?` …) | **Wrong signs:** "darken the background" gave +1.0 exposure, "greener trees" −20 saturation, "black and white" +40 saturation. It also set sliders nobody asked for |
| **Named moves:** the model picks a part, one of 19 looks (`brighter`, `cooler`, `moreColour`, `recoverHighlights` …) and an amount (`aBit`, `some`, `aLot`) | **11 of 14 requests right**, 0.6 to 1.3 s each. Missed: "sunset" made the sky cooler; "warmer and a bit brighter" dropped "brighter"; "make the water pop" dropped the contrast |

So the model only picks words from lists, and Photopus turns each word into slider values. A wrong sign can't come from it.

## What changes for the user

- **Image ▸ Describe an Edit…** (⌘K), after Auto. It opens a small field over the photo, with a placeholder example.
  - Return applies and closes the field; Esc closes it.
  - Under the field, in small text: "On this Mac, with Apple Intelligence. Only your words are used."
- **While it works** (about a second), the field shows a spinner. It is then replaced by a short note of what was done, such as "Sky: cooler. Plants: more colour." The note fades, like "Auto has nothing to change".
- **Whole-photo looks** change the global sliders, adding to what is set now: a second "brighter" makes it brighter again.
- **A named part** gets its own edit:
  - it is named after the part ("Sky", or "Sky 2" if taken) and selected, so its sliders show;
  - if the photo has none of that part ("No water found"), the note says so and nothing else changes for it.
- **Black and white** turns on Black & White. If it was off, it starts from the Clean style (`monochrome.choose(.clean)`). If it was on, it keeps the style you chose. "Moody" isn't a look: the instructions map it to darker and more contrast.
- **Which edit is selected afterwards:** the last new edit, so its sliders show. For a whole-photo-only request, Global. The tab switches to Adjust, as Add Edit does.
- **Disabled on the Crop tab,** as Auto is, so a crop in progress is never left half done.
- **Typing is typing:** the field takes the keys, so a, e, c, o, h, z and b in "make the sky bluer" don't switch tabs or tools. It is a real text field in a popover, which gets key events before the menus' one-key shortcuts. A UI test types a sentence containing them.
- **When the model fails** (a guardrail, a refusal, an unsupported language, or another request still running), the note says it couldn't do that, in one line, and nothing changes. A reply with no moves shows the note "Nothing to change", as Auto does.
- **Taste:** like moving a slider by hand, a Describe step after Auto counts as your taste. "Brighter" right after Auto says Auto left it too dark. That is on purpose, and a test pins it down.
- **One undo step,** named "Describe Edit", undoes all of it.
- **When it can't be used:** the menu item stays, disabled, and its tooltip says why, from `SystemLanguageModel.default.availability`:
  - `appleIntelligenceNotEnabled`: "Turn on Apple Intelligence in System Settings to describe edits."
  - `deviceNotEligible`: "This Mac can't run Apple Intelligence."
  - `modelNotReady`: "Apple Intelligence is still downloading."
  - anything newer (`@unknown default`): "Apple Intelligence isn't available."

## Design

### The model's part

```swift
@Generable enum Part { whole, subject, background, sky, water, plants, buildings, ground }
@Generable enum Look { brighter, darker, moreContrast, lessContrast, warmer, cooler, moreMagenta, moreGreen,
                       moreColour, lessColour, liftShadows, deepenShadows, recoverHighlights, brighterHighlights,
                       blackAndWhite, sharper, softer, lessHaze, moreHaze }
@Generable enum Amount { aBit, some, aLot }
@Generable struct Move { var part: Part; var look: Look; var amount: Amount }
@Generable struct Plan { @Guide(.maximumCount(8)) var moves: [Move] }
```

- **A fresh `LanguageModelSession` for each request,** so one request can't steer the next. It uses instructions that define the parts and map common words ("too yellow" is cooler, "pop" is more colour and contrast, "sunset" is warmer, "clouds" is recover highlights).
- The instructions are tuned against the measuring list below, not by feel.
- **Greedy sampling** (`GenerationOptions(samplingMode: .greedy)`), so the same words give the same edit. The framework's default sampling is measured alongside, once.

### Photopus's part: words to sliders

One table, `DescribedEdit.values`. The amounts are about a bit 0.5×, some 1×, a lot 2× of the base step. The base steps:

| Look | Slider change |
|---|---|
| brighter / darker | exposure ±0.3 |
| more / less contrast | contrast ±15 |
| warmer / cooler | temperature ±12 |
| more magenta / more green | tint ±8 |
| more / less colour | vibrance ±15 and saturation ±8 |
| lift / deepen shadows | shadows ±20 |
| recover / brighter highlights | highlights ∓20 |
| sharper / softer | clarity ±12; sharper on the whole photo also adds sharpening 20 × the amount |
| less / more haze | dehaze ±15, on parts too: a local Dehaze is a slider people can already set. Only Auto keeps it off local edits |
| black and white | Black & White on (Clean). Whole photo only; for a part it becomes less colour, a lot |

- Values add to the current ones, then `EditDocumentState.checked` clamps them: exposure to ±5, sharpening to 0…100, the rest to ±100.
- Moves for the same part join into one edit.
- `whole` goes to the global sliders; anything else to a new `LocalEdit(mask:)`, named by `freeName`. That moves from a private `Editor` method to `EditDocumentState.freeName(_:)`, so the pure `apply` can use it.
- **Which parts exist** is decided after finding them. First `describe` awaits the subject (for subject and background), `areas.find` (for sky and water) and `areas.findParts` (for plants, buildings and ground), only for the parts the moves name. Then it checks each with `search(for:)`. Otherwise every Sky request on a freshly opened photo would say "No sky found", because shares read 0 until the areas are found.

### Where the code goes

```text
Photopus/AI/DescribedEdit.swift   @Generable types, instructions, availability, ask(_:) → [Move], apply(_:to:) → state + note
Photopus/Model/EditorDescribe.swift   describe(_:): runs it, one change("Describe Edit"), the note
Photopus/UI/DescribeField.swift   the field, spinner and note over the canvas
Photopus/App/PhotopusApp.swift    the menu item, ⌘K, disabled with a reason
```

- `apply` is a pure function `(moves, state, which parts exist) → (state, selection, note)`. All of its logic is tested without the model.
- Nothing from this phase is saved except the ordinary edits it makes. No schema change.

## Measuring

A list of 40 requests, each with the moves it should give, in `PhotopusTests/DescribeTests.swift`:
- the 14 above;
- about 26 more, covering every look and every part, with phrasings such as "too dark", "more drama", "tone down the sky", "her face is too red".

A request counts as right when every expected part-and-look is there with the right direction, and at most one extra move is added (an extra part counts as one). The amount may be off by one level.

- **First, a baseline:** the 14 requests measured above, again with greedy sampling, before tuning.
- **Pass:** at least 32 of 40 (80%) with greedy sampling, and no wrong direction on a whole-photo brighter/darker, warmer/cooler or more/less colour.
- **Below the bar** after tuning the instructions: drop the looks that miss most from the list, and measure again. If it still misses, the phase doesn't ship, and what was learned goes in this doc.
- **Time:** reported. The field's spinner covers it.
- The test only runs where the model is available, so CI and Macs without Apple Intelligence skip it. It prints each miss, for tuning the instructions.

## Tests

- **`apply`:**
  - every look for `whole` and for a part;
  - amounts scale;
  - moves for one part join;
  - a missing part gives its note and no edit;
  - values clamp;
  - black and white is whole only;
  - the names "Sky", "Sky 2".
- **Editor:**
  - one undo step;
  - disabled on Crop;
  - a Describe step after Auto is learned as taste;
  - typing a sentence with a, e, c, o, h, z and b into the field leaves the tab and tools alone;
  - the new edit is selected;
  - nothing happens for an empty request or one that gives no moves;
  - the note.
- **Availability:** each unavailable reason maps to its tooltip. The menu item is disabled without a photo.
- **The measuring list** above, where the model is available.

## What building changed

- **Measured:**
  - With the first instructions, 32 of 40 were right. The 14 original requests gave 11 right, the same as before.
  - One round of tuning brought it to **36 of 40**, 0.78 s each, with greedy sampling and no wrong whole-photo direction. It said moreGreen and moreMagenta only fix a colour cast; greener plants are more colour; sunset is for the whole photo; "tone down" and "house" have set meanings; and "pop" is two changes.
  - Left missing: "make the water pop" gives only more contrast; "the highlights are blown out" goes to the subject; "too green" and "too magenta" give less colour instead of a tint.
- **When Apple Intelligence can't be used,** the menu item still opens the field, and the field says why in place of the text box. A tooltip on a disabled menu item never shows on macOS.
- **The note** shares the canvas badge: `Editor.note`, shown ahead of "Nothing to change", fading after 4 s.
- **Typing is typing, checked:** a test posts "each zebra" into a text field while a menu has a, e, c, o, h, z and b as one-key shortcuts. The text gets every key, and no menu item fires. So the field needed no special handling.
- `freeName` moved to `EditDocumentState`, as planned.
- **From the code review:**
  - if Crop opens while the model works, nothing changes and the note says "Leave Crop to describe an edit";
  - ⌘K gives an open field its focus back, and the field closes when it loses focus, so a click on the photo can't leave it stuck open;
  - the request's Task holds the editor weakly, so a window closed mid-request gets nothing saved;
  - a failure note only shows on the photo it was for.
- **What the typing test doesn't cover:** it uses a plain AppKit text field, not SwiftUI's. SwiftUI's field edits through the same field editor (an `NSText`). The canvas's key monitors already leave keys alone while an `NSText` has focus.

## Deferred

- **Remembering the last requests,** as a menu of recents.
- **Local providers from Settings for the same feature.** The named-move format would work with them too, but Foundation Models needs no setup, which is the point.
- **Colour wheels and tone grades** ("teal shadows, orange highlights"): more looks, once the basic list measures well.
- **Saying what to undo** ("less than that"): it needs the last request as context, and a fresh session per request is what keeps requests from steering each other.
