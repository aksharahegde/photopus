# Photopus

**The Snapseed alternative I couldn't find for the Mac.**

I wanted what Snapseed does on a phone: open a photo, brighten just the face, blur the background, go black & white, done. I couldn't find that for the Mac, so I built it.

Photopus is a native Mac app, free and open source. Make as many local edits as you like, on RAW and HDR photos too, and come back to change them later. There is no account, nothing leaves your Mac, and your original photo is never touched.

![Photopus with a photo of a fox. The fox is brightened and the background darkened, each as its own edit in the list on the right.](docs/screenshot.png)

<sub>Photo: Alaska Region U.S. Fish & Wildlife Service, public domain</sub>

> **Status: 1.7.2.** **[Download the DMG](https://github.com/aksharahegde/photopus/releases/latest)**, or [build it yourself](#build-it).

## What it does

| | You can | How it works |
|:-:|---|---|
| 🪄 | **Start with one click** | Auto looks at the photo and makes the edits it needs, from the light to a colour cast. It cleans up noise, clears haze, lifts a face in shadow, keeps snow bright and night dark, and learns from how you change its edits. Set how strong it is with one slider. They are ordinary edits, so change what you like, or undo them all at once. |
| 🎯 | **Edit just one part** | Pick the subject, background, sky or water in one click, paint an area, or drag a gradient. Each gets its own look. |
| ☀️ | **Fix the light** | Exposure, contrast, highlights, shadows, whites and blacks. |
| 🎨 | **Shape the colour** | Temperature, tint, saturation and vibrance, plus colour wheels for shadows, midtones and highlights. |
| 🔍 | **Bring out detail** | Clarity, dehaze, sharpening and noise reduction, on the whole photo or only where you want it. |
| 📷 | **Blur the background** | Click what should stay sharp. Photopus works out the depth, or you place the focus area yourself. |
| 🖼️ | **Try a look** | Vivid, Dramatic, Teal & Orange, Film, Moody and more, each shown on your photo. One click, then set how strong it is. It only moves the sliders, so you can change anything after. |
| 🎞️ | **Go black & white** | Five styles, from clean to noir to sepia, with a red, green and blue mix to adjust. |
| ✂️ | **Crop and straighten** | Common shapes from square to 16:9, or any shape you like. Auto levels a tilted horizon and suggests a crop by the rule of thirds. |
| 🔦 | **Add a vignette** | Darken or lighten the edges. It stays centred after you crop. |
| ✨ | **Keep the HDR** | Open, edit and export HDR photos that also look right on ordinary screens. |
| ↩️ | **Change your mind** | Undo any step, compare before and after side by side or hold `M` to see the original, and pick up where you left off next time. |
| 📋 | **Edit a whole shoot** | Copy the edits from one photo and paste them onto the next, step through a folder with `⌘[` and `⌘]`, and save a look as your own preset. |
| 📊 | **See the tones** | A histogram that follows your edits, and Show Clipping to see where the photo is pure black or white. |

**Opens** JPEG, HEIF, PNG, TIFF, WebP and more, and RAW from cameras that macOS supports.

**Exports** JPEG, HEIF, PNG and 16-bit TIFF, in Display P3 or sRGB. The location is left out unless you ask for it.

## What it needs

- A Mac with Apple Silicon (M1 or newer). Intel Macs are not supported.
- macOS 27 or newer.

## Install it

1. Download the DMG from [Releases](https://github.com/aksharahegde/photopus/releases/latest), open it, and drag Photopus to Applications.
2. Open Photopus. macOS says it cannot verify the app. Click **Done**.
3. Go to System Settings > Privacy & Security, scroll down to Security, click **Open Anyway** and enter your password.

macOS asks because the app is not notarised, which needs a paid Apple Developer membership. You only do this once per version.

## Build it

You need Xcode 27.3, the version it is developed with.

```sh
git clone https://github.com/aksharahegde/photopus.git
cd photopus
xcodebuild -downloadComponent MetalToolchain   # Apple's shader compiler, once per Mac
./scripts/get-model.sh                         # the depth and area models, 93 MB
open Photopus.xcodeproj
```

Press Run in Xcode. Without the models the app still works, except for automatic focus in Lens Blur and the Sky, Water, Plants, Buildings and Ground masks.

To make a DMG you can install from, run `./scripts/package.sh`. It ends up in `build/`.

## Keys worth knowing

| Key | What it does |
|---|---|
| `M` or `Space`, held | Show the original. With a brush selected, `Space` moves the photo instead |
| `Z` | Switch between the whole photo and 100% |
| `A` `E` `C` | Adjust, Effects, Crop |
| `B` | New brush. `[` and `]` change its size, `Option` erases |
| `O` | Show the mask |
| `⇧⌘E` | Export |

Double-click a slider to reset it.

## Where your edits are

In `~/Library/Application Support/Photopus/Edits`, one small JSON file per photo. Nothing is written next to your photos. You can rename or move a photo, and Photopus finds its edits again.

Edits do not sync between Macs. To use the result somewhere else, export the photo.

## Describe an edit

With Apple Intelligence turned on, **Image ▸ Describe an Edit…** (⌘K) turns words such as "make the sky bluer and the trees greener" into ordinary edits. Apple's on-device model only chooses from lists (a part, a look, an amount), and Photopus turns each choice into slider values. It runs on your Mac and sees only your words, never the photo.

## AI provider (optional)

Photopus works fully without one. To scan photos with a vision model (coming in a later version), open **Photopus ▸ Settings ▸ AI**, choose Ollama, LM Studio, OpenAI, OpenRouter or any OpenAI-compatible URL, pick a vision model and press **Test**. With a local provider nothing leaves your Mac. With a remote one, the photos you scan are sent to it, and Settings says so. API keys are kept in the Keychain. Because Photopus is not signed by Apple, macOS may ask once after an update before Photopus can read a saved key.

## Known limits

- One photo per window. There is no library, batch editing or copying of edits between photos.
- No histogram, and no turning by 90°.
- PNG and TIFF are exported without HDR.
- HDR on screen is checked by tests that measure values, but has not been judged by eye on an HDR display.
- RAW support depends on the camera, because macOS does the decoding.
- A photo that is renamed *and* changed by another app starts without its edits. The old edits file is kept.
- The app does not run in Apple's sandbox. [SECURITY.md](SECURITY.md) says what it does about harmful files.
- No automatic updates.

## How it works

SwiftUI for the window, Core Image and Metal for the picture, Apple's Vision for subject masks and for the edges of the scene's parts, and Core ML for depth and for finding sky, water, plants, buildings and ground. There are no package dependencies.

The preview and the export run the same edit steps, and a test compares the two. Speed measurements, including what is still slow, are in [phase 10](docs/phases/phase-10.md).

| Read | For |
|---|---|
| [docs/prd.md](docs/prd.md) | What the app should do, and the technical decisions |
| [docs/design.md](docs/design.md) | How it should look and behave |
| [docs/plan.md](docs/plan.md) | What was built, phase by phase |
| [docs/research.md](docs/research.md) | What was tested before building |

These are working notes, written while building.

## Contributing

Bug reports and focused fixes are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). Changes in each version are in [CHANGELOG.md](CHANGELOG.md).

## Licence

[MIT](LICENSE). The two models, [Depth Anything V2 Small](https://huggingface.co/apple/coreml-depth-anything-v2-small) and [DETR ResNet-50](https://huggingface.co/apple/coreml-detr-semantic-segmentation), are not part of this repository and have their own licence, Apache 2.0.
