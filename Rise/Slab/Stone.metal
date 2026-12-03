#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Matte basalt: fine mineral grain, rare bright flecks, and a broad soft sheen
// whose position follows the phone's tilt. Static unless `tilt` changes.

namespace {
    float hash21(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }
    float noise(float2 p) {
        float2 i = floor(p), f = fract(p);
        float a = hash21(i), b = hash21(i + float2(1, 0)), c = hash21(i + float2(0, 1)), d = hash21(i + float2(1, 1));
        float2 u = f * f * (3.0 - 2.0 * f);
        return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
    }
}

[[ stitchable ]] half4 stoneGrain(float2 pos, half4 color, float2 size, float2 tilt, float strength) {
    if (color.a < 0.002) return color;
    float fine = hash21(floor(pos * 1.3)) - 0.5;
    float mottled = noise(pos / 38.0) - 0.5;
    float fleck = step(0.9965, hash21(floor(pos * 0.7) + 17.0)) * 0.07;
    float2 lp = size * float2(0.5 + tilt.x * 0.55, 0.12 + tilt.y * 0.45);
    float2 d = (pos - lp) / max(size.x, 1.0);
    float sheen = exp(-dot(d, d) * 3.2) * 0.075 * strength;
    float v = fine * 0.028 + mottled * 0.035 + fleck + sheen;
    return half4(color.rgb + half(v) * color.a, color.a);
}
