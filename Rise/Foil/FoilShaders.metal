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
    float inkAlpha;       // 0…1 the registered time printed across the pleats
    float inkOn;          // 1 when the ink texture holds a time
    float fan;            // the accordion fanned open by the roll (1 at rest)
    float4 aperture;      // an opening in today's face: sheet x, y, radius, open 0…1
};

struct SheetVertex {
    float4 rest;  // x, y, z, face flag (1 face, 0 return/fold)
    float4 info;  // day, minute-of-day (-1 off-face), u, panel index
};

struct SheetOut {
    float4 position [[position]];
    float3 world;
    float2 sheet;     // sheet coordinates (unslid): dents and graduations live here
    float3 rest;      // slid rest position with its deformed depth: where the resting eye sees it
    float day;
    float face;
    float minute;
    float panel;
    float baseZ;      // the pleat's undeformed, unfanned depth (material picking)
};

constant int kMaxDents = 256;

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
            float spread = 1.0 + abs(z) / (u.gap * u.fan * 1.6);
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
    p.z *= u.fan;
    // Dents are pressed into the sheet itself; sliding carries them (and the graduations) along.
    float2 xy = v.rest.xy;
    if (v.rest.w > 0.5) {
        p.z = faceDepth(xy, v.info.x, v.rest.z * u.fan, u, dents);
    }
    p.y += u.slideY;
    float4 w = u.model * float4(p, 1.0);
    SheetOut o;
    o.position = project(w.xyz, u);
    o.world = w.xyz;
    o.sheet = xy;
    o.rest = p;
    o.day = v.info.x;
    o.face = v.rest.w;
    o.minute = v.info.y;
    o.panel = v.info.w;
    o.baseZ = v.rest.z;
    return o;
}

static float ridge(float phase, float width) {
    float f = abs(fract(phase) - 0.5) * 2.0;     // 1 on the line, 0 between
    float aa = max(fwidth(phase) * 2.0, 1e-4);
    return smoothstep(1.0 - width - aa, 1.0 - width * 0.3, f);
}

// The pleat layer a fragment belongs to: face d is layer 2d, its return 2d + 1.
static float layerOf(SheetOut in) { return in.face > 0.5 ? in.day * 2.0 : in.day * 2.0 + 1.0; }

// The registered time as seen from the resting eye at this fragment: (distance, owning pleat).
static float2 inkAt(SheetOut in, constant FoilUniforms &u, texture2d<float> ink) {
    constexpr sampler s(filter::linear, address::clamp_to_zero);
    float2 mid = u.viewSize * 0.5;
    float k = u.eye / max(u.eye - in.rest.z, 40.0);
    float2 screen = mid + (in.rest.xy - mid) * k;
    float4 t = ink.sample(s, screen / u.viewSize);
    return float2(t.r, t.g * 8.0 - 0.5);
}

struct SheetColor {
    float4 color [[color(0)]];
};

fragment SheetColor foilSheetFragment(SheetOut in [[stage_in]],
                                  bool front [[front_facing]],
                                  constant FoilUniforms &u [[buffer(1)]],
                                  constant FoilDent *dents [[buffer(2)]],
                                  texture2d<float> ink [[texture(0)]]) {
    // Turned over for history: only the sheet's own underside, not the pleats behind it.
    if (u.underside > 0.99 && in.panel > 0.5) discard_fragment();
    // The morning's opening in today's face: the evening print on the face behind shows through,
    // and the opening's rim is the waking face's own lip.
    float apertureLip = 0;
    // Both of today's layers (its face and the night return folded behind it) are opened, so the
    // evening face's print is what shows through.
    if (u.aperture.w > 0.001 && in.day < 0.5) {
        float r = length(in.sheet - u.aperture.xy);
        float R = u.aperture.z * u.aperture.w;
        if (r < R) discard_fragment();
        apertureLip = 1.0 - smoothstep(R, R + 7.0, r);
    }
    // Registration: each stroke of the time is printed on the pleat it belongs to; every nearer
    // layer is cut through along that stroke, so face-on the numeral reads whole and, turned,
    // the strokes separate into the folded week with true occlusion.
    float inkCover = 0;
    float slitLip = 0;
    float solid = 1;   // < 1 inside a slit: alpha-to-coverage antialiases the cut
    if (u.inkOn > 0.5 && u.underside < 0.5) {
        float2 k = inkAt(in, u, ink);
        float aa = max(fwidth(k.x) * 0.8, 0.004);
        float cover = smoothstep(0.5 - aa, 0.5 + aa, k.x) * u.inkAlpha;
        int owner = int(k.y + 0.5);
        float mine = float(owner) * 2.0;                     // strokes live on faces
        float layer = layerOf(in);
        if (cover > 0.001) {
            if (layer < mine - 0.25) {
                // A nearer layer: cut through. Coverage keeps the slit edge antialiased under MSAA.
                if (cover > 0.985) discard_fragment();
                solid = 1.0 - cover;
            } else if (abs(layer - mine) < 0.25) {
                inkCover = cover;
            } else if (in.face > 0.5) {
                // A deeper pleat gathered toward the glass can pass in front of the stroke's own
                // pleat. Wherever it does, it is the visible surface there, so it carries the ink:
                // the resting time stays whole, and the stroke stays on the material that shows it.
                float ownerZ = faceDepth(in.sheet, float(owner), -float(owner) * u.gap * u.fan, u, dents);
                if (in.rest.z > ownerZ - 0.75) inkCover = cover;
            }
        }
        // The cut's lip: a thin dark edge just outside each slit on nearer layers.
        if (layer < mine - 0.25) slitLip = max(slitLip, smoothstep(0.5 - aa * 4.0, 0.5, k.x) * u.inkAlpha);
    }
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
        // Away from a contact the graduations relax to a faint grain; near one they stand up.
        float near = smoothstep(0.002, 0.25, whorlW);
        ridges = ridge(phase, 0.16) * mix(0.28, 0.8, near);
        ridges += ridge(minute / 60.0, 0.05) * mix(0.3, 0.5, near);              // hours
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
    // Contact shadow: where a gathered pleat is pulled up against the layer in front of it.
    float contact = 0;
    {
        int di = int(in.day + 0.5);
        int nd = min(int(u.dentCount), kMaxDents);
        for (int i = 0; i < nd; i++) {
            constant FoilDent &d = dents[i];
            if (((d.dayMask >> uint(di)) & 1u) == 0u || d.pull < 0.01) continue;
            float r2 = dentR2(in.sheet, d);
            float spread = 1.0 + float(di) * 0.65;
            float ring = exp(-r2 / (2.0 * spread * spread)) - exp(-r2 / (0.7 * spread * spread));
            contact = max(contact, max(ring, 0.0) * d.pull * (di > 0 || in.face < 0.5 ? 1.0 : 0.5));
        }
    }
    // The fold lips: a narrow grazing line along the midnight folds.
    float lip = 0;
    if (in.face < 0.5 && in.panel > 0.5) {
        float3 g = normalize(cross(dfdx(in.world), dfdy(in.world)));
        lip = pow(1.0 - abs(g.z), 6.0);
    }

    float3 L = normalize(u.light.xyz);
    float3 V = float3(0, 0, 1);
    float diff = max(dot(nw, L), 0.0);
    float3 H = normalize(L + V);
    float spec = pow(max(dot(nw, H), 0.0), 60.0);
    // Grazing highlight: strongest where the surface turns toward the low light.
    float graze = pow(1.0 - abs(dot(nw, V)), 3.0) * max(dot(nw, L), 0.0);

    float3 color;
    float depthFade = clamp(1.0 + in.world.z / (u.gap * 14.0), 0.5, 1.0);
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
        color *= 1.0 - 0.55 * clamp(contact, 0.0, 1.0);
        color += float3(0.92, 0.86, 1.0) * lip * 0.55 * (1.0 - u.night * 0.6);
        // Dry bone ink on its own pleat; the cut's lip darkens on the layers in front.
        color *= 1.0 - 0.55 * slitLip;
    } else {
        // Underside: blue-black carbon, darker and glossier where something happened.
        float3 carbon = float3(0.035, 0.045, 0.085);
        color = carbon * (0.5 + 0.9 * diff);
        color += float3(0.25, 0.32, 0.55) * spec * 0.4;
        color += float3(0.18, 0.24, 0.45) * graze * 0.6;
        color = mix(color, float3(0.10, 0.16, 0.34), clamp(dentField, 0.0, 1.0) * (0.4 + 0.6 * u.underside));
    }
    color *= depthFade;
    // The opening's rim: a lit lip catching the low light on its inner edge.
    color = mix(color, color * 0.45 + float3(0.25, 0.22, 0.2) * apertureLip, apertureLip * 0.6);
    if (front && inkCover > 0) {
        // Ink keeps its value face-on whatever pleat holds it; it only dims as its face turns away.
        float3 bone = mix(float3(0.90, 0.86, 0.78), float3(0.60, 0.57, 0.51), u.night);
        float facing = clamp(abs(nw.z) * 1.4, 0.35, 1.0);
        color = mix(color, bone * facing * (0.85 + 0.2 * diff), inkCover);
    }
    SheetColor out;
    out.color = float4(color, solid);
    return out;
}

// Object-ID picking: dents win where they are pressed, otherwise the panel. The second target
// holds the visible surface's material point: sheet x, y (unslid), deformed depth, rest depth.
struct SheetPick {
    uint ident [[color(0)]];
    float4 material [[color(1)]];
};

fragment SheetPick foilSheetID(SheetOut in [[stage_in]],
                               constant FoilUniforms &u [[buffer(1)]],
                               constant FoilDent *dents [[buffer(2)]],
                               texture2d<float> ink [[texture(0)]]) {
    if (u.inkOn > 0.5 && u.underside < 0.5) {
        float2 k = inkAt(in, u, ink);
        if (k.x * u.inkAlpha > 0.5 && layerOf(in) < float(int(k.y + 0.5)) * 2.0 - 0.25) discard_fragment();
    }
    SheetPick out;
    out.material = float4(in.sheet, in.rest.z, in.baseZ);
    uint best = 0x10000u + uint(in.panel + 0.5);
    out.ident = best;
    if (in.face < 0.5) return out;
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
    out.ident = best;
    return out;
}

// MARK: Registered SDF type

struct GlyphInstance {
    float4 rect;     // target screen rect at rest: x, y, w, h
    float4 uv;       // atlas u0, v0, u1, v1
    float4 style;    // depth z, alpha, weight bias, unused
};

struct InkOut {
    float4 position [[position]];
    float2 uv;
    float pleat;
};

// Renders the time into the registered ink texture, in resting screen space.
vertex InkOut foilInkVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                            const device GlyphInstance *glyphs [[buffer(0)]],
                            constant float2 &viewSize [[buffer(1)]]) {
    GlyphInstance g = glyphs[iid];
    float2 corner = float2((vid == 1 || vid == 3 || vid == 5) ? 1.0 : 0.0,
                           (vid == 2 || vid == 4 || vid == 5) ? 1.0 : 0.0);
    if (vid == 3) corner = float2(1, 0);
    float2 s = g.rect.xy + corner * g.rect.zw;
    InkOut o;
    o.position = float4(s.x / viewSize.x * 2.0 - 1.0, 1.0 - s.y / viewSize.y * 2.0, 0, 1);
    o.uv = mix(g.uv.xy, g.uv.zw, corner);
    o.pleat = g.style.x;
    return o;
}

struct InkFrag {
    float4 color [[color(0)]];
    float depth [[depth(any)]];
};

fragment InkFrag foilInkFragment(InkOut in [[stage_in]], texture2d<float> atlas [[texture(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float d = atlas.sample(s, in.uv).r;
    InkFrag o;
    // The strongest stroke at each pixel wins (overlapping cell margins carry low distances).
    o.color = float4(d, (in.pleat + 0.5) / 8.0, 0, 1);
    o.depth = 1.0 - d;
    return o;
}
