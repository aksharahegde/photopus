# Photopus

A native photo editor for Apple Silicon Macs that edits parts of a photo separately, and never changes the original file.

Pick the subject, paint an area or drag a gradient, and give each one its own light and colour. Everything runs on your Mac: no account, no uploads.

> **Status: 0.9.** It works, but few people have used it yet. There is no download so far, so you build it yourself.

## What it does

- **Local edits.** Subject, background, brush, linear and radial gradients. Use as many as you like, each with its own adjustments and opacity.
- **Light, colour and detail.** Exposure to blacks, temperature to vibrance, colour wheels for shadows, midtones and highlights, clarity and sharpening.
- **Lens blur.** Click what should be in focus and a depth model works out the rest, or place a radial or linear focus area yourself.
- **Black & white, vignette and crop.** Five black & white styles with a channel mix, and straightening up to 45°.
- **HDR.** Opens HDR photos, shows them in HDR on screens that can, and exports files that look right on both kinds of screen.
- **Export.** JPEG, HEIF, PNG and 16-bit TIFF, in Display P3 or sRGB. The location is left out unless you ask for it.

It opens JPEG, HEIF, PNG, TIFF, WebP and other common formats, and RAW files from cameras that macOS supports.

## What it needs

- A Mac with Apple Silicon (M1 or newer). Intel Macs are not supported.
- macOS 27 or newer.

## Build it

You need Xcode 27.3, the version it is developed with.

```sh
git clone https://github.com/aksharahegde/photopus.git
cd photopus
xcodebuild -downloadComponent MetalToolchain   # Apple's shader compiler, once per Mac
./scripts/get-model.sh                         # the depth model, 50 MB
open Photopus.xcodeproj
```

Press Run in Xcode. Without the depth model the app still works, except for automatic focus in Lens Blur.

To make a DMG you can install from, run `./scripts/package.sh`. It ends up in `build/`.

The app is not notarised, because that needs a paid Apple Developer membership. If you give the DMG to someone else, macOS blocks the app the first time. The Read Me inside the DMG explains [how to open it](scripts/Read%20Me%20First.txt).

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

SwiftUI for the window, Core Image and Metal for the picture, Apple's Vision for subject masks and Core ML for depth. There are no package dependencies.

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

[MIT](LICENSE). The depth model, [Depth Anything V2 Small](https://huggingface.co/apple/coreml-depth-anything-v2-small), is not part of this repository and has its own licence, Apache 2.0.
