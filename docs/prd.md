# Product Requirements Document (PRD): Precision Photo Editor for macOS

## 1. Product Overview

A lightweight, high-throughput, non-destructive photo editor for macOS built natively on Apple Silicon. It replicates the fast, intuitive local-editing workflow of mobile apps like Snapseed—specifically combining one-click AI masking, independent masked color grading, depth-aware lens blur, and monochrome looks—while maintaining studio-grade color precision in linear wide-gamut space.

* **Target Platform:** macOS 27+, Apple Silicon only (relies on the Neural Engine and unified memory). Intel Macs are not supported.
* **Core Philosophy:** Zero-copy GPU pipeline, non-destructive edit stack, minimalist dark-mode interface, and instant visual feedback at 60–120 fps during slider adjustments.
* **Out of Scope (v1):** Cloud syncing, layer-based raster compositing/cloning, text/sticker overlays, video editing, multi-device library management, and 90° rotation. (Copy/paste of edits and a histogram came in Phases 41 and 43.)
* **Distribution:** Direct download as a DMG. Not notarized for now, because there is no paid Apple Developer membership. Not sandboxed, not on the Mac App Store.

---

## 2. Technical Architecture Specification

### 2.1 Framework & Stack

* **UI Layer:** SwiftUI (controls, sidebars, inspector panels, crop overlay, toolbar).
* **Canvas & Rendering:** `MTKView` wrapped in `NSViewRepresentable` driven by Metal and Core Image.
* **On-Device ML / Vision:** Apple `Vision` framework (`GenerateForegroundInstanceMaskRequest`) for foreground/background isolation; Core ML (Depth Anything V2 Small, 16-bit `.mlpackage`, about 50 MB) for monocular depth estimation, and Core ML (DETR ResNet-50, 8-bit, about 43 MB) to find sky, water and land.
* **RAW & Image I/O:** `CIRAWFilter` for RAW decoding; `CGImageDestination` / `CIContext` for HEIF, JPEG, PNG, and 16-bit TIFF export.

### 2.2 Color & Precision Pipeline

* **Working Color Space:** Extended Linear Display P3 (`extendedLinearDisplayP3`).
* **Live Preview Format:** 16-bit half-float (`RGBAh`).
* **Export Format:** 32-bit float (`RGBAf`) with intermediate caching disabled. Keep the default context memory limit unless measurement shows a need to raise it.
* **Dual-Context Strategy:** Maintain two separate `CIContext` instances—one persistent preview context backed by the `MTKView` Metal command queue (caches intermediates between slider drags), and one dedicated export context (skips caching to minimize peak RAM usage).
* **Redraw Policy:** Set `MTKView.enableSetNeedsDisplay = true` so frames render strictly on state change, brush stroke, zoom, or resize—zero idle GPU consumption.
* **View Setup:** Set `framebufferOnly = false` so Core Image can use Metal compute, and pass `CIRenderDestination` a block that returns the drawable texture so encoding can start before the previous frame finishes.
* **HDR Input:** Load gain-map photos (such as Ultra HDR JPEGs) with `CIImage`'s `expandToHDR` option, and keep values above 1.0 through the whole pipeline.
* **HDR or SDR per Photo:** Each photo has a dynamic range setting. It defaults to HDR when the source file is HDR and to SDR otherwise, and the user can change it. RAW files default to SDR.
* **HDR Canvas:** `MTKView` with `rgba16Float`, `wantsExtendedDynamicRangeContent = true`, and an extended linear Display P3 color space. Follow the screen's current headroom (`NSScreen.maximumExtendedDynamicRangeColorComponentValue`), which changes with brightness and when the window moves to another screen.
* **Output Roll-Off:** One custom kernel maps the image to a target headroom: 1.0 for SDR, the screen's headroom for the canvas, or the content's own headroom for HDR export. It must leave midtones unchanged and compress only highlights, followed by a clamp. Do not use `CISystemToneMap` for this: in testing it darkened midtones in HDR images by up to about 40%.
* **ML Input:** Subject masking and depth estimation always receive the SDR version of the source image.
* **HDR-Safe Filters:** Do not use filters that clip above 1.0, including `CIPhotoEffect*` and `CIColorCurves` with its default 0–1 domain.

### 2.3 Proxy vs. Full-Resolution Execution

* **Preview:** Generate a screen-sized proxy `CIImage` on file open for real-time slider scrubbing (use `CIRAWFilter.scaleFactor` for RAW). When zoom exceeds the proxy's resolution, render the visible region from the full-resolution source.
* **Export:** Replay the exact same non-destructive edit graph against the full-resolution source image (or `CIRAWFilter` output) on save.
* **Resolution Independence:** Store every spatial value (blur radius, clarity and sharpening radius, feather, brush size) as a fraction of the image's long edge, and convert to pixels at render time. Without this, preview and export will not match.

---

## 3. Functional Requirements

### 3.1 Local Edits & Masking

Beyond the global grade, users can add any number of **local edits**. Each local edit is one mask plus its own independent adjustments, so different areas can be graded differently (for example, brighten a face, add blue to a jacket, darken a sign).

* **Managing Edits:** Add, select, rename, duplicate, reorder, turn on/off, set opacity, and delete.
* **Overlaps:** Edits apply in list order, so their effects stack where masks overlap. Add/subtract/intersect between masks is out of scope for v1.
* **Multiple Edits per Type:** Any mask type can be used more than once, such as two gradients or several brush areas.

**Mask types:**

* **Subject Mask (Auto):** One-click foreground isolation via Apple Vision. Run once on image open (asynchronously) and cache the result, shared by every Subject and Background edit.
* **Background Mask (Auto):** Logical inverse of the subject mask (`CIColorInvert`).
* **Sky and Water Masks (Auto):** Found by one run of DETR, only when first needed, and cached like the subject mask. A **Land** mask (everything that is neither sky nor water) is made only by Auto (section 3.8), and is not in the Add menu.
* **Plants, Buildings and Ground Masks:** From the same run of DETR, with Vision's edges drawn only when the first such edit needs them. Each covers what land has left once the subject, sky and water have theirs, so none of these masks overlap. See docs/phases/phase-30.md.
* **Manual Brush Mask:** Interactive soft-edge brush allowing users to paint or erase. Strokes are saved as data in the edit state (section 4) and drawn into a GPU-backed `.r16Float` Metal texture (`MTLTexture`) by an ordinary render pass: each stroke is a line with round ends, so it is smooth at any size and cannot build up within itself. The texture is only a cache and can always be rebuilt from the strokes. Configurable brush size, hardness/feather, and opacity.
* **Area / Gradient Mask:** Linear and radial gradient masks with draggable handles on the canvas to isolate sky, foreground, or localized regions.
* **Edge Refinement:** Take the low-resolution Vision mask (`generateMask`, not the pre-scaled version) and upsample it with `CIGuidedFilter`, using the source image as the guide, then clamp to 0–1. The filter has no effect on a mask that is already full size, and has no typed Swift API, so create it by name. Use radius 4 and epsilon 0.001, and clamp the result between slightly shrunk and grown copies of the original mask so that only the edge changes (tested, see research.md). Brush masks are not refined in v1, because that would move edges the user painted.
* **Mask Overlay Preview:** Toggleable translucent ruby/color overlay showing active mask coverage for the selected edit. Shown automatically while painting or dragging mask handles.

### 3.2 Color Grading & Local Adjustments

The **Global** grade and every **local edit** use the same adjustment stack:

* **Light:** Exposure (EV), Contrast, Highlights, Shadows, Whites, Blacks.
* **Color:** Temperature, Tint, Saturation, Vibrance.
* **3-Way Tonal Grading:** Independent hue/saturation/luminance adjustments for **Shadows**, **Midtones**, and **Highlights** (implemented via a fused Core Image Metal kernel or `CIColorPolynomial` for smooth, artifact-free transitions in linear space).
* **Detail:** Clarity / Local Contrast, Dehaze, Sharpening and Noise Reduction. Noise Reduction smooths brightness noise with an edge-preserving filter and blurs colour speckles; its sizes are relative to the photo, so preview and export match. A file that uses it is saved as schema 3, which older versions refuse rather than open without it.
* **Dehaze** (−100 to +100) takes out haze by the dark channel prior, with a grey airlight so colour casts stay with Temperature and Tint; negative adds haze that thickens with distance: by the depth map when it is known (`1 − e^(−0.3·z)` with `z = 1/depth − 1`), otherwise by the dark channel, in a colour half way between grey and the average of the far part, at the grey airlight's brightness. Adding haze makes the depth map be found, and export waits for it. How much haze there is is worked out at a fixed 640 px and applied at full size, so preview and export match. It runs after Noise Reduction and before white balance and tone. A file that uses it is saved as schema 4.
* **Blending:** Each local edit composites over the running image using a small custom blend kernel, scaled by its opacity.
* **RAW Files:** Apply global exposure, temperature, and tint in `CIRAWFilter` at decode time rather than afterwards.

### 3.3 Lens Blur (Auto + Manual)

* **Auto Depth Mode:**
* Run the bundled Core ML depth estimation model (`Depth Anything V2`) once on demand and cache the normalized depth map.
* After v1: use the depth embedded in iPhone Portrait photos.


* **Manual Focus Mode:** Allow users to switch to a **Radial** (oval/circular focus zone) or **Linear** (tilt-shift band) blur mask controlled directly on the canvas.
* **Controls:** Blur Strength (radius), Focus Point / Plane (click-to-focus on depth map), Transition Falloff, and optional highlight bokeh boost.
* **Implementation:** Work in linear HDR space so bright highlights form clean bokeh rather than muddy gray spots. A custom Metal gather kernel, chosen in Phase 1:
  * Compute blur amount from distance to the focus plane, `abs(depth − focusDepth)`, minus a sharp zone, then falloff. Upsample the depth map with the same edge-aware step as masks.
  * What is in front of the focus and what is behind it are blurred separately, so near objects spread over the background and a sharp subject never smears into it.

### 3.4 Crop & Geometry

* **Aspect Ratios:** Freeform, Original, 1:1, 4:5, 3:2, 4:3, 16:9, 9:16, plus orientation flip (portrait/landscape).
* **Controls:** Interactive draggable corner/edge handles, rule-of-thirds alignment grid (visible while dragging), and fine straighten/rotation slider (±45°).
* **Auto Crop:** One button in the Crop tab straightens the photo when two signals agree on the tilt, and proposes a crop by photographers' rules: the subject or eyes on a third, the horizon on a third, room above the head and in front of the face, no edge through a face, joint, subject or horizon, and at least 70% of the photo kept. It keeps the whole photo when no crop is clearly better. One undo step; the handles then work as usual.
* **Behavior:** Strictly non-destructive. Store normalized coordinates (`x`, `y`, `width`, `height`, `rotationDegrees`) in the edit state and apply via transform + `CICrop` at the end of the pipeline.

### 3.5 Vignette

* **Controls:** Intensity (darken or lighten), Radius, Softness/Falloff, and optional center point offset.
* **Implementation:** Use a small custom Core Image kernel anchored relative to the **cropped** output bounds so the vignette stays centered after cropping. Do not use `CIVignetteEffect`: its lightening direction blows out the image edges.

### 3.6 Black & White

* **Presets:** Clean Mono, High-Contrast Noir, Tonal/Neutral, Silver/Film, and Warm/Sepia.
* **Controls:** Red/Green/Blue channel mix weights (linear luminance contributions), Contrast curve intensity, and optional subtle tint/split-tone hue and strength.
* **Implementation:** Custom `CIColorMatrix` in linear space for channel mixing, followed by the same contrast curve and colour grading as the other adjustments, which keep values above white. `CIPhotoEffectMono`, `CIPhotoEffectNoir`, and `CIPhotoEffectTonal` are visual references only, because they clip highlights by default.

### 3.7 History, Comparison & File Management

* **Undo / Redo:** Snapshot-based state stack (`EditDocumentState`) supporting unlimited lightweight undo/redo with standard `Cmd+Z` / `Cmd+Shift+Z` shortcuts. Record one step per completed slider drag or brush stroke. Selecting an edit or switching panels is not an undo step. After each, the badge says what changed. A History list in the toolbar shows every change; pointing at one previews it and clicking goes there. One change can be removed from the middle; what was changed again later stays. History lasts until the app quits, also after going to another photo.
* **Before / After Comparison:** Press-and-hold `M` or `Space` (or use the toolbar button) to temporarily bypass the edit graph and view the unedited original. It keeps the crop, so the picture does not jump.
* **Reset:** Reset individual slider (double-click slider or label), reset selected local edit, or reset entire photo.
* **Sidecar Persistence:** Save and load non-destructive edit state, including brush strokes, as a JSON file in one folder of the app's own (Application Support), never beside the photo, so work can be resumed. Edits are found again after the photo is renamed or moved. Include a schema version and a fingerprint of the source file so edits are never applied to the wrong photo, and do not rely on the file path alone.
* **Export Dialog:** Format selector (JPEG, HEIF, PNG, 16-bit TIFF), quality slider, color space option (Display P3 / sRGB), HDR toggle, optional max-dimension resize, and a location switch that starts off every time. HEIF is always 10-bit. Exports keep camera, lens, exposure and date, and leave out everything else personal.
* **HDR Export:** JPEG and HEIF only, written as a normal SDR image plus an ISO gain map, so the same file looks right on both SDR and HDR screens. PNG and TIFF export as SDR in v1.
* **SDR Preview:** A View Options toggle shows the SDR version of an HDR photo. On screens without HDR support, the canvas always shows the SDR version and says so.
* **HDR Overlay:** A toggle that marks every area brighter than SDR white (above 1.0 before the output roll-off), so highlights can be judged on a screen without HDR. Available for photos set to HDR. Uses a different color from the mask overlay, and never appears in exports.

### 3.8 Auto

* **One click:** Look at the photo, then make the edits it needs. The result is ordinary edits in the same edit state, so everything shows in the inspector and can be changed.
* **How it chooses:** Fixed rules work from measurements of the photo: brightness, faces, subject, depth, sky and water. No AI model chooses a value, so the same photo always gets the same edits, given the same history of your edits (see Your taste). Light and color are measured inside the crop, because that is what shows.
* **Scenes:** Vision's on-device classifier and Auto's own measurements recognise five scenes:
  * **Snow** stays bright: it's never darkened, grey snow goes half the way to +1 EV, and it gets no warm tone.
  * **Night** stays dark: at most +0.2 EV, no opened shadows and no clarity, which bring out noise.
  * **Food** gets +4 temperature and +8 vibrance.
  * **A sunset** is never cooled.
  * **A document or screenshot** gets its light and white balance fixed and nothing else.
* **Faces:** In a portrait, a face with a shadow across it (one half at least 1 EV darker than the other, as under a hat brim or in side light), or darker than the darkest skin could be in the light around it (3 EV below that light, counted as no brighter than middle grey), gets a soft radial "Face" edit: half the excess, at most +0.4 EV, and up to +12 shadows. Brightness alone cannot tell less light from darker skin, so a face in even light is never lightened, whatever the skin tone or the background. A face evenly in shade is the Subject edit's. Not at night, not outside the crop, not on a face the user has dodged. Moving or reshaping the edit makes it the user's. Up to 3 faces.
* **Noise:** Auto measures noise at full size in the middle of the photo, in brightness and in colour. Only colour-speckled noise counts, because texture such as fabric or paper is brightness alone. Then Noise Reduction is set from 15 up to at most 80 (10 more at night), unless you set it.
* **Haze:** Auto compares the dark channel on the far third of the land with the near third, using the depth map, so pale sand or fog over everything doesn't count. Past 0.2 it sets Dehaze from 25 up to at most 60 (half at sunset), and raises exposure by the darkening it expects, at most +0.5. Only for landscapes and other photos, never portraits, night, snow or pages, and not when you set Dehaze.
* **White balance:** Temperature and Tint, only for a clear cast. Two estimates of the light's colour (gray edge, and the nearly grey pixels), leaving out sky, water and faces, must agree, and each must be within ±30. Auto then sets three quarters of the smaller, at most ±15 temperature and ±10 tint. A sunset is never cooled or tinted, and a Temperature or Tint the user set stays.
* **Amount:** Right after Auto, an Amount slider (0–100%) at the top of the Adjust tab sets how much of Auto's edit applies. Every slider and effect Auto moved goes that part of the way from before Auto, and Auto's new local edits fade in. Straightening stays. Each change is an undo step, and Taste learns from the amount you keep.
* **What it may change:** Light and color for the whole photo; separate edits for subject and background, or for sky, water and land; lens blur; a vignette; and a straightening, when two signals agree that the horizon or the walls are tilted by 0.3° to 8° and the photo has not been cropped or turned. It never crops, and never changes black & white or the HDR setting. Cropping is the Crop tab's Auto (section 3.4).
* **Your taste:** After Auto, the difference between the whole-photo sliders you keep and Auto's own is remembered for that photo, with the measurements Auto used (not the photo). The next Auto nudges the sliders nobody has set by the average of the most similar photos of the same kind: one photo moves it a third of the way, and five agreeing photos most of it. At most ±0.5 exposure, ±10 temperature, tint and dehaze, ±15 for the rest. Undoing Auto takes back what it learned from that photo. Image ▸ Auto Learns From My Edits turns it off, and Forget What Auto Learned deletes it. The same photo with the same history always gets the same edits. The same is learned for each of Auto's Subject, Background, Sky, Water and Land edits that stays Auto's and on (opacity scales it), and the next Auto nudges its edit of that name. A deleted, hidden or reshaped edit teaches nothing.
* **One Undo Step:** A single undo removes everything Auto did.

### 3.9 Presets

* **Looks:** 21 one-click presets in six groups: Vivid, Dramatic, Cinematic, Film, Mood and Mono, with Warm and Cool variants as in Photos. Values are in docs/presets.md.
* **Plain settings:** A preset adds its values to the whole-photo sliders, within each slider's range. It fills a colour wheel only where the wheel is neutral, turns on the vignette only when it is off, and Mono presets choose a Black & White style. Local edits, lens blur and crop are never changed. No new field in the file.
* **Replacing and removing:** While a preset is the last step, choosing another starts again from the edits before the first, and Original, Reset or choosing it again gives them back exactly.
* **Amount:** 0–100%, the same blend as Auto Amount. Mono presets have none, because Black & White has no strength. Each change is an undo step.
* **Taste:** What a preset changed is left out of what Auto learns, because a look is not taste.
* **Clicking Again:** Updates the edits Auto made earlier and leaves the user's own local edits alone.
* **Speed:** Under half a second once the models are loaded.
* **Privacy:** Everything runs on the Mac, unless you connect a remote AI provider in Settings and scan a photo with it. Settings says so while a remote provider is set.

---

## 4. Non-Destructive Data Model Specification

The entire edit state must be represented as a single `Codable`, `Equatable` value struct so snapshots, undo/redo, and JSON serialization remain trivial:

```text
EditDocumentState
├── schemaVersion
├── source (fingerprint, dimensions, colorSpace, hasEmbeddedDepth)
├── dynamicRange (hdr / sdr)
├── globalAdjustments (LayerAdjustment)
├── localEdits: [LocalEdit]            (ordered, any number)
├── lensBlur (enabled, mode: auto/radial/linear, intensity, focusPoint, manualGeometry: linear/radial, falloff, highlightBoost)
├── monochrome (enabled, preset, rgbMixWeights, contrast, tintColor, tintIntensity)
├── vignette (enabled, intensity, radius, falloff, centerOffset)
└── crop (normalizedRect, rotationDegrees, aspectRatioPreset)

LocalEdit
├── id
├── name
├── isEnabled
├── opacity
├── isAuto (optional: made by Auto, which may update it)
├── mask (one of)
│   ├── subject
│   ├── background
│   ├── sky
│   ├── water
│   ├── land (only from Auto)
│   ├── brush (strokes: [BrushStroke])
│   ├── linearGradient (startPoint, endPoint, feather)
│   └── radialGradient (center, radii, rotation, feather, inverted)
└── adjustments (LayerAdjustment)

BrushStroke
├── points (normalized to the source image)
├── size (fraction of the long edge)
├── hardness
├── opacity
└── mode (paint / erase)
```

**Schema version:** Saved as 1, or as 2 when a sky, water or land mask is used. Version 0.9 cannot read those masks, so it leaves such a file alone and says it is newer.

**Kept outside this struct**, so they never create undo steps or enter the sidecar:

* **View state:** selected local edit, open panel, zoom, and visibility of the mask overlay, HDR overlay, and SDR preview.
* **Caches:** subject mask, sky, water and land masks, depth map, brush textures. All can be rebuilt from the source image and edit state.

All mask geometry is stored in source-image coordinates. Canvas handles and brush input convert through the inverse of the crop and rotation transform.

---

## 5. User Interface & Interaction Guidelines

The full specification is in [design.md](design.md). If the two disagree on appearance or interaction, design.md wins.

* **Layout:** Three-zone, always-dark window built from standard macOS controls.
* **Top Toolbar:** File name; Adjust / Effects / Crop tabs; Auto; Show Original; a View Options menu (Show Mask, Show HDR Overlay, Preview in SDR); Export; Show/Hide Inspector. Undo and Redo are in the toolbar and the Edit menu. Open and Revert to Original are menu commands. Revert can also be added to the toolbar by customizing it.
* **Center Canvas:** Uncluttered image viewport with pinch-to-zoom, pan, double-click to fit/100%, and interactive overlays for Crop, Manual Brush, Gradient Handles, and Depth Focus Point.
* **Right Inspector Panel:** Can be hidden, with one tab per kind of edit:
  1. **Adjust** (applies to the selected edit): Edit List (Global always first, then local edits, with an Add button: Subject / Background / Sky / Water / Brush / Linear Gradient / Radial Gradient), mask options, Light, Color, Color Grading (Shadows / Midtones / Highlights), Detail. A bar of labelled icons above them opens a section and scrolls to it.
  2. **Effects** (whole photo): Lens Blur, Black & White, Vignette
  3. **Crop** (whole photo): Straighten, Orientation, Aspect, Auto
* **Visual Design:** A fixed neutral dark grey canvas (to prevent color perception bias while grading). Liquid Glass comes from the system toolbar, inspector, menus and sheets; the only custom `glassEffect` is a small status label on the canvas. No glass on the photo or on inspector rows. Title case for section names, buttons and menus; sentence case for messages and tooltips.
* **Slider Ergonomics:** Live numeric readout next to each slider label, center detent for bipolar sliders (e.g., Exposure, Temperature, Vignette) via SwiftUI's `neutralValue`, and double-click to reset to default.

---

## 6. Execution Pipeline Order (Filter Graph)

The render engine must construct the lazy `CIImage` graph in this exact deterministic order:

1. **Source Decode:** Load image or RAW (`CIRAWFilter`) into linear extended Display P3.
2. **Global Grade:** Apply `globalAdjustments` to the entire frame.
3. **Local Edits:** For each enabled entry in `localEdits`, in list order, apply its `LayerAdjustment` to the running image and composite through its mask.
4. **Lens Blur:** Apply variable bokeh/depth blur using cached depth map or manual radial/linear mask.
5. **Monochrome:** Apply weighted R/G/B channel mixer and optional toning curve if enabled.
6. **Geometry / Crop:** Apply rotation straighten transform and crop to `cropRect`.
7. **Vignette:** Apply the custom vignette kernel centered on the resulting cropped bounds.
8. **Output Transform:** Apply the shared roll-off for the target headroom (SDR or HDR), then render into `MTKView` drawable (Display P3) for preview, or write to target color space/format for export.

---

## 7. Non-Functional Requirements & Acceptance Criteria

* **Responsiveness:** Slider drags and brush strokes should maintain fluid 60 fps+ on Apple Silicon M-series Macs when scrubbing a 24MP–50MP image via proxy rendering, with up to 4 local edits active. More edits may lower the frame rate but must never block the UI.
* **Masking Speed:** Initial AI subject/background mask generation completes asynchronously without blocking the UI thread, displaying a subtle non-modal spinner until cached.
* **Color Fidelity:** Exported images must visually match the on-screen Display P3 preview with no noticeable gamma shifts, crushed blacks, or clipped highlights. SDR exports are compared with the SDR preview, and HDR exports with the HDR preview on an HDR screen.
* **HDR Round Trip:** An unedited HDR photo, exported and reopened, keeps its highlight brightness and SDR appearance within a set tolerance.
* **Preview/Export Parity:** An automated test renders the same edit through both paths, downsizes the export, and compares the two within a set tolerance.
* **Memory Safety:** Opening and exporting high-resolution RAW/TIFF files sequentially must release temporary Metal textures and intermediate `CIContext` caches promptly so memory remains bounded.
