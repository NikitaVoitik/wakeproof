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
    uint recurrence;  // the alarm's whole recurrence (bit d: day pleat d); 0 for roots and the draft
    uint sharesRoot;  // 1: grows from a root shared with another alarm on its date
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
    float4 roll;          // the week opened around a contact: sheet x, y, local fan 0…1, hinge open 0…1
    float4 apertureAxis;  // the meeting: last night's slip direction x, y; daylight thickness; 0 round, 1 pad, 2 straight edge
    float4 waking;        // the touch finish's lip: this morning's slip direction x, y; contact radius; elongation (1 round)
};

// Last night's lip as it meets: an egg drawn out along its own slip (longer ahead of the slip than
// behind it), so the rim is asymmetric. Signed: < 0 inside.
static float eveningRim(float2 v, float2 a, float R) {
    float along = dot(v, a);
    float across = dot(v, float2(-a.y, a.x));
    float k = along > 0.0 ? 1.45 : 1.0;
    return (length(float2(along / k, across)) - R) * min(1.0, 1.0 / k + 0.35);
}

// How far this morning's lip reaches from its centre toward last night's (along n).
static float wakingReach(float2 n, float4 w) {
    float2 aw = w.xy;
    return w.z * length(float2(max(w.w, 1.0) * dot(n, aw), dot(n, float2(-aw.y, aw.x))));
}

// The meeting gap: the daylight between last night's lip and what meets it. Returns (inside the
// evening rim, outside the waking boundary): the gap is where both are > 0. A measured pad is the same
// rim pressed from the other side, set back by the thickness, so the light is a long crescent along the
// lips; a withdrawing layer's straight edge cuts a chord the thickness short of the rim.
static float3 meetingGap(float2 xy, constant FoilUniforms &u) {
    float2 v = xy - u.aperture.xy;
    float2 a = u.apertureAxis.xy;
    float2 n = float2(-a.y, a.x);
    float R = u.aperture.z;
    float th = u.apertureAxis.z;
    float inE = -eveningRim(v, a, R);
    float outW, lipLine;
    if (u.apertureAxis.w > 1.5) {
        outW = dot(v, n) - (R - th);                  // the straight edge, th short of the rim
        lipLine = outW;
    } else {
        // The pad: this morning's own contact (its radius, drawn out along its own slip), pressing in
        // from the far side until its leading edge stands th short of last night's lip. Behind the pad's
        // centre the layer it belongs to covers the opening, so the light is only ever the sliver
        // between the two lips, shaped on one side by last night's thumb and on the other by this one.
        float2 aw = u.waking.xy;
        float2 pw = float2(-aw.y, aw.x);
        float Rw = u.waking.z, kw = max(u.waking.w, 1.0);
        float2 c = n * (R - th - wakingReach(n, u.waking));
        float2 vw = v - c;
        float wRim = (length(float2(dot(vw, aw) / kw, dot(vw, pw))) - Rw) * min(1.0, 1.0 / kw + 0.35);
        outW = min(wRim, dot(vw, n));
        lipLine = wRim;                               // the pad's own rim (not the cover behind it)
    }
    return float3(inE, outW, lipLine);
}

// Distance from a round opening's centre.
static float apertureDistance(float2 xy, constant FoilUniforms &u) {
    return length(xy - u.aperture.xy);
}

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
    float cut;        // > 0: past the hinge's kept bend (opened away)
    float bend;       // 0…1 along the quarter bend at the hinge
    float rank;       // > 0: this leaf passes over what it crosses (the opened week's own-alarm lip)
    float shade;      // 0…1: a crossing leaf lies just in front of this one here (its contact shadow)
};

constant int kMaxDents = 256;
constant float kFaceRunOn = 30.0;      // points of a numeral's own face kept past the hinge's bend, round its stroke
constant float kFaceMargin = 0.2;      // SDF level (0.5 = the stroke's edge) bounding the face kept round it
constant float kShadowReach = 3.5;     // points of depth over which a crossing leaf's contact shadow fades
constant float kWeekRankLift = 14.0;   // points of depth a leaf's rank is worth while the week is open

// Anisotropic distance (in radii) from a dent, stretched along its skid.
// `xs` < 1 while the week is opened: each contact creases across the sheet, so the pleats it
// gathers are pinched at its minute all along the hinge.
static float dentR2(float2 xy, constant FoilDent &d, float xs, float ys) {
    float2 c = d.pos + float2(d.splay, 0);
    float2 v = xy - c;
    v.x *= xs;
    v.y *= ys;
    float sk = length(d.skid);
    float2 dir = sk > 0.5 ? d.skid / sk : float2(1, 0);
    float along = dot(v, dir) - sk * 0.35;
    float perp = dot(v, float2(-dir.y, dir.x));
    float sa = d.radius + sk * 0.6;
    float sp = d.radius;
    return (along * along) / (sa * sa) + (perp * perp) / (sp * sp);
}

// Depth of a face of day `day` at sheet point xy, starting from rest depth z.
static float faceDepth(float2 xy, float day, float z, float xs, constant FoilUniforms &u, constant FoilDent *dents) {
    int di = int(day + 0.5);
    float out = z;
    int n = min(int(u.dentCount), kMaxDents);
    for (int i = 0; i < n; i++) {
        constant FoilDent &d = dents[i];
        bool applies = ((d.dayMask >> uint(di)) & 1u) != 0u;
        // Today's face keeps each impression round face-on; as the week opens it is compressed into
        // a narrow shadow across the contact's minute (the deeper days crease along the hinge).
        float e = (1.0 - xs) / 0.75;
        float r2 = dentR2(xy, d, di == 0 ? 1.0 : xs, di == 0 ? 1.0 + 2.6 * e : 1.0);
        if (applies) {
            // Deeper pleats are gathered through a wider cone: a long diagonal toward the glass.
            float spread = 1.0 + day / 1.6;
            float w = exp(-r2 / (2.0 * spread * spread)) * d.pull;
            // Compressed, today's impression is a shallow crease rather than a bore.
            float tip = -d.depth * (1.0 - 0.55 * d.shim) * (di == 0 ? 1.0 - 0.35 * e : 1.0) - float(di) * 0.6;
            out = mix(out, tip, w);
        } else if (di == 0) {
            // The front face carries every dent's impression, even for other days.
            // Face-on only: opened, another day's alarm no longer dents today's face, so it does not
            // drag the leaves between into that alarm's diagonal.
            out += -d.depth * 0.45 * exp(-r2 * 0.5) * (1.0 - 0.55 * d.shim) * (1.0 - e);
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

static float squash(constant FoilUniforms &u) { return 1.0 - 0.75 * u.roll.z; }

// The local fan: around the roll's contact the pleats open to a readable spacing (about a third of
// the resting gap); away from it the week stays closed, so no stair of slabs forms.
static float localFan(float2 xy, constant FoilUniforms &u) {
    float e = u.roll.z;
    if (e <= 0.0) return 1.0;
    float2 v = xy - u.roll.xy;
    float k = exp(-dot(v, v) / (2.0 * 170.0 * 170.0));
    return mix(1.0, 0.2 + 0.36 * k, e);
}

// Opened, the week's leaves cross one another in projection. Where two cross, which one passes over is
// decided by what the day carries, not by a sub-point depth difference between nearly coincident leaves
// (which interleaves them in triangles): a day folded by an alarm of its own passes over everything it
// crosses, a day no alarm touches passes under, the gathered days lie between. Depth test only: the
// geometry, the pins and the material picked are unchanged.
static float weekRank(float2 xy, float day, constant FoilUniforms &u, constant FoilDent *dents) {
    int di = int(day + 0.5);
    if (di == 0) return 0.0;
    uint bit = 1u << uint(di);
    bool any = false;
    float own = 0, shared = 0;
    float xs = squash(u);
    int n = min(int(u.dentCount), kMaxDents);
    for (int i = 0; i < n; i++) {
        constant FoilDent &d = dents[i];
        if ((d.dayMask & bit) == 0u || d.pull < 0.01) continue;
        any = true;
        float r2 = dentR2(xy, d, xs, 1.0);
        if (d.recurrence == bit && d.sharesRoot == 0u) {
            // Its own alarm: the stretch from its tip across the leaves it crosses.
            own = max(own, exp(-r2 / 72.0) * d.pull);
        } else {
            // A shared alarm gathers it into the bundle: there the stack's own order holds.
            float spread = 1.0 + day / 1.6;
            shared = max(shared, exp(-r2 / (2.0 * spread * spread)) * d.pull);
        }
    }
    if (!any) return -3.0;   // no alarm on this day at all: it passes under everything that crosses it
    return own * (1.0 - smoothstep(0.05, 0.5, shared));
}

// A rounded min over kKeepRound points (always at or behind both), so a leaf kept behind another
// bends onto it instead of folding at a corner.
constant float kKeepRound = 16.0;
static float sminBehind(float a, float b) {
    float h = max(kKeepRound - abs(a - b), 0.0) / kKeepRound;
    return min(a, b) - h * h * kKeepRound * 0.25;
}

static float smaxAhead(float a, float b) {
    const float r = 24.0;
    float h = max(r - abs(a - b), 0.0) / r;
    return max(a, b) + h * h * r * 0.25;
}

struct Deformed {
    float3 p;      // sheet space, deformed (before slide)
    float restZ;   // the face-on resting depth (dents only): where the registered ink is printed
    float cut;
    float bend;
    float shade;   // contact shadow from a crossing leaf just in front
};

// Every point of the foil, in one place (FoilDeform mirrors this on the CPU for pins and labels).
static Deformed deformSheet(float4 rest, float day, constant FoilUniforms &u, constant FoilDent *dents) {
    Deformed o;
    float2 xy = rest.xy;
    float faceZ = -day * u.gap;
    float off = rest.z - faceZ;                    // 0 on the face, behind it on its night return and folds
    float F = localFan(xy, u) * u.fan;
    float e = u.roll.z;
    float xs = squash(u);
    float zFace = faceDepth(xy, day, faceZ * F, xs, u, dents);
    float shade = 0.0;
    if (e > 0.0) {
        // Opened, the days keep their order, like leaves of one stack: a gathered deeper day lifts the
        // undented days in front of it rather than passing through them, and none passes today's
        // face. So converging lips meet at the tip in order, and a diagonal rides over, not through.
        int di = int(day + 0.5);
        float sep = 0.3 + 0.02 * u.gap * F;
        float zs[7];
        float g[7];
        for (int k = 0; k < 7; k++) {
            zs[k] = k == di ? zFace : faceDepth(xy, float(k), -float(k) * u.gap * F, xs, u, dents);
            // How far an impression gathers this day here (0: none). Only gathered days are kept in
            // order; a day with no alarm at this point keeps its depth and is crossed in projection,
            // so its lip never joins another alarm's tip. Smooth, so no lip jumps.
            g[k] = k > 0 ? smoothstep(8.0, 24.0, zs[k] + float(k) * u.gap * F) : 1.0;
        }
        // A day with an alarm of its own lies between the days a shared alarm gathers: they carry it
        // forward with them (it cannot pass through them), so its lip crosses their bundle in order.
        // A day with no alarm (Saturday) is not carried and stays clear.
        uint lone = 0u;
        int ndents = min(int(u.dentCount), kMaxDents);
        uint crossing = 0u;   // days crossing the week on an alarm of their own (not grown from a shared root)
        for (int i = 0; i < ndents; i++) {
            if (popcount(dents[i].recurrence) != 1u) continue;
            lone |= dents[i].recurrence;
            if (dents[i].sharesRoot == 0u) crossing |= dents[i].recurrence;
        }
        for (int k = 5; k >= 1; k--) {
            if (((lone >> uint(k)) & 1u) == 0u) continue;
            // The carry fades over the deeper days' whole lift (not the narrow band that orders them), so
            // the carried lip eases off the bundle instead of dropping out of it at a corner.
            float carried = 0.0, deepZ = -1e9;
            for (int j = k + 1; j < 7; j++) {
                carried = max(carried, smoothstep(2.0, 40.0, zs[j] + float(j) * u.gap * F));
                deepZ = max(deepZ, zs[j]);
            }
            // Rounded: where its own pull takes over from the bundle's the lip bends, it does not fold.
            zs[k] = mix(zs[k], smaxAhead(zs[k], deepZ + sep), carried);
            g[k] = max(g[k], carried);
        }
        // Nearer gathered days hold the deeper ones behind them (a partly gathered Sunday pushes the
        // weekdays behind it back for clearance rather than being pulled into their tip).
        float nearZ = zs[0];
        float passArr[7] = {0, 0, 0, 0, 0, 0, 0};
        for (int k = 1; k < 7; k++) {
            // Rounded, never a hard corner: a lip laid against the one in front bends onto it.
            float alone = sminBehind(zs[k], zs[0] - sep * float(k));
            // A day crossing the week on an alarm of its own passes over the nearer leaves near its own
            // dent (it is drawn over them there): they do not hold it back, so its lip runs on smoothly.
            float passes = ((crossing >> uint(k)) & 1u) != 0u && g[k] > 0.001 ? clamp(weekRank(xy, float(k), u, dents), 0.0, 1.0) : 0.0;
            passArr[k] = passes * g[k];
            zs[k] = mix(alone, min(zs[k], nearZ - sep), g[k] * (1.0 - passes));
            // A barely gathered day hardly constrains the ones behind it (no pull toward its far depth).
            nearZ = min(nearZ, zs[k] + (1.0 - g[k]) * 200.0);
        }
        zFace = mix(zFace, zs[min(di, 6)], min(e * 4.0, 1.0));
        // A crossing leaf passing over this one lies just in front of it: its contact shadow falls on
        // this sheet's rules, short, fading over a few points of depth.
        for (int c = 1; c < 7; c++) {
            if (c == di || passArr[c] < 0.001) continue;
            float dz = zs[c] - zs[min(di, 6)];
            if (dz <= 0.0) continue;
            shade = max(shade, passArr[c] * exp(-dz / kShadowReach) * min(e * 4.0, 1.0));
        }
    }
    float zRest = e > 0.0 || u.fan != 1.0 ? faceDepth(xy, day, faceZ, 1.0, u, dents) : zFace;
    bool face = rest.w > 0.5;
    // The night return rides close behind its own day while the week is opened: one lip per day.
    float z = face ? zFace : zFace + off * F * mix(1.0, 0.12, e);
    o.restZ = face ? zRest : zRest + off;
    o.p = float3(xy, z);
    o.cut = -1.0;
    o.bend = 0.0;
    o.shade = shade;
    float open = u.roll.w;
    if (open > 0.001) {
        // The hinge through the contact: past it every layer turns back through a quarter bend,
        // and what lies beyond the bend is rolled away out of sight.
        float hu = u.roll.x - xy.x;
        if (hu > 0.0) {
            float rb = 12.0;
            float tm = open * 1.5707963;
            float th = min(hu / rb, tm);
            float beyond = max(hu - rb * th, 0.0);
            o.p.x = u.roll.x - rb * sin(th) - beyond * cos(tm);
            o.p.z = z - rb * (1.0 - cos(th)) - beyond * sin(tm);
            o.bend = th / 1.5707963;
            o.cut = beyond - (1.0 - open) * 900.0;
        }
    }
    return o;
}

vertex SheetOut foilSheetVertex(uint vid [[vertex_id]],
                                const device SheetVertex *verts [[buffer(0)]],
                                constant FoilUniforms &u [[buffer(1)]],
                                constant FoilDent *dents [[buffer(2)]]) {
    SheetVertex v = verts[vid];
    // Dents are pressed into the sheet itself; sliding carries them (and the graduations) along.
    Deformed d = deformSheet(v.rest, v.info.x, u, dents);
    float3 p = d.p;
    p.y += u.slideY;
    float4 w = u.model * float4(p, 1.0);
    SheetOut o;
    o.position = project(w.xyz, u);
    float opened = smoothstep(0.05, 0.4, u.roll.z) * (1.0 - step(0.5, u.underside));
    o.rank = 0.0;
    if (opened > 0.0) {
        float rank = weekRank(v.rest.xy, v.info.x, u, dents) * opened;
        o.rank = rank;
        o.position.z = max(o.position.z - rank * kWeekRankLift / (u.eye * 3.0) * o.position.w, 0.0);
    }
    o.world = w.xyz;
    o.sheet = v.rest.xy;
    o.rest = float3(v.rest.x, v.rest.y + u.slideY, d.restZ);
    o.day = v.info.x;
    o.face = v.rest.w;
    o.minute = v.info.y;
    o.panel = v.info.w;
    o.baseZ = v.rest.z;
    o.cut = d.cut;
    o.bend = d.bend;
    o.shade = d.shade;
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

// What of this fragment's material is still there (0: cut away). The colour pass and the touch pick
// share it, so the ink that shows and the surface that answers a touch obey the same cut.
//  - Rolled past the hinge's bend the sheet is gone, except a numeral's own face round its stroke:
//    the leaf that carries a stroke keeps a margin of its foil past the bend, so the stroke wraps the
//    bend on real material (and whatever lies in front still hides it).
//  - Face-on, nearer layers are slit along each stroke (healing as the week opens).
static float sheetKept(SheetOut in, constant FoilUniforms &u, texture2d<float> ink) {
    if (u.underside > 0.99 && in.panel > 0.5) return 0.0;
    bool inked = u.inkOn > 0.5 && u.underside < 0.5;
    float kept = 1.0;
    if (in.cut > 0.0) {
        kept = 0.0;
        if (inked && in.cut < kFaceRunOn) {
            float2 k = inkAt(in, u, ink);
            bool mine = abs(layerOf(in) - float(int(k.y + 0.5)) * 2.0) < 0.25;
            float aa = max(fwidth(k.x) * 0.8, 0.004);
            float margin = smoothstep(kFaceMargin - aa, kFaceMargin + aa, k.x * u.inkAlpha);
            kept = mine ? margin * (1.0 - smoothstep(kFaceRunOn * 0.6, kFaceRunOn, in.cut)) : 0.0;
        }
        return kept;
    }
    if (inked) {
        float2 k = inkAt(in, u, ink);
        float aa = max(fwidth(k.x) * 0.8, 0.004);
        float cover = smoothstep(0.5 - aa, 0.5 + aa, k.x) * u.inkAlpha;
        if (layerOf(in) < float(int(k.y + 0.5)) * 2.0 - 0.25) {
            float heal = smoothstep(0.05, 0.4, u.roll.z);
            kept = 1.0 - cover * (1.0 - heal);
        }
    }
    return kept;
}

struct SheetColor {
    float4 color [[color(0)]];
};

fragment SheetColor foilSheetFragment(SheetOut in [[stage_in]],
                                  bool front [[front_facing]],
                                  constant FoilUniforms &u [[buffer(1)]],
                                  constant FoilDent *dents [[buffer(2)]],
                                  texture2d<float> ink [[texture(0)]]) {
    // Turned over, rolled past the bend, or slit along a deeper stroke: one rule with the pick.
    float kept = sheetKept(in, u, ink);
    if (kept < 0.015) discard_fragment();
    // The morning's opening in today's face: the evening print on the face behind shows through,
    // and the opening's rim is the waking face's own lip.
    float apertureLip = 0;
    float daylight = 0;   // the last hairline of light between the lips as they close
    float meetSeam = 0;   // where the lips meet (kept through the contact)
    float meetRules = 0;  // the withdrawing layer's ruled edge
    // Both of today's layers (its face and the night return folded behind it) are opened, so the
    // evening face's print is what shows through.
    if (u.aperture.w > 0.001 && u.apertureAxis.w > 0.5) {
        // The meeting: one long sliver of daylight between the two lips, closing in thickness.
        float3 g3 = meetingGap(in.sheet, u);
        float2 g = g3.xy;
        float gap = min(g.x, g.y);
        float open = step(0.02, u.apertureAxis.z) * u.aperture.w;
        if (in.day < 0.5 && gap > 0.0 && open > 0.0) discard_fragment();
        // The waking lip along the gap (its rim), and the light: on the evening face behind it fills the
        // sliver; on the waking lip it is the edge itself.
        apertureLip = (1.0 - smoothstep(0.0, 5.0, abs(g.y))) * smoothstep(-3.0, 1.0, g.x) * open * 0.7;
        if (in.day < 1.5) {
            float fill = in.day < 0.5 ? 1.0 - smoothstep(0.0, 0.9, abs(gap)) : smoothstep(-0.4, 0.4, gap);
            daylight = fill * open;
        }
        // The seam where they meet stays drawn through the contact (after the light has closed): a
        // measured pad meets the lip along its curve; the withdrawing layer meets it with a straight,
        // ruled edge laid across the print.
        if (in.day < 0.5) {
            float2 v = in.sheet - u.aperture.xy;
            float2 a = u.apertureAxis.xy;
            float2 n = float2(-a.y, a.x);
            float R = u.aperture.z;
            float line = (1.0 - smoothstep(0.35, 1.4, abs(g3.z))) * smoothstep(-6.0, 0.0, g.x);   // along the lip, at the opening
            if (u.apertureAxis.w > 1.5) {
                float along = dot(v, a);
                float span = 1.0 - smoothstep(1.5 * R, 1.9 * R, abs(along));
                float ticks = step(0.75, fract(along / 3.2));          // its rules, square to the edge
                float beside = (1.0 - smoothstep(0.0, 4.0, -g.y)) * step(g.y, 0.0);
                meetSeam = line * span;
                meetRules = beside * ticks * span;
            } else {
                meetSeam = line * smoothstep(-R * 0.5, R * 0.1, dot(v, n));
            }
            meetSeam *= u.aperture.w;
            meetRules *= u.aperture.w;
        }
    } else {
    if (u.aperture.w > 0.001 && in.day < 0.5) {
        float r = apertureDistance(in.sheet, u);
        float R = u.aperture.z * u.aperture.w;
        if (r < R) discard_fragment();
        apertureLip = (1.0 - smoothstep(R, R + 7.0, r)) * step(0.05, R);
    }
    }
    // Registration: each stroke of the time is printed on the pleat it belongs to; every nearer
    // layer is cut through along that stroke, so face-on the numeral reads whole and, turned,
    // the strokes separate into the folded week with true occlusion.
    float inkCover = 0;
    float slitLip = 0;
    float blind = 0;   // a stroke that lives deeper, left as a blind impression once the week opens
    // Opened, the slits close: each stroke stays on its own material, and the nearer layers keep
    // only a blind impression of it instead of a black stencil.
    float heal = smoothstep(0.05, 0.4, u.roll.z);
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
                blind = cover * heal;
            } else if (abs(layer - mine) < 0.25) {
                inkCover = cover;
            } else if (in.face > 0.5 && heal < 0.5) {
                // A deeper pleat gathered toward the glass can pass in front of the stroke's own
                // pleat. Wherever it does, it is the visible surface there, so it carries the ink:
                // the resting time stays whole, and the stroke stays on the material that shows it.
                float ownerZ = faceDepth(in.sheet, float(owner), -float(owner) * u.gap, 1.0, u, dents);
                if (in.rest.z > ownerZ - 0.75) inkCover = cover;
            }
        }
        // The cut's lip: a thin dark edge just outside each slit on nearer layers.
        if (layer < mine - 0.25) slitLip = max(slitLip, smoothstep(0.5 - aa * 4.0, 0.5, k.x) * u.inkAlpha * (1.0 - heal));
    }
    float3 nw;
    float ridges = 0;
    float dentField = 0;
    float hi = 0;
    float shim = 0;
    float xs = in.day < 0.5 ? 1.0 : squash(u);
    float ysF = in.day < 0.5 ? 1.0 + 2.6 * u.roll.z : 1.0;   // today's impression compressed as the week opens
    if (in.face > 0.5) {
        // Analytic normal from the height field: smooth at any magnification.
        float e = 0.75 / max(u.zoom, 0.2);
        float z0 = faceDepth(in.sheet, in.day, 0, squash(u), u, dents);
        float zx = faceDepth(in.sheet + float2(e, 0), in.day, 0, squash(u), u, dents);
        float zy = faceDepth(in.sheet + float2(0, e), in.day, 0, squash(u), u, dents);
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
            float r2 = dentR2(in.sheet, d, xs, ysF);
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
        if (in.bend > 0.001) {
            // Turning through the hinge's bend: the geometric normal carries the curl.
            nw = normalize(cross(dfdx(in.world), dfdy(in.world)));
            if (nw.z < 0) nw = -nw;
        }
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
            float r2 = dentR2(in.sheet, d, xs, ysF);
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
        // Opened, today's impression is a compression shadow, not a bore: shallower occlusion.
        float ao = 1.0 - 0.45 * smoothstep(0.1, 1.0, dentField) * (in.day < 0.5 ? 1.0 - 0.6 * u.roll.z : 1.0);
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
        // Opened, wherever a face turns away the ruled underside shows: the same graduations, in
        // carbon, so a turned wall reads as the back of the sheet rather than a black facet.
        float opened = smoothstep(0.05, 0.4, u.roll.z) * (1.0 - step(0.5, u.underside));
        // Opened, a turned wall recedes as the back of the sheet: dark carbon carrying its rules, so the
        // lips in front, not the walls, are what the eye follows.
        color = mix(color, color + float3(0.04, 0.04, 0.07), opened);
        color = mix(color, float3(0.32, 0.34, 0.48) * (0.6 + 0.4 * diff), clamp(ridges, 0.0, 1.0) * 0.5 * opened);
    }
    color *= depthFade;
    // The week's folds by recurrence (each dent carries its alarm's whole recurrence): a day folded by
    // an alarm of its own is the lone fold that crosses the bundle along its whole lip; days folded by
    // a shared (weekday) alarm are packed into one compression shadow around that alarm's root.
    float loneDay = 0;
    float packed = 0;
    float reach = 0;
    {
        int nd = min(int(u.dentCount), kMaxDents);
        int di = int(in.day + 0.5);
        float xs2 = in.day < 0.5 ? 1.0 : squash(u);
        float ys2 = in.day < 0.5 ? 1.0 + 2.6 * u.roll.z : 1.0;
        for (int i = 0; i < nd && di > 0; i++) {
            constant FoilDent &d = dents[i];
            if (d.recurrence == 0u) continue;
            uint n = popcount(d.recurrence);
            float r2 = dentR2(in.sheet, d, xs2, ys2);
            // The stretch of the lone lip worth lighting: from its own dent across the bundle it crosses.
            reach = max(reach, exp(-r2 / 72.0) * d.pull);
            if (((d.dayMask >> uint(di)) & 1u) == 0u) continue;
            if (n == 1u) { loneDay = max(loneDay, d.pull); continue; }
            float spread = 1.0 + in.day / 1.6;
            packed = max(packed, exp(-r2 / (2.0 * spread * spread)) * d.pull);
        }
    }
    float openedWeek = smoothstep(0.05, 0.4, u.roll.z) * (1.0 - step(0.5, u.underside));
    // The packed flanks share one shadow where they are pressed together.
    color *= 1.0 - 0.38 * packed * openedWeek;
    // A crossing leaf's contact shadow on the ruled sheet just beneath it: short, where they touch.
    color *= 1.0 - 0.6 * clamp(in.shade, 0.0, 1.0) * openedWeek;
    // The hinge's bends: today's is the one lit midnight bend, the deeper days' are its lips.
    if (in.bend > 0.001) {
        float crest = sin(min(in.bend, 1.0) * 3.14159);
        // Every lip keeps a narrow lit edge (its flank traceable down the week); a day its own alarm
        // gathers catches the low light along its diagonal, a grazing edge that can be followed
        // across the others to its root.
        float edge = pow(crest, 5.0);
        float lone = loneDay * openedWeek * reach;
        float lit = (in.day < 0.5 && in.face > 0.5) ? 0.42 : 0.14 + 0.10 * edge * (1.0 - packed) + 0.85 * edge * lone;
        // The lone fold passes over: its falling side throws a shadow onto what lies under it.
        color *= 1.0 - 0.5 * lone * smoothstep(0.55, 0.85, in.bend) * (1.0 - edge);
        color += float3(0.95, 0.90, 1.0) * crest * lit * (1.0 - u.night * 0.5);
    }
    // A deeper stroke left on a nearer layer as a blind impression.
    // Opened, the nearer layers carry the deeper stroke as a pale blind impression, so its ink can be
    // followed round the bend (the lower stroke of the 6 runs on from its bright crescent).
    color = mix(color * (1.0 - 0.22 * blind), float3(0.62, 0.59, 0.53) * (0.55 + 0.45 * diff), blind * 0.42 * (1.0 - u.night * 0.4));
    // The opening's rim: a lit lip catching the low light on its inner edge.
    color = mix(color, color * 0.45 + float3(0.25, 0.22, 0.2) * apertureLip, apertureLip * 0.6);
    color += float3(0.95, 0.86, 0.66) * daylight * 0.6;
    color += float3(0.92, 0.88, 1.0) * meetSeam * 0.5;
    color += float3(0.70, 0.68, 0.80) * meetRules * 0.35;
    // Through the hinge's bend the leaf turns edge-on; its stroke stays on it until it is rolled away.
    if ((front || in.bend > 0.001) && inkCover > 0) {
        // Ink keeps its value face-on whatever pleat holds it; it only dims as its face turns away.
        float3 bone = mix(float3(0.90, 0.86, 0.78), float3(0.60, 0.57, 0.51), u.night);
        float facing = clamp(abs(nw.z) * 1.6, 0.6, 1.0);   // the stroke stays followable round the bend
        color = mix(color, bone * facing * (0.85 + 0.2 * diff), inkCover);
    }
    SheetColor out;
    out.color = float4(color, kept);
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
    // The same material the colour pass keeps (a fragment drawn at majority coverage answers).
    if (sheetKept(in, u, ink) < 0.5) discard_fragment();
    SheetPick out;
    // The material point: sheet x, y, the mesh row's rest depth, and its layer (day, +½ on its return).
    out.material = float4(in.sheet, in.baseZ, in.day + (in.face > 0.5 ? 0.0 : 0.5));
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
        float w = exp(-dentR2(in.sheet, d, in.day < 0.5 ? 1.0 : squash(u), in.day < 0.5 ? 1.0 + 2.6 * u.roll.z : 1.0) / 3.2);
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
