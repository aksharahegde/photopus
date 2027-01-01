# Phase 19: Auto keeps the highlights

**Goal:** When Auto brightens a photo, it never blows out highlights that weren't blown before: a lit face, a white shirt or the clouds keep their detail.

**Dropped.** Built, validated and reviewed, then taken out: the problem it solves doesn't exist in Photopus, and the fix could cause it. See *Why it was dropped*.

## The problem

Auto lifts a dark photo by up to +0.7 EV. Its highlights rule only looks at where the brightest twentieth *starts* (`bright > 1.6` gives −15 highlights), and it never asks what the lift does to the brightest pixels. A dim room with a window, or a dark portrait with a lit cheek, comes out with white patches that have no detail. Once clipped in the export, that detail is gone.

## Research

- Photographers "expose to the right" but stop short of clipping. Lightroom's Auto and most raw converters lift the midtones and pull back the highlights in the same move, so the top of the histogram stays below white.
- Clipping is bad when it is new. A light bulb, the sun or a specular glint was white already and should stay white. So the rule compares the planned edit with the photo, not with an ideal.
- Photopus already has the curve on the CPU (`ToneCurve`, compared with the Metal kernel by a test). Auto can predict where a pixel ends up without rendering.

## Design

```text
AutoLook:  top = level(0.99)          the brightest hundredth starts here (on the `middle` scale)
AutoEdit, after the global light and only in SDR:
  white = log2(1 / 0.18) ≈ 2.47
  was   = top                         where it starts now
  will  = log2(ToneCurve(a)(0.18 · 2^top) / 0.18)
  if will > white − 0.1 and was < white − 0.1:        new clipping
     highlights: lower in steps of 5, down to −50, until it fits
     still over → exposure: lower until it fits, never below what the photo had (0)
```

| Question | Decision | Why |
|---|---|---|
| Which pixels | The brightest 1% | The 5% level is too low to see a cheek or a window; the very top is glints that should stay white |
| Margin | 0.1 EV below white | JPEG rounding and the later grades (vibrance, the highlight colour) can push it a little further |
| Order | Highlights first, then exposure | Highlights pulls only the top, so the midtones keep their lift |
| Already clipped | Leave it | A bulb or the sun is meant to be white; pulling it grey looks worse |
| HDR | Skip | There is headroom above white, and `raisePeak` handles it |
| Set by the user | Leave Highlights or Exposure alone if the user set them | As for every Auto slider |

## Order of work

- [x] `AutoFacts.top` from `AutoLook`.
- [x] `AutoEdit`: the highlight guard after `light`, using `ToneCurve`.
- [x] Tests: a dark photo with a bright top keeps it below white; an already-clipped top is left alone; user sliders are respected; HDR is skipped; any numbers.
- [x] **Validate** on the 11 test photos and the scene and face photos.
  - *Done when* no photo gets newly clipped highlights from Auto;
  - and the midtones lose no more than 0.1 EV of their lift on average.
- [ ] Update prd.md §3.8, plan.md and the changelog.

## Why it was dropped

**It never acted.** On 33 photos (the 11 test photos, the face and scene photos, and four dim rooms with bright windows from Wikimedia Commons) the guard changed nothing. Auto's lifts are small (+0.7 at most, +0.2 at night), and the brightest hundredth either stayed well below white or was white already. The closest was a sunlit living room at 2.29 against a limit of 2.37.

**The premise was wrong.** The review read the SDR output stage. `fit` in `Adjust.metal` rolls brightness off from half of white up to a peak predicted by the same `ToneCurve` (`RenderGraph.peak`), so a lift squeezes highlights towards white instead of clipping them. Detail below source white survives any of Auto's lifts.

**The fix could cause the harm.** Pulling Highlights lowers that predicted peak more than it dims a bright saturated colour, so a pure red that rolled off smoothly before would hard-clip at its maximum channel. Saturated flowers, neon and blue skies would lose detail *because of* the guard.

The review also found:
- **Taste would learn from a different baseline.** `Taste.Base.auto` is planned on a fresh SDR state, so HDR documents and user-set sliders would teach offsets nobody made.
- **The taste nudge bypasses the guard.**
- **It greys pages.** It pulled Highlights on documents, which are meant to be white.

None of these is worth fixing for a rule that never acts.

**What would be worth doing instead:** guard the *maximum channel* of saturated colours against vibrance and saturation, which do raise channels without moving the peak. That needs a measurement Auto doesn't have yet (the brightest saturated pixels), and evidence on real photos that it happens.

**Measured later (2027-01-01, before a planned Phase 24): it doesn't happen.** On 33 photos (the 11 test photos, the 12 scene photos and 10 portraits) the share of pixels with a clipped channel but a real colour (one channel at 254 or more, another under 200) was counted before and after Auto, on the finished preview:

- **Auto lowered it on 24 photos and left it at 0 on 5.** The largest drop was 1.02% → 0.0004%, because its Highlights pull outweighs its colour boosts.
- **It rose on 4, by at most 0.09 percentage points:** food photos with +8 vibrance (up to +0.03), a floodlit building at night (+0.09) and one portrait (+0.04).

So a colour guard isn't worth building, and Phase 24 went elsewhere.
