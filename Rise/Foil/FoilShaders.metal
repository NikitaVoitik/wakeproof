#include <metal_stdlib>
using namespace metal;

// "Meet Me Here": one continuous, double-sided foil folded into a week.
// Sheet space is in points, y down, z toward the viewer. Day pleat d's face lies
// at z = -d * gap, its return (the night, folded back at midnight) at
// z = -(d + 0.5) * gap. Alarms are dents: they press the front face inward and
// gather the pleats of the days they apply to toward the glass.

struct FoilDent {
    float2 pos;       // sheet x, y (y = the minute's position)
    float2 skid;      // the recorded slip as the finger lifted (points)
    float radius;     // contact radius (points)
    float depth;      // + inward (scheduled), - outward (ringing / replay)
    float pull;       // 0…1 how far the applicable pleats are gathered
    float highlight;  // 0…1 touched / selected
    uint dayMask;     // bit d: this dent applies to day pleat d
    uint ident;       // object ID for picking
    float splay;      // apex x offset while the finger splays nearby folds
    float shim;       // 0…1 the Off shim between dent and glass
};

struct FoilUniforms {
    float4x4 model;       // sheet -> world (the finger-anchored pose)
    float4 light;         // direction toward the low sideways light
    float2 viewSize;      // points
    float eye;            // eye distance
    float gap;            // depth between day pleats
    float slideY;         // the sheet slid under the held point
    float yTop;           // y of 00:00 on a face
    float dayHeight;      // points per day
    float zoom;           // overall scale (graduation level of detail)
    float night;          // 0 evening palette … 1 the dark 6 a.m. palette
    uint dentCount;
    uint idPass;
    float underside;      // 0…1 carbon impressions emphasised (history, replay)
};

struct SheetVertex {
    float4 rest;  // x, y, z, face flag (1 face, 0 return/fold)
    float4 info;  // day, minute-of-day (-1 off-face), u, panel index
};

struct SheetOut {
    float4 position [[position]];
    float3 world;
    float2 sheet;
    float day;
    float face;
    float minute;
    float panel;
};

constant int kMaxDents = 32;

// Anisotropic distance (in radii) from a dent, stretched along its skid.
static float dentR2(float2 xy, constant FoilDent &d) {
    float2 c = d.pos + float2(d.splay, 0);
    float2 v = xy - c;
    float sk = length(d.skid);
    float2 dir = sk > 0.5 ? d.skid / sk : float2(1, 0);
    float along = dot(v, dir) - sk * 0.35;
    float perp = dot(v, float2(-dir.y, dir.x));
    float sa = d.radius + sk * 0.6;
    float sp = d.radius;
    return (along * along) / (sa * sa) + (perp * perp) / (sp * sp);
}

// Depth of a face of day `day` at sheet point xy, starting from rest depth z.
static float faceDepth(float2 xy, float day, float z, constant FoilUniforms &u, constant FoilDent *dents) {
    int di = int(day + 0.5);
    float out = z;
    int n = min(int(u.dentCount), kMaxDents);
    for (int i = 0; i < n; i++) {
        constant FoilDent &d = dents[i];
        bool applies = ((d.dayMask >> uint(di)) & 1u) != 0u;
        float r2 = dentR2(xy, d);
        if (applies) {
            // Deeper pleats are gathered through a wider cone: a long diagonal toward the glass.
            float spread = 1.0 + abs(z) / (u.gap * 1.6);
            float w = exp(-r2 / (2.0 * spread * spread)) * d.pull;
            float tip = -d.depth * (1.0 - 0.55 * d.shim) - float(di) * 0.6;
            out = mix(out, tip, w);
        } else if (di == 0) {
            // The front face carries every dent's impression, even for other days.
            out += -d.depth * 0.45 * exp(-r2 * 0.5) * (1.0 - 0.55 * d.shim);
        }
    }
    return out;
}

static float4 project(float3 w, constant FoilUniforms &u) {
    float dz = max(u.eye - w.z, 40.0);
    float2 mid = u.viewSize * 0.5;
    float2 s = mid + (w.xy - mid) * (u.eye / dz);
    float2 ndc = float2(s.x / u.viewSize.x * 2.0 - 1.0, 1.0 - s.y / u.viewSize.y * 2.0);
    float zc = clamp((dz - 40.0) / (u.eye * 3.0), 0.0, 1.0);
    float wv = dz / u.eye;
    return float4(ndc * wv, zc * wv, wv);
}

vertex SheetOut foilSheetVertex(uint vid [[vertex_id]],
                                const device SheetVertex *verts [[buffer(0)]],
                                constant FoilUniforms &u [[buffer(1)]],
                                constant FoilDent *dents [[buffer(2)]]) {
    SheetVertex v = verts[vid];
    float3 p = v.rest.xyz;
    p.y += u.slideY;
    float2 xy = float2(v.rest.x, v.rest.y + u.slideY);
    if (v.rest.w > 0.5) {
        p.z = faceDepth(xy, v.info.x, v.rest.z, u, dents);
    }
    float4 w = u.model * float4(p, 1.0);
    SheetOut o;
    o.position = project(w.xyz, u);
    o.world = w.xyz;
    o.sheet = xy;
    o.day = v.info.x;
    o.face = v.rest.w;
    o.minute = v.info.y;
    o.panel = v.info.w;
    return o;
}

static float ridge(float phase, float width) {
    float f = abs(fract(phase) - 0.5) * 2.0;     // 1 on the line, 0 between
    float aa = max(fwidth(phase) * 2.0, 1e-4);
    return smoothstep(1.0 - width - aa, 1.0 - width * 0.3, f);
}

fragment float4 foilSheetFragment(SheetOut in [[stage_in]],
                                  bool front [[front_facing]],
                                  constant FoilUniforms &u [[buffer(1)]],
                                  constant FoilDent *dents [[buffer(2)]]) {
    // Turned over for history: only the sheet's own underside, not the pleats behind it.
    if (u.underside > 0.99 && in.panel > 0.5) discard_fragment();
    float3 nw;
    float ridges = 0;
    float dentField = 0;
    float hi = 0;
    float shim = 0;
    if (in.face > 0.5) {
        // Analytic normal from the height field: smooth at any magnification.
        float e = 0.75 / max(u.zoom, 0.2);
        float z0 = faceDepth(in.sheet, in.day, 0, u, dents);
        float zx = faceDepth(in.sheet + float2(e, 0), in.day, 0, u, dents);
        float zy = faceDepth(in.sheet + float2(0, e), in.day, 0, u, dents);
        float3 local = normalize(float3(-(zx - z0) / e, -(zy - z0) / e, 1.0));

        // Graduations: minute ridges, buckling into whorls around each touch.
        float ppm = u.dayHeight / 1440.0;                // points per minute
        float minute = (in.sheet.y - u.yTop) / ppm;
        float whorlW = 0;
        float whorlR = 0;
        int nd = min(int(u.dentCount), kMaxDents);
        int di = int(in.day + 0.5);
        for (int i = 0; i < nd; i++) {
            constant FoilDent &d = dents[i];
            bool applies = ((d.dayMask >> uint(di)) & 1u) != 0u || di == 0;
            if (!applies) continue;
            float r2 = dentR2(in.sheet, d);
            float w = exp(-r2 / 4.5);
            dentField = max(dentField, exp(-r2 * 0.5) * abs(d.depth) / 10.0);
            hi = max(hi, d.highlight * exp(-r2 / 3.0));
            shim = max(shim, d.shim * exp(-r2 / 2.0));
            if (w > whorlW) { whorlW = w; whorlR = sqrt(r2) * d.radius; }
        }
        float spacingMin = 10.0;
        float lineScreen = ppm * u.zoom;                 // screen points per minute
        float coarse = minute / spacingMin;
        float whorl = whorlR / (ppm * spacingMin);
        float phase = mix(coarse, whorl, smoothstep(0.05, 0.6, whorlW));
        ridges = ridge(phase, 0.16) * 0.8;
        ridges += ridge(minute / 60.0, 0.05) * 0.5;              // hours
        float fine = smoothstep(3.0, 9.0, lineScreen);           // minute lines once magnified
        ridges += ridge(minute, 0.12) * 0.7 * fine * (1.0 - whorlW);
        ridges = min(ridges, 1.2);
        // Ridges are physical: they tilt the normal so the grazing light catches them.
        float2 g = float2(dfdx(ridges), dfdy(ridges));
        local = normalize(local + float3(-g * 0.9, 0));
        nw = normalize((u.model * float4(local, 0)).xyz);
        if (!front) nw = -nw;
    } else {
        // Returns and midnight folds: geometric normal, turned toward the eye.
        nw = normalize(cross(dfdx(in.world), dfdy(in.world)));
        if (nw.z < 0) nw = -nw;
    }

    float3 L = normalize(u.light.xyz);
    float3 V = float3(0, 0, 1);
    float diff = max(dot(nw, L), 0.0);
    float3 H = normalize(L + V);
    float spec = pow(max(dot(nw, H), 0.0), 60.0);
    // Grazing highlight: strongest where the surface turns toward the low light.
    float graze = pow(1.0 - abs(dot(nw, V)), 3.0) * max(dot(nw, L), 0.0);

    float3 color;
    float depthFade = clamp(1.0 + in.world.z / (u.gap * 9.0), 0.25, 1.0);
    if (front) {
        // Topside: smoke-violet foil with dry bone graduations.
        float3 base = mix(float3(0.215, 0.180, 0.275), float3(0.060, 0.052, 0.082), u.night);
        float3 bone = mix(float3(0.86, 0.82, 0.74), float3(0.55, 0.52, 0.47), u.night);
        float ao = 1.0 - 0.45 * smoothstep(0.1, 1.0, dentField);
        color = base * (0.35 + 0.85 * diff) * ao;
        color += float3(0.75, 0.70, 0.85) * spec * 0.35 * (1.0 - u.night * 0.7);
        color += float3(0.95, 0.88, 1.0) * graze * 0.5 * (1.0 - u.night * 0.6);
        color = mix(color, bone * (0.55 + 0.5 * diff), ridges * 0.32 * (1.0 - u.night * 0.5));
        color += float3(0.55, 0.45, 0.25) * hi * 0.35;
        // Off shim: daylight through the gap.
        color = mix(color, float3(0.95, 0.90, 0.80), shim * 0.22);
    } else {
        // Underside: blue-black carbon, darker and glossier where something happened.
        float3 carbon = float3(0.035, 0.045, 0.085);
        color = carbon * (0.5 + 0.9 * diff);
        color += float3(0.25, 0.32, 0.55) * spec * 0.4;
        color += float3(0.18, 0.24, 0.45) * graze * 0.6;
        color = mix(color, float3(0.10, 0.16, 0.34), clamp(dentField, 0.0, 1.0) * (0.4 + 0.6 * u.underside));
    }
    color *= depthFade;
    return float4(color, 1.0);
}

// Object-ID picking: dents win where they are pressed, otherwise the panel.
fragment uint foilSheetID(SheetOut in [[stage_in]],
                          constant FoilUniforms &u [[buffer(1)]],
                          constant FoilDent *dents [[buffer(2)]]) {
    uint best = 0x10000u + uint(in.panel + 0.5);
    if (in.face < 0.5) return best;
    float bestW = 0.22;
    int di = int(in.day + 0.5);
    int nd = min(int(u.dentCount), kMaxDents);
    for (int i = 0; i < nd; i++) {
        constant FoilDent &d = dents[i];
        bool applies = ((d.dayMask >> uint(di)) & 1u) != 0u || di == 0;
        if (!applies || d.ident == 0u) continue;
        float w = exp(-dentR2(in.sheet, d) / 3.2);
        if (w > bestW) { bestW = w; best = d.ident; }
    }
    return best;
}

// MARK: Registered SDF type

struct GlyphInstance {
    float4 rect;     // target screen rect at rest: x, y, w, h
    float4 uv;       // atlas u0, v0, u1, v1
    float4 style;    // depth z, alpha, weight bias, unused
};

struct GlyphOut {
    float4 position [[position]];
    float2 uv;
    float alpha;
    float bias;
    float depth;
};

vertex GlyphOut foilGlyphVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                const device GlyphInstance *glyphs [[buffer(0)]],
                                constant FoilUniforms &u [[buffer(1)]]) {
    GlyphInstance g = glyphs[iid];
    float2 corner = float2((vid == 1 || vid == 3 || vid == 5) ? 1.0 : 0.0,
                           (vid == 2 || vid == 4 || vid == 5) ? 1.0 : 0.0);
    if (vid == 3) corner = float2(1, 0);
    float2 target = g.rect.xy + corner * g.rect.zw;
    float z = g.style.x;
    // Registration: scale by depth so every layer lines up exactly from the resting eye.
    float2 mid = u.viewSize * 0.5;
    float k = (u.eye - z) / u.eye;
    float3 p = float3(mid + (target - mid) * k, z);
    float4 w = u.model * float4(p, 1.0);
    GlyphOut o;
    o.position = project(w.xyz, u);
    o.position.z = 0;
    o.uv = mix(g.uv.xy, g.uv.zw, corner);
    o.alpha = g.style.y;
    o.bias = g.style.z;
    o.depth = z;
    return o;
}

fragment float4 foilGlyphFragment(GlyphOut in [[stage_in]],
                                  texture2d<float> atlas [[texture(0)]],
                                  constant FoilUniforms &u [[buffer(1)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float d = atlas.sample(s, in.uv).r;
    float w = max(fwidth(d) * 0.75, 0.004);
    float a = smoothstep(0.5 - in.bias - w, 0.5 - in.bias + w, d);
    // Dry bone lettering; strokes printed deeper read a touch dimmer once separated.
    float3 bone = mix(float3(0.90, 0.87, 0.79), float3(0.62, 0.59, 0.53), u.night);
    float sep = clamp(-in.depth / (u.gap * 8.0), 0.0, 1.0);
    float3 c = bone * (1.0 - 0.25 * sep * (1.0 - abs(u.model[2][2])));
    // Embossed edge: a thin shadow on the far side of each stroke.
    float shadow = smoothstep(0.5 - in.bias - 0.08, 0.5 - in.bias, d) * (1.0 - a);
    float alpha = a * in.alpha;
    return float4(c * alpha, alpha + shadow * 0.35 * in.alpha * (1.0 - alpha));
}
