#include <metal_stdlib>
using namespace metal;

// GPU simulations for two missions (§7.6).

// MARK: Phosphor Ampoule — 100k-particle advection in a sealed vial

struct PhosphorParticle {
    float2 pos;   // vial space in units of the inner radius: x −1…1, y −aspect…aspect (y up)
    float2 vel;
    float glow;   // accumulated kinetic luminescence 0…1
    float seed;
};

struct PhosphorUniforms {
    float2 gravity;   // device gravity projected onto the screen plane (y up)
    float2 impulse;   // high-pass acceleration this frame (jerk)
    float dt;
    float charge;     // mission progress 0…1 (global luminescence)
    float aspect;     // inner vial height / width (capsule half-length in radii)
    float time;
    float clear;      // 1 = flashed into clear crystal
    float pointSize;
};

namespace phosphor {
    float hash(float n) { return fract(sin(n) * 43758.5453); }
    // Cheap divergence-free swirl from a stream function (curl of noise).
    float psi(float2 q, float t) {
        return sin(q.x * 3.1 + t * 0.7) * cos(q.y * 2.3 - t * 0.5) + 0.5 * sin(q.x * 5.7 - q.y * 4.1 + t);
    }
    float2 curl(float2 p, float t) {
        float e = 0.05;
        float dx = (psi(p + float2(0, e), t) - psi(p - float2(0, e), t)) / (2 * e);
        float dy = (psi(p + float2(e, 0), t) - psi(p - float2(e, 0), t)) / (2 * e);
        return float2(dx, -dy);
    }
    /// Signed distance to the blown-glass ampoule's inner wall: a vertical
    /// capsule of radius 1 whose dome centres sit at ±(aspect − 1), exactly
    /// the SwiftUI `Capsule()` the liquid is clipped to.
    float ampoule(float2 p, float aspect, thread float2 &normal) {
        float h = max(aspect - 1.0, 0.0);
        float2 q = float2(p.x, p.y - clamp(p.y, -h, h));
        float l = length(q);
        normal = l > 1e-5 ? q / l : float2(0, p.y >= 0 ? 1 : -1);
        return l - 1.0;
    }
}

kernel void phosphorStep(device PhosphorParticle *ps [[buffer(0)]],
                         constant PhosphorUniforms &u [[buffer(1)]],
                         uint id [[thread_position_in_grid]]) {
    PhosphorParticle p = ps[id];
    float energy = length(p.vel);
    // Gravity settles the liquid, impulses slosh it against the walls; the swirl
    // field carries momentum around like a fluid body.
    float2 acc = u.gravity * 4.4 + u.impulse * (7.0 + p.seed * 4.0);
    acc += phosphor::curl(p.pos * 0.9 + p.seed, u.time) * min(energy, 3.0) * 3.0;
    p.vel += acc * u.dt;
    p.vel *= (1.0 - 1.6 * u.dt);
    p.pos += p.vel * u.dt;

    // The curved glass: true capsule SDF. Particles leaving the liquid volume
    // are projected back onto the wall and bounce off it with loss, so they
    // slosh around the rounded domes instead of piling into box corners.
    float margin = 0.015 + 0.01 * p.seed;
    float2 n;
    float d = phosphor::ampoule(p.pos, u.aspect, n) + margin;
    if (d > 0.0) {
        p.pos -= n * d;
        float vn = dot(p.vel, n);
        if (vn > 0.0) {
            p.vel -= 1.35 * vn * n;           // restitution 0.35
            p.vel *= 0.94;                     // wall drag
            p.glow += 0.04 * min(vn, 2.0);     // a splash lights the phosphor
        }
    }

    // Kinetic luminescence: fast particles ignite, then fade slowly.
    p.glow = clamp(p.glow + energy * u.dt * 0.5 - u.dt * 0.12, 0.0, 1.0);
    p.glow = max(p.glow, u.charge * (0.35 + 0.65 * p.seed));
    ps[id] = p;
}

struct PhosphorOut {
    float4 position [[position]];
    float size [[point_size]];
    float glow;
};

vertex PhosphorOut phosphorVertex(const device PhosphorParticle *ps [[buffer(0)]],
                                  constant PhosphorUniforms &u [[buffer(1)]],
                                  uint vid [[vertex_id]]) {
    PhosphorParticle p = ps[vid];
    PhosphorOut o;
    o.position = float4(p.pos.x, p.pos.y / max(u.aspect, 1.0), 0, 1);
    o.size = u.pointSize * (0.6 + p.glow);
    o.glow = p.glow * (1.0 - u.clear);
    return o;
}

// Particles accumulate additively into an rgba16Float light buffer (HDR).
fragment float4 phosphorFragment(PhosphorOut in [[stage_in]], float2 pc [[point_coord]],
                                 constant PhosphorUniforms &u [[buffer(1)]]) {
    float d = length(pc - 0.5) * 2.0;
    float a = (1.0 - smoothstep(0.2, 1.0, d));
    // Dormant particles are faint dust; lit ones burn molten candle-amber.
    float3 dormant = float3(0.10, 0.08, 0.05);
    float3 lit = mix(float3(0.90, 0.56, 0.22), float3(0.94, 0.64, 0.26), in.glow * in.glow);
    float3 c = mix(dormant, lit, in.glow);
    return float4(c * a * (0.10 + in.glow * 0.30), a);
}

struct PhosphorResolveOut { float4 position [[position]]; float2 uv; };

vertex PhosphorResolveOut phosphorResolveVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    PhosphorResolveOut o;
    o.position = float4(p * 2.0 - 1.0, 0, 1);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

/// Tone-mapping resolve: an exponential soft clip per channel towards a warm
/// ceiling: candle-amber #F0A442 while the phosphor burns, warm parchment
/// #DDD2C0 once it flashes clear. Dense overlap saturates into that ceiling,
/// so no pixel can ever reach white (§3, §8).
fragment float4 phosphorResolveFragment(PhosphorResolveOut in [[stage_in]],
                                        texture2d<float> light [[texture(0)]],
                                        constant PhosphorUniforms &u [[buffer(1)]]) {
    constexpr sampler s(filter::nearest, address::clamp_to_edge);
    float3 c = light.sample(s, in.uv).rgb;
    const float3 candle = float3(0.941, 0.643, 0.259);
    const float3 parchment = float3(0.867, 0.824, 0.753);
    float3 cap = mix(candle, parchment, clamp(u.clear, 0.0, 1.0));
    float3 mapped = cap * (1.0 - exp(-c / cap));
    float a = clamp(max(mapped.r, max(mapped.g, mapped.b)) / cap.r * 1.15, 0.0, 1.0);
    return float4(mapped, a);
}

// MARK: Thermal Capacitor — 2D heat-diffusion PDE

struct ThermalUniforms {
    float2 touch;     // texture space
    float heating;    // 1 while the thumb is on the lens
    float radius;     // source radius (texels)
    float dt;
    float diffusion;
    float cooling;    // drain when released
    float charge;     // progress 0…1
    float critical;   // 1 = critically transparent
};

kernel void thermalStep(texture2d<float, access::read> src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        constant ThermalUniforms &u [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    uint w = src.get_width(), h = src.get_height();
    if (gid.x >= w || gid.y >= h) return;
    uint2 l = uint2(max(int(gid.x) - 1, 0), gid.y), r = uint2(min(gid.x + 1, w - 1), gid.y);
    uint2 t = uint2(gid.x, max(int(gid.y) - 1, 0)), b = uint2(gid.x, min(gid.y + 1, h - 1));
    float c = src.read(gid).r;
    float lap = src.read(l).r + src.read(r).r + src.read(t).r + src.read(b).r - 4.0 * c;
    float v = c + u.diffusion * lap * u.dt;
    // Heat source seeded at the touch centroid.
    float d = length(float2(gid) - u.touch);
    v += u.heating * exp(-d * d / (u.radius * u.radius)) * u.dt * 2.4;
    // Cooling: slow while held, rapid drain once released.
    v -= v * u.cooling * u.dt;
    // Keep the field near the charge level so progress is visible as colour.
    v = clamp(v, 0.0, 1.2);
    dst.write(float4(v, 0, 0, 1), gid);
}

struct ThermalVOut { float4 position [[position]]; float2 uv; };

vertex ThermalVOut thermalVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    ThermalVOut o;
    o.position = float4(p * 2.0 - 1.0, 0, 1);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

// Blackbody ember ramp #000000 → #5A1408 → #C8472A → #F0A442 → molten gold.
// The design's top stop (#FFF1CC) is capped below white at #F5CC85 so the
// focal hotspot stays luminous molten gold without glare at 6 a.m.
static float3 blackbody(float t) {
    float3 c0 = float3(0.0), c1 = float3(0.353, 0.078, 0.031), c2 = float3(0.784, 0.278, 0.165),
           c3 = float3(0.941, 0.643, 0.259), c4 = float3(0.961, 0.800, 0.522);
    t = clamp(t, 0.0, 1.0) * 4.0;
    if (t < 1.0) return mix(c0, c1, t);
    if (t < 2.0) return mix(c1, c2, t - 1.0);
    if (t < 3.0) return mix(c2, c3, t - 2.0);
    return mix(c3, c4, t - 3.0);
}

fragment float4 thermalFragment(ThermalVOut in [[stage_in]],
                                texture2d<float> heat [[texture(0)]],
                                constant ThermalUniforms &u [[buffer(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 uv = in.uv;
    float2 q = uv - 0.5;
    float r = length(q) * 2.0;
    if (r > 1.0) return float4(0);
    float v = heat.sample(s, uv).r;
    // Radial caustic bloom: sample along the ray towards the centre.
    float bloom = 0.0;
    for (int i = 1; i <= 6; i++) bloom += heat.sample(s, uv - q * 0.06 * float(i)).r;
    bloom /= 6.0;
    float t = max(v, bloom * 0.8) * (0.55 + 0.45 * u.charge) + u.charge * 0.25;
    float3 c = blackbody(t);
    // Smoked obsidian lens body.
    float3 lens = float3(0.03, 0.03, 0.035) * (1.0 - r * 0.5);
    float rim = smoothstep(0.92, 1.0, r);
    float3 col = lens + c * (1.0 - u.critical * 0.6) + float3(0.94, 0.72, 0.4) * u.critical * (1.0 - r) * 0.6;
    col += float3(0.48, 0.41, 0.30) * rim * 0.3;
    // Soft ceiling at molten gold: additive bloom never stacks into white.
    const float3 ceiling = float3(0.961, 0.800, 0.522);
    col = ceiling * (1.0 - exp(-col / ceiling * 1.25)) / (1.0 - exp(-1.25));
    col = min(col, ceiling);
    return float4(col, 1.0);
}
