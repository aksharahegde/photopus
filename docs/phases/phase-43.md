# Phase 43: Histogram and clipping

**Goal:** You can see where the tones fall, and which parts of the photo are pure white or pure black, while setting Whites, Blacks, Highlights and Shadows.

From the UI review of 1.6, item 1, and deferred since 1.0 (`docs/plan.md`: "Copy/paste of edits and the histogram are deferred until after v1"; PRD §1 Out of Scope v1). Whites and Blacks are hard to set without one; the HDR overlay only helps HDR photos.

## What changes for the user

- A histogram sits at the top of the Adjust tab, above the section buttons: red, green and blue curves over each other, blending to white where they agree. It follows the edits, the crop included, as they change, at most a few times a second.
- Two small triangles in its top corners light up when pixels are clipped: the left one (blue) when any are pure black, the right one (red) when any are pure white. Clicking either turns on **Show Clipping**.
- **Show Clipping** (View menu and View Options, `J`) paints pure-white areas red and pure-black areas blue on the photo. It also shows by itself while Whites or Blacks is dragged.
- View ▸ **Show Histogram** hides or shows it, remembered for every window.

## Design

| Question | Decision | Why |
|---|---|---|
| What is measured | The finished photo at the smaller drag size (`.draft`), in SDR (headroom 1), with the sRGB curve applied, over 256 bins | What a JPEG would hold and what people read histograms as. `.draft` keeps it cheap; a histogram doesn't need every pixel |
| How | `CIAreaHistogram` on the GPU, read back as 256 × 4 floats on the background context | One small read, off the main thread |
| How often | One at a time; a change during one marks it stale and it runs again when done | Follows a drag without piling up work |
| Only when seen | The view switches it on with `onAppear`, off with `onDisappear` | No cost on the Effects and Crop tabs or with it hidden |
| Clipped | Highlights: the last bin, above 0.1% of pixels in any channel. Shadows: the first bin, above 0.1% | Lightroom's indicators light for any clipping; 0.1% keeps a few specks from lighting them |
| Overlay | A colour kernel on the SDR picture: any channel ≥ 0.999 → red, all channels ≤ 0.0003 (linear, about 1/255 encoded) → blue | "Clipped" means lost in an ordinary file. The overlay uses the system red and blue at full strength, like the mask overlay |
| Auto while dragging | Whites and Blacks only | The sliders whose job is the clipping point. A `showsClipping` flag on `AdjustmentSlider`, like `showsMask` |
| Height | 64 pt, inspector width | Readable, and it leaves the sliders room at 800 pt |
| Colour | The photo is the only colourful thing (design.md rule 3) … except this. The channels must be told apart | Every editor draws them in red, green and blue |
| Key | `J` | Lightroom's key for clipping |

## Where the code goes

- `Kernels/Adjust.metal` and `Render/Kernels.swift`: `clipping`.
- `Render/Histogram.swift`: `Histogram` (bins, clipped flags) and `Histogram.measure(photo, state)`.
- `Model/Editor.swift`: `histogram`, `wantsHistogram`, `showsClipping`, `isShowingClipping` while a Whites or Blacks drag lasts; refreshed from `state`'s `didSet`.
- `UI/HistogramView.swift`: the curves and triangles.
- `UI/InspectorView.swift`: above the section bar, behind `@AppStorage("showsHistogram")`.
- `UI/AdjustmentSlider.swift`: `showsClipping`.
- `UI/CanvasView.swift`: `compose` gains `clipping: Bool`, drawn last over the photo.
- `App/PhotopusApp.swift`, `App/EditorToolbar.swift`: Show Clipping (`J`) and Show Histogram.
- design.md §9 and §12; PRD §1 no longer lists the histogram as out of scope.

## Tests

- `Histogram.measure` on a photo made half pure black and half mid grey: both clipped flags as expected (shadows yes, highlights no), the peak near bin 0 and one near the grey's encoded value. With Exposure +5, highlights clipped.
- The canvas with clipping on: a blown-out pixel draws red, a black one blue, a mid-grey one unchanged.

## What building changed

- Highlights roll off (`RenderGraph.output`): the brightest value the edits can make is mapped to white and everything below it is kept. So Exposure alone never clips; only what the file already has at its brightest reaches pure white, and lowering Whites brings it back under. The indicator and overlay show exactly that: detail the file never had. The tests use a black, grey and white photo instead of brightening grey.
- The tone curve works in stops, so a true zero stays black whatever Blacks does. Shadow clipping therefore marks pixels the file has as pure black.

## What review changed

- Transparent pixels, such as a turned photo's corners in the Crop tab, are neither black nor white.
- The shadow and highlight flags use the same rule as the overlay: a second histogram of each pixel's brightest channel. A saturated colour with one channel at 0 no longer lights the shadow triangle while Show Clipping shows nothing. The overlay's white threshold is the histogram's last level (0.987 linear).
- An SDR photo on an XDR screen is not drawn a second time for the overlay.
- The histogram uses the quick lens blur, so it doesn't replace the canvas's cached blur layers.
- Show Clipping no longer stays hidden after the depth view was used on the Effects tab.
- The overlay is drawn under the mask overlay, not last: the mask is what you are working on.
- The test for plain menu keys used J, which Show Clipping now owns; it uses G.
