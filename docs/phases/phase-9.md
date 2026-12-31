# Phase 9: Hardening and release

**Goal:** a version you can hand to another person, without a paid Apple Developer membership.

This is the working checklist. [plan.md](../plan.md) keeps the summary, [design.md](../design.md) §14 to §16 has the accessibility rules, icon and review list.

## What we already know

**Checked for this plan**, on this Mac (M4, 16 GB, macOS 27.3):

| Question | Answer |
|---|---|
| Does a release build work? | It builds without code warnings: 51 MB, of which 48 MB is the depth model. It has not been run yet. |
| Can it be shared as it is? | Yes, but macOS blocks it at first. See below. |
| Are there open crashes? | None known. This Mac has nine crash reports, all from tests during development. Seven have not come back since the code or test was fixed. The other two are one of our own mouse tests reading a stroke that was not there, in a single run. |
| How slow is panning at 100% with four heavy edits? | 51 to 58 ms per frame, about 18 fps. Drawing from a kept finished picture takes **1 ms**. Making that picture takes 134 ms at 12 MP, 201 at 25 and 368 at 50. |
| Do edits hold 60 fps at 25 and 50 MP? | At Fit yes: 14 ms for the whole photo, 9 ms for the last of four heavy edits. |
| Is the icon there? | No, only an empty slot. Icon Composer is installed with Xcode. |
| Reduce Motion, Increase Contrast | Already handled for zoom, crop, the mask fade, the focus frame and handles. Not tried on screen. |

## Sharing without a membership

Without a membership the app cannot be checked ("notarised") by Apple. What that means:

- **It is free and allowed**, and the app works the same.
- **The first start takes extra steps.** macOS says it cannot verify the app. The person then opens System Settings > Privacy & Security, clicks **Open Anyway**, and confirms with their password. Once per download. [Apple describes this](https://support.apple.com/en-us/102445), and I found no separate description for macOS 26 or 27, so Step 6 tries it.
- **Some people will stop there**, and managed work Macs may not allow it at all.
- **Homebrew's main list is not an option.** It announced that apps like this are disabled from [September 2026](https://brew.sh/2025/11/12/homebrew-5.0.0).
- **It can be added later.** With a membership (about 99 US dollars a year), only signing and one upload step change. The app stays the same.

## Decisions

| Topic | Decision | Why |
|---|---|---|
| Sharing | A DMG with the app, a link to Applications and a short "Read Me First" with the steps above | Works without a membership, and nobody is surprised |
| Signing | A local signature without identity ("ad hoc") | Apple Silicon needs at least that |
| Version | 1.0 only after others have tried it. Until then 0.9. | |
| Panning | Keep the finished picture while zoomed in, and draw from it until something changes | 1 ms instead of 55 |
| Memory for that | Up to 400 MB at 50 MP, freed at Fit | The full-size photo already works this way |
| Updates | No automatic updates | A new DMG is enough for a few people |
| Crash reports | Nothing is sent. macOS keeps them on the person's Mac, and the Read Me says where. | Privacy, and no server |
| New features | None | |

## Order of work

### Step 1. Speed
- [x] Panning and zooming: make the finished picture in the background once the view rests, and use it until an edit changes. Until it is ready, pan as now.
- [x] Changing an edit drops it at once. No old picture may ever show.
- [x] Exposure of the whole photo with lens blur on: 31 to 34 ms now. Try a smaller picture while dragging.
- [x] Vignette and Black & White at 100%: 22 to 25 ms now. The kept picture below them should help.
- [x] Measure every slider at 12, 25 and 50 MP and on the RAW file, in a release build, and write down what still misses 60 fps.

### Step 2. Stability
- [x] A test that makes thousands of random edits, undos, tab changes and exports, and checks that nothing breaks and every state saves and reopens.
- [x] Open, edit and export 20 large photos in a row. Memory must come back down.
- [x] Kill the app in the middle of editing. Everything up to the last finished change must be there on reopening.
- [x] Unusual photos: tiny, very wide, greyscale, CMYK, transparent PNG, animated GIF, 16-bit TIFF. Each opens properly or gives a clear message.
- [x] Guard the mouse test that failed once.

### Step 3. Accessibility
- [x] Every control has a name. Checked in the source instead of by a test, because SwiftUI only fills in names while VoiceOver or a similar tool is connected. Two gaps fixed.
- [ ] Everything except painting works from the keyboard, in the order toolbar, canvas, inspector.
- [ ] Try Reduce Transparency, Increase Contrast and Reduce Motion on each tab.
- [x] The canvas capsule gets a border with Increase Contrast.

### Step 4. Icon
- [x] Three simple drafts from the idea in design §15, an octopus made of aperture blades. Chosen: B, the octopus with an aperture for a face.
- [x] Build it in layers for Icon Composer, and check default, dark, clear and tinted, down to 16 pt.

### Step 5. Last look
- [ ] Go through design §16 on every screen, at the smallest and full window size, at 270, 300 and 360 pt inspector width, and with another accent colour.
- [x] Every command in the menu bar, every symbol button with a tooltip, all texts in the right case.
- [ ] Welcome screen, slow loading and every message in design §11.4.
- [x] About window: version, and the depth model's licence.

### Step 6. Package
- [x] One script: build, sign, check the signature, make the DMG.
- [x] Remove the debugging permission that Xcode adds to local builds.
- [x] Stop the script if the depth model is missing, or Auto focus would silently not work.
- [ ] Install from the DMG on this Mac with a download mark, and go through the first start as a stranger would.
- [x] Read Me First: how to open it, where edits are stored, what it needs (Apple Silicon, macOS version).

### Step 7. Other people and other Macs
- [ ] Your own list below.
- [ ] Two or three people edit their own photos while you watch. Write down where they stop or ask.
- [ ] Fix what blocks them. Put wishes on a list for later.
- [ ] Set version 1.0.

## Your list

Everything from Phases 3 to 8 that only you can judge, in one session of about half an hour. Say what feels wrong, and I fix it.

**Editing**
- [ ] Sliders, wheels, zoom and pan feel right.
- [ ] An unedited photo looks the same in Photopus and Preview.
- [ ] Hair looks natural when Subject and Background are edited in opposite directions.
- [ ] Handles are easy to grab, and the red overlay is clear.
- [ ] Painting feels immediate with mouse and trackpad.

**Effects and crop**
- [ ] Lens blur looks like a real lens, and a click focuses on what you meant.
- [ ] You would use the five black & white styles.
- [ ] The vignette looks right at full strength, both ways.
- [ ] Cropping feels like Photos, including the pointer and the animation.

**Export**
- [ ] The same photo in four formats, in Preview, Photos and a browser.
- [ ] An HDR JPEG on your phone, next to the original.
- [ ] The save panel, and quitting during an export.

**First start**
- [ ] Copy the DMG to yourself through a download or AirDrop, and follow the Read Me.
- [ ] Tab through the window. Try Reduce Transparency, Increase Contrast, Reduce Motion, another accent colour, and the narrowest and widest inspector.

**Glass and VoiceOver**
- [ ] The toolbar and capsule beside Photos.
- [ ] Five minutes with VoiceOver (`⌘F5`).

**Photos that would help:** a night scene with small lights, and a group of three or more people.

## Tests

- [x] The kept picture is identical to a freshly drawn one, for every kind of edit, zoom and crop.
- [x] Changing, undoing or switching anything never shows an old picture.
- [x] The random test passes with several fixed starting numbers, so a failure can be repeated.
- [x] No control without a name. Checked in the source, see Step 3.
- [x] Unusual photos open or explain themselves.
- [x] All earlier tests, and idle GPU use still zero.

## Done when

- Every point in PRD §7 is measured, and met or written down as a known limit.
- A person who has never seen the app installs it from the DMG with only the Read Me.
- No crash and no lost edit during outside testing.

## Decided

1. **macOS 27 or newer.** The app has only ever run on 27, so it promises nothing untested.
2. **Sharing:** send the DMG directly first. A public page would also need a licence and a decision on whether the code is public.

## Results

Release build on this Mac (M4, 16 GB). Times are per frame while dragging. 60 fps needs under 16.7 ms.

| Slowest slider | At Fit | At 100% |
|---|---|---|
| 12 to 50 MP, whole photo only | 4 ms | 2 ms |
| 12 to 50 MP, four heavy edits | 14 ms | 11 ms |
| RAW, four heavy edits | 11 ms | 9 ms |

- **Panning** at 100% with four heavy edits: 51 to 58 ms before, about 1 ms now.
- **20 large photos in a row:** about 4 to 5 GB while exporting, 262 MB five seconds after the last.
- **Random use:** 6,000 random steps from four fixed starts, no failure.
- **Force-quit** 0.1 s after an edit: the edit was there.
- **Package:** a 50 MB DMG in 20 seconds with `scripts/package.sh`. The packaged app opens a photo, reads its edits, then uses no graphics time at all, and quits cleanly.
- **Download mark:** macOS rejects the app, as expected without notarising. The clicks for Open Anyway were not tried, because that needs you at the screen.
- **137 tests pass.**

**Known limits**
- Exposure of the whole photo with lens blur on: 22 to 27 ms (about 40 fps) in a debug build.
- Vignette and Black & White at 100% on a lightly edited photo: 21 to 26 ms, the same.
- Tab order, the accessibility settings, inspector widths and other accent colours could not be checked without seeing the screen. They are on your list.

## Left for later, on purpose

| Item | When |
|---|---|
| Notarising | With a membership |
| Automatic updates | When more than a handful of people use it |
| Copying edits, histogram, turning by 90° | After 1.0, as decided. Outside testing will show which comes first. |

## Risks

| Risk | Early sign | Fallback |
|---|---|---|
| The first start puts people off | Step 7 | Help them in person, or get a membership |
| The first start works differently on another macOS version | Step 6, and the first outside person | Correct the Read Me |
| The kept picture shows something outdated | Its tests | Use it only while panning |
| Exposure with blur stays at 30 fps | Step 1 | Accept, and write it down |
| Testers find a real problem in the editing itself | Step 7 | Fix it before 1.0. There is no deadline. |
