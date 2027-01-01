#include <CoreImage/CoreImage.h>
using namespace metal;

// Masks are 0...1 in red. Coordinates are pixels with y pointing up.

// `axis` is the direction across the gradient divided by the length of its soft part.
[[stitchable]] float4 linearMask(float2 middle, float2 axis, coreimage::destination dest) {
    float t = dot(dest.coord() - middle, axis);
    return float4(float3(1 - smoothstep(-0.5, 0.5, t)), 1);
}

[[stitchable]] float4 radialMask(float2 center, float2 radii, float2 turn, float inner, float inverted, coreimage::destination dest) {
    float2 d = dest.coord() - center;
    float2 p = float2(d.x * turn.x + d.y * turn.y, d.y * turn.x - d.x * turn.y) / radii;
    float m = 1 - smoothstep(inner, 1.0, length(p));
    return float4(float3(mix(m, 1 - m, inverted)), 1);
}

[[stitchable]] float4 invertMask(coreimage::sample_t m) { return float4(float3(1 - m.r), 1); }

// Whatever is neither sky nor water.
[[stitchable]] float4 landMask(coreimage::sample_t sky, coreimage::sample_t water) {
    return float4(float3(clamp(1 - sky.r - water.r, 0.0, 1.0)), 1);
}

// Sky's or water's share once the subject keeps its own edge and sky and water together are at most 1,
// so Subject, Sky, Water and Land edits never double up or leave a gap. See docs/phases/phase-27.md.
[[stitchable]] float4 areaShare(coreimage::sample_t own, coreimage::sample_t other, coreimage::sample_t subject) {
    float a = clamp(own.r, 0.0, 1.0), total = a + clamp(other.r, 0.0, 1.0);
    if (total > 1.0) a /= total;
    return float4(float3(a * (1.0 - clamp(subject.r, 0.0, 1.0))), 1);
}

// A plant's, building's or ground's share: the parts share what land has left once the subject keeps its own edge.
// With sky, water and the subject, everything adds up to at most 1. See docs/phases/phase-30.md.
[[stitchable]] float4 partShare(coreimage::sample_t own, coreimage::sample_t a, coreimage::sample_t b, coreimage::sample_t land, coreimage::sample_t subject) {
    float o = clamp(own.r, 0.0, 1.0), total = o + clamp(a.r, 0.0, 1.0) + clamp(b.r, 0.0, 1.0);
    if (total > 1.0) o /= total;
    return float4(float3(o * clamp(clamp(land.r, 0.0, 1.0) - clamp(subject.r, 0.0, 1.0), 0.0, 1.0)), 1);
}

// A plain mix, so values above 1.0 and below 0 survive.
[[stitchable]] float4 blendEdit(coreimage::sample_t before, coreimage::sample_t after, coreimage::sample_t mask, float opacity) {
    return mix(before, after, clamp(mask.r, 0.0, 1.0) * opacity);
}

[[stitchable]] float4 maskOverlay(coreimage::sample_t mask, float4 color) {
    return color * clamp(mask.r, 0.0, 1.0);
}
