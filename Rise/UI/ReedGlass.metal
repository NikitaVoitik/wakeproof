#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Reeded (fluted) glass over a light. Each vertical rib is a little cylindrical
// lens: it squeezes and mirrors a wider slice of what's behind it, so a soft
// gradient turns into a run of bright, curved ribs. `amplitude` 1 is fully
// fluted, 0 is clear flat glass. Everything is a pure function of its inputs:
// nothing here ticks on its own.

namespace {
    // Local position across one rib, -1 ... 1, with optional horizon squeeze
    // (ribs crowd together towards the right edge, receding into "until done").
    float ribU(float x, float width, float rib, float horizon) {
        float t = x / max(width, 1.0);
        float warped = x * (1.0 + horizon * t);
        return fract(warped / max(rib, 3.0)) * 2.0 - 1.0;
    }

    half4 fluted(float2 pos, SwiftUI::Layer layer, float2 size, float rib, float amp, float light, float horizon) {
        float u = ribU(pos.x, size.x, rib, horizon);
        // Cylinder lens: sample further out towards each rib's edge, mirrored.
        float bend = -u * rib * 1.15 * amp;
        float x = pos.x + bend + light;
        float maxX = size.x - 1.0;
        half r = layer.sample(float2(clamp(x + bend * 0.07, 0.0, maxX), pos.y)).r;
        half g = layer.sample(float2(clamp(x, 0.0, maxX), pos.y)).g;
        half b = layer.sample(float2(clamp(x - bend * 0.07, 0.0, maxX), pos.y)).b;
        half a = layer.sample(pos).a;

        // A grazing highlight that slides with the light, and a soft trough
        // where two ribs meet.
        float hx = 0.35 - light * 0.03;
        float spec = pow(max(0.0, 1.0 - abs(u - hx)), 10.0) * 0.28 * amp;
        float trough = 1.0 - smoothstep(0.72, 1.0, abs(u)) * 0.28 * amp;
        half3 col = half3(r, g, b) * half(trough) + half3(1.0, 0.93, 0.84) * half(spec) * a;
        return half4(col, a);
    }
}

[[ stitchable ]] half4 reedGlass(float2 pos, SwiftUI::Layer layer,
                                 float2 size, float rib, float amplitude, float light,
                                 float activeWidth, float horizon, float dimWidth) {
    // Fluting stops at activeWidth (a fixed number of backups), then clear glass.
    float mask = 1.0 - smoothstep(activeWidth - 6.0, activeWidth + 6.0, pos.x);
    float amp = amplitude * mask;
    half4 c = amp < 0.001 ? layer.sample(pos) : fluted(pos, layer, size, rib, amp, light, horizon);
    // Backups that already rang are dimmed.
    float dim = 1.0 - (1.0 - smoothstep(dimWidth - 1.5, dimWidth + 1.5, pos.x)) * 0.62;
    return half4(c.rgb * half(dim), c.a);
}

// The hold lens: flutes melt flat from the centre outward as `clear` goes 0 → 1,
// and the light behind turns to `tint`.
[[ stitchable ]] half4 radialReedGlass(float2 pos, SwiftUI::Layer layer,
                                       float2 size, float rib, float amplitude, float clear, half4 tint) {
    float d = length(pos - size * 0.5) / (min(size.x, size.y) * 0.5);
    float radius = clear * 1.2;
    float outside = smoothstep(radius - 0.14, radius + 0.06, d);
    float amp = amplitude * outside;
    half4 c = amp < 0.001 ? layer.sample(pos) : fluted(pos, layer, size, rib, amp, 0.0, 0.0);
    half k = half((1.0 - outside) * step(0.001, clear));
    half3 tinted = mix(c.rgb, tint.rgb * c.a, k * 0.85h);
    return half4(tinted, c.a);
}
