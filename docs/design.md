# Photopus: Design Specification

**Target:** macOS 27 and later, Apple Silicon. Covers every component in PRD §5.
**Goal:** Photopus should look and behave as if Apple shipped it.

Each rule is tagged with where it comes from:

- **[Apple]** Apple's Human Interface Guidelines, documentation or WWDC sessions
- **[Photos]** how Apple's Photos app does it
- **[Measured]** tested on this Mac (macOS 27.3.1)
- **[Choice]** our decision where Apple gives no answer

---

## 1. The five rules

1. **Use the system control.** Standard toolbars, inspectors, sliders and sheets get Liquid Glass automatically, and they pick up changes in each macOS release. A custom copy goes out of date. [Apple]
2. **Glass is for controls, never for content.** Liquid Glass sits in a layer above the photo. The photo, its background and the rows inside the inspector are not glass. [Apple]
3. **The photo is the only colourful thing.** Toolbar symbols are one colour. The user's accent colour appears only on selection, slider fills and the default button. [Apple]
4. **Do what Photos does.** Use the same names, places and keys. When Photos has no equivalent (local edits, colour wheels), look at Pixelmator Pro, which Apple owns.
5. **When unsure, remove it.** Fewer visible controls, with the rest in menus.

## 2. Structural decisions

| Topic | Original PRD | This spec (now in the PRD too) | Why |
|---|---|---|---|
| Inspector | One scroll of seven sections | Three tabs: **Adjust, Effects, Crop** | Photos splits editing into Adjust, Filters and Crop. It also fits our data: everything in Adjust can apply to a local edit, while everything in Effects and Crop applies to the whole photo. |
| Toolbar | Eight buttons | Five items, the rest in menus | Apple recommends about three groups at most. |
| Undo/Redo | Toolbar | Toolbar, Edit menu and shortcuts (Phase 44) | Only in the menu, as in Photos, people didn't find them. |
| Capitals | Sentence case everywhere | Title case for sections, buttons, menus and tabs. Sentence case for messages, hints and tooltips. | Apple's macOS convention. |
| "Monochrome" | Section name | **Black & White** | Photos' name for it. |
| Appearance | Always dark | **Kept** | Apple discourages dark-only apps but allows it "in rare cases", such as immersive media viewing. Judging colour needs steady surroundings. |

---

## 3. Window

```text
┌──────────────────────────────────────────────────────────────────────────────┐
│ ● ● ●  IMG_2041        ( Adjust | Effects | Crop )     (◫  👁⌄) (⇪)  (▯▮)    │ 52
│        Edited                                                                │
├───────────────────────────────────────────────────────┬──────────────────────┤
│                                                       │ Edits              + │
│                                                       │ ┌──────────────────┐ │
│              ┌─────────────────────────┐              │ │ Global           │ │
│              │                         │              │ │ Subject        👁 │ │
│              │          photo          │              │ └──────────────────┘ │
│              │                         │              │ ⌄ Light            ↶ │
│              └─────────────────────────┘              │ ┌──────────────────┐ │
│                                                       │ │ Exposure   +0.35 │ │
│                                                       │ │ ─────●────────── │ │
│                 neutral canvas                        │ └──────────────────┘ │
└───────────────────────────────────────────────────────┴──────────────────────┘
                                                                300
```

| Part | Spec | Source |
|---|---|---|
| Scene | One window per photo, using `WindowGroup` | Choice |
| Default size | 1280 × 800 pt | Choice |
| Minimum size | 900 × 600 pt, with `.windowResizability(.contentMinSize)` | Choice |
| Toolbar | `.unified`. The system made it 52 pt high. Never set the height. | Measured |
| Inspector | `.inspector(isPresented:)`, 300 pt ideal, 270 minimum, 360 maximum | Apple / Choice |
| Corners, title bar, shadows | Always the system's | Apple |
| Bottom bar | None. People often push the bottom of a window off screen. | Apple |
| Full screen | Supported. The toolbar behaves as the system decides. | Apple |

The inspector is **edge-to-edge glass beside the content**, not a floating panel. Sidebars and inspectors look different on purpose. [Apple]

Never place anything behind the toolbar or inspector to change their look: no `NSVisualEffectView`, `presentationBackground` or coloured fill. These block the glass. [Apple]

## 4. Colour

Use system colours by name. The values below are for reference only. They were measured in dark mode, and Increase Contrast changes them.

| Use | Colour | Dark value (sRGB) |
|---|---|---|
| Main text | `.primary` / `labelColor` | white, 85% |
| Values at default, icons, hints | `.secondary` / `secondaryLabelColor` | white, 55% |
| Dividers | `separatorColor` | white, 12% |
| Selection, slider fill, default button | `Color.accentColor` | user's choice |
| Delete | `.red`, through `role: .destructive` | system |
| **Canvas** | **Fixed neutral grey, custom** | **30, 30, 30** |

- **The canvas is the one hard-coded colour.** macOS can tint window backgrounds with the desktop picture, which would put a colour cast around the photo. A fixed grey avoids that. It matches the measured `windowBackgroundColor`. [Choice]
- **Respect the user's accent colour.** Never force blue. [Apple]
- **Never use colour alone** to show a state. Pair it with a symbol, value or pattern. [Apple]
- Text needs a contrast of at least 4.5:1. [Apple]

**Overlay colours** [Choice]

| Overlay | Look |
|---|---|
| Mask | `systemRed` at 50% |
| HDR | `systemYellow` diagonal stripes, 6 pt apart |

The stripes keep the two overlays distinct for people with colour blindness, and in photos that already contain red or yellow.

## 5. Type

San Francisco, through text styles only. Never set a font name or point size. macOS has no Dynamic Type, so these sizes are fixed. The minimum is 10 pt. [Apple]

| Use | Style | Size |
|---|---|---|
| Section header, window title | `.headline`, set by the system | 13 bold |
| Edit rows, menus, sheets | `.body` | 13 |
| Slider name and value | `.callout` | 12 |
| Wheel names, footnotes | `.subheadline` | 11 |
| Welcome screen title | `.title`, bold | 22 |
| "Recent Photos" | `.title2`, bold | 17 |

Numbers always use `.monospacedDigit()`, so they do not shift while dragging.

## 6. Shape, size and spacing

- Do not set control heights. Set `controlSize` and let the system choose. [Apple]
- Mini, small and regular controls are rounded rectangles. Large and extra large are capsules. [Apple]
- Shapes near a window corner use `.rect(corners: .concentric(minimum: 8))`, so the curves line up. [Apple]
- Never put a border or shadow around the photo.

**System control heights on macOS 27.3.1, in points** [Measured]

| Control | Mini | Small | Regular | Large | Extra large |
|---|---|---|---|---|---|
| Button, segmented, pop-up, switch | 13–16 | 20 | 24 | 28 | 36 |
| Slider | 12 | 14 | 16 | 20 | 20 |

**Which size to use:** inspector controls are **small**, wheel luminance sliders are **mini**, sheet controls are **regular**, and the welcome screen button is **large**.

**Spacing** uses 2, 4, 8, 10, 14 and 24. [Choice]

| Between | Points |
|---|---|
| Slider name and track | 2 |
| Icon and label in a row | 8 |
| One slider and the next | 10 |
| Wheels | 14 |
| Photo and canvas edge at Fit | 24 |
| Inspector card edges and section gaps | set by the grouped form |

## 7. Liquid Glass

**Where it appears**

| Element | How |
|---|---|
| Toolbar buttons and tabs | Automatic |
| Inspector background | Automatic |
| Menus, popovers, sheets, alerts | Automatic |
| Canvas badge and hint (§10.6) | `.glassEffect(.regular, in: .capsule)`. **The only custom glass in the app.** |

**Where it never appears:** on the photo, inside inspector rows, on another glass surface, or on crop and gradient handles.

- Use `.regular`. It keeps text readable over any photo. `.clear` needs a 35% dark layer over bright content, so we do not use it. [Apple]
- Do not tint glass, except for the system's prominent button style.
- If two custom glass pieces are ever on screen together, wrap them in one `GlassEffectContainer`. [Apple]
- Leave the scroll edge effect on automatic. [Apple]

**macOS 26 and 27 differ, and we do nothing about it.** On 27, glass blurs what is behind it more, has a darker edge, and users can set it anywhere from clear to tinted. Toolbars become more solid over scrolling content, and all windows share a tighter corner radius. Apps using standard components get this automatically. From Xcode 27, opting out of the new design is no longer possible. [Apple]

---

## 8. Toolbar

| Position | Item | Symbol | Behaviour |
|---|---|---|---|
| Leading | File name, with "Edited" as the subtitle | – | `navigationTitle`, `navigationSubtitle` |
| Centre | **Adjust / Effects / Crop** | text only | Segmented `Picker` in `.principal` |
| Trailing, group 1 | Undo, Redo (Phase 44) | `arrow.uturn.backward`, `arrow.uturn.forward` | One step. The tooltip names it: "Undo Exposure (⌘Z)". Dimmed when there is nothing to undo or redo |
| Trailing, group 1 | History (Phase 44) | `clock.arrow.circlepath` | Popover, 300 pt wide and at most 420 pt high, with every change, newest first. Point to preview, click to go there. Undone changes are at half strength, now has the accent colour. `minus.circle` on the row pointed at removes only that change, dimmed when nothing of it is left |
| Trailing, group 2 | Auto | `wand.and.stars` | Edits the photo automatically, as one undo step. A spinner takes the symbol's place while it works. Dimmed in Crop |
| Trailing, group 3 | Before & After (Phase 40) | `square.split.2x1` | Splits the photo: the original left of a divider you drag, the edits right of it. Hold `M` for the whole original. Dimmed in Crop |
| Trailing, group 3 | View Options | `eye` | Menu, below |
| Trailing, group 4 | Export… | `square.and.arrow.up` | Opens the export sheet |
| Trailing, group 4 | Share (Phase 36) | `square.and.arrow.up.on.square` | The system share menu, with a JPEG of the edits: full size, quality 90, Display P3, no location |
| Trailing, group 5 | Inspector | `sidebar.trailing` | Shows or hides the inspector |

**View Options menu** (a checkmark shows what is on)

- Show Mask
- Show Clipping (Phase 43): pure white red, pure black blue. Also on by itself while Whites or Blacks is dragged
- Show HDR Overlay (dimmed for SDR photos)
- Preview in SDR (dimmed for SDR photos)

**Rules**

- Separate groups with `ToolbarSpacer(.fixed)`. Each group gets its own piece of glass. [Apple]
- Do not mix text and symbols in one group. [Apple]
- Every symbol has an accessibility label and a tooltip. [Apple]
- Every toolbar command is also in the menu bar. [Apple]
- Export is not tinted. Colour next to the photo should be rare. [Choice]
- Use `.toolbar(id:)` so people can customise it. Offer Zoom and Revert to Original as extras.
- Hiding the inspector while in Crop keeps the crop frame on the canvas.

## 9. Inspector

One `Form` with `.formStyle(.grouped)` per tab. The previews below use real system controls. The wheels are a mock-up. Glass does not show in this kind of capture, and accents look grey because the window was inactive.

| Adjust | Effects | Crop |
|---|---|---|
| ![Adjust](design/inspector-adjust.png) | ![Effects](design/inspector-effects.png) | ![Crop](design/inspector-crop.png) |

**Histogram** (Adjust tab, Phase 43): at the top, above the section buttons, 64 pt high with 12 pt sides, on a 35% black rounded rectangle. Red, green and blue levels of the finished SDR photo, blended with screen so they read white where they agree. A triangle in each top corner is `.tertiary`, or blue (shadows) and red (highlights) when over 0.1% of pixels are pure black or white; clicking one toggles Show Clipping. View ▸ Show Histogram hides it.

**Editing row** (Adjust tab, Phase 37): under the section buttons and outside the scroll, a 30 pt row names what the sliders change. "Whole Photo" with `photo` in `.secondary` for Global; otherwise the edit's name in semibold with its mask symbol in the accent colour, and a small **Whole Photo** button on the right. Clicking the name opens a menu of every edit.

### 9.1 Adjustment slider

The most used component. Build it once and use it everywhere.

```text
Exposure                    +0.35     .callout, value right-aligned
────────────●━━━──────────────────    Slider, .small
```

| Property | Spec |
|---|---|
| Control | `Slider(value:in:neutralValue:)`, `.controlSize(.small)` |
| Fill | From the neutral point to the knob, in the accent colour |
| Row height | About 31 pt plus a 10 pt gap |
| Lines between sliders | None. The whole group is one form row. |
| Value at default | `.secondary` |
| Value when changed | `.primary`, with a sign: `+25`, `-12` |
| Click the value | Edit as text. `Return` applies, `Esc` cancels. Out-of-range numbers are clamped. |
| Double-click slider or name | Reset to default. Same as Photos. |
| Arrow keys when focused | One step. `Shift` makes it ten. |
| While dragging | The photo updates live. One undo step on release. |
| Right-click | Reset [Name] |
| VoiceOver | Name, value and unit: "Exposure, plus 0.35 stops" |

Double-click works on the system slider on macOS 27. [Measured]

**Ranges** [Choice; tune in Phase 2]

| Slider | Range | Shown as |
|---|---|---|
| Exposure | −5 to +5 | `+0.35` |
| Contrast, Highlights, Shadows, Whites, Blacks | −100 to +100 | `+25` |
| Temperature, Tint, Saturation, Vibrance, Clarity, Dehaze | −100 to +100 | `+25` |
| Sharpening, Noise Reduction, Opacity | 0 to 100 | `80` |

### 9.2 Section

- `Section(isExpanded:)` with the system disclosure arrow. Remember which sections are open.
- Title case, bold, never all capitals. [Apple]
- When something inside has changed, show a small borderless `arrow.uturn.backward` button on the right with the tooltip "Reset Light". Hidden otherwise.
- Light and Color start open. Color Grading and Detail start closed.

**Section bar.** A row of buttons stays above the Adjust sections: Edits, Mask (only when that section exists), Light, Color, Grading, Detail. [Choice]

- A click opens the section and scrolls to it. It never closes one; the section's own arrow does that.
- Every symbol has its name under it, because symbols alone are hard to tell apart. Tooltip: "Go to Light".
- A small dot beside the symbol means something in that section has changed.
- One colour, no glass and no accent.
- With Reduce Motion, it jumps instead of scrolling.

Photos also has a checkmark that turns a section off temporarily. We leave it out, because it would need a new on/off value for each section in the saved file.

### 9.2a Auto Amount (Adjust tab, above Edits)

Right after Auto, an "Auto" section with one slider, **Amount**, 0–100%, sits at the top of the Adjust tab. The percentage is on the right in secondary text. Dragging blends between the photo before Auto and Auto's whole result. Each change is its own undo step ("Auto Amount"), so Undo goes back to the whole of Auto. The section goes as soon as anything else changes. VoiceOver reads "Auto Amount" with the percentage and steps by 10%.

### 9.3 Edit list (Adjust tab)

| Property | Spec |
|---|---|
| Row | 28 pt high. Symbol, name, then an eye button on the right. |
| Selected | Accent fill, white text, 6 pt corners |
| Turned off | Symbol and name in `.secondary`, with `eye.slash` |
| Global | Always first. No eye, and cannot be moved, renamed or deleted. |
| Add | `plus` in the header, opening a menu: Subject, Background, Sky, Water, Plants, Buildings, Ground, Brush, Linear Gradient, Radial Gradient |
| Rename | Double-click the name, or press `Return` |
| Reorder | Drag. An accent line shows where it will land. |
| Delete | `Delete` key. No alert, because undo brings it back. [Apple] |
| Right-click | Rename, Duplicate, Turn Off, Reset, Delete |
| Below the rows | Opacity slider, for local edits only |
| Many edits | Grows to six rows, then scrolls inside itself |
| Only Global (Phase 38) | "Change just one part of the photo:" in `.subheadline` secondary, then a 3 × 2 grid of small bordered buttons: Subject, Background, Sky, Brush, Linear, Radial. Dimmed with a tooltip when the mask was not found |
| Not found, in menus | "Sky (None Found)", dimmed |
| New edit names | "Subject", then "Subject 2" |

`listRowBackground` did not draw the selection inside a grouped form in testing. [Measured] The preview uses plain rows with their own background, so arrow keys, focus and drag must be added by hand.

**Symbols**

| Edit | Symbol |
|---|---|
| Global | `photo` |
| Subject | `person.fill` |
| Sky | `cloud.sun.fill` |
| Water | `water.waves` |
| Land (only from Auto) | `mountain.2.fill` |
| Background | `person.and.background.dotted` |
| Brush | `paintbrush.pointed.fill` |
| Linear Gradient | `square.tophalf.filled` |
| Radial Gradient | `circle.circle` |

**Subject states**

| State | Shown |
|---|---|
| Finding the subject | Small spinner in place of the eye |
| None found | `exclamationmark.triangle`, with the text "No subject found. Try a brush or gradient instead." under the list. The same for "No sky found" and "No water found" |

### 9.4 Mask options (Adjust tab, under Edits)

A **Mask** section appears only when the selected edit has settings.

| Edit | Controls |
|---|---|
| Brush | Paint / Erase segmented control, Size, Hardness, Opacity |
| Linear Gradient | Feather |
| Radial Gradient | Feather, Invert switch |

Name the brush's slider "Brush Opacity", so it is not confused with the edit's own Opacity.

### 9.5 Light, Color and Detail

| Section | Sliders, in order |
|---|---|
| Light | Exposure, Contrast, Highlights, Shadows, Whites, Blacks |
| Color | Temperature, Tint, Saturation, Vibrance |
| Detail | Clarity, Dehaze, Sharpening, Noise Reduction |

When **Global** is selected, Light also has a **Dynamic Range** pop-up: HDR or Standard. If the screen cannot show HDR, a `.subheadline` note under it says: "This display can't show HDR. You're seeing the standard version."

### 9.6 Color Grading wheels

macOS has no colour wheel control, so this is custom. Pixelmator Pro has the same three-wheel layout.

| Property | Spec |
|---|---|
| Layout | Three 68 pt wheels in a row, with 14 pt gaps. This fits a 300 pt inspector. [Measured] |
| Name | Shadows, Midtones, Highlights above each wheel, `.subheadline`, `.secondary` |
| Wheel | Hue around the edge, fading to neutral grey in the centre, with a thin white 15% edge |
| Knob | 10 pt white dot. Angle sets hue and distance sets saturation. |
| Below | Mini slider for luminance, neutral in the middle, with the tooltip "Luminance" |
| Double-click | Resets that wheel and its luminance |
| `Shift`-drag | Keeps the hue and changes only saturation |
| Arrow keys | Up and down for saturation, left and right for hue |
| VoiceOver | Three adjustable values: hue, saturation, luminance |
| At 270 pt wide | Wheels shrink to 58 pt |

68 pt is small for precise work. Clicking a wheel's name opens a popover with one 160 pt wheel and number fields.

### 9.7 Effects tab

Each effect is a card with a small switch in its first row. Its controls appear only while it is on.

**Presets** (first card, no switch; full spec in [presets-ui.md](presets-ui.md))

| Control | Component |
|---|---|
| Group | Pop-up in the first row: All, Vivid, Dramatic, Cinematic, Film, Mood, Mono |
| Presets | Three-column grid of this photo with each preset, Original first. The applied one has an accent outline. Two rows, then Show All. |
| Amount | Slider, 0–100%, only while a preset other than Mono is applied. Like Auto Amount. |
| Reset | `arrow.uturn.backward` in the first row while a preset is applied |
| Save as Preset… | `plus` in the first row (Phase 41). An alert asks for a name. Yours show in a **Mine** group; right-click one for Delete Preset |

Arrow keys move through the grid and apply, `Esc` removes. Image ▸ Presets lists them too. Resting the pointer on a tile for 0.15 s shows that look on the canvas without applying it (Phase 39).

**Lens Blur**

| Control | Component |
|---|---|
| Focus: Auto, Radial, Linear | Segmented |
| Strength, Falloff | Slider, 0 to 100 |
| Highlight Boost | Slider, 0 to 100 |
| Show Depth | Switch, Auto only |

While the depth model runs, a small spinner sits next to Show Depth and the sliders are dimmed. Turning on Auto shows the canvas hint "Click to change focus". That wording comes from Photos.

**Black & White**

| Control | Component |
|---|---|
| Style | Pop-up: Clean, Noir, Tonal, Silver, Sepia |
| Red, Green, Blue | Sliders. The double-click default is the style's own value. |
| Contrast | Slider, −100 to +100 |
| Tint | Slider for hue and one for strength |

Changing a slider after choosing a style shows the style as "Custom". The preview shows a colour well for Tint, but sliders fit the saved data better.

**Vignette**

| Control | Component |
|---|---|
| Strength | −100 to +100. Negative darkens. |
| Radius, Softness | 0 to 100 |
| Centre | Dragged on the canvas. Double-click the point to reset it. |

The saved file calls these `intensity` and `falloff`. The labels follow Photos.

Only one set of points shows at a time: using a Vignette control shows its centre, and using a Lens Blur control brings back the focus points.

### 9.8 Crop tab

| Control | Component |
|---|---|
| Straighten | Slider, −45° to +45°, shown as `-1.4°` |
| Orientation | Two-segment symbol control: `rectangle`, `rectangle.portrait`. Dimmed for Freeform and Square. |
| Aspect | Rows: Freeform, Original, Square, 4:5, 3:2, 4:3, 16:9, 9:16 |
| Auto | Full-width button, `wand.and.stars`. Straightens and proposes a crop as one undo step. A spinner takes the symbol's place while it works; "Nothing to change" when the frame is already best. |
| Reset Crop | Full-width button. Dimmed when there is nothing to reset. |

The selected ratio shows a trailing `checkmark`. The preview's radio buttons are only a stand-in.

Choosing 16:9 or 9:16 also sets the matching orientation. `Return` or switching tabs keeps the crop. `Esc` restores the crop from when the tab was opened, which can be undone.

The tab always fits the photo to the window, without zooming, and hides the vignette.

---

## 10. Canvas

### 10.1 Viewing

| Action | Input |
|---|---|
| Zoom | Pinch, `⌘+`, `⌘−` |
| Fit / 100% | Double-click, or `Z` |
| Pan | Two-finger scroll, or drag when zoomed in. In Brush, hold `Space` and drag. |
| Show original | Hold `M`, or hold `Space` when no brush is active |
| Before & After | `Y`. A white 1.5 pt divider with a 24 pt round glass handle; "Before" and "After" glass labels 64 pt from the top (Phase 40) |

- Fit leaves a 24 pt margin.
- At 200% and above, show square pixels without smoothing.
- Double-click does nothing while painting.
- **Zoom indicator** (Phase 33): a glass capsule at the bottom left, 12 pt from the edges, showing `Fit · 23%` or `240%`. Clicking it offers Zoom to Fit, 50%, Actual Size and 200%. Hidden in the Crop tab.

### 10.2 Handles

Shared by crop, gradients, focus and vignette. Handles are **content, not glass**.

| Property | Spec |
|---|---|
| Line | 1.5 pt white with a soft dark shadow, so it shows on any photo |
| Point | 12 pt white circle, with a 24 pt click area |
| Selected | Accent-coloured centre |
| Size | Fixed on screen at any zoom level |
| While dragging | Lines stay, other controls fade out |

### 10.3 Crop

- White 1 pt frame with thicker corner brackets, like Photos.
- The area outside is the photo under 60% black.
- A rule-of-thirds grid shows while dragging. A finer grid shows while straightening.
- Dragging outside the frame rotates the photo. [Photos]
- `Shift` keeps the ratio while in Freeform.
- **Cancel** and **Done** (Phase 34) sit in a glass capsule at the bottom centre. Done is the default button; Return and Esc do the same.

### 10.4 Gradients and focus

| Tool | Drawing |
|---|---|
| Linear | Solid centre line, two dashed feather lines, one handle to rotate |
| Radial | Solid ellipse with four edge points, a dashed feather ellipse and a centre point |
| Auto focus | 44 pt square focus frame that briefly pulses once when placed |
| Vignette centre | One point |

### 10.5 Brush

- The cursor is a ring of the brush's actual size, with an inner ring for hardness.
- Hold `Option` to erase. The cursor then shows a minus.
- The mask appears while painting and fades after 0.6 seconds, unless Show Mask is on.
- Below 6 pt the ring is replaced by a crosshair.

### 10.6 Badge and hint

One glass capsule at the top centre of the canvas, 12 pt below the toolbar. It is never at the bottom, and only one shows at a time.

| Text | When |
|---|---|
| Original | While showing the original |
| Previewing Vivid | While the pointer rests on a preset tile (Phase 39) |
| SDR Preview | While previewing an HDR photo in SDR |
| Click to change focus | Lens Blur Auto turned on. Fades after 3 seconds. |
| Nothing to change | Auto or Auto Crop found nothing to do. Fades after 3 seconds. |
| Previewing Exposure | While the pointer rests on a row of History (Phase 44) |
| Without Exposure | While the pointer rests on a row's remove button (Phase 44) |
| Undid Exposure · Subject, +0.85 → +0.40 | After Undo or Redo (Phase 44). The place and numbers only when one of them changed. Fades after 2 seconds. |
| What Describe an Edit did, such as "Sky: cooler. Plants: more colour." | After Describe an Edit. Fades after 4 seconds. |

**Describe an Edit field** (Image ▸ Describe an Edit…, ⌘K): a glass rounded rectangle, 420 pt wide, in the same place at the top centre. It holds the Apple Intelligence symbol, a plain text field and a small spinner while it works. Under it, in `.caption` secondary: "On this Mac, with Apple Intelligence. Only your words are used." Return applies and closes it; Esc closes it. When Apple Intelligence can't be used, it shows why instead of the field.

It uses `.callout`, 12 pt side padding and 6 pt top and bottom, and does not respond to clicks.

---

## 11. Sheets, alerts and other states

### 11.1 Export sheet

A standard sheet on the window, about 420 pt wide, with a grouped form.

| Row | Component | Notes |
|---|---|---|
| Format | Pop-up: JPEG, HEIF, PNG, TIFF (16-bit) | JPEG by default |
| Quality | Slider, 0 to 100 | JPEG and HEIF only |
| Color Profile | Pop-up: Display P3, sRGB | |
| HDR | Switch | Only for HDR photos in JPEG or HEIF. Otherwise dimmed. |
| Size | Pop-up: Full Size, Large, Medium, Custom… | Custom shows a field for the longest edge |
| Include Location | Switch | Off by default |

- A line of `.secondary` text shows the final pixel size.
- **Cancel** and **Export…** are at the bottom right. Export is the default button, and the ellipsis is there because a save panel follows.
- The suggested file name is "IMG_2041 Edited".
- Exports longer than one second show a moving bar without a percentage, with Cancel in the same sheet.
- A failed export shows its message on the sheet, which stays open for another try.
- Large is 4,096 px on the longest edge and Medium 2,048. Photos are never enlarged.
- Success closes the sheet and shows "Exported “IMG_2041 Edited.jpg”" with **Show in Finder** in a glass capsule at the bottom centre of the canvas for 6 seconds (Phase 36). Remember the last settings.

### 11.2 Welcome screen

On the canvas, with the inspector and the editing buttons in the toolbar hidden. [Choice]

**No recent photos.** The octopus from the icon, 148 pt wide. Its iris opens and closes once.

> **Photopus**
> Drag in a photo to start.
> Your original is never changed.
> `[ Open… ]`

**With recent photos.** A small octopus, "Recent Photos" and Open… on top. Below, up to 10 photos, uncropped, 160 pt high, with their names. They show the photo as last edited.

- One click selects, with a 3 pt accent-coloured frame. A double-click opens, as in Finder.
- Arrow keys move and Return opens. With nothing selected, Return presses Open….
- A photo without a picture yet shows a grey box with a photo symbol.

**Dragging a photo over the window.** The octopus with its iris open, "Drop to Open", and a 3 pt accent-coloured outline inside the canvas.

The button is `.borderedProminent` and large.

### 11.3 Loading

- Show the embedded thumbnail right away, then swap in the full image.
- After 0.5 seconds, show a regular spinner in the centre with no label.
- Controls are dimmed until the photo is ready.

### 11.4 Messages

Use an alert only when the user must make a choice or something failed. Say what happened, then what to do. No blame, no error codes, and never "Oops". [Apple]

| Situation | Title | Text | Buttons |
|---|---|---|---|
| Unsupported file | "IMG_2041.xyz" can't be opened. | Photopus doesn't support this file type. | OK |
| Photo too large | "IMG_2041.jpg" can't be opened. | Photopus can open photos of up to 500 megapixels. | OK |
| Damaged file | "IMG_2041.jpg" can't be opened. | The file may be damaged. | OK |
| Edits belong to a different photo | These edits were made for a different version of this photo. | Applying them may give unexpected results. | Start Fresh (default), Apply Anyway |
| Edits from a newer app | These edits were made with a newer version of Photopus. | Update Photopus to change them. Your edits have not been changed. | OK |
| Cannot save edits | Unable to save changes. | Photopus can't write to its folder in Application Support. Check that there is free space on your Mac. | OK |
| Damaged edits | The saved edits for this photo can't be read. | The file may be damaged. A copy has been kept, and you can start again from the original photo. | OK |
| Disk full | Unable to export the photo. | There isn't enough free space on "Macintosh HD". | OK |
| Revert to Original | Revert to the original photo? | You can undo this until you quit Photopus. | Revert, Cancel |

"Start Fresh" must keep the old edits file as a backup.

---

## 12. Menus and shortcuts

Single-letter keys follow Photos where it has one. They are ignored while typing in a text field.

| Menu | Command | Shortcut | In Photos |
|---|---|---|---|
| File | Open… | `⌘O` | |
| | Open Recent | | |
| | Previous Photo / Next Photo (Phase 42) | `⌘[` / `⌘]` | In this window, in Finder's name order |
| | Export… | `⇧⌘E` | |
| | Share ▸ (Phase 36) | | |
| | Close | `⌘W` | |
| Edit | Undo / Redo | `⌘Z` / `⇧⌘Z` | same |
| | History… (Phase 44) | `⌥⌘Z` | |
| | Copy Edits / Paste Edits (Phase 41) | `⇧⌘C` / `⇧⌘V` | |
| | Duplicate Edit | `⌘D` | |
| | Delete Edit | `Delete` | |
| Image | Adjust | `A` | same |
| | Effects | `E` | |
| | Crop | `C` | same |
| | Auto | | same |
| | Auto Crop | | Crop tab only |
| | Describe an Edit… | `⌘K` | Not in the Crop tab |
| | Auto Learns From My Edits | | A tick; on by default, for every window |
| | Forget What Auto Learned | | Dimmed when there's nothing to forget |
| | Add Edit ▸ | `B` for Brush | |
| | Reset Selected Edit | | |
| | Revert to Original | | same name |
| View | Show Original | hold `M` | same |
| | Before & After | `Y` | |
| | Show Mask | `O` | |
| | Show Clipping / Show Histogram (Phase 43) | `J` / | |
| | Show HDR Overlay | `H` | |
| | Preview in SDR | | |
| | Zoom In / Out | `⌘+` / `⌘−` | same |
| | Actual Size / Zoom to Fit | `⌘0` / `⌘9` | |
| | Fit or 100% | `Z` | same |
| | Show Inspector | set by `InspectorCommands` | |
| Canvas | Brush size | `[` and `]` | |
| Help | Keyboard Shortcuts (Phase 35) | `⌘/` | |

- Undo names the action: "Undo Exposure", "Undo Brush Stroke". [Apple]
- Commands that need more input end with an ellipsis. [Apple]
- Use menu symbols sparingly. In any group, give every item a symbol or none. macOS 27 hides them by default. [Apple]
- **Settings (⌘,)** has one pane, **AI** (Phase 28): Provider (Off, Ollama, LM Studio, OpenAI, OpenRouter, Custom), URL, API Key, Model with a menu of the provider's models and a refresh button, and Test. A problem with the settings shows as the section's footer. A remote URL shows an orange note that scanned photos are sent to that host.

**Tooltips** are one short sentence: "Adjust the overall lightness of the image." No full stop for bare names such as "Show Original".

## 13. Motion

- System controls animate themselves. Add nothing to them.
- Changes to the photo are instant and never animated.
- Switching tabs swaps the inspector instantly. The canvas takes 0.25 s to ease into the crop view.
- Overlays, the badge and the states of the welcome screen fade in 0.15 s.
- The iris on the welcome screen takes 0.3 s each way.
- Zooming with a key or double-click takes 0.2 s. Pinch follows the fingers directly.
- With **Reduce Motion**, zoom and crop changes are instant, the focus frame does not pulse and the iris does not move.

## 14. Accessibility

| Setting | What must happen |
|---|---|
| VoiceOver | Every control has a name and value. Canvas handles are reachable and adjustable. |
| Full keyboard access | Everything works without a mouse, except painting. Tab order: toolbar, canvas, inspector. |
| Reduce Transparency | System parts adapt on their own. Check the canvas capsule. |
| Increase Contrast | Handles go from 1.5 to 2.5 pt. The capsule gets a border. |
| Differentiate Without Color | Already covered: stripes, eye symbols, signed values |
| Reduce Motion | See §13 |
| Liquid Glass set to clear or tinted (27) | Text stays readable at both ends |

## 15. App icon

- Build it in **Icon Composer** as separate layers, with no baked-in shadows, highlights or rounded corners. The system adds those. [Apple]
- Check all variants: default, dark, clear and tinted.
- One simple shape that reads at 16 pt. Suggestion: an octopus formed from aperture blades, using two or three flat layers.
- No text, no photograph and no screenshot of the interface.
- Do not imitate the Photos flower or another Apple icon.

"Looks like Apple made it" covers layout, controls and behaviour. Do not use Apple's logos, icons or app names as our own branding.

---

## 16. Review checklist

**Every screen**
- [ ] Could this be a standard control? If so, it is.
- [ ] No glass on content, and no glass on glass.
- [ ] No fixed control heights, font sizes or colours, other than the canvas grey.
- [ ] Works with a non-blue accent colour.
- [ ] Every symbol button has a label and a tooltip.
- [ ] Every command is in the menu bar.
- [ ] Section titles are in title case, and messages in sentence case.
- [ ] Checked beside Photos at the same window size.

**Before release**
- [ ] Each setting in §14, on a very bright and a very dark photo.
- [ ] Inspector at 270, 300 and 360 pt.
- [ ] Window at its minimum size and in full screen.

**Signs that it does not look like Apple**

Glowing or gradient buttons, all-caps labels, custom sliders, coloured toolbar icons, a card around the photo, heavy shadows, floating panels over the photo, pop-up success messages, or a "Pro" black-and-orange theme.

## 17. What has not been checked

- **Real glass rendering.** Screen capture is not permitted for the tool used here, so the images show layout and controls, not glass. Check by eye in Phase 3.
- **HDR overlay and badge on an HDR screen.** This Mac's monitor is SDR.
- **Photos' exact sizes.** Apple does not publish them. Compare side by side.

All SF Symbols named here exist on macOS 27.3.1. The less common SwiftUI calls named here compile for macOS 26.

## Sources

**Apple design guidance:** [Materials](https://developer.apple.com/design/human-interface-guidelines/materials) · [Color](https://developer.apple.com/design/human-interface-guidelines/color) · [Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode) · [Typography](https://developer.apple.com/design/human-interface-guidelines/typography) · [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars) · [Sliders](https://developer.apple.com/design/human-interface-guidelines/sliders) · [Menus](https://developer.apple.com/design/human-interface-guidelines/menus) · [Alerts](https://developer.apple.com/design/human-interface-guidelines/alerts) · [Undo and redo](https://developer.apple.com/design/human-interface-guidelines/undo-and-redo) · [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) · [App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons)

**Apple developer documentation:** [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) · [Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)

**WWDC sessions:** [Meet Liquid Glass](https://developer.apple.com/videos/play/wwdc2025/219/) · [Get to know the new design system](https://developer.apple.com/videos/play/wwdc2025/356/) · [Build an AppKit app with the new design](https://developer.apple.com/videos/play/wwdc2025/310/) · [Build a SwiftUI app with the new design](https://developer.apple.com/videos/play/wwdc2025/323/) · [Platforms State of the Union 2026](https://developer.apple.com/videos/play/wwdc2026/102/) · [Modernize your AppKit app](https://developer.apple.com/videos/play/wwdc2026/289/)

**Photos and Pixelmator Pro guides:** [Editing basics](https://support.apple.com/guide/photos/editing-basics-pht304c2ace6/mac) · [Light, exposure and color](https://support.apple.com/guide/photos/adjust-light-exposure-and-color-pht806aea6a6/mac) · [Vignette](https://support.apple.com/guide/photos/apply-a-vignette-phtafbdcae9d/mac) · [Keyboard shortcuts](https://support.apple.com/guide/photos/keyboard-shortcuts-and-gestures-pht9b4411b24/mac) · [Pixelmator Pro color grading](https://support.apple.com/guide/pixelmator-pro/color-grade-an-image-pix341b49983/mac)

Photos' button names and hints were also read from the copy installed on this Mac.
