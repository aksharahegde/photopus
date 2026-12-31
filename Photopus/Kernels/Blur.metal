#include <CoreImage/CoreImage.h>
using namespace metal;

// Lens blur. "Near" is how much a pixel in front of the focus is blurred and "far" the same behind it, both 0...1
// of the full radius. They stay apart because a near object spreads over what is behind it, and a far one does not.

/// Red is near, green is far. A sharp zone around the focus stays at zero.
[[stitchable]] float4 blurAmounts(coreimage::sample_t depth, float focus, float zone, float falloff) {
    float d = depth.r - focus;
    return float4(saturate((d - zone) / falloff), saturate((-d - zone) / falloff), 0, 1);
}

[[stitchable]] float4 blurTotal(coreimage::sample_t amounts) { return float4(float3(max(amounts.r, amounts.g)), 1); }

/// Between a near object and a far background, depth passes through the focus and a sliver would look sharp.
/// `closed` is the total without such gaps.
[[stitchable]] float4 blurFarClosed(coreimage::sample_t amounts, coreimage::sample_t closed) {
    return float4(float3(max(amounts.g, closed.r - amounts.r)), 1);
}

/// Depth without the subject, so it can be blurred to fill the hole. Green is how much is left.
[[stitchable]] float4 depthHole(coreimage::sample_t depth, coreimage::sample_t hole) {
    float w = 1 - saturate(hole.r);
    return float4(depth.r * w, w, 0, 1);
}
[[stitchable]] float4 depthFill(coreimage::sample_t blurred, coreimage::sample_t depth, coreimage::sample_t hole) {
    float fill = blurred.g > 1e-3 ? blurred.r / blurred.g : depth.r;
    return float4(float3(mix(depth.r, fill, saturate(hole.r))), 1);
}

[[stitchable]] float4 bandMask(float2 middle, float2 axis, float inner, coreimage::destination dest) {
    return float4(float3(smoothstep(inner, 1.0, abs(dot(dest.coord() - middle, axis)))), 1);
}

[[stitchable]] float4 depthView(coreimage::sample_t depth) { return float4(float3(pow(saturate(depth.r), 2.2)), 1); }

/// Everything the gather needs to know about a pixel: near, far, and how much of it is the sharp subject.
[[stitchable]] float4 blurField(coreimage::sample_t near, coreimage::sample_t far, coreimage::sample_t subject) {
    float s = saturate(subject.r);
    return float4(saturate(near.r) * (1 - s), saturate(far.r), s, 1);
}

// Points spread evenly over a disc, starting at an angle.
static float2 disc(int i, float t, float start = 0) {
    float a = 2.39996323 * float(i) + start;
    return sqrt(t) * float2(cos(a), sin(a));
}

static float highlight(float3 c, float boost) {
    float l = max(c.r, max(c.g, c.b));
    return 1 + boost * l * l;
}

/// How much a pixel belongs to whatever is in front around here. `most` is the largest near amount within one radius.
/// Relative, because a leaf is in front of the water even when both are nearer than the focus. On an even slope
/// everything is in front, which is right too: then nothing has to show through.
static float inFront(float near, float most, float radius, float2 limits) {
    return smoothstep(0.35, 0.65, near / max(most, 1e-4)) * smoothstep(limits.x, limits.y, near * radius);
}

/// The photo without what is in front, and without the subject. Alpha is how much is left.
[[stitchable]] float4 blurOpen(coreimage::sample_t image, coreimage::sample_t field, coreimage::sample_t most, float radius, float2 limits) {
    float open = (1 - inFront(field.r, most.r, radius, limits)) * (1 - field.b);
    return float4(image.rgb * open, open);
}

/// Everything except what is in front. A neighbour counts if its own disc reaches this pixel. The subject never counts,
/// so its colour does not leak out. Where something in front covers a pixel, this is `fill`: the surroundings, smoothed.
/// `limits` is where a radius in pixels starts and stops counting as blurred.
[[stitchable]] float4 blurBehind(coreimage::sampler image, coreimage::sampler field, coreimage::sampler most, coreimage::sampler fill,
                                 float radius, float2 limits, float samples, float boost, coreimage::destination dest) {
    float2 p = dest.coord();
    float4 here = field.sample(field.transform(p)), around = fill.sample(fill.transform(p));
    float top = most.sample(most.transform(p)).r;
    float under = inFront(here.r, top, radius, limits) * smoothstep(0.01, 0.1, around.a);
    float reach = max(max(here.r, here.g) * radius, 1.0);
    float3 sum = 0;
    float total = 0;
    for (int i = 0; i < int(samples) && under < 1; i++) {
        float t = (float(i) + 0.5) / samples, r = sqrt(t) * reach;
        float2 q = p + disc(i, t) * reach;
        float4 f = field.sample(field.transform(q));
        float open = (1 - inFront(f.r, top, radius, limits)) * (1 - f.b) * (1 - f.b);
        float3 c = image.sample(image.transform(q)).rgb;
        float w = open * (saturate(max(f.r, f.g) * radius - r + 1) + 1e-4) * highlight(c, boost);
        sum += c * w;
        total += w;
    }
    float3 own = total > 1e-6 ? sum / total : image.sample(image.transform(p)).rgb;
    return float4(mix(own, around.rgb / max(around.a, 0.01), under), 1);
}

/// What is in front, with alpha. It fades out over one radius on both sides of an object's edge.
[[stitchable]] float4 blurFront(coreimage::sampler image, coreimage::sampler field, coreimage::sampler most,
                                float radius, float2 limits, float samples, float boost, coreimage::destination dest) {
    float2 p = dest.coord();
    float top = most.sample(most.transform(p)).r, reach = max(top * radius, 1.0);
    if (top * radius <= limits.x) { return 0; }
    // A different angle for each pixel, or what noise is left would line up into dots.
    float start = 6.2831853 * fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715))));
    float3 sum = 0;
    float total = 0, covered = 0;
    for (int i = 0; i < int(samples); i++) {
        float t = (float(i) + 0.5) / samples, r = sqrt(t) * reach;
        float2 q = p + disc(i, t, start) * reach;
        float near = field.sample(field.transform(q)).r, own = max(near * radius, 1.0);
        // A smaller disc has fewer samples inside it, so each counts for more.
        float a = inFront(near, top, radius, limits) * saturate(own - r + 1) * reach * reach / (own * own);
        float3 c = image.sample(image.transform(q)).rgb;
        float w = a * highlight(c, boost);
        sum += c * w;
        total += w;
        covered += a;
    }
    float alpha = saturate(covered / samples);
    return total > 1e-6 ? float4(sum / total * alpha, alpha) : float4(0);
}

/// Puts the blur under and over the sharp photo. Where nothing is blurred the photo is returned untouched.
/// `limits` here are fractions of the full radius.
[[stitchable]] float4 blurCompose(coreimage::sample_t sharp, coreimage::sample_t behind, coreimage::sample_t front,
                                  coreimage::sample_t near, coreimage::sample_t far, coreimage::sample_t subject, float2 limits) {
    float s = saturate(subject.r), inFocus = max(1 - smoothstep(limits.x, limits.y, max(near.r, far.r)), s);
    float3 c = inFocus >= 1 ? sharp.rgb : mix(behind.rgb, sharp.rgb, inFocus);
    return float4(c * (1 - front.a * (1 - s)) + front.rgb * (1 - s), sharp.a);
}

[[stitchable]] float4 largerRed(coreimage::sample_t a, coreimage::sample_t b) { return float4(max(a.r, b.r), 0, 0, 1); }
