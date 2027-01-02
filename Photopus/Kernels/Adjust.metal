#include <CoreImage/CoreImage.h>
using namespace metal;

// All kernels work in extended linear Display P3. Values above 1.0 are HDR and must survive.

constant float3 kLuma = float3(0.2289746, 0.6917385, 0.0792869);
constant float kGrey = 0.18;

static float stops(float y) { return log2(max(y, 1e-6) / kGrey); }

// Must match ToneCurve in Swift. Each step alone is monotonic, so tones can never swap order.
static float toneCurve(float l, float ev, float contrast, float hi, float sh, float wh, float bl) {
    l += ev;
    l += contrast * 0.5 * l / (1 + (l / 3) * (l / 3));
    l += hi * 1.5 * smoothstep(-1.0, 2.5, l);
    l += sh * 1.5 * (1 - smoothstep(-4.0, 0.5, l));
    l += wh * 0.8 * smoothstep(0.5, 3.0, l);
    l += bl * 1.5 * (1 - smoothstep(-7.0, -2.0, l));
    return l;
}

[[stitchable]] float4 tone(coreimage::sample_t s, float ev, float contrast, float hi, float sh, float wh, float bl) {
    float l = stops(dot(s.rgb, kLuma));
    return float4(s.rgb * exp2(toneCurve(l, ev, contrast, hi, sh, wh, bl) - l), s.a);
}

// Each wheel is (tint rgb with zero luminance, brightness in stops).
[[stitchable]] float4 grade(coreimage::sample_t s, float4 shadow, float4 mid, float4 high) {
    float y = dot(s.rgb, kLuma);
    float l = stops(y);
    float ws = 1 - smoothstep(-4.0, 0.0, l), wh = smoothstep(-1.0, 2.5, l);
    float wm = max(0.0, 1 - ws - wh);
    float4 g = shadow * ws + mid * wm + high * wh;
    return float4((s.rgb + max(y, 0.0) * g.rgb) * exp2(g.w), s.a);
}

// Clarity: a guided filter on log brightness, run at a small fixed size.
[[stitchable]] float4 logMoments(coreimage::sample_t s) {
    float l = max(stops(dot(s.rgb, kLuma)), -8.0);
    return float4(l, l * l, 0, 1);
}

[[stitchable]] float4 guidedCoefficients(coreimage::sample_t mean, float epsilon) {
    float variance = max(mean.g - mean.r * mean.r, 0.0);
    float a = variance / (variance + epsilon);
    return float4(a, mean.r * (1 - a), 0, 1);
}

[[stitchable]] float4 clarity(coreimage::sample_t s, coreimage::sample_t ab, float amount) {
    float l = max(stops(dot(s.rgb, kLuma)), -8.0);
    float detail = l - (ab.r * l + ab.g);
    return float4(s.rgb * exp2(clamp(detail * amount, -1.5, 1.5)), s.a);
}

// Noise reduction: brightness from a guided filter on log brightness (`ab`, from guidedCoefficients), colour from a
// wider blur (`wide`), mixed in only away from edges: `edge.r` is near 1 at an edge and near 0 on flat ground, measured
// on a lightly blurred copy so noise doesn't count as edges. Colour is the ratio to brightness, so smoothing it leaves
// brightness alone. `mean.r` is the local mean of log brightness.
[[stitchable]] float4 denoise(coreimage::sample_t s, coreimage::sample_t ab, coreimage::sample_t wide, coreimage::sample_t mean, coreimage::sample_t edge,
                              float chroma, float reach) {
    float floorY = kGrey * exp2(-8.0);
    float y = max(dot(s.rgb, kLuma), floorY), yw = max(dot(wide.rgb, kLuma), floorY);
    // A guided filter keeps lone outliers, so a speck far from its neighbourhood (in log terms, which a bright pixel
    // can't drag up) is first brought within `reach` stops of it. Wider at low amounts, so detail is kept.
    float l = clamp(stops(y), mean.r - reach, mean.r + reach);
    float smooth = kGrey * exp2(ab.r * l + ab.g);
    float3 colour = mix(s.rgb / y, wide.rgb / yw, chroma * (1 - clamp(edge.r, 0.0, 1.0)));
    return float4(colour * smooth, s.a);
}

// Dehaze, by the dark channel prior (He, Sun, Tang 2009): a hazy pixel is J·t + A·(1 − t). `A`, the airlight, is grey
// here and comes as a constant image. The haze in each place, `d` = dark channel / A, is made to follow the photo's
// edges by a guided filter against log brightness (Kernels.hazeMoments, then hazeCoefficients), run at a small size.
[[stitchable]] float4 darkChannel(coreimage::sample_t s) {
    float d = min(s.r, min(s.g, s.b));
    return float4(float3(clamp(d, 0.0, 1.0)), 1);
}

[[stitchable]] float4 hazeMoments(coreimage::sample_t s, coreimage::sample_t dark, coreimage::sample_t airlight) {
    float l = max(stops(dot(s.rgb, kLuma)), -8.0);
    float d = clamp(dark.r / max(airlight.r, 1e-3), 0.0, 1.0);
    return float4(l, d, l * l, l * d);
}

[[stitchable]] float4 hazeCoefficients(coreimage::sample_t mean, float epsilon) {
    float variance = max(mean.b - mean.r * mean.r, 0.0), covariance = mean.a - mean.r * mean.g;
    float a = covariance / (variance + epsilon);
    return float4(a, mean.g - a * mean.r, 0, 1);
}

// Adding haze, from the depth map (0 far … 1 near, inverse depth): `1/depth − 1` is a relative distance, 0 at the nearest
// point, and `1 − e^(−βz)` is the haze model's `1 − t` for it.
[[stitchable]] float4 hazeByDepth(coreimage::sample_t depth, float beta) {
    float z = 1 / max(clamp(depth.r, 0.0, 1.0), 0.02) - 1;
    return float4(float3(1 - exp(-beta * z)), 1);
}

// Premultiplied colour weighted by haze², so an area average gives the colour of the far part as rgb / alpha.
[[stitchable]] float4 hazeWeight(coreimage::sample_t s, coreimage::sample_t d) {
    float w = clamp(d.r, 0.0, 1.0);
    w *= w;
    return float4(clamp(s.rgb, 0.0, 1.0) * w, w);
}

// `omega` is 0.95 × the slider: positive takes the haze out, negative adds more where there already is some (further away).
// `t` never goes below `floor`, so thick haze and sky aren't stretched into noise. Removing uses the grey airlight;
// adding tints it half way towards `far`, the colour of the far part, at the same brightness unless a channel would pass 1.
[[stitchable]] float4 dehaze(coreimage::sample_t s, coreimage::sample_t ab, coreimage::sample_t airlight, coreimage::sample_t far, float omega, float floor) {
    float l = max(stops(dot(s.rgb, kLuma)), -8.0);
    float d = clamp(ab.r * l + ab.g, 0.0, 1.0), t = 1 - abs(omega) * d, a = max(airlight.r, 1e-3);
    if (omega > 0) { return float4(max((s.rgb - a) / max(t, floor) + a, 0.0), s.a); }
    float3 c = float3(a);
    if (far.a > 1e-4) {
        float3 colour = far.rgb / far.a;
        colour *= a / max(dot(colour, kLuma), 1e-3);
        colour /= max(max(colour.r, max(colour.g, colour.b)), 1.0); // a saturated colour can't push a channel past 1
        c = mix(c, colour, 0.5);
    }
    return float4(s.rgb * t + c * (1 - t), s.a);
}

// Unsharp mask in one pass: nine smoothed samples stand in for a small Gaussian blur.
[[stitchable]] float4 sharpen(coreimage::sampler image, float radius, float amount, coreimage::destination dest) {
    float2 p = dest.coord();
    float d = radius * M_SQRT2_F;
    float4 s = image.sample(image.transform(p));
    float3 blur = s.rgb * 4;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            if (x == 0 && y == 0) { continue; }
            blur += image.sample(image.transform(p + float2(x, y) * d)).rgb * ((x == 0 || y == 0) ? 2 : 1);
        }
    }
    return float4(s.rgb + (s.rgb - blur / 16) * amount, s.a);
}

// Fits brightness up to `peak` into `target`. Below half of target nothing changes, and when
// peak equals target the curve is a straight line, so an unedited SDR photo is untouched.
static float4 fit(float4 s, float target, float peak) {
    float3 c = select(s.rgb, float3(0), isnan(s.rgb) || isinf(s.rgb));
    c = max(c, 0.0);
    float m = max(c.r, max(c.g, c.b)), knee = target * 0.5;
    if (m > knee && peak > target) {
        float range = target - knee, limit = (peak - knee) / range, u = (min(m, peak) - knee) / range;
        c *= (knee + range * u * (1 + u / (limit * limit)) / (1 + u)) / m;
    } else if (m > target) {
        c *= target / m;
    }
    return float4(min(c, target), s.a);
}

[[stitchable]] float4 rollOff(coreimage::sample_t s, float target, float peak) { return fit(s, target, peak); }

// The same, when local edits make some areas brighter than others.
[[stitchable]] float4 rollOffMasked(coreimage::sample_t s, coreimage::sample_t peak, float target) { return fit(s, target, peak.r); }

// How a local edit changes the brightest value possible at each pixel. `gain` comes from the highlight wheel.
[[stitchable]] float4 raisePeak(coreimage::sample_t peak, coreimage::sample_t mask, float opacity, float ev, float contrast, float hi, float sh, float wh, float bl, float gain) {
    float after = kGrey * exp2(toneCurve(stops(peak.r), ev, contrast, hi, sh, wh, bl)) * gain;
    return float4(float3(mix(peak.r, max(after, 1.0), clamp(mask.r, 0.0, 1.0) * opacity)), 1);
}

// Marks HDR areas with diagonal stripes. `period` is in screen pixels.
[[stitchable]] float4 hdrStripes(coreimage::sample_t s, float4 color, float period, coreimage::destination dest) {
    float2 p = dest.coord();
    bool stripe = fract((p.x + p.y) / (period * M_SQRT2_F)) < 0.4;
    return (max(s.r, max(s.g, s.b)) > 1.0 && stripe) ? color : float4(0);
}

// The histogram's first and last of 256 levels once encoded with the sRGB curve, in linear light.
constant float kClippedHigh = 0.9870; // 255/256 encoded
constant float kClippedLow = 0.0003;  // 1/256 encoded
/// Show Clipping (Phase 43): pure white in any channel in `high`, pure black in all in `low`, nothing elsewhere. Premultiplied colours.
/// The thresholds are the histogram's end levels in linear light. Transparent pixels, such as a turned photo's corners, are neither.
[[stitchable]] float4 clipping(coreimage::sample_t s, float4 high, float4 low) {
    if (s.a < 0.5) return float4(0);
    float m = max(s.r, max(s.g, s.b)) / s.a;
    return m >= kClippedHigh ? high : m <= kClippedLow ? low : float4(0);
}

/// The brightest channel in all three, for the histogram's clipping, so it uses the overlay's rule.
[[stitchable]] float4 brightestChannel(coreimage::sample_t s) {
    float m = max(s.r, max(s.g, s.b));
    return float4(m, m, m, s.a);
}
