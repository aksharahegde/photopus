# Presets: the looks

21 presets in 6 groups, built only from controls Photopus already has. How they appear and behave is in [presets-ui.md](presets-ui.md).

## What the market treats as standard

| Source | Looks it ships |
|---|---|
| Photos | Vivid, Vivid Warm, Vivid Cool · Dramatic, Dramatic Warm, Dramatic Cool · Mono, Silvertone, Noir |
| Lightroom Premium, Style | Black & White, Cinematic, Cinematic II, Film-Inspired (added April 2026), Futuristic, Vintage |
| Pixelmator Pro | Collections such as Classic Films, Modern Films, Cinematic, Vintage, plus monochrome |
| Snapseed Looks | Portrait, Smooth, Pop, Accentuate, Faded Glow, Morning, Bright, Fine Art, among 11 |
| 2026 trend writing | Film emulation, cinematic grading, moody/matte, clean true-to-life |

What they agree on: a **punchy colour** family, a **dramatic/contrast** family, a **cinematic** family led by teal-and-orange, a **film/faded** family, a **light vs moody** pair, and **black & white**. Photos' idea of Warm and Cool variants beside a base look is the clearest way to offer "variants", so Vivid and Dramatic follow it, and Cinematic gets its own warm and cool takes.

No brand or film-stock names (no "Portra", "Kodachrome"): they describe the look instead.

## How to read the tables

- Units are the inspector's: Exposure in stops, everything else −100…+100. Blank means 0 (untouched).
- Wheels are written *hue / saturation / luminance*, with hue 0…1 around the wheel (0.08 orange, 0.11 warm yellow-orange, 0.53 teal, 0.60 blue, as Auto and the B&W styles already use) and saturation 0…1. Auto's own grades sit around 0.10, so 0.15+ is strong.
- **Vig** is Vignette strength (negative darkens), at the default radius and softness.
- Values were tuned by eye on the 11 photos in `TestPhotos/` (1 January 2027): Teal & Orange and Cinematic Cool got about twice the wheel strength, Dramatic Warm and Cool moved further apart, and Bleach Bypass became starker than Dramatic. Image quality is the user's call (plan.md).

Columns: **Exp** Exposure · **Con** Contrast · **Hi** Highlights · **Sh** Shadows · **Wh** Whites · **Bl** Blacks · **Tmp** Temperature · **Tnt** Tint · **Sat** Saturation · **Vib** Vibrance · **Clr** Clarity.

## 1. Vivid — more colour and contrast

| Preset | Exp | Con | Hi | Sh | Wh | Bl | Tmp | Tnt | Sat | Vib | Clr | Wheels | Vig |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| **Vivid** | | 15 | −10 | 10 | | | | | 20 | 25 | 5 | | |
| **Vivid Warm** | | 15 | −10 | 10 | | | 15 | 3 | 18 | 25 | 5 | Hi 0.11 / 0.06 | |
| **Vivid Cool** | | 15 | −10 | 10 | | | −15 | | 18 | 25 | 5 | Sh 0.60 / 0.06 | |

Tooltip: "Brighter colour and contrast" (+ ", a little warmer" / ", a little cooler").

## 2. Dramatic — deep shadows, held-back highlights, muted colour

| Preset | Exp | Con | Hi | Sh | Wh | Bl | Tmp | Tnt | Sat | Vib | Clr | Wheels | Vig |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| **Dramatic** | | 35 | −40 | −20 | 10 | −15 | | | −15 | | 25 | | −25 |
| **Dramatic Warm** | | 35 | −40 | −20 | 10 | −15 | 20 | | −12 | | 25 | Mid 0.09 / 0.10 | −25 |
| **Dramatic Cool** | | 35 | −40 | −20 | 10 | −15 | −20 | | −12 | | 25 | Sh 0.60 / 0.14 | −25 |

Photos describes Dramatic as crushing blacks and dulling highlights with slightly less saturation; this matches that.

## 3. Cinematic — graded like a film still

| Preset | Exp | Con | Hi | Sh | Wh | Bl | Tmp | Tnt | Sat | Vib | Clr | Wheels | Vig |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| **Teal & Orange** | | 20 | −15 | | | −10 | | | −10 | 15 | 5 | Sh 0.53 / 0.30 · Mid 0.07 / 0.04 · Hi 0.08 / 0.25 | −10 |
| **Cinematic Warm** | | 10 | −25 | 5 | −10 | 8 | 20 | 4 | −10 | | | Sh 0.08 / 0.08 / +5 · Hi 0.11 / 0.08 | −15 |
| **Cinematic Cool** | −0.2 | 15 | −20 | | | | −25 | 5 | −20 | | 10 | Sh 0.60 / 0.28 · Hi 0.50 / 0.08 | −15 |
| **Bleach Bypass** | | 50 | −10 | | 15 | −20 | | | −60 | | 40 | | −20 |

- **Teal & Orange:** teal shadows, orange highlights, a touch of warmth in the midtones so skin doesn't go grey. Guides agree: strong teal in the shadows, higher saturation in the highlights because they show colour less, midtones near neutral.
- **Cinematic Warm:** golden-hour feature film. Lifted, warm blacks and softened whites.
- **Cinematic Cool:** night or blue-hour thriller. Slightly darker, blue shadows, desaturated.
- **Bleach Bypass:** the silver-retained film-processing look: hard contrast, little colour, gritty detail.

## 4. Film — softer contrast, lifted blacks, gentle colour

| Preset | Exp | Con | Hi | Sh | Wh | Bl | Tmp | Tnt | Sat | Vib | Clr | Wheels | Vig |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| **Warm Film** | | −5 | −20 | 5 | | 15 | 10 | 4 | −5 | 10 | | Sh 0.50 / 0.05 · Hi 0.10 / 0.08 | |
| **Cool Film** | | 5 | −15 | | | 12 | −8 | −4 | −10 | | | Sh 0.45 / 0.08 · Hi 0.14 / 0.04 | |
| **Faded** | | −20 | | | −15 | 30 | | | −15 | | −5 | Sh 0.60 / 0.05 / +8 | |
| **Vintage** | | −15 | −10 | | −20 | 25 | 18 | | −30 | | | Mid 0.10 / 0.10 | −20 |

- **Warm Film:** colour negative film: warm highlights, faintly cool shadows, soft roll-off.
- **Cool Film:** slide or drugstore film with a green-teal shadow cast.
- **Faded:** matte look. Lifted blacks and dimmed whites flatten the ends of the range.
- **Vintage:** yellowed old print: warm, washed-out, darkened corners.

## 5. Mood — light and airy vs dark and moody

| Preset | Exp | Con | Hi | Sh | Wh | Bl | Tmp | Tnt | Sat | Vib | Clr | Wheels | Vig |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| **Light & Airy** | 0.3 | −15 | −20 | 30 | 10 | | 5 | | −10 | 5 | −5 | | |
| **Moody** | −0.3 | 15 | −30 | −15 | | 10 | −5 | | −25 | | 10 | Sh 0.55 / 0.08 | −25 |

- **Light & Airy:** bright, open shadows, soft and pastel. Weddings, interiors, food.
- **Moody:** darker, muted, cool shadows with slightly lifted blacks. Architecture, product, editorial.

## 6. Mono — black & white

These choose an existing Black & White style (`EditorEffects.swift`) and turn Black & White on. No new values.

| Preset | B&W style | Photos equivalent | Look |
|---|---|---|---|
| **Mono** | Clean | Mono | Neutral luminance mix |
| **Noir** | Noir | Noir | Strong contrast, dark skies |
| **Silver** | Silver | Silvertone | Bright, slightly cool silver print |
| **Tonal** | Tonal | — | Soft, low contrast |
| **Sepia** | Sepia | — | Warm brown tint |

Mono presets add no global slider changes, so the B&W card stays the one place that shapes them.

## Full order (the "All" grid)

Original · Vivid · Vivid Warm · Vivid Cool · Dramatic · Dramatic Warm · Dramatic Cool · Teal & Orange · Cinematic Warm · Cinematic Cool · Bleach Bypass · Warm Film · Cool Film · Faded · Vintage · Light & Airy · Moody · Mono · Noir · Silver · Tonal · Sepia

## Gaps: looks that want controls we don't have

Each preset above is honest with today's controls, but some looks are approximations. Add these only if tuning shows the approximation falls short.

| Missing control | Looks it would improve | Today's stand-in |
|---|---|---|
| **Grain** | All Film looks, Vintage, Bleach Bypass, Noir | None. The biggest gap for film looks. |
| **Tone curve** (black point lift, S-curve) | Faded, Vintage, Film | Blacks + and Whites −. Blacks works in log space, so the lift is close but softer than a curve. |
| **Per-colour hue/saturation (HSL)** | Teal & Orange (greens to teal, protect skin), Cinematic Cool, Cool Film | Colour wheels only, which tint by brightness, not by hue. |
| **Glow / halation** | Cinematic Warm, Warm Film, Snapseed-style Faded Glow | None. |

## Checks for the build

- Each preset on each photo in `TestPhotos/` (JPEG, HEIF, HDR, RAW): no clipping beyond what the same sliders give by hand, and HDR stays HDR (no `CIPhotoEffect*`, PRD §3).
- Applying a preset and then Original returns the exact "before" state (a test, like Auto Amount's).
- Amount at 0% equals "before"; at 100% equals the table.
- Skin check: Teal & Orange and Cinematic Cool on the face photos used in Phase 18/23 must not turn skin grey or green.

## Sources

- [Photos filters: Vivid, Dramatic, Mono, Silvertone, Noir](https://www.knowyourmobile.com/user-guides/iphone/iphone-camera-filters/)
- [iPhone camera filters (Adobe)](https://www.adobe.com/creativecloud/photography/discover/iphone-camera-filters.html)
- [Lightroom presets: Style and Subject categories](https://helpx.adobe.com/lightroom/desktop/edit-photos/presets.html)
- [Lightroom on the web: Film-Inspired group, Adaptive presets](https://helpx.adobe.com/lightroom/web/edit-photos/use-presets/apply-presets.html)
- [Pixelmator Pro colour adjustment presets](https://support.apple.com/guide/pixelmator-pro/pix20726fa4e/mac)
- [Snapseed looks (TechRadar)](https://www.techradar.com/cameras/photography/this-is-my-go-to-photo-editor-on-mobile-thats-completely-free-no-strings-attached)
- [Snapseed guide (MacPaw)](https://macpaw.com/how-to/use-snapseed)
- [Trending photo editing styles of 2026](https://filterpixel.com/blog/trending-photo-editing-styles-of-2026-the-complete-guide-to-photography-edits)
- [ON1: photo editing styles](https://www.on1.com/blog/photo-editing-styles/)
- [Cinematic orange and teal in Lightroom (Fstoppers)](https://fstoppers.com/lightroom/create-cinematic-orange-and-teal-color-grade-lightroom-577820)
- [Introducing Color Grading (Adobe)](https://blog.adobe.com/en/publish/2020/10/20/introducing-color-grading)
- [Lightroom colour grading for mood (DIYPhotography)](https://www.diyphotography.net/lightroom-color-grading/)
