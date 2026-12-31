#include <metal_stdlib>
using namespace metal;

// Brush strokes: each piece between two points is a line with round ends, and each pixel keeps the strongest
// value of its stroke. So a stroke cannot build up where it crosses itself, and needs no spacing between stamps.

struct BrushVertex {
    float4 position [[position]];
    float2 a [[flat]], b [[flat]];
};

/// `coverage` is the current stroke. It lives only while drawing and is empty again after `brushApply`.
struct BrushPixel {
    float mask [[color(0)]];
    float coverage [[color(1)]];
};

struct BrushShape { float2 canvas; float inner, outer; };

// Row 0 of the texture is the bottom of the photo, as Core Image expects.
static float4 place(float2 p, float2 canvas) { return float4(p.x / canvas.x * 2 - 1, 1 - p.y / canvas.y * 2, 0, 1); }

vertex BrushVertex brushSegment(uint corner [[vertex_id]], uint i [[instance_id]],
                                constant float2 *points [[buffer(0)]], constant BrushShape &shape [[buffer(1)]]) {
    float2 a = points[i], b = points[i + 1], d = b - a;
    float l = length(d);
    d = (l > 0 ? d / l : float2(1, 0)) * shape.outer;
    float2 side = float2(-d.y, d.x) * (corner & 2 ? 1 : -1);
    return { place((corner & 1 ? b + d : a - d) + side, shape.canvas), a, b };
}

fragment BrushPixel brushCover(BrushVertex in [[stage_in]], BrushPixel now, constant BrushShape &shape [[buffer(1)]]) {
    float2 ab = in.b - in.a, p = in.position.xy - in.a;
    float away = distance(p, ab * clamp(dot(p, ab) / max(dot(ab, ab), 1e-6), 0.0, 1.0));
    now.coverage = max(now.coverage, 1 - smoothstep(shape.inner, shape.outer, away));
    return now;
}

/// `box` holds the stroke's lowest and highest corner.
vertex BrushVertex brushBox(uint corner [[vertex_id]], constant float4 &box [[buffer(0)]], constant BrushShape &shape [[buffer(1)]]) {
    return { place(float2(corner & 1 ? box.z : box.x, corner & 2 ? box.w : box.y), shape.canvas), 0, 0 };
}

fragment BrushPixel brushApply(BrushVertex in [[stage_in]], BrushPixel now, constant float &opacity [[buffer(0)]], constant bool &erases [[buffer(2)]]) {
    float c = now.coverage * opacity;
    return { erases ? now.mask * (1 - c) : now.mask + (1 - now.mask) * c, 0 };
}
