#include <CoreImage/CoreImage.h>
using namespace metal;

static float4 weights(float t) {
    float t2 = t * t, t3 = t2 * t;
    return 0.5 * float4(-t + 2 * t2 - t3, 2 - 5 * t2 + 3 * t3, t + 4 * t2 - 3 * t3, t3 - t2);
}

/// Turns the photo around `center` with bicubic sampling, which keeps fine detail that the standard method blurs.
/// `turn` is the cosine and sine of the angle, and `origin` is where the crop starts on the turned photo.
[[stitchable]] float4 turnPhoto(coreimage::sampler image, float2 center, float2 turn, float2 origin, coreimage::destination dest) {
    float2 d = dest.coord() + origin - center;
    float2 p = center + float2(d.x * turn.x + d.y * turn.y, d.y * turn.x - d.x * turn.y) - 0.5;
    float2 base = floor(p);
    float4 wx = weights(p.x - base.x), wy = weights(p.y - base.y);
    float4 sum = 0, low = INFINITY, high = -INFINITY;
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            float4 c = image.sample(image.transform(base + float2(x, y) - 0.5));
            sum += c * wx[x] * wy[y];
            low = min(low, c);
            high = max(high, c);
        }
    }
    return clamp(sum, low, high); // no halos, and nothing brighter than the photo
}

/// `half` is half the frame, so the distance is 1 at its corners. `strength` is in stops at the edge.
[[stitchable]] float4 vignette(coreimage::sample_t s, float2 center, float2 half_, float strength, float start, float end, coreimage::destination dest) {
    float d = length((dest.coord() - center) / half_) * M_SQRT1_2_F;
    return float4(s.rgb * exp2(strength * smoothstep(start, end, d)), s.a);
}

[[stitchable]] float4 atLeastOne(coreimage::sample_t s) { return float4(max(s.rgb, 1.0), 1); }

/// Up to half an 8-bit level of noise either way, so rounding leaves no steps.
[[stitchable]] float4 dither(coreimage::sample_t s, coreimage::destination dest) {
    float2 p = floor(dest.coord());
    float noise = fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715)))) - 0.5;
    // How much one encoded level is in linear light, at this brightness.
    return float4(s.rgb + noise / 255 * max(2.2 * pow(max(s.rgb, 0.0), 0.545), 0.077), s.a);
}
