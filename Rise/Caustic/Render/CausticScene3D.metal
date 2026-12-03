#include <metal_stdlib>
using namespace metal;

// The Caustic Chamber's real 3D pipeline (§7). Every object is a mesh in one
// world, rasterised through the off-axis Kooima projection with a depth
// buffer: obsidian and basalt are microfaceted dielectrics, brass and titanium
// are GGX / Ward-anisotropic brushed metals, the alarms are cut crystal with
// Schlick Fresnel edges and trapped internal amber light. The drum floor
// shades its own ray-refracted caustics and contact shadows. Typography is a
// signed distance field sampled per pixel (projected light: crisp core, warm
// halo, chromatic dispersion, stone-grain occlusion; engraved: a cut groove
// with a lit lip). HDR → bloom → warm soft-clip tonemap (no #FFFFFF).

namespace c3d {

struct Frame {
    float4x4 viewProj;
    float4 eye;      // xyz, time
    float4 screen;   // W, H (pt), pixels per pt, zoom
    float4 key;      // unit vector towards the dawn key light, intensity
    float4 drum;     // axis y, axis z, radius, missionBlack
    float4 floorB;   // dim, vermilion, sourceCount, shadowCount
    float4 heat;     // x, s, amount, lightCount
    float4 doors;    // offset, split x, z threshold, 0
    float4 post;     // bloom, 0, loupe strength, minuteCount
    float4 loupe;    // y0, y1, x0, x1 (pt)
    float4 arc;      // floor x0, x1, s0, s1
    float4 fog;      // bench horizon: centre x, y, clear radius, falloff width (0 = off)
};

struct Item {
    float4x4 model;
    float4x4 normalM;
    float4 base;      // rgb, opacity
    float4 emission;  // rgb, glow
    float4 params;    // kind, roughness, metallic, brushed
    float4 params2;   // knurl, alpha, doors, 0
};

struct MeshVertex { float3 p; float3 n; float2 uv; float part; };
struct LineVertex { float3 a; float3 b; float3 prev; float3 next; float4 color; float4 params; };   // prev/next = a/b when the joint is an end
struct TextVertex { float3 p; float2 uv; float4 color; float4 params; };
struct Light { float4 pos; float4 color; };
struct Source { float4 a; float4 b; float4 color; };   // a: x0, x1, s, height; b: halfBase, intensity, focus, 0
struct Shadow { float4 seg; float4 p; };              // seg: (x, s) → (x, s); p: width, darkness

constant float3 KEY = float3(1.0, 0.68, 0.38);

static float hash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static float noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    float a = hash(i), b = hash(i + float2(1, 0)), c = hash(i + float2(0, 1)), d = hash(i + float2(1, 1));
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

static float fbm(float2 p) {
    float v = 0.0, a = 0.5;
    for (int i = 0; i < 4; i++) { v += a * noise(p); p *= 2.03; a *= 0.5; }
    return v;
}

static float3 doorShift(float3 w, constant Frame& f, float enabled) {
    if (enabled > 0.5 && f.doors.x > 0.0 && w.z > f.doors.z) {
        w.x += (w.x < f.doors.y ? -1.0 : 1.0) * f.doors.x;
    }
    return w;
}

// Environment seen in reflections: a black chamber, the warm dawn aperture
// up-left and the faint glass opening above.
static float3 env(float3 R, float3 L, float rough) {
    float sharp = mix(140.0, 5.0, saturate(rough * 1.6));
    float3 c = KEY * pow(max(dot(R, L), 0.0), sharp) * (0.35 + sharp * 0.012);
    c += float3(0.30, 0.24, 0.18) * 0.05 * smoothstep(0.1, 1.0, R.z);
    c += float3(0.004, 0.004, 0.005);
    return c;
}

static float D_GGX(float NH, float a) {
    float a2 = a * a;
    float d = NH * NH * (a2 - 1.0) + 1.0;
    return a2 / (M_PI_F * d * d);
}

static float V_Smith(float NV, float NL, float a) {
    float k = a * 0.5;
    return 0.25 / ((NV * (1.0 - k) + k) * (NL * (1.0 - k) + k));
}

static float3 F_Schlick(float3 F0, float VH) { return F0 + (1.0 - F0) * pow(1.0 - VH, 5.0); }

// Cook-Torrance GGX blended with a Ward anisotropic lobe for brushed metal.
static float3 brdf(float3 N, float3 V, float3 L, float3 diffC, float3 F0, float rough, float brushed, float3 T) {
    float NL = dot(N, L);
    if (NL <= 0.0) return float3(0);
    float3 H = normalize(L + V);
    float NV = max(dot(N, V), 1e-3), NH = max(dot(N, H), 1e-3), VH = max(dot(V, H), 0.0);
    float a = max(rough * rough, 0.002);
    float spec = D_GGX(NH, a) * V_Smith(NV, NL, a);
    if (brushed > 0.0) {
        float3 t = normalize(T - N * dot(N, T) + 1e-5);
        float3 b = cross(N, t);
        float ax = max(a * 0.35, 0.02), ay = max(a * 2.6, 0.08);
        float ht = dot(H, t) / ax, hb = dot(H, b) / ay;
        float ward = exp(-(ht * ht + hb * hb) / (NH * NH)) / (4.0 * M_PI_F * ax * ay * sqrt(NL * NV));
        spec = mix(spec, ward, brushed);
    }
    return (diffC / M_PI_F + spec * F_Schlick(F0, VH)) * NL;
}

/// Bench horizon: everything dissolves smoothly into black with distance
/// from the station in view (elliptical: deeper falls off faster than wider).
static float fogK(float3 w, constant Frame& f) {
    if (f.fog.w <= 0.0) return 1.0;
    float2 d = (w.xy - f.fog.xy) * float2(0.55, 1.0);
    return 1.0 - smoothstep(f.fog.z, f.fog.z + f.fog.w, length(d));
}

static float3 pointLights(float3 P, float3 N, float3 V, float3 diffC, float3 F0, float rough, float brushed, float3 T,
                          constant Frame& f, constant Light* lights, bool floor = false, bool glass = false) {
    float3 c = float3(0);
    int n = int(f.heat.w);
    for (int i = 0; i < n; i++) {
        // color.w = 1: an object light (e.g. the plinth's raking wash) that leaves the stone floor alone.
        if (floor && lights[i].color.w > 0.5) continue;
        // color.w = 2: also leaves crystal glass alone (a light for what sits inside it).
        if (glass && lights[i].color.w > 1.5) continue;
        float3 d = lights[i].pos.xyz - P;
        float dist = length(d);
        float r = lights[i].pos.w;
        float att = 1.0 / (1.0 + (dist * dist) / (r * r)) * saturate(1.0 - dist / (r * 5.0));
        c += brdf(N, V, d / max(dist, 1e-3), diffC, F0, rough, brushed, T) * lights[i].color.rgb * att;
    }
    return c;
}

} // namespace c3d
using namespace c3d;

// MARK: Meshes

struct MeshOut {
    float4 pos [[position]];
    float3 world;
    float3 normal;
    float2 uv;
    float part;
};

vertex MeshOut c3d_meshVertex(uint vid [[vertex_id]],
                          device const MeshVertex* verts [[buffer(0)]],
                          constant Frame& f [[buffer(1)]],
                          constant Item& it [[buffer(2)]]) {
    MeshVertex v = verts[vid];
    float3 w = (it.model * float4(v.p, 1.0)).xyz;
    w = doorShift(w, f, it.params2.z);
    MeshOut o;
    o.pos = f.viewProj * float4(w, 1.0);
    o.world = w;
    o.normal = normalize((it.normalM * float4(v.n, 0.0)).xyz);
    o.uv = v.uv;
    o.part = v.part;
    return o;
}

fragment float4 c3d_meshFragment(MeshOut in [[stage_in]], bool front [[front_facing]],
                             constant Frame& f [[buffer(1)]],
                             constant Item& it [[buffer(2)]],
                             constant Light* lights [[buffer(3)]],
                             texture2d<float> behind [[texture(0)]]) {
    float3 N = normalize(in.normal);
    float3 V = normalize(f.eye.xyz - in.world);
    float kind = it.params.x;
    float3 base = it.base.rgb;
    float rough = it.params.y, metal = it.params.z, brushed = it.params.w;
    float opacity = it.base.w;
    float alpha = it.params2.y;
    // Crystal detail parts: 1 obsidian, 2 brass, 3 mirror, 5 honed slate.
    if (in.part > 4.5) {
        // Honed slate with a faint mineral grain.
        float g = noise(in.world.xz * 1.6 + in.world.y * 0.7) * 0.7 + hash(floor(in.world.xz * 6.0)) * 0.3;
        kind = 0.0; base = float3(0.050, 0.049, 0.054) * (0.75 + 0.5 * g); rough = 0.38; metal = 0.0; brushed = 0.0; opacity = 1.0; }
    else if (in.part > 2.5) { kind = 4.0; base = float3(0.50, 0.51, 0.53); rough = 0.06; metal = 1.0; brushed = 0.0; opacity = 1.0; }
    else if (in.part > 1.5) { kind = 1.0; base = float3(0.43, 0.30, 0.15); rough = 0.32; metal = 1.0; brushed = 0.6; opacity = 1.0; }
    else if (in.part > 0.5) { kind = 0.0; base = float3(0.0030, 0.0034, 0.0042); rough = 0.22; metal = 0.0; brushed = 0.0; opacity = 1.0; }

    if (kind > 2.5 && kind < 3.5) {
        return float4(it.emission.rgb * fogK(in.world, f), opacity * alpha);
    }
    float3 L = normalize(f.key.xyz);
    float3 T = normalize((it.model * float4(1, 0, 0, 0)).xyz);

    if (kind > 1.5 && kind < 2.5) {
        // Cut crystal (n = 1.52): the opaque scene behind is seen *through* the
        // glass along the Snell-refracted ray, attenuated by Beer-Lambert
        // absorption over the path length; trapped light gathers along an
        // internal beam core and at the facets' total-internal-reflection edges.
        constexpr sampler smp(filter::linear, address::clamp_to_edge);
        float smoke = it.params2.w;
        float NV = abs(dot(N, V));
        float3 Nf = front ? N : -N;
        float F = 0.04 + 0.96 * pow(1.0 - NV, 5.0);
        float3 Rt = refract(-V, Nf, 1.0 / 1.52);
        if (all(Rt == 0.0)) Rt = reflect(-V, Nf);
        float path = 16.0 / max(NV, 0.18);
        float4 q = f.viewProj * float4(in.world + Rt * path, 1.0);
        float2 uv = float2(q.x / q.w * 0.5 + 0.5, 0.5 - q.y / q.w * 0.5);
        float3 seen = behind.sample(smp, uv).rgb;
        float3 sigmaA = mix(float3(0.006, 0.011, 0.021), float3(0.060, 0.056, 0.050), smoke);
        float3 transmit = exp(-sigmaA * path);
        // TIR fire gathers only where facets graze the view (chamfers, crowns);
        // broad faces stay clear so the body reads as deep transparent crystal.
        float edge = pow(1.0 - NV, 5.0);
        // Facet-dependent dispersion of the trapped light (warm only).
        float facet = hash(floor(Nf.xy * 9.0 + Nf.z * 3.0));
        float3 fire = it.emission.rgb * it.emission.w * mix(float3(1.06, 0.95, 0.80), float3(0.92, 0.80, 0.60), facet);
        // (The internal beam core itself is a light filament drawn through the body.)
        float3 inner = fire * (0.01 + 3.0 * edge);
        float3 R = reflect(-V, Nf);
        float3 refl = env(R, L, 0.03) * F * 1.4;
        float3 H = normalize(L + V);
        float spec = pow(max(dot(Nf, H), 0.0), 260.0) * f.key.w * 3.0;
        float3 pts = pointLights(in.world, Nf, V, float3(0), float3(0.04), 0.06, 0.0, T, f, lights, false, true);
        // Smoked quartz: a cool silver-slate grazing rim catches the light.
        float3 rimC = mix(float3(0.0), float3(0.30, 0.33, 0.38), smoke) * pow(1.0 - NV, 2.2);
        // Dielectric surface light is Fresnel-weighted: the key highlight is
        // scaled by F (no flat white roof panels) and the environment carries
        // only the remainder of the same key reflection. Ultra-thin clear glass
        // (the loupe rod) keeps just a whisper of it so what's beneath stays legible.
        float thin = opacity < 0.2 ? saturate(opacity * 2.0) : 1.0;
        float3 surface = (refl * 0.6 + KEY * spec * F) * thin;
        float3 c = seen * transmit * (1.0 - F) + inner + surface + pts * thin + rimC;
        float a = 1.0;
        if (!front) {
            // Inner faces only add their TIR glow; the front face carries the view.
            c = inner * 0.4 + rimC * 0.5;
            a = saturate(edge * 0.6);
        }
        return float4(c * fogK(in.world, f), a * alpha);
    }

    float3 albedo = base;
    if (kind < 0.5) {
        // Honed stone: mineral grain fixed to the object.
        float g = fbm(in.world.xy * 0.7 + in.world.z * 0.3);
        albedo *= 0.7 + 0.6 * g;
    }
    float knurl = it.params2.x;
    float kn = 1.0;
    if (knurl > 0.0) {
        float k1 = sin((in.uv.x * knurl + in.uv.y * 0.9) * 6.2832);
        float k2 = sin((in.uv.x * knurl - in.uv.y * 0.9) * 6.2832);
        kn = 0.45 + 0.55 * abs(k1 * k2);
        N = normalize(N + T * k1 * 0.12);
    }
    // Geometric specular anti-aliasing: where the normal turns faster than a
    // pixel (hair-thin wires, tiny facets) widen the lobe so highlights never
    // alias into twinkling beads under bloom; broad surfaces are unaffected.
    float3 dNdx = dfdx(N), dNdy = dfdy(N);
    rough = max(rough, sqrt(saturate(max(dot(dNdx, dNdx), dot(dNdy, dNdy)) * 0.5)));
    float3 F0 = mix(float3(0.04), albedo, metal);
    // Honed stone (stone reuses the `smoke` slot): a matte, lapped finish that
    // does not mirror the key light, so top and bevel read as one dark block.
    if (kind < 0.5) F0 *= 1.0 - 0.85 * it.params2.w;
    float3 diffC = albedo * (1.0 - metal);
    float3 c = brdf(N, V, L, diffC, F0, rough, brushed, T) * KEY * f.key.w;
    c += pointLights(in.world, N, V, diffC, F0, rough, brushed, T, f, lights);
    float3 R = reflect(-V, N);
    float NV = max(dot(N, V), 0.0);
    float3 Fe = F0 + (max(float3(1.0 - rough), F0) - F0) * pow(1.0 - NV, 5.0);
    c += env(R, L, rough) * Fe * (kind > 3.5 ? 1.6 : 1.0) * f.key.w;
    c += diffC * 0.012;                                // faint ambient bounce
    c *= kn;
    return float4(c * fogK(in.world, f), opacity * alpha);
}

// MARK: Floor (the obsidian drum)

struct FloorOut {
    float4 pos [[position]];
    float3 world;
    float3 normal;
    float2 xs;
};

vertex FloorOut c3d_floorVertex(uint vid [[vertex_id]],
                            device const MeshVertex* verts [[buffer(0)]],
                            constant Frame& f [[buffer(1)]],
                            constant Item& it [[buffer(2)]]) {
    MeshVertex v = verts[vid];
    float3 w = (it.model * float4(v.p, 1.0)).xyz;
    FloorOut o;
    o.pos = f.viewProj * float4(w, 1.0);
    o.world = w;
    o.normal = v.n;
    o.xs = v.uv;
    return o;
}

static float3 wash(float m) {
    float3 ink = float3(0.0022, 0.0028, 0.0090);
    float3 ember = float3(0.0200, 0.0050, 0.0012);
    float3 slate = float3(0.0040, 0.0048, 0.0058);
    float3 copper = float3(0.0130, 0.0042, 0.0018);
    m = fmod(m + 1440.0, 1440.0);
    float3 c = ink;
    c = mix(c, ember, smoothstep(270.0, 360.0, m));
    c = mix(c, slate, smoothstep(450.0, 600.0, m));
    c = mix(c, copper, smoothstep(1020.0, 1110.0, m));
    c = mix(c, ink, smoothstep(1230.0, 1380.0, m));
    return c;
}

/// MSDF edge distance (0.5 = edge) from an atlas texel: the median of R, G, B.
static float msdf(float4 t) { return max(min(t.r, t.g), min(max(t.r, t.g), t.b)); }

static float segDist(float2 p, float2 a, float2 b) {
    float2 pa = p - a, ba = b - a;
    float h = saturate(dot(pa, ba) / max(dot(ba, ba), 1e-5));
    return length(pa - ba * h);
}

fragment float4 c3d_floorFragment(FloorOut in [[stage_in]],
                              constant Frame& f [[buffer(1)]],
                              constant Item& it [[buffer(2)]],
                              constant Light* lights [[buffer(3)]],
                              constant Source* src [[buffer(4)]],
                              constant Shadow* sh [[buffer(5)]],
                              constant float* minutes [[buffer(6)]]) {
    if (f.drum.w >= 0.999) return float4(0, 0, 0, 1);
    float x = in.xs.x, s = in.xs.y;
    float2 sp = float2(x, s);
    float3 P = in.world;
    float3 N = normalize(in.normal);
    float3 V = normalize(f.eye.xyz - P);
    float3 L = normalize(f.key.xyz);

    // Honed obsidian #060709 → #0B0C0E with mineral grain and anisotropic grooves.
    float grain = fbm(sp * 0.9) * 0.6 + hash(floor(sp * 3.0)) * 0.4;
    float grooves = 0.5 + 0.5 * sin(s * 1.7 + fbm(sp * float2(0.02, 0.6)) * 6.0);
    float3 albedo = mix(float3(0.0018, 0.0021, 0.0027), float3(0.0034, 0.0038, 0.0045), grain);
    albedo *= 0.95 + 0.05 * grooves;

    // Circadian wash keyed to the manifold.
    int mc = int(f.post.w);
    float row = saturate((s - f.arc.z) / max(f.arc.w - f.arc.z, 1.0)) * float(mc - 1);
    int i0 = int(floor(row));
    int i1 = min(i0 + 1, mc - 1);
    float m0 = minutes[i0], m1 = minutes[i1];
    float dm = m1 - m0;
    if (dm > 720.0) dm -= 1440.0;
    if (dm < -720.0) dm += 1440.0;
    float3 lit = albedo + wash(m0 + dm * fract(row)) * 0.12;

    // Polished sheen of the key light across the grain and the prism glow.
    float3 F0 = float3(0.045);
    float3 sheen = brdf(N, V, L, albedo, F0, 0.34, 0.15, float3(1, 0, 0)) * KEY * f.key.w * 0.12;
    float3 pts = pointLights(P, N, V, albedo * 1.4, F0, 0.3, 0.0, float3(1, 0, 0), f, lights, true) * 0.28;
    float3 Rv = reflect(-V, N);
    float3 refl = env(Rv, L, 0.4) * (0.045 + 0.95 * pow(1.0 - max(dot(N, V), 0.0), 5.0)) * 0.08;

    // Contact shadows (crisp at the base, softening with distance).
    float shade = 1.0;
    int ns = int(f.floorB.w);
    for (int k = 0; k < ns; k++) {
        float d = segDist(sp, sh[k].seg.xy, sh[k].seg.zw);
        float w = sh[k].p.x;
        shade *= 1.0 - sh[k].p.y * (1.0 - smoothstep(w * 0.25, w, d));
    }
    float3 c = (lit + sheen + refl) * shade + pts * mix(1.0, shade, 0.6);

    // Ray-refracted caustics: for each standing crystal a bundle of rays is
    // traced through its triangular section; the landing map s(u) has fold
    // points (bright envelope lines) that merge into cusps toward the ends of
    // the bar, curve with the bar's thickness and fan out past its ends. The
    // dispersion is kept inside the warm candle palette (gold → amber → copper).
    int nsrc = int(f.floorB.z);
    float3 caustics = float3(0);
    const int RAYS = 24;
    for (int k = 0; k < nsrc; k++) {
        float x0 = src[k].a.x, x1 = src[k].a.y, s0 = src[k].a.z, h = src[k].a.w;
        float hb = src[k].b.x, inten = src[k].b.y, focus = src[k].b.z;
        float T = h * 0.9 + 6.0;
        if (x < x0 - 46.0 || x > x1 + 46.0 || s < s0 - hb - 8.0 || s > s0 + T + hb * 2.5 + 40.0) continue;
        float len = max(x1 - x0, 1.0);
        float xn = clamp((x - x0) / len, 0.0, 1.0) * 2.0 - 1.0;
        float body = smoothstep(x0 - 2.0, x0 + 3.0, x) * (1.0 - smoothstep(x1 - 3.0, x1 + 2.0, x));
        float bend = (1.0 - xn * xn) * (h * 0.14 + focus);
        float a = mix(0.16, 0.74, 1.0 - xn * xn * xn * xn);
        float spread = hb * 1.25;
        float3 acc = float3(0);
        if (body > 0.001) {
            for (int r = 0; r < RAYS; r++) {
                float u = (float(r) + 0.5) / float(RAYS) * 2.0 - 1.0;
                float m = u - a * u * u * u;
                float slope = abs(1.0 - 3.0 * a * u * u) * spread * (2.0 / float(RAYS));
                float sigma = 0.35 + slope * 0.55;
                float land = s0 + T + bend + spread * m;
                // Warm dispersion only: a gold core and an amber→copper skirt
                // offset ≤ 0.35σ outward — never a channel isolated on its own.
                float d0 = s - land;
                float dOut = d0 - 0.35 * sigma * sign(m + 1e-4);
                float core = exp(-0.5 * d0 * d0 / (sigma * sigma)) / sigma;
                float skirt = exp(-0.5 * dOut * dOut / (2.6 * sigma * sigma)) / (1.6 * sigma);
                float rim = max(skirt - core * 0.62, 0.0);
                acc += core * float3(1.0, 0.80, 0.52) + rim * mix(float3(1.0, 0.58, 0.22), float3(0.86, 0.30, 0.12), saturate(abs(m)));
            }
            acc *= body / float(RAYS) * 1.6;
        }
        // Light fans spilling from the chamfered end faces.
        float ex = max(x0 - x, x - x1);
        float fan = 0.0;
        if (ex > 0.0) {
            float w = hb + ex * 0.55;
            float ds = s - (s0 + T * 0.8);
            fan = exp(-ex / 15.0) * exp(-ds * ds / (w * w)) * 0.10;
        }
        // Transmitted glow pooled directly under the crystal.
        float pool = exp(-max(abs(s - s0) - hb, 0.0) / 6.0) * body * 0.03;
        caustics += (acc + fan + pool) * src[k].color.rgb * inten;
    }
    c += caustics;

    // Meniscus under a pressing thumb: the stone heats into an amber ring.
    if (f.heat.z > 0.001) {
        float dt = length(sp - f.heat.xy);
        float ring = exp(-pow((dt - 14.0 * f.heat.z) / 4.0, 2.0)) * f.heat.z;
        float core = exp(-dt * dt / (120.0 * f.heat.z + 1.0)) * f.heat.z * 0.5;
        c += float3(0.85, 0.30, 0.05) * (ring * 0.9 + core) * 0.6;
    }
    // Ambient occlusion where the drum meets the walls.
    float ao = smoothstep(0.0, 34.0, x - f.arc.x) * smoothstep(0.0, 34.0, f.arc.y - x);
    c *= mix(0.35, 1.0, ao);
    c *= f.floorB.x * (1.0 - f.drum.w) * fogK(in.world, f);
    return float4(c, 1.0);
}

// MARK: Lines (light traces and ink grooves, expanded in screen space)

struct LineOut {
    float4 pos [[position]];
    float4 color;
    float2 a [[flat]];
    float2 b [[flat]];
    float2 wp [[flat]];   // half width (px), softness
    float2 ja [[flat]];   // bisector clip normal at an interior joint a (0 = end cap)
    float2 jb [[flat]];   // … at b
};

static float2 toPixels(float4 c, constant Frame& f) {
    float2 ndc = c.xy / c.w;
    return float2(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5) * f.screen.xy * f.screen.z;
}

vertex LineOut c3d_lineVertex(uint vid [[vertex_id]],
                          device const LineVertex* verts [[buffer(0)]],
                          constant Frame& f [[buffer(1)]]) {
    LineVertex v = verts[vid];
    float3 a = doorShift(v.a, f, 1.0), b = doorShift(v.b, f, 1.0);
    // Pull slightly towards the eye so marks on a surface never z-fight it.
    a += normalize(f.eye.xyz - a) * 0.6;
    b += normalize(f.eye.xyz - b) * 0.6;
    float4 ca = f.viewProj * float4(a, 1.0), cb = f.viewProj * float4(b, 1.0);
    LineOut o;
    if (ca.w <= 0.01 || cb.w <= 0.01) {
        o.pos = float4(0, 0, -2, 1);
        return o;
    }
    float2 sa = toPixels(ca, f), sb = toPixels(cb, f);
    float2 d = sb - sa;
    float len = length(d);
    float2 dir = len > 1e-3 ? d / len : float2(1, 0);
    // Interior joints: each pixel belongs to exactly one segment (split along
    // the bisector) so a polyline is one seamless stroke, never beaded.
    o.ja = float2(0); o.jb = float2(0);
    if (distance(v.prev, v.a) > 1e-4) {
        float4 cp = f.viewProj * float4(doorShift(v.prev, f, 1.0), 1.0);
        if (cp.w > 0.01) {
            float2 dp = sa - toPixels(cp, f);
            if (length(dp) > 1e-3) { float2 n = normalize(dp) + dir; if (length(n) > 1e-3) o.ja = normalize(n); }
        }
    }
    if (distance(v.next, v.b) > 1e-4) {
        float4 cn = f.viewProj * float4(doorShift(v.next, f, 1.0), 1.0);
        if (cn.w > 0.01) {
            float2 dn = toPixels(cn, f) - sb;
            if (length(dn) > 1e-3) { float2 n = normalize(dn) + dir; if (length(n) > 1e-3) o.jb = normalize(n); }
        }
    }
    float2 nrm = float2(-dir.y, dir.x);
    float hw = max(v.params.z * 0.5 * f.screen.z, 0.5);
    float pad = hw + 1.5 + v.params.w * hw * 2.5;
    bool atB = v.params.y > 0.5;
    float2 px = (atB ? sb : sa) + nrm * v.params.x * pad + dir * (atB ? pad : -pad);
    // Depth is extrapolated across the ±pad overhang so it is exact at sa/sb
    // (a padded end must not carry the endpoint depth, or a receding segment's
    // near end sinks behind the surface it rides on).
    float za = ca.z / ca.w, zb = cb.z / cb.w;
    float zk = (zb - za) * (pad / max(len, 1.0));
    float z = atB ? zb + zk : za - zk;
    float2 ndc = float2(px.x / (f.screen.x * f.screen.z) * 2.0 - 1.0, 1.0 - px.y / (f.screen.y * f.screen.z) * 2.0);
    o.pos = float4(ndc, saturate(z), 1.0);
    o.color = v.color;
    o.color.a *= fogK(atB ? v.b : v.a, f);
    o.a = sa;
    o.b = sb;
    o.wp = float2(hw, v.params.w);
    return o;
}

static bool outsideJoint(LineOut in) {
    float2 p = in.pos.xy;
    if (any(in.ja != 0.0) && dot(p - in.a, in.ja) < 0.0) return true;
    if (any(in.jb != 0.0) && dot(p - in.b, in.jb) > 0.0) return true;
    return false;
}

fragment float4 c3d_lineLightFragment(LineOut in [[stage_in]]) {
    if (outsideJoint(in)) discard_fragment();
    float d = segDist(in.pos.xy, in.a, in.b);
    float hw = in.wp.x;
    float core = 1.0 - smoothstep(hw - 0.7, hw + 0.7, d);
    // Glow must reach exactly zero at the expanded quad's edge (no visible boxes).
    float pad = 1.5 + in.wp.y * hw * 2.5;
    float edge = 1.0 - smoothstep(0.35, 1.0, max(d - hw, 0.0) / pad);
    float glow = exp(-max(d - hw, 0.0) / (hw * 1.5 + 1.5)) * 0.32 * in.wp.y * edge;
    float k = (core + glow) * in.color.a;
    return float4(in.color.rgb * k, 0.0);
}

fragment float4 c3d_lineInkFragment(LineOut in [[stage_in]]) {
    if (outsideJoint(in)) discard_fragment();
    float d = segDist(in.pos.xy, in.a, in.b);
    float hw = in.wp.x;
    float soft = 0.7 + in.wp.y * hw;
    float k = 1.0 - smoothstep(hw - soft, hw + soft, d);
    return float4(in.color.rgb, k * in.color.a);
}

// MARK: SDF typography

struct TextOut {
    float4 pos [[position]];
    float3 world;
    float2 uv;
    float4 color;
    float4 params;
};

vertex TextOut c3d_textVertex(uint vid [[vertex_id]],
                          device const TextVertex* verts [[buffer(0)]],
                          constant Frame& f [[buffer(1)]]) {
    TextVertex v = verts[vid];
    float3 w = doorShift(v.p, f, 1.0);
    w += normalize(f.eye.xyz - w) * 0.8;
    TextOut o;
    o.pos = f.viewProj * float4(w, 1.0);
    o.world = w;
    o.uv = v.uv;
    o.color = v.color;
    o.color.a *= fogK(w, f);
    o.params = v.params;
    return o;
}

fragment float4 c3d_textLightFragment(TextOut in [[stage_in]],
                                  texture2d<float> atlas [[texture(0)]]) {
    constexpr sampler smp(filter::linear, address::clamp_to_edge);
    float2 du = dfdx(in.uv), dv = dfdy(in.uv);
    float4 t = atlas.sample(smp, in.uv);
    float s = msdf(t);                       // sharp-cornered edge distance
    float w = max(fwidth(s) * 0.7, 0.004);
    float bias = in.params.y * 0.045;
    float core = smoothstep(0.5 - bias - w, 0.5 - bias + w, s);
    // Chromatic dispersion (warm): red refracts a hair wider, blue a hair tighter.
    float sr = msdf(atlas.sample(smp, in.uv + du * 0.55));
    float sb = msdf(atlas.sample(smp, in.uv - du * 0.55 + dv * 0.2));
    float cr = smoothstep(0.5 - bias - w, 0.5 - bias + w, sr);
    float cb = smoothstep(0.5 - bias - w, 0.5 - bias + w, sb);
    // Halo: the true-distance channel is the soft bloom of the projected light.
    float halo = smoothstep(0.12, 0.5, t.a) * smoothstep(0.12, 0.3, t.a) * (1.0 - core) * 0.45 * in.params.z;
    // Stone grain occludes the projected light slightly.
    float occl = 0.80 + 0.20 * hash(floor(in.world.xy * 1.3));
    // Grazing attenuation (precomputed |N·V| of the receiving plane).
    float graze = smoothstep(0.015, 0.16, in.params.w);
    float3 c = in.color.rgb * (float3(max(cr, core * 0.4), core, max(cb * 0.85, core * 0.5)) * occl + halo);
    return float4(c * in.color.a * graze, 0.0);
}

fragment float4 c3d_textInkFragment(TextOut in [[stage_in]],
                                texture2d<float> atlas [[texture(0)]]) {
    constexpr sampler smp(filter::linear, address::clamp_to_edge);
    float2 dv = dfdy(in.uv);
    float s = msdf(atlas.sample(smp, in.uv));
    float w = max(fwidth(s) * 0.7, 0.004);
    float bias = in.params.y * 0.045;
    float groove = smoothstep(0.5 - bias - w, 0.5 - bias + w, s);
    // The lower lip of the cut catches the key light.
    float s2 = msdf(atlas.sample(smp, in.uv - dv * 1.4));
    float lip = saturate(smoothstep(0.5 - bias - w, 0.5 - bias + w, s2) - groove);
    float graze = smoothstep(0.015, 0.16, in.params.w);
    float3 c = mix(float3(0.0006, 0.0006, 0.0008), in.color.rgb, lip / max(lip + groove * 0.9, 1e-4));
    float a = max(groove * 0.92, lip) * in.color.a * graze;
    return float4(c, a);
}

// MARK: Post (bloom + composite)

struct FSOut { float4 pos [[position]]; float2 uv; };

vertex FSOut c3d_fullscreenVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    FSOut o;
    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

fragment float4 c3d_bloomPrefilter(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]]) {
    constexpr sampler smp(filter::linear, address::clamp_to_edge);
    float2 t = 1.0 / float2(src.get_width(), src.get_height());
    float3 c = src.sample(smp, in.uv + t * float2(-1, -1)).rgb + src.sample(smp, in.uv + t * float2(1, -1)).rgb
             + src.sample(smp, in.uv + t * float2(-1, 1)).rgb + src.sample(smp, in.uv + t * float2(1, 1)).rgb;
    c *= 0.25;
    float br = max(c.r, max(c.g, c.b));
    float knee = 0.18;
    float soft = clamp(br - 0.55 + knee, 0.0, 2.0 * knee);
    soft = soft * soft / (4.0 * knee + 1e-4);
    float contrib = max(soft, br - 0.55) / max(br, 1e-4);
    return float4(c * contrib, 1.0);
}

fragment float4 c3d_bloomDown(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]]) {
    constexpr sampler smp(filter::linear, address::clamp_to_edge);
    float2 t = 1.0 / float2(src.get_width(), src.get_height());
    float3 c = src.sample(smp, in.uv).rgb * 0.5;
    c += (src.sample(smp, in.uv + t * float2(-1, -1)).rgb + src.sample(smp, in.uv + t * float2(1, -1)).rgb
        + src.sample(smp, in.uv + t * float2(-1, 1)).rgb + src.sample(smp, in.uv + t * float2(1, 1)).rgb) * 0.125;
    return float4(c, 1.0);
}

fragment float4 c3d_bloomUp(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]]) {
    constexpr sampler smp(filter::linear, address::clamp_to_edge);
    float2 t = 1.0 / float2(src.get_width(), src.get_height());
    float3 c = src.sample(smp, in.uv).rgb * 4.0;
    c += (src.sample(smp, in.uv + t * float2(-1, 0)).rgb + src.sample(smp, in.uv + t * float2(1, 0)).rgb
        + src.sample(smp, in.uv + t * float2(0, -1)).rgb + src.sample(smp, in.uv + t * float2(0, 1)).rgb) * 2.0;
    c += src.sample(smp, in.uv + t * float2(-1, -1)).rgb + src.sample(smp, in.uv + t * float2(1, -1)).rgb
       + src.sample(smp, in.uv + t * float2(-1, 1)).rgb + src.sample(smp, in.uv + t * float2(1, 1)).rgb;
    return float4(c / 16.0, 1.0);
}

fragment float4 c3d_composite(FSOut in [[stage_in]],
                          constant Frame& f [[buffer(1)]],
                          texture2d<float> hdr [[texture(0)]],
                          texture2d<float> bloom [[texture(1)]]) {
    constexpr sampler smp(filter::linear, address::clamp_to_edge);
    float2 uv = in.uv;
    float2 pt = uv * f.screen.xy;
    float3 lensLight = float3(0);
    float2 uvR = uv, uvB = uv;
    // The loupe: a real cylindrical glass rod laid across the floor. Inside it
    // the image is magnified vertically (refraction), split chromatically
    // toward its rim, and its two edges carry specular caustic lines.
    float ls = f.post.z;
    if (ls > 0.001 && pt.y > f.loupe.x - 6.0 && pt.y < f.loupe.y + 6.0 && pt.x > f.loupe.z && pt.x < f.loupe.w) {
        float yc = (f.loupe.x + f.loupe.y) * 0.5, hh = (f.loupe.y - f.loupe.x) * 0.5;
        float v = clamp((pt.y - yc) / hh, -1.0, 1.0);
        float inside = 1.0 - smoothstep(0.96, 1.0, abs(v));
        float mag = 1.0 - 0.38 * ls * (1.0 - v * v) * inside;
        float y = yc + (pt.y - yc) * mag;
        float ca = 0.35 * ls * v * v * v * inside;
        uv.y = y / f.screen.y;
        uvR.y = (y + ca) / f.screen.y; uvR.x = uv.x;
        uvB.y = (y - ca) / f.screen.y; uvB.x = uv.x;
        // Crystal-clear rod: only whisper-thin Fresnel edges (no mid-lens bars).
        float rim = exp(-pow((abs(v) - 0.97) / 0.012, 2.0));
        float edgeX = smoothstep(f.loupe.z, f.loupe.z + 10.0, pt.x) * (1.0 - smoothstep(f.loupe.w - 10.0, f.loupe.w, pt.x));
        lensLight = float3(0.95, 0.62, 0.28) * rim * 0.18 * ls * edgeX;
    }
    float3 c = float3(hdr.sample(smp, uvR).r, hdr.sample(smp, uv).g, hdr.sample(smp, uvB).b);
    c += bloom.sample(smp, uv).rgb * f.post.x;
    c += lensLight;
    // Warm soft clip: highlights roll into candle amber, never pure white.
    float3 m = 1.0 - exp(-c * 1.15);
    float lum = dot(m, float3(0.2126, 0.7152, 0.0722));
    m = mix(m, m * float3(1.0, 0.93, 0.80), smoothstep(0.55, 0.95, lum));
    m = min(m, float3(0.93, 0.89, 0.82));
    // Ordered dither against banding in the deep blacks.
    float n = hash(in.pos.xy) - 0.5;
    m += n / 1024.0;
    return float4(max(m, 0.0), 1.0);
}


// MARK: Live camera viewport (obscura plate / slit pane)

struct ViewVertex { float3 pos; float2 uv; };
struct ViewParams { float4 p; float4 fill; };   // p: circle, lift, flash, alpha · fill: uv scale (aspect-fill)
struct ViewOut { float4 position [[position]]; float2 uv; float3 world; };

vertex ViewOut c3d_viewVertex(uint vid [[vertex_id]], const device ViewVertex* v [[buffer(0)]],
                              constant Frame& f [[buffer(1)]]) {
    ViewOut o;
    o.position = f.viewProj * float4(v[vid].pos, 1.0);
    o.uv = v[vid].uv;
    o.world = v[vid].pos;
    return o;
}

/// The camera image as a dark-adapted candle-amber projection (§5.7: never
/// white): luminance → amber, capped, with a soft vignette into the bezel.
fragment float4 c3d_viewFragment(ViewOut in [[stage_in]], constant ViewParams& vp [[buffer(2)]],
                                 constant Frame& f [[buffer(1)]],
                                 texture2d<float> cam [[texture(1)]]) {
    constexpr sampler smp(filter::linear, address::clamp_to_edge);
    float2 q = in.uv * 2.0 - 1.0;
    float r = vp.p.x > 0.5 ? length(q) : max(abs(q.x), abs(q.y));
    float aa = fwidth(r) * 1.5;
    float mask = 1.0 - smoothstep(1.0 - aa, 1.0, r);
    if (mask <= 0.0) discard_fragment();
    float2 uv = 0.5 + (in.uv - 0.5) * vp.fill.xy;
    float3 c = cam.sample(smp, uv).rgb;
    float y = dot(c, float3(0.299, 0.587, 0.114));
    y = clamp((y - 0.04) * (0.9 + vp.p.y), 0.0, 0.62);
    float vig = 1.0 - smoothstep(0.55, 1.0, r) * 0.75;
    float3 amber = float3(0.90, 0.56, 0.22) * y * vig * 0.9 + float3(1.0, 0.80, 0.52) * vp.p.z;
    return float4(amber * fogK(in.world, f), mask * vp.p.w);
}

// MARK: MSDF glyph generation (compute)

struct MSDFJob { uint2 origin; uint2 size; uint edgeCount; float outerSign; float spread; };

/// One texel of a glyph's multi-channel SDF. For each colour channel the edge
/// (of that colour) nearest by true distance is selected — ties at shared
/// endpoints go to the more orthogonal edge — and its *signed pseudo-distance*
/// (distance to the infinitely extended edge beyond its ends) is stored, so the
/// median of R, G, B reconstructs sharp corners. A holds the true signed
/// distance (sign from the non-zero winding number). Texels whose median sign
/// disagrees with the true sign are collapsed to A (clash correction).
kernel void c3d_msdfGlyph(texture2d<float, access::write> atlas [[texture(0)]],
                          constant MSDFJob& job [[buffer(0)]],
                          constant float4* seg [[buffer(1)]],
                          constant uint* col [[buffer(2)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= job.size.x || gid.y >= job.size.y) return;
    float2 p = float2(gid) + 0.5;
    float best[3] = { 1e9, 1e9, 1e9 };
    float bestOrtho[3] = { 0, 0, 0 };
    int bestEdge[3] = { -1, -1, -1 };
    float trueMin = 1e9;
    int winding = 0;
    for (uint i = 0; i < job.edgeCount; i++) {
        float2 a = seg[i].xy, b = seg[i].zw;
        float2 ab = b - a;
        float L2 = max(dot(ab, ab), 1e-12);
        float t = clamp(dot(p - a, ab) / L2, 0.0, 1.0);
        float2 q = a + ab * t;
        float d = length(p - q);
        trueMin = min(trueMin, d);
        // Non-zero winding (ray towards +x).
        if (a.y <= p.y) {
            if (b.y > p.y && (ab.x * (p.y - a.y) - (p.x - a.x) * ab.y) > 0.0) winding++;
        } else if (b.y <= p.y && (ab.x * (p.y - a.y) - (p.x - a.x) * ab.y) < 0.0) {
            winding--;
        }
        float ortho = d > 1e-6 ? abs(ab.x * (p - q).y - ab.y * (p - q).x) / (sqrt(L2) * d) : 1.0;
        uint c = col[i];
        for (int ch = 0; ch < 3; ch++) {
            if ((c & (1u << ch)) == 0) continue;
            if (d < best[ch] - 1e-4 || (abs(d - best[ch]) <= 1e-4 && ortho > bestOrtho[ch])) {
                best[ch] = d; bestOrtho[ch] = ortho; bestEdge[ch] = int(i);
            }
        }
    }
    float inside = winding != 0 ? 1.0 : -1.0;
    float trueSD = inside * trueMin;
    float ch3[3];
    for (int ch = 0; ch < 3; ch++) {
        if (bestEdge[ch] < 0) { ch3[ch] = trueSD; continue; }
        float2 a = seg[bestEdge[ch]].xy, b = seg[bestEdge[ch]].zw;
        float2 ab = b - a;
        float L = max(length(ab), 1e-6);
        float2 dir = ab / L;
        float side = dir.x * (p - a).y - dir.y * (p - a).x;              // cross(dir, p − a)
        float sgn = (job.outerSign * side) >= 0.0 ? 1.0 : -1.0;
        float t = dot(p - a, dir);
        float pd = (t < 0.0 || t > L) ? abs(side) : best[ch];             // pseudo-distance beyond the ends
        ch3[ch] = sgn * pd;
    }
    float med = max(min(ch3[0], ch3[1]), min(max(ch3[0], ch3[1]), ch3[2]));
    if ((med >= 0.0) != (trueSD >= 0.0)) { ch3[0] = trueSD; ch3[1] = trueSD; ch3[2] = trueSD; }
    float k = 0.5 / job.spread;
    float4 v = saturate(0.5 + float4(ch3[0], ch3[1], ch3[2], trueSD) * k);
    atlas.write(v, job.origin + gid);
}
