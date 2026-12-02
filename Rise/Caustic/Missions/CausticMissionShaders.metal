#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Physical materials for the mission instruments (§3 Materials, §5).
//
// Every artifact is built from machined parts: a signed-distance silhouette, a
// height profile (raised bevel or recessed well), a material (honed stone,
// brushed brass, cast iron, polished obsidian glass) and one warm low key light
// from the upper left, the same light for every instrument. Nothing here is
// allowed to reach white: every result passes a soft knee that tops out at
// warm parchment #DDD2C0 (§3, §8: zero white pixels in a 6 a.m. mission).

namespace cm {

constant float3 parchment = float3(0.867, 0.824, 0.753);
constant float3 keyColor = float3(1.0, 0.80, 0.56);         // candle-warm key
constant float3 keyDir = float3(-0.42, -0.72, 0.55);         // upper-left, low

inline float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

inline float vnoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash21(i), hash21(i + float2(1, 0)), u.x),
               mix(hash21(i + float2(0, 1)), hash21(i + float2(1, 1)), u.x), u.y);
}

inline float fbm(float2 p) {
    float s = 0.0, a = 0.5;
    for (int i = 0; i < 5; i++) { s += a * vnoise(p); p = p * 2.03 + 17.1; a *= 0.5; }
    return s;
}

/// Soft knee to parchment: highlights roll off, never clip to white.
inline float3 softCap(float3 c) {
    float3 k = parchment * 0.72;
    float3 over = max(c - k, 0.0);
    float3 room = parchment - k;
    return min(c, k) + room * (1.0 - exp(-over / room));
}

inline float sdRoundBox(float2 p, float2 b, float r) {
    r = min(r, min(b.x, b.y));
    float2 q = abs(p) - b + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

/// Silhouette distance (pixels, negative inside).
/// kind 0 rounded box (a = corner), 1 annulus (a = inner radius fraction),
/// 2 vertical capsule, 3 disc, 4 horizontal capsule, 5 chamfered box (a = chamfer).
inline float sd(float2 p, float2 size, float kind, float a) {
    float2 b = size * 0.5;
    if (kind < 0.5) return sdRoundBox(p, b, a);
    if (kind < 1.5) {
        float R = min(b.x, b.y), l = length(p);
        return max(l - R, R * a - l);
    }
    if (kind < 2.5) {
        float rad = b.x, h = max(b.y - rad, 0.0);
        float2 q = float2(p.x, p.y - clamp(p.y, -h, h));
        return length(q) - rad;
    }
    if (kind < 3.5) return length(p) - min(b.x, b.y);
    if (kind < 4.5) {
        float rad = b.y, h = max(b.x - rad, 0.0);
        float2 q = float2(p.x - clamp(p.x, -h, h), p.y);
        return length(q) - rad;
    }
    // Chamfered (octagonal) box.
    float2 q = abs(p);
    float box = max(q.x - b.x, q.y - b.y);
    float cut = (q.x + q.y - (b.x + b.y - a)) * 0.70710678;
    return max(box, cut);
}

} // namespace cm

/// One machined part.
///  rect  : bounds (x, y, w, h) in the caller's space
///  shape : (kind, a, bevel px, profile 0 raised / 1 recessed well)
///  mat   : (material 0 stone / 1 brass radial-brushed / 2 brushed linear /
///           3 cast iron / 4 obsidian glass, grain, knurl count, knurl phase rad)
///  extra : (seed, well shadow depth px, emission 0…1, specular boost)
///  base  : albedo; tint: specular / emission colour
[[ stitchable ]] half4 cmPart(float2 position, float4 rect, float4 shape, float4 mat, float4 extra, half4 base, half4 tint) {
    float2 size = rect.zw;
    float2 c = rect.xy + size * 0.5;
    float2 p = position - c;
    float kind = shape.x, a = shape.y, bevel = max(shape.z, 0.001), profile = shape.w;
    float d = cm::sd(p, size, kind, a);
    float alpha = clamp(0.5 - d, 0.0, 1.0);
    if (alpha <= 0.0) return half4(0);

    // Outward gradient of the silhouette.
    float e = 0.5;
    float2 g = float2(cm::sd(p + float2(e, 0), size, kind, a) - cm::sd(p - float2(e, 0), size, kind, a),
                      cm::sd(p + float2(0, e), size, kind, a) - cm::sd(p - float2(0, e), size, kind, a));
    float2 out2 = length(g) > 1e-4 ? normalize(g) : float2(0, -1);
    float t = -d;                                   // depth inside the edge
    float u = clamp(t / bevel, 0.0, 1.0);
    float slope = t < bevel ? cos(u * 1.5707963) * 1.9 : 0.0;
    float3 N = normalize(float3(out2 * slope * (profile > 0.5 ? -1.0 : 1.0), 1.0));

    float material = mat.x, grain = mat.y, knurl = mat.z, phase = mat.w;
    float seed = extra.x;
    float r = length(p);
    float theta = atan2(p.y, p.x);
    float2 radial = r > 1e-3 ? p / r : float2(0, 1);
    float2 tangent = float2(-radial.y, radial.x);

    // Knurling: a diamond cross-hatch of tiny pyramids (radial for rings, linear otherwise).
    float knurlAO = 1.0;
    if (knurl > 0.5 && t > bevel * 0.35) {
        float uu, vv; float2 ta, tb;
        if (kind > 0.5 && kind < 1.5) {
            float pitch = 6.2831853 * r / knurl;
            uu = (theta + phase) * knurl / 6.2831853;
            vv = r / max(pitch, 1.0);
            ta = tangent; tb = radial;
        } else {
            float pitch = max(size.x / knurl, 2.0);
            uu = (p.x + phase * pitch) / pitch;
            vv = p.y / pitch;
            ta = float2(1, 0); tb = float2(0, 1);
        }
        float s1 = sin(3.14159265 * (uu + vv)), s2 = sin(3.14159265 * (uu - vv));
        float2 tilt = normalize(ta + tb) * sign(s1) * 0.55 + normalize(ta - tb) * sign(s2) * 0.55;
        N = normalize(N + float3(tilt, 0.0));
        knurlAO = 0.55 + 0.45 * smoothstep(0.0, 0.35, min(abs(s1), abs(s2)));
    }

    float3 L = normalize(cm::keyDir);
    float3 V = float3(0, 0, 1);
    float3 H = normalize(L + V);
    float diff = max(dot(N, L), 0.0);
    float3 B = float3(base.rgb);
    float3 T = float3(tint.rgb);
    float3 col;

    if (material < 0.5) {
        // Honed stone: mineral grain, rare glinting flecks, broad matte sheen.
        float n = cm::fbm(p * 0.07 + seed * 13.0);
        float fine = cm::vnoise(p * 0.9 + seed);
        float3 alb = B * (0.62 + 0.55 * n * (0.6 + grain) + 0.12 * (fine - 0.5) * grain);
        float2 cell = floor(p * 0.55 + seed * 7.0);
        float fleck = step(0.985, cm::hash21(cell)) * (0.5 + 0.5 * cm::hash21(cell + 3.1));
        float spec = pow(max(dot(N, H), 0.0), 18.0) * 0.10;
        col = alb * (0.22 + 0.95 * diff * cm::keyColor) + cm::keyColor * (spec + fleck * 0.05 * grain);
    } else if (material < 2.5) {
        // Brushed brass: anisotropic highlight across the brushing direction.
        float2 Tdir = material < 1.5 ? tangent : float2(1, 0);
        float along = material < 1.5 ? r : p.y;
        float streak = cm::vnoise(float2(along * 1.7, (material < 1.5 ? theta * 3.0 : p.x * 0.015) + seed));
        float tH = dot(float3(Tdir, 0), H);
        float aniso = pow(sqrt(max(1.0 - tH * tH, 0.0)), 60.0);
        float blinn = pow(max(dot(N, H), 0.0), 40.0);
        float3 R = reflect(-V, N);
        float env = pow(clamp(0.5 - R.y * 0.6, 0.0, 1.0), 2.0);
        float3 alb = B * (0.82 + 0.36 * streak * (0.4 + grain));
        col = alb * (0.16 + 0.70 * diff) + T * (aniso * 0.55 + blinn * 0.65) * (0.7 + 0.6 * streak) * extra.w * cm::keyColor
            + alb * env * 0.35;
    } else if (material < 3.5) {
        // Cast iron: coarse pitted casting with faint horizontal tooling.
        float pits = cm::fbm(p * 0.18 + seed * 5.0);
        float tool = cm::vnoise(float2(p.x * 0.012, p.y * 1.4 + seed));
        float3 alb = B * (0.55 + 0.7 * pits * (0.5 + grain)) * (0.9 + 0.2 * tool);
        float tH = dot(float3(1, 0, 0), H);
        float aniso = pow(sqrt(max(1.0 - tH * tH, 0.0)), 24.0) * 0.18;
        float blinn = pow(max(dot(N, H), 0.0), 14.0) * 0.18;
        col = alb * (0.25 + 0.9 * diff) + T * (aniso + blinn) * extra.w * cm::keyColor;
    } else {
        // Polished obsidian glass: deep black body, a tight specular and a warm horizon.
        float3 R = reflect(-V, N);
        float spec = pow(max(dot(N, H), 0.0), 90.0);
        float env = pow(clamp(0.45 - R.y * 0.55, 0.0, 1.0), 3.0);
        float fres = pow(1.0 - max(N.z, 0.0), 2.0);
        col = B * (0.35 + 0.4 * diff) + T * (spec * 0.9 * extra.w + env * 0.22 + fres * 0.35);
    }

    col *= knurlAO;

    // Recessed well: the rim casts the key light's shadow onto the floor.
    if (profile > 0.5 && extra.y > 0.0) {
        float2 toLight = -normalize(cm::keyDir.xy);
        float occ = cm::sd(p - toLight * extra.y, size, kind, a);
        float shadow = smoothstep(-2.5, 2.5, occ);
        col *= 1.0 - 0.72 * shadow;
    }

    // Internal emission (lit crystal, backlit key, heated metal).
    col += T * extra.z;

    col = cm::softCap(col);
    return half4(half3(col) * half(alpha), half(alpha));
}

/// A flat stone or crystal face of a perspective solid (Canvas polygons).
///  normal : face normal (x right, y down, z toward the eye) + grain in w
///  params : (seed, fog 0…1, specular, translucency)
[[ stitchable ]] half4 cmFace(float2 position, float4 normal, float4 params, half4 base, half4 tint) {
    float3 N = normalize(normal.xyz);
    float3 L = normalize(cm::keyDir);
    float3 H = normalize(L + float3(0, 0, 1));
    float diff = max(dot(N, L), 0.0);
    float n = cm::fbm(position * 0.06 + params.x * 11.0);
    float fine = cm::vnoise(position * 0.8 + params.x);
    float3 alb = float3(base.rgb) * (0.65 + 0.5 * n * (0.5 + normal.w) + 0.1 * (fine - 0.5) * normal.w);
    float spec = pow(max(dot(N, H), 0.0), 30.0) * params.z;
    float3 col = alb * (0.28 + 0.85 * diff * cm::keyColor) + float3(tint.rgb) * spec;
    col = mix(col, float3(0.0), clamp(params.y, 0.0, 1.0));
    col = cm::softCap(col);
    float a = float(base.a);
    return half4(half3(col) * half(a), half(a));
}

/// Focused caustic network (refracted light filaments) in `color`.
///  rect  : bounds; p : (intensity, cell scale px, seed, sharpness)
[[ stitchable ]] half4 cmCaustic(float2 position, float4 rect, float4 p, half4 color) {
    float2 uv = (position - rect.xy) / max(p.y, 1.0);
    float2 q = fmod(uv * 6.2831853, 6.2831853) - 250.0;
    float2 i = q;
    float c = 1.0;
    float inten = 0.005;
    for (int n = 0; n < 5; n++) {
        float t = p.z * (1.0 - (3.5 / float(n + 1)));
        i = q + float2(cos(t - i.x) + sin(t + i.y), sin(t - i.y) + cos(t + i.x));
        c += 1.0 / length(float2(q.x / (sin(i.x + t) / inten), q.y / (cos(i.y + t) / inten)));
    }
    c /= 5.0;
    c = 1.17 - pow(c, 1.4);
    float v = pow(abs(c), max(p.w, 2.0));
    float3 col = cm::softCap(float3(color.rgb) * v * p.x);
    float a = clamp(v * p.x, 0.0, 1.0) * float(color.a);
    return half4(half3(col) * half(a), half(a));
}

/// Molten-glass / blown-glass wall: a vertical cylinder seen side-on.
/// Thick walls darken and catch two specular streaks; the rest stays clear.
///  rect : bounds; g : (wall thickness px, streak strength, tint strength, seed)
[[ stitchable ]] half4 cmGlassCylinder(float2 position, float4 rect, float4 g, half4 tint) {
    float2 size = rect.zw;
    float2 p = position - (rect.xy + size * 0.5);
    float rad = size.x * 0.5;
    float h = max(size.y * 0.5 - rad, 0.0);
    float2 q = float2(p.x, p.y - clamp(p.y, -h, h));
    float d = length(q) - rad;
    float alpha = clamp(0.5 - d, 0.0, 1.0);
    if (alpha <= 0.0) return half4(0);
    // Cylinder coordinate across the body (−1…1) and in the domes.
    float x = clamp(q.x / rad, -1.0, 1.0);
    float rr = clamp(length(q) / rad, 0.0, 1.0);
    float nz = sqrt(max(1.0 - rr * rr, 0.0));
    float wall = clamp(1.0 - (-d) / max(g.x, 1.0), 0.0, 1.0);       // 1 at the outer skin
    float fres = pow(1.0 - nz, 2.2);
    // Two vertical streaks: the key on the upper-left shoulder, a softer rim on the right.
    float s1 = exp(-pow((x + 0.58) / 0.09, 2.0));
    float s2 = exp(-pow((x - 0.72) / 0.05, 2.0)) * 0.55;
    float domeFade = h > 0.0 ? smoothstep(h + rad * 0.9, h - rad * 0.2, abs(p.y)) : 1.0;
    float3 t = float3(tint.rgb);
    float3 col = t * (fres * 0.55 + wall * wall * 0.25) + cm::keyColor * (s1 * domeFade * 0.75 + s2 * domeFade) * g.y;
    float a = clamp(fres * 0.65 + wall * wall * 0.45 + (s1 + s2) * domeFade * 0.5 * g.y, 0.0, 1.0) * g.z;
    col = cm::softCap(col);
    return half4(half3(col) * half(a * alpha), half(a * alpha));
}
