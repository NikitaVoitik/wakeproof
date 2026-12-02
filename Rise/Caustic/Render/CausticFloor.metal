#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// The Caustic Chamber floor pass (§7.1). Honed obsidian with mineral grain and
// anisotropic graduation grooves, the circadian wash keyed to the time manifold,
// and analytic caustic envelopes: light from the dawn source is bent through
// each standing prism (a 2D SDF of the crystal bar), focused into a sharp line
// on the stone with thin-film chromatic dispersion (R/G/B focus at slightly
// different depths). Pure function of its inputs: nothing animates by itself.

namespace caustic {
    float hash(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }

    float noise(float2 p) {
        float2 i = floor(p), f = fract(p);
        float a = hash(i), b = hash(i + float2(1, 0)), c = hash(i + float2(0, 1)), d = hash(i + float2(1, 1));
        float2 u = f * f * (3.0 - 2.0 * f);
        return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
    }

    float fbm(float2 p) {
        float v = 0.0, a = 0.5;
        for (int i = 0; i < 4; i++) { v += a * noise(p); p *= 2.03; a *= 0.5; }
        return v;
    }

    // Circadian wash colour for a minute of the day.
    float3 wash(float m) {
        float3 ink = float3(0.035, 0.040, 0.090);
        float3 ember = float3(0.160, 0.065, 0.020);
        float3 slate = float3(0.050, 0.058, 0.066);
        float3 copper = float3(0.120, 0.060, 0.035);
        m = fmod(m + 1440.0, 1440.0);
        float3 c = ink;
        c = mix(c, ember, smoothstep(270.0, 360.0, m));          // 04:30 → 06:00
        c = mix(c, slate, smoothstep(450.0, 600.0, m));          // 07:30 → 10:00
        c = mix(c, copper, smoothstep(1020.0, 1110.0, m));       // 17:00 → 18:30
        c = mix(c, ink, smoothstep(1230.0, 1380.0, m));          // 20:30 → 23:00
        return c;
    }

    // SDF of a horizontal crystal bar (x0..x1 at y, half-thickness h).
    float barSDF(float2 p, float x0, float x1, float y, float h) {
        float2 c = float2((x0 + x1) * 0.5, y);
        float2 e = float2((x1 - x0) * 0.5, h);
        float2 d = abs(p - c) - e;
        return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
    }
}

// Sobel/edge-contour ghost plate (§7.7 Photo): the reference picture becomes
// translucent amber-etched contours over the live viewfinder.
[[ stitchable ]] half4 causticGhostPlate(float2 pos, SwiftUI::Layer layer, float strength) {
    float3 w = float3(0.299, 0.587, 0.114);
    float tl = dot(float3(layer.sample(pos + float2(-1, -1)).rgb), w);
    float t  = dot(float3(layer.sample(pos + float2( 0, -1)).rgb), w);
    float tr = dot(float3(layer.sample(pos + float2( 1, -1)).rgb), w);
    float l  = dot(float3(layer.sample(pos + float2(-1,  0)).rgb), w);
    float r  = dot(float3(layer.sample(pos + float2( 1,  0)).rgb), w);
    float bl = dot(float3(layer.sample(pos + float2(-1,  1)).rgb), w);
    float b  = dot(float3(layer.sample(pos + float2( 0,  1)).rgb), w);
    float br = dot(float3(layer.sample(pos + float2( 1,  1)).rgb), w);
    float gx = -tl - 2.0 * l - bl + tr + 2.0 * r + br;
    float gy = -tl - 2.0 * t - tr + bl + 2.0 * b + br;
    float e = smoothstep(0.12, 0.5, sqrt(gx * gx + gy * gy)) * strength;
    return half4(half3(0.94, 0.64, 0.26) * half(e), half(e));
}

// Dark-adapted live video (§5.7): luminance only, pushed into candle-amber,
// blacks crushed, highlights capped so nothing glares at 6 a.m.
[[ stitchable ]] half4 causticNocturnal(float2 pos, half4 c, float lift) {
    float y = dot(float3(c.rgb), float3(0.299, 0.587, 0.114));
    y = clamp((y - 0.04) * (0.9 + lift), 0.0, 0.62);
    float3 amber = float3(0.90, 0.56, 0.22);
    return half4(half3(amber * y), c.a);
}
