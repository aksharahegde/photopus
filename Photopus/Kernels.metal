#include <CoreImage/CoreImage.h>
using namespace metal;

// Trivial kernel proving the Core Image Metal build settings work.
// Replaced by real kernels in Phase 2.
[[stitchable]] float4 scaleRGB(coreimage::sample_t s, float factor) {
    return float4(s.rgb * factor, s.a);
}
