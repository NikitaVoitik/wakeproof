import SwiftUI
import simd

/// Emits the chamber's structure and the Zenith Overview into the 3D draw
/// list: the machined titanium bevel with its brass-inlaid hour and day
/// engravings, the seven brushed-brass Day-Strings (round tubes casting contact
/// shadows), the Now-Line, every cut-crystal prism with its clamps, caustic
/// source and miniature bench, the nap teardrop, the vernier loupe lens, the
/// empty-state crosshair and the transient sparks.
@MainActor
struct CausticZenithRenderer {
    let layout: CausticLayout
    let scene: CausticScene
    let now: Date

    private var cam: CausticCamera { layout.camera }
    private var u: Double { layout.bench }
    private var R: Double { CausticScene.drumRadius }

    /// 1 → 0 as the morning takes over: nothing of the overview may remain.
    var missionFade: Double { max(0, 1 - scene.missionT.value * 1.35) }
    /// Visibility of overview-only content.
    var zen: Double { (1 - u) * (1 - layout.archive) * missionFade }
    /// Visibility of anything standing on the floor (fades as the doors part).
    var floorContent: Double { (1 - layout.archive) * missionFade }

    private var today: Int { (Calendar.current.component(.weekday, from: now) + 5) % 7 }

    func build(_ d: inout CausticDrawList) {
        // The bevel walls frame the overview and every morning; the macro bench
        // looks past them along the stone, so they recede while it is open.
        let walls = max(1 - layout.bench, scene.missionT.value) * (1 - layout.archive * 0.0)
        if walls > 0.01 { d.chamberWalls(size: layout.size, layout: layout, alpha: Float(walls)) }
        engravings(&d)
        strings(&d)
        nowLine(&d)
        loupe(&d)
        prisms(&d)
        nap(&d)
        crosshair(&d)
        transients(&d)
        heat(&d)
    }

    // MARK: Engravings on the bevels (brass inlay catching the dawn light)

    /// Bisection along a wall's depth for the z whose projection lands at screen y.
    private func wallZ(y wallY: Double, x: Double, screenY: Double) -> Double {
        var lo = layout.drumZ(y: wallY) + 2, hi = -CausticChamberGeometry.lipDepth - 1
        let top = wallY < layout.size.height / 2
        for _ in 0..<28 {
            let mid = (lo + hi) / 2
            let y = Double(cam.point(V3(x, wallY, mid)).y)
            // Deeper (lower z) moves towards the screen centre.
            if top ? (y < screenY) : (y > screenY) { hi = mid } else { lo = mid }
        }
        return (lo + hi) / 2
    }

    private func engravings(_ d: inout CausticDrawList) {
        let a = Float(zen)
        guard a > 0.01 else { return }
        let H = layout.size.height, W = layout.size.width
        let k = CausticChamberGeometry.wallInset
        // Hours 00–23 down the left wall, each level with its floor graduation.
        let topLimit = Double(cam.point(V3(k, k, layout.drumZ(y: k))).y) + 8
        let bottomLimit = Double(cam.point(V3(k, H - k, layout.drumZ(y: H - k))).y) - 8
        let xFace = k + 0.05
        for h in 0..<24 {
            let linear = layout.manifold.offset(of: Double(h * 60), from: layout.scroll)
            guard abs(linear) < layout.arcLimit else { continue }
            let fp = layout.floor(x: k + 2, linear: linear)
            let sy = Double(cam.point(fp).y)
            guard sy > topLimit, sy < bottomLimit else { continue }
            // Point on the wall face (x = k) at mid-depth that projects to the same screen row.
            let zMid = (layout.drumZ(y: fp.y) - CausticChamberGeometry.lipDepth) * 0.5
            guard var wp = cam.onPlane(CGPoint(x: cam.point(V3(xFace, fp.y, zMid)).x, y: sy), normal: V3(1, 0, 0), d: xFace) else { continue }
            // Set just proud of the wall face, in a plane parallel to the glass:
            // the off-axis projection keeps such glyphs upright and unsheared under tilt.
            wp.x += 7
            let warm = h == Int(layout.nowMinute) / 60
            // The loupe rod's end would split a bevel numeral it crosses: those step aside while it is open.
            var na = a
            if let band = loupeBand {
                let inside = sy > band.y0 - 8 && sy < band.y1 + 8
                if inside { na *= Float(1 - band.k) }
            }
            d.anamorphic(String(format: "%02d", h), .readout, at: wp, a: V3(1, 0, 0), b: V3(0, 1, 0), points: 7.5,
                         color: (warm ? CausticLight.gold : CausticLight.brassLit) * (warm ? 1.1 : 0.62), alpha: na, weight: 0.4)
            // Fine brass graduation on the floor margin (clear of the readout column).
            d.line([layout.floor(x: k + 3, linear: linear, lift: 0.2), layout.floor(x: 19, linear: linear, lift: 0.2)],
                   width: 0.7, color: CausticLight.brassLit * 0.5, alpha: a, soft: 0.3)
            for q in 1..<4 {
                let l2 = layout.manifold.offset(of: Double(h * 60 + q * 15), from: layout.scroll)
                guard abs(l2) < layout.arcLimit else { continue }
                d.line([layout.floor(x: k + 3, linear: l2, lift: 0.2), layout.floor(x: q == 2 ? 15 : 11, linear: l2, lift: 0.2)],
                       width: 0.45, color: CausticLight.brassLit * 0.3, alpha: a, soft: 0.2)
            }
        }
        // Day letters along the top bevel, below the status bar / Dynamic Island.
        // Seated down the top bevel (≈ 74 pt) and clamped inside the visible face
        // across the whole ±6° tilt cone, so no letter slips under the lip.
        let yFace = k + 0.05
        let lip = CausticChamberGeometry.lipDepth
        let faceTop = Double(cam.point(V3(W / 2, yFace, -lip)).y)
        let faceBottom = Double(cam.point(V3(W / 2, yFace, layout.drumZ(y: k) + 2)).y)
        let target = min(max(74, faceTop + 8), faceBottom - 8)
        let z = wallZ(y: yFace, x: W / 2, screenY: target)
        let yGlyph = yFace + 6     // proud of the face, inside the chamber
        for (i, name) in CausticLayout.stringNames.enumerated() {
            // Directly above the string's far end.
            let sx = cam.point(layout.floor(x: layout.stringX[i], linear: -layout.arcLimit, lift: 14)).x
            guard let p = cam.onPlane(CGPoint(x: sx, y: cam.point(V3(W / 2, yFace, z)).y), normal: V3(0, 0, 1), d: z) else { continue }
            let warm = i == today
            // Glyph plane parallel to the glass: upright and orthogonal to the screen.
            d.anamorphic(name, .engraved, at: V3(p.x, max(p.y, yGlyph), p.z), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 9.5,
                         color: (warm ? CausticLight.gold : CausticLight.brassLit) * (warm ? 1.2 : 0.7), alpha: a, weight: 0.3)
        }
    }

    // MARK: Day-Strings (taut brushed-brass wire)

    /// String polyline, morphing from the drum (zenith) to the bridge run (bench).
    func stringPath(_ k: Int, samples n: Int = 44) -> [V3] {
        let x = layout.stringX[k]
        let lim = layout.arcLimit
        let bridge = CausticBenchStation.bridgeDY
        return (0..<n).map { j in
            let t = Double(j) / Double(n - 1)
            let zenP = layout.floor(x: x, linear: -lim + 2 * lim * t, lift: 14)
            guard u > 0.001 else { return zenP }
            // Bench: from the far back of the drum, rising over the bridge crest,
            // then dropping steeply to the tuning pins just in front of it.
            let benchP: V3
            if t < 0.82 {
                // Taut: a straight run at the bridge-crest height back to the far wall.
                let s = t / 0.82
                let bx = x - layout.benchOrigin.x
                let crestLift = 4 + 21 * cos(max(-1, min(1, bx / 100)) * .pi / 2) + 2.6
                let crest = layout.benchPoint(bx, bridge, crestLift)
                let far = V3(crest.x, crest.y - 420, crest.z)
                benchP = far + (crest - far) * s
            } else {
                let s = (t - 0.82) / 0.18
                let bx = x - layout.benchOrigin.x
                let crestLift = 4 + 21 * cos(max(-1, min(1, bx / 100)) * .pi / 2) + 2.6
                benchP = layout.benchPoint(bx, bridge + 9 * s, crestLift * (1 - s) + 4 * s)
            }
            return zenP + (benchP - zenP) * u
        }
    }

    /// Floor-linear band of the `RINGING · TAP THE BEAM` label (shared with CausticLightRenderer).
    static func ringingLabelLinear(_ p: CausticLayout.Prism, lin: Double) -> Double { lin + p.height + 34 }

    private var ringingLabelBand: ClosedRange<Double>? {
        guard let p = layout.prisms.first(where: { $0.ringing && $0.visible }) else { return nil }
        let c = Self.ringingLabelLinear(p, lin: p.linear)
        return (c - 9)...(c + 9)
    }

    private func strings(_ d: inout CausticDrawList) {
        let a = Float(floorContent)
        guard a > 0.01 else { return }
        for k in 0..<7 {
            let pts = stringPath(k)
            let flash = scene.stringFlash[k].map { max(0, 1 - now.timeIntervalSince($0) / 0.6) } ?? 0
            // Smooth satin brass filaments (no anisotropic streak to bead along the wire).
            d.mesh(.identity, .brass(polish: 0.44, brushed: 0), alpha: a) { $0.tube(pts.map(\.f), radius: 0.75, sides: 12, part: 0) }
            if k == today || flash > 0 {
                // The glowing wire parts around the ringing label so no string crosses its letters.
                var runs: [[V3]] = [[]]
                let n = pts.count, lim = layout.arcLimit
                for (j, p) in pts.enumerated() {
                    let lin = -lim + 2 * lim * Double(j) / Double(n - 1)
                    if let band = ringingLabelBand, u < 0.01, band.contains(lin) {
                        if !(runs.last?.isEmpty ?? true) { runs.append([]) }
                    } else {
                        // Seated proud of the tube (r 0.75) at every viewing angle: lifted
                        // perpendicular to the wire, toward the eye, so it never z-fights.
                        let t = simd_normalize(pts[min(j + 1, n - 1)] - pts[max(j - 1, 0)])
                        let v = cam.eye - p
                        var perp = v - t * simd_dot(v, t)
                        perp = simd_length(perp) > 1e-6 ? simd_normalize(perp) : simd_normalize(v)
                        runs[runs.count - 1].append(p + perp * 1.15)
                    }
                }
                for run in runs where run.count >= 2 {
                    d.line(run, width: 0.8, color: CausticLight.amber * Float(0.5 + flash * 1.2), alpha: a * Float(0.55 + flash * 0.45), soft: 1.2)
                }
            }
            // Contact shadow on the stone, cast away from the dawn light.
            if u < 0.5 {
                let x = Float(layout.stringX[k])
                let lim = Float(layout.arcLimit)
                d.shadows.append(.init(a: F2(x + 9, -lim), b: F2(x + 9, lim), width: 3.2, darkness: 0.55 * a * Float(1 - u * 2)))
            }
        }
    }

    // MARK: Now-Line

    /// Nap pull depth (floor units) and its x-centre: the Now-Line bends to the
    /// teardrop's neck — both use this one coordinate.
    var napBend: Double { scene.napMinutes != nil || scene.napPull.value > 0.5 ? scene.napPull.value : 0 }
    var napX: Double { layout.size.width * 0.6 }

    private func nowLine(_ d: inout CausticDrawList) {
        let a = Float(zen)
        guard a > 0.01 else { return }
        let linear = layout.nowLinear
        guard abs(linear) < layout.arcLimit else { return }
        let pull = napBend
        let pts = stride(from: Double(CausticLayout.readoutX), through: layout.size.width - 8, by: 4).map { x -> V3 in
            let bend = pull * exp(-pow((x - napX) / 58, 2))
            return layout.floor(x: x, linear: linear + bend, lift: 0.6)
        }
        let molten = scene.napPull.value > 4
        let color = molten ? CausticLight.amber * 1.3 : CausticLight.nowSilver * 0.8
        d.line(pts, width: molten ? 1.6 : 0.9, color: color, alpha: a, soft: 1.4)
    }

    // MARK: Loupe (cylindrical glass rod over the meridian)

    /// Screen rows the loupe rod covers, and how open it is (nil when closed).
    private var loupeBand: (y0: Double, y1: Double, k: Double)? {
        let gain = scene.loupe.value
        guard gain > 1.05, zen > 0.01 else { return nil }
        let k = min(1, (gain - 1) / 6) * zen
        let m = scene.loupeMinute
        let lin = layout.manifold.offset(of: m, from: layout.scroll)
        let r = max(16, layout.manifold.offset(of: m + 5.4, from: layout.scroll) - lin)
        let x = CausticLayout.readoutX
        let top = Double(cam.point(layout.floor(x: x, linear: lin - r, lift: r)).y)
        let bottom = Double(cam.point(layout.floor(x: x, linear: lin + r, lift: r)).y)
        return (min(top, bottom), max(top, bottom), min(1, k * 1.6))
    }

    private func loupe(_ d: inout CausticDrawList) {
        let gain = scene.loupe.value
        guard gain > 1.05, zen > 0.01 else { return }
        let k = min(1, (gain - 1) / 6) * zen
        let m = scene.loupeMinute
        let lin = layout.manifold.offset(of: m, from: layout.scroll)
        let half = max(16, layout.manifold.offset(of: m + 5.4, from: layout.scroll) - lin)
        let x0 = CausticLayout.readoutX - 6, x1 = layout.size.width - 10
        // The rod itself: a real glass cylinder lying across the floor.
        let r = half
        d.mesh(.identity, CausticMaterial(kind: .glass, base: F3(0.05, 0.05, 0.05), opacity: 0.08, emission: CausticLight.amber, glow: 0.05, roughness: 0.03),
               alpha: Float(k)) { b in
            let ring = (0..<2).map { i in layout.floor(x: i == 0 ? x0 : x1, linear: lin, lift: r).f }
            b.tube(ring, radius: Float(r), sides: 36)
        }
        // Screen band for the refraction pass.
        let top = cam.point(layout.floor(x: (x0 + x1) / 2, linear: lin - r, lift: r))
        let bottom = cam.point(layout.floor(x: (x0 + x1) / 2, linear: lin + r, lift: r))
        let left = cam.point(layout.floor(x: x0, linear: lin, lift: r)), right = cam.point(layout.floor(x: x1, linear: lin, lift: r))
        d.loupe = F4(Float(min(top.y, bottom.y)), Float(max(top.y, bottom.y)), Float(left.x), Float(right.x))
        d.loupeStrength = Float(k)
        // Single-minute brass graduations between the readout column and the prisms.
        for dm in -6...6 {
            let minute = (m + Double(dm)).rounded()
            let l = layout.manifold.offset(of: minute, from: layout.scroll)
            let major = Int(CausticTimeManifold.wrap(minute)) % 5 == 0
            // Right of the readout column (clear of 07:02), where the echo slits stood.
            d.line([layout.floor(x: 100, linear: l, lift: 0.3), layout.floor(x: major ? 117 : 110, linear: l, lift: 0.3)],
                   width: major ? 1.0 : 0.6, color: CausticLight.brassLit * 0.8, alpha: Float(k), soft: 0.5)
        }
    }

    // MARK: Prisms

    private func prisms(_ d: inout CausticDrawList) {
        var lights: [(Double, CausticDrawList.PointLight)] = []
        for prism in layout.prisms where prism.visible {
            var dim = floorContent
            if u > 0.001, !prism.focused { dim *= max(0, 1 - 1.6 * u) }
            if layout.ringingID != nil, !prism.ringing { dim *= 0.07 }
            dim *= prism.rise.clamped(0, 1)
            guard dim > 0.01 else { continue }
            if let l = drawPrism(prism, &d, alpha: dim) { lights.append(l) }
        }
        // The brightest crystals light the stone around them.
        for (_, l) in lights.sorted(by: { $0.0 > $1.0 }).prefix(6) { d.lights.append(l) }
    }

    /// Model matrix of a prism standing on the drum (before tipping).
    func prismFrame(_ prism: CausticLayout.Prism) -> (simd_float4x4, Double) {
        let lift = scene.dragLift[prism.config.id] ?? 0
        let lin = prism.linear + lift
        return (layout.floorModel(x: prism.x0, linear: lin), lin)
    }

    func halfBase(_ prism: CausticLayout.Prism) -> Double { Self.halfBase(height: prism.height) }
    static func halfBase(height h: Double) -> Double { 6 + h * 0.12 }
    static func prismChamfer(halfBase hb: Double) -> Double { max(1.2, hb * 0.34) }
    /// Where the bench beam leaves the hero crystal: 70% out along its right end crown.
    static func benchExitX(height h: Double) -> Double {
        let hb = halfBase(height: h), L = CausticLayout.benchPrismHalf * 2
        let crown = CausticMeshBuilder.prismEnds(length: Float(L), halfBase: Float(hb), height: Float(h), chamfer: Float(prismChamfer(halfBase: hb))).crown
        return CausticLayout.benchPrismHalf + Double(crown) * 0.7
    }

    func fire(_ prism: CausticLayout.Prism) -> F3 {
        let hard = prism.config.missions.contains { $0.difficulty == .hard } || prism.config.missions.count >= 4
        return prism.ringing ? CausticLight.ember * 1.4 : hard ? CausticLight.vermilionGold : CausticLight.amber
    }

    @discardableResult
    /// Fine graduated brass ring lying on the stone with 72 ticks and four
    /// cardinal marks (the one-off's "next occurrence" compass).
    private func compassHalo(_ centre: simd_float4x4, radius R: Double, armed: Bool, _ d: inout CausticDrawList, alpha: Double) {
        guard alpha > 0.01 else { return }
        let r = Float(R), w: Float = 4.2, a = Float(alpha)
        let rise = Float(alpha)
        d.mesh(centre * CausticMatrix.scale(F3(1, 1, rise)), .brass(polish: 0.26, brushed: 0.85), alpha: a) {
            $0.lathe([(r - w, 0), (r, 0), (r, 1.6), (r - 0.6, 2.2), (r - w + 0.6, 2.2), (r - w, 1.6), (r - w, 0)], segments: 120)
        }
        func world(_ ang: Double, _ rr: Double, _ z: Double) -> V3 {
            let p = centre * F4(Float(cos(ang) * rr), Float(sin(ang) * rr), Float(z), 1)
            return V3(Double(p.x), Double(p.y), Double(p.z))
        }
        for k in 0..<72 {
            let ang = Double(k) / 72 * 2 * .pi - .pi / 2
            let cardinal = k % 18 == 0, major = k % 6 == 0
            let r0 = R - Double(w) + 0.6, r1 = cardinal ? R + 5 : (major ? R - 1.2 : R - 2.2)
            d.line([world(ang, r0, 2.25 * Double(rise)), world(ang, r1, 2.25 * Double(rise))],
                   width: cardinal ? 1.1 : (major ? 0.6 : 0.35),
                   color: cardinal && armed ? CausticLight.gold * 1.2 : F3(0.004, 0.004, 0.005),
                   alpha: a, ink: !(cardinal && armed), soft: 0.3)
        }
    }

    func drawPrism(_ prism: CausticLayout.Prism, _ d: inout CausticDrawList, alpha: Double) -> (Double, CausticDrawList.PointLight)? {
        let (base, lin) = prismFrame(prism)
        let L = prism.x1 - prism.x0
        let hb = halfBase(prism)
        let h = prism.height
        let glowAmount = (1 - prism.tip) * (prism.armed ? 1 : 0)
        let fire = fire(prism)
        // Tip about the front-bottom edge.
        let tipA = -prism.tip * .pi / 2 * 0.94
        let tipM = CausticMatrix.translate(V3(0, hb, 0)) * CausticMatrix.rotate(tipA, F3(1, 0, 0)) * CausticMatrix.translate(V3(0, -hb, 0))
        let model = base * tipM
        let mat: CausticMaterial = prism.armed
            ? .crystal(fire: fire, glow: Float(0.25 + 1.05 * glowAmount) * (prism.ringing ? 1.6 : 1), opacity: 0.5)
            : .smoked(opacity: 0.55)
        d.mesh(model, mat, alpha: Float(alpha)) { $0.prism(length: Float(L), halfBase: Float(hb), height: Float(h), chamfer: Float(Self.prismChamfer(halfBase: hb))) }
        // Brass end clamps seat the bar on the stone.
        for x in [0.0, L] {
            d.mesh(base, .brass(polish: 0.3, brushed: 0.5), alpha: Float(alpha)) { b in
                b.box(F3(Float(x), 0, 2.2), F3(1.6, Float(hb) + 1.6, 2.2), chamfer: 0.5)
            }
        }
        // One-off: a brushed-brass compass halo rises around the prism's base.
        if prism.config.weekdays.isEmpty, !prism.config.isQuick {
            compassHalo(base * CausticMatrix.translate(V3(L / 2, 0, 0)),
                        radius: (L / 2 + 14) * (1 - u) + 108 * u, armed: prism.armed, &d, alpha: alpha * prism.rise.clamped(0, 1))
        }

        // Glowing ridge line (trapped light running along the apex).
        // Seated on the flat top facet the apex chamfer cuts (same c as the mesh).
        let cut = min(max(1.2, hb * 0.34), hb * 0.4, h * 0.24)
        let ridgeZ = Float(h - cut * h / (hb * hb + h * h).squareRoot() + 0.05)
        // The apex facet only runs between the end bevel rings (x = e … L − e, as in
        // `CausticMeshBuilder.prism`), so the ridge stops where the crowns slope away.
        let e = min(cut * 1.4, L * 0.1)
        func wp(_ x: Double, _ y: Double, _ z: Double) -> V3 { let q = model * F4(Float(x), Float(y), Float(z), 1); return V3(Double(q.x), Double(q.y), Double(q.z)) }
        if glowAmount > 0.01 {
            d.line([wp(e, 0, Double(ridgeZ)), wp(L - e, 0, Double(ridgeZ))],
                   width: 0.9, color: CausticLight.gold * 0.9, alpha: Float(alpha * glowAmount), soft: 1.5)
            // Chamfer light: a fine grazing line along the bottom-front bevel.
            d.line([wp(e, hb - cut * 0.55, cut * 0.45), wp(L - e, hb - cut * 0.55, cut * 0.45)],
                   width: 0.6, color: CausticLight.gold * 0.45, alpha: Float(alpha * glowAmount), soft: 1.0)
            // The refracted beam core trapped inside the body. On the bench it runs on
            // the optical axis and reaches the exit facet, where the outgoing beam begins.
            let coreZ = h * 0.34 * (1 - u) + min(CausticBenchRenderer.beamZ, h * 0.6) * u
            let inset = min(L * 0.08, 6) * (1 - u) + 0.5 * u
            d.line([wp(inset, 0, coreZ), wp(L - inset, 0, coreZ)],
                   width: Float(1.1 + h * 0.02), color: fire * 0.75, alpha: Float(alpha * glowAmount * (1 - u)), soft: 2.2, refracted: true)
            // On the bench (one hero crystal, nothing in front of it) the trapped
            // beam glows straight through the clear body and meets the exit beam.
            if u > 0.01 {
                // From the end of the left bevel (never over the orange cheek) to 70%
                // out along the right crown, exactly where the outgoing beam begins.
                let crown = Double(CausticMeshBuilder.prismEnds(length: Float(L), halfBase: Float(hb), height: Float(h),
                                                               chamfer: Float(Self.prismChamfer(halfBase: hb))).crown)
                d.line([wp(e, 0, coreZ), wp(L + crown * 0.7, 0, coreZ)],
                       width: 1.6, color: CausticLight.gold * 1.1, alpha: Float(alpha * glowAmount * u), soft: 2.6, trapped: true)
            }
        }

        // Floor optics: the crystal's caustic, contact and cast shadows.
        let shadowA = Float(alpha) * Float(1 - prism.tip * 0.5)
        let x0 = Float(prism.x0), x1 = Float(prism.x1), s = Float(lin)
        d.shadows.append(.init(a: F2(x0 + 1, s + Float(hb) * 0.2), b: F2(x1 - 1, s + Float(hb) * 0.2), width: Float(hb) * 1.25, darkness: 0.8 * shadowA))
        d.shadows.append(.init(a: F2(x0 + Float(h) * 0.45, s + Float(h) * 0.9), b: F2(x1 + Float(h) * 0.45, s + Float(h) * 0.9),
                               width: Float(hb + h * 0.35), darkness: 0.35 * shadowA))
        if prism.armed, prism.tip < 0.9, (layout.ringingID == nil || prism.ringing) {
            d.sources.append(.init(x0: x0, x1: x1, s: s + Float(hb) * 0.3, height: Float(h), halfBase: Float(hb), color: fire,
                                   intensity: Float(alpha * (1 - prism.tip) * prism.rise.clamped(0, 1) * (prism.ringing ? 1.8 : 1)),
                                   focus: Float(2 + h * 0.05)))
        }

        // Clamp beads: amber fire where an armed day's string crosses the bar.
        if prism.span != nil, u < 0.99, prism.tip < 0.5 {
            for k in 0..<7 {
                let day = Weekday.mondayFirst[k]
                let x = layout.stringX[k]
                guard x >= prism.x0, x <= prism.x1, prism.config.weekdays.contains(day) else { continue }
                let p = layout.floor(x: x, linear: lin, lift: 14)
                let a = Float(alpha * (1 - u) * (1 - prism.tip * 2))
                if prism.armed {
                    d.sphere(p, 2.3, .light(CausticLight.gold * 1.6), alpha: a)
                    d.point(p, size: 5, color: CausticLight.amber * 0.8, alpha: a)
                } else {
                    d.sphere(p, 2.0, .brass(polish: 0.4), alpha: a)
                }
            }
        }

        // Stress fractures (delete), confined to the two slanted faces.
        if let pulled = scene.dragLift[prism.config.id], pulled > 0, scene.gutterStress > 0 {
            var rng = SplitMix(seed: UInt64(abs(prism.config.id.hashValue) % 100_000))
            for _ in 0..<Int(4 + scene.gutterStress * 14) {
                let side: Double = rng.unit() < 0.5 ? -1 : 1
                var t = 0.06 + rng.unit() * 0.88, v = 0.1 + rng.unit() * 0.7
                var pts: [V3] = []
                for _ in 0..<5 {
                    // Face point: lerp base edge (y = ±hb, z = 0) → apex (0, h).
                    let lx = t * L, ly = side * hb * (1 - v), lz = h * v
                    let w = model * F4(Float(lx), Float(ly), Float(lz), 1)
                    let n = simd_normalize(F3(0, Float(side * h), Float(hb)))
                    let nw = base * F4(n, 0)
                    let world = F3(w.x, w.y, w.z) + F3(nw.x, nw.y, nw.z) * 0.25
                    pts.append(V3(Double(world.x), Double(world.y), Double(world.z)))
                    t = (t + (rng.unit() - 0.5) * 0.12).clamped(0.03, 0.97)
                    v = (v + (rng.unit() - 0.5) * 0.3).clamped(0.04, 0.92)
                }
                d.line(pts, width: 0.7, color: CausticLight.gold * 1.2, alpha: Float(alpha * (0.4 + 0.6 * scene.gutterStress)), soft: 0.8)
            }
        }

        if u < 0.999 { miniBench(prism, &d, lin: lin, alpha: alpha * (1 - u)) }

        guard prism.armed, glowAmount > 0.05 else { return nil }
        let c = model * F4(Float(L / 2), 0, Float(h * 0.45), 1)
        return (glowAmount * alpha, .init(position: F3(c.x, c.y, c.z), radius: Float(18 + L * 0.2),
                                         color: fire * Float(0.12 * glowAmount * alpha * (prism.ringing ? 2 : 1))))
    }

    /// Overview miniature of the alarm's bench: echo slits between the readout
    /// and the bar, sculpted mission crystals along the front ridge, and an
    /// oblique brass iris ring tethered to the bar's exit.
    private func miniBench(_ prism: CausticLayout.Prism, _ d: inout CausticDrawList, lin: Double, alpha: Double) {
        let cfg = prism.config
        let on = prism.armed
        let a = Float(alpha)
        let notch = CausticEcho.notch(for: cfg)
        // While the vernier loupe dials, the echo slits step aside for its minute ticks.
        let loupeK = Float(min(1, max(0, (scene.loupe.value - 1) / 6)))
        if notch > 0, loupeK < 0.99 {
            let infinite = notch == CausticEcho.infinityNotch
            let n = infinite ? 7 : min(notch, 6)
            let room = max(6, prism.x0 - 5 - 76)
            let gap = min(3.4, room / Double(n))
            for i in 0..<n {
                let x = prism.x0 - 5 - Double(i) * gap * (infinite ? pow(0.9, Double(i)) : 1)
                let o = Float(on ? 0.85 * pow(0.8, Double(i)) : 0.3)
                d.line([layout.floor(x: x, linear: lin - 3.6, lift: 0.3), layout.floor(x: x, linear: lin + 3.6, lift: 0.3)],
                       width: 0.8, color: on ? CausticLight.amber : CausticLight.slate * 0.6, alpha: a * o * (1 - loupeK), soft: 0.8)
            }
        }
        // Mission crystals standing in front of the bar.
        let count = cfg.missions.count
        let hb = halfBase(prism)
        for (i, step) in cfg.missions.enumerated() {
            let f = (Double(i) + 1) / Double(count + 1)
            let x = prism.x0 + (prism.x1 - prism.x0) * f
            let spec = CausticSpec(step)
            // Legible standing crystals (h ≈ 12–15) raised clear of the bar's floor shadow.
            let h = 12 + (spec.crystalHeight - 1) * 4    // easy 12 · normal 13.4 · hard 15
            // Leaned 62° towards the viewer: from overhead a standing crystal is
            // only its footprint; leaned, its sculpted profile reads.
            let model = layout.floorModel(x: x, linear: lin + hb + 6) * CausticMatrix.translate(V3(0, 0, 1.5)) *
                CausticMatrix.rotate(-62 * .pi / 180, F3(1, 0, 0)) * CausticMatrix.scale(F3(Float(h), Float(h), Float(h)))
            let fire = on ? CausticLight.fire(step.difficulty) : CausticLight.slate * 0.5
            d.add(.crystalGlass(step.kind), model, on ? .crystal(fire: fire, glow: 1.5, opacity: 0.6) : .smoked(), alpha: a)
            d.add(.crystalParts(step.kind), model, .obsidian, alpha: a)
            if on {
                // Warm light trapped inside the crystal.
                d.point(layout.floor(x: x, linear: lin + hb + 6 + h * 0.4, lift: 1.5 + h * 0.22), size: 5, color: fire * 0.45, alpha: a)
            }
        }
        // Wake-up iris: an oblique brass aperture, never edge-on.
        if cfg.wakeCheckMinutes > 0 {
            let x = min(layout.size.width - 18, prism.x1 + 14 + Double(cfg.wakeCheckMinutes) * 0.25)
            let r = 5.5
            let centre = layout.floor(x: x, linear: lin, lift: r + 1.2)
            let axis = simd_normalize(V3(0.62, 0, 0.78))
            let ref = simd_normalize(simd_cross(axis, V3(0, 1, 0)))
            let model = CausticMatrix.frame(centre, ref * r, V3(0, 1, 0) * r, axis * r)
            d.add(.torus(18), model, .brass(polish: 0.25, brushed: 0.2, knurl: 24), alpha: a)
            d.add(.disc, model * CausticMatrix.scale(0.82), .castIron, alpha: a * 0.9)
            d.line([layout.floor(x: prism.x1, linear: lin, lift: 4), centre], width: 0.5,
                   color: CausticLight.amber, alpha: a * (on ? 0.6 : 0.15), soft: 1)
        }
    }

    // MARK: Nap teardrop (molten glass hanging from the Now-Line)

    private func nap(_ d: inout CausticDrawList) {
        let a = zen
        guard a > 0.01 else { return }
        if scene.napMinutes != nil, scene.napPull.value > 2 {
            // Hangs from the lowest tip of the bent Now-Line (same coordinate).
            let tipLin = layout.nowLinear + napBend
            teardrop(&d, neckLinear: tipLin, centreLinear: tipLin + 12, molten: true, alpha: a)
        }
        for prism in layout.prisms where prism.config.isQuick && prism.visible {
            teardrop(&d, neckLinear: layout.nowLinear, centreLinear: prism.linear, molten: false, alpha: a)
        }
    }

    func teardropCentre(linear: Double) -> V3 { layout.floor(x: napX, linear: linear, lift: 9) }

    private func teardrop(_ d: inout CausticDrawList, neckLinear: Double, centreLinear: Double, molten: Bool, alpha: Double) {
        let r = 9.0
        let c = teardropCentre(linear: centreLinear)
        // Lathe profile pointing up-stream (towards the neck): bulb + tapering tail.
        let profile: [(Float, Float)] = [(0, -1), (0.55, -0.85), (0.92, -0.45), (1, 0), (0.88, 0.45), (0.6, 0.95), (0.33, 1.45), (0.12, 1.9), (0, 2.15)]
        let t = layout.tangent(linear: centreLinear), n = layout.normal(linear: centreLinear)
        // Local z (lathe axis) → −tangent (up-screen), x → world x, y → floor normal.
        let model = CausticMatrix.frame(c, V3(1, 0, 0) * r, n * r, -t * r)
        d.mesh(model, .crystal(fire: CausticLight.amber, glow: molten ? 1.6 : 1.0, opacity: 0.6), alpha: Float(alpha)) {
            $0.lathe(profile, segments: 28)
        }
        d.lights.append(.init(position: c.f, radius: 24, color: CausticLight.amber * Float(0.1 * alpha)))
        // Umbilical neck back to the Now-Line.
        let neckTop = layout.floor(x: napX, linear: neckLinear, lift: 0.8)
        let neckEnd = c - t * (r * 2.1)
        d.line([neckTop, neckEnd], width: molten ? 2.0 : 0.5, color: CausticLight.amber * (molten ? 1.3 : 0.8), alpha: Float(alpha * (molten ? 0.95 : 0.5)), soft: 1.2)
    }

    // MARK: Empty state

    private func crosshair(_ d: inout CausticDrawList) {
        guard layout.prisms.isEmpty, scene.embryo == nil, zen > 0.01 else { return }
        let b = scene.breath.value
        let cx = (layout.stringX[0] + layout.stringX[6]) / 2
        let a = Float(zen * (0.3 + 0.4 * b))
        d.line([layout.floor(x: cx - 26, linear: 0, lift: 0.3), layout.floor(x: cx + 26, linear: 0, lift: 0.3)], width: 0.6, color: CausticLight.amber, alpha: a, soft: 1.5)
        d.line([layout.floor(x: cx, linear: -26, lift: 0.3), layout.floor(x: cx, linear: 26, lift: 0.3)], width: 0.6, color: CausticLight.amber, alpha: a, soft: 1.5)
        d.ring(layout.floor(x: cx, linear: 0, lift: 0.3), radius: 7, width: 0.5, color: CausticLight.amber, alpha: a)
    }

    // MARK: Transients — falling dust, the undo ember spark

    private func transients(_ d: inout CausticDrawList) {
        if let dust = scene.dust, let origin = layout.camera.unproject(dust.point, ontoZ: -layout.depth) {
            let t = now.timeIntervalSince(dust.start)
            var rng = SplitMix(seed: 7)
            let col = dust.color == CausticPalette.slate ? CausticLight.slate : CausticLight.amber
            for _ in 0..<90 {
                let v = V3(rng.unit() * 120 - 60, rng.unit() * 120 + 40, rng.unit() * 40)
                let p = origin + V3(v.x * t, v.y * t + 160 * t * t, v.z * t - 260 * t * t)
                d.point(p, size: 1.4, color: col * 1.4, alpha: Float(max(0, 1 - t / 1.4) * 0.9))
            }
        }
        if let e = scene.ember, let base = layout.camera.unproject(e.point, ontoZ: -layout.depth) {
            let left = max(0, min(1, e.until.timeIntervalSince(now) / 3))
            let bob = sin(now.timeIntervalSinceReferenceDate * 3) * 1.5
            let c = V3(base.x, base.y, layout.drumZ(y: base.y) + 14 + bob)
            d.spark(c, size: 8, fire: CausticLight.ember * 1.2 + CausticLight.amber * 0.4, intensity: Float(0.6 + 0.6 * left),
                    alpha: Float(left), spin: now.timeIntervalSinceReferenceDate)
            d.lights.append(.init(position: c.f, radius: 30, color: CausticLight.ember * Float(0.25 * left)))
            // Faint motes rising off the spark.
            var rng = SplitMix(seed: 31)
            let t = now.timeIntervalSinceReferenceDate
            for _ in 0..<14 {
                let phase = (t * (0.3 + rng.unit() * 0.3) + rng.unit()).truncatingRemainder(dividingBy: 1)
                let p = c + V3(rng.unit() * 18 - 9, rng.unit() * 8 - 4, phase * 34)
                d.point(p, size: 1.1, color: CausticLight.amber * 1.2, alpha: Float(left * (1 - phase) * 0.7))
            }
        }
    }

    // MARK: Meniscus heat (centred on the rising prism)

    private func heat(_ d: inout CausticDrawList) {
        guard scene.heat.value > 0.001 else { return }
        if let e = scene.embryo, let p = layout.prism(e.id) {
            d.heat = F4(Float((p.x0 + p.x1) / 2), Float(p.linear), Float(scene.heat.value), 0)
        } else if let w = layout.camera.unproject(scene.heatPoint, ontoZ: -layout.depth), let s = layout.linear(atScreen: scene.heatPoint) {
            d.heat = F4(Float(w.x), Float(s), Float(scene.heat.value), 0)
        }
    }
}

extension Double {
    func clamped(_ lo: Double, _ hi: Double) -> Double { Swift.max(lo, Swift.min(hi, self)) }
}

/// Deterministic RNG so decorative scatter (fractures, dust) never "sparkles".
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

extension SplitMix {
    /// Uniform in 0..<1.
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
