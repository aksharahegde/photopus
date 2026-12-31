# Phase 19: Auto keeps the highlights

**Goal:** When Auto brightens a photo, it never blows out highlights that weren't blown before: a lit face, a white shirt or the clouds keep their detail.

Not started.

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

- [ ] `AutoFacts.top` from `AutoLook`.
- [ ] `AutoEdit`: the highlight guard after `light`, using `ToneCurve`.
- [ ] Tests: a dark photo with a bright top keeps it below white; an already-clipped top is left alone; user sliders are respected; HDR is skipped; any numbers.
- [ ] **Validate** on the 11 test photos and the scene and face photos.
  - *Done when* no photo gets newly clipped highlights from Auto;
  - and the midtones lose no more than 0.1 EV of their lift on average.
- [ ] Update prd.md §3.8, plan.md and the changelog.
