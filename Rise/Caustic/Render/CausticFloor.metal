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

// floor: size; minutes[] = minute of day sampled at 64 evenly spaced screen rows;
// prisms[] = up to 24 × (x0, x1, y, armedIntensity); tilt = viewing angle (rad);
// touch = (x, y, heat 0…1); dim = global brightness; vermilion = ignition override.
[[ stitchable ]] half4 causticFloor(float2 pos, half4 color,
                                    float2 size,
                                    device const float *minutes, int minuteCount,
                                    device const float *prisms, int prismFloats,
                                    float2 tilt, float3 touch, float dim, float vermilion,
                                    float4 floorRect) {
    using namespace caustic;
    // Inside the floor quad only; outside (the walls) is drawn by the bevel pass.
    float2 uv = pos / size;

    // Mineral grain (fixed to the stone, so it parallaxes with the floor rect).
    float2 sp = (pos - floorRect.xy);
    float grain = fbm(sp * 0.9) * 0.55 + hash(sp) * 0.45;
    // Anisotropic brushed graduation grooves (horizontal), very faint.
    float grooves = 0.5 + 0.5 * sin(sp.y * 1.7 + fbm(sp * float2(0.02, 0.6)) * 6.0);

    // Circadian wash: minute under this row.
    float row = clamp(uv.y * float(minuteCount - 1), 0.0, float(minuteCount - 1));
    int i0 = int(floor(row));
    int i1 = min(i0 + 1, minuteCount - 1);
    float m0 = minutes[i0], m1 = minutes[i1];
    // Interpolate cyclically across midnight.
    float dm = m1 - m0;
    if (dm > 720.0) dm -= 1440.0;
    if (dm < -720.0) dm += 1440.0;
    float minute = m0 + dm * fract(row);

    float3 obsidian = float3(0.043, 0.047, 0.055); // #0B0C0E
    float3 c = obsidian * (0.78 + 0.32 * grain) + wash(minute) * 0.55;
    c *= 0.94 + 0.06 * grooves;

    // Grazing specular across the grain from the tilt-coupled light.
    float2 L = normalize(float2(0.35 + tilt.x * 6.0, -0.8 + tilt.y * 6.0));
    float2 gradG = float2(fbm((sp + float2(0.7, 0)) * 0.9) - fbm((sp - float2(0.7, 0)) * 0.9),
                          fbm((sp + float2(0, 0.7)) * 0.9) - fbm((sp - float2(0, 0.7)) * 0.9));
    float glint = pow(max(0.0, dot(normalize(gradG + 1e-4), L)), 18.0) * (0.04 + length(tilt) * 1.2);
    c += float3(0.55, 0.50, 0.42) * glint;

    // Caustic envelopes beneath armed prisms: rays from an upper-left dawn
    // source refract through the bar and converge a few points below it.
    float3 caustics = float3(0.0);
    int n = prismFloats / 4;
    for (int k = 0; k < n; k++) {
        float x0 = prisms[k * 4], x1 = prisms[k * 4 + 1], y = prisms[k * 4 + 2], armed = prisms[k * 4 + 3];
        if (armed <= 0.001) continue;
        float d = barSDF(pos, x0, x1, y, 2.0);
        // Focal line sits 9 pt below the bar; dispersion pulls R/B foci apart.
        float base = y + 9.0 + tilt.y * 40.0;
        float inside = smoothstep(x0 - 6.0, x0 + 4.0, pos.x) * (1.0 - smoothstep(x1 - 4.0, x1 + 6.0, pos.x));
        float r = exp(-pow((pos.y - (base + 0.9)) / 1.2, 2.0));
        float g = exp(-pow((pos.y - base) / 1.1, 2.0));
        float b = exp(-pow((pos.y - (base - 0.9)) / 1.3, 2.0));
        // Soft fan of refracted light between bar and focus, and a halo.
        float fan = exp(-max(d, 0.0) / 9.0) * 0.22;
        // Caustic ripples along the line: bright cusps where rays cross.
        float cusp = 0.65 + 0.35 * pow(abs(sin((pos.x - x0) * 0.19 + y * 0.03)), 6.0);
        float3 amberC = float3(0.94, 0.64, 0.26);
        float3 col = float3(r, g * 0.9, b * 0.55) * cusp * 0.9 + amberC * fan;
        // Ignition override: the ringing prism blazes vermilion-amber.
        float3 tint = mix(float3(1.0), float3(1.15, 0.55, 0.32), vermilion * step(1.5, armed));
        caustics += col * inside * min(armed, 1.0) * tint;
    }
    c += caustics;

    // Meniscus under a pressing thumb: stone heats into a glowing amber ring.
    if (touch.z > 0.001) {
        float dt = length(pos - touch.xy);
        float ring = exp(-pow((dt - 14.0 * touch.z) / 4.0, 2.0)) * touch.z;
        float core = exp(-dt * dt / (120.0 * touch.z + 1.0)) * touch.z * 0.5;
        c += float3(0.94, 0.56, 0.20) * (ring * 0.9 + core);
    }

    c *= dim;
    // Vignette towards the walls (light absorbed by the matte stone).
    float2 q = uv - 0.5;
    c *= 1.0 - dot(q, q) * 0.6;
    return half4(half3(c), 1.0);
}

// Projected light on stone (§7.4): crisp core + warm chromatic bloom, then the
// stone's grain occludes it slightly so numerals read as light *on* the floor.
[[ stitchable ]] half4 causticProjection(float2 pos, SwiftUI::Layer layer, float bloom, float grain) {
    using namespace caustic;
    half4 core = layer.sample(pos);
    half4 acc = half4(0);
    float total = 0.0;
    for (int dx = -2; dx <= 2; dx++) {
        for (int dy = -2; dy <= 2; dy++) {
            float2 o = float2(dx, dy) * bloom;
            float w = exp(-float(dx * dx + dy * dy) / 3.0);
            acc += layer.sample(pos + o) * half(w);
            total += w;
        }
    }
    acc /= half(total);
    // Chromatic fringe: red spreads a touch wider than blue.
    half r = layer.sample(pos + float2(0.6, 0)).r;
    half b = layer.sample(pos - float2(0.6, 0)).b;
    half4 lit = half4(max(core.r, r), core.g, max(core.b * 0.9h, b * 0.8h), core.a);
    float occl = 0.82 + 0.18 * hash(floor(pos * 0.9));
    half4 outc = lit * half(mix(1.0, occl, grain)) + acc * 0.9h;
    return half4(outc.rgb, max(outc.a, acc.a * 0.9h));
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
