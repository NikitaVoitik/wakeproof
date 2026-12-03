import SwiftUI

/// The Dawn Release (§6.5). The aligned crystals ignite in a cascading
/// domino chord (`I → II → III → DAWN`), a ribbon of golden light punches
/// across the bench fanning caustics over the walls, the ember fuse dissolves
/// into golden mist, and today's Morning Quartz Plate crystallises out of the
/// light with its telemetry and sinks through the floor into the Archive Well.
/// If a Wake-Up Check is armed a single golden spark drifts to the distant iris.
struct CausticFinale: View {
    struct Outcome: Equatable {
        var steps: Int
        var ringAt: Date
        var doneAt: Date
        var backups: Int
        var check: Date?
        var wasCheck: Bool
        var escaped: Bool
        var preview: Bool
        var next: Date?

        var telemetry: String {
            let t = DateFormatter()
            t.dateFormat = "HH:mm"
            let up = CausticPlate.duration(doneAt.timeIntervalSince(ringAt))
            var parts = ["\(t.string(from: ringAt)) → \(t.string(from: doneAt))", up, "\(backups) BACKUP\(backups == 1 ? "" : "S")"]
            if escaped { parts.append("SHUTTER") }
            if wasCheck { parts.append("CHECK PASSED") }
            return parts.joined(separator: " · ")
        }
    }

    let outcome: Outcome
    let onDone: () -> Void

    @State private var lit = -1           // crystals ignited so far (domino)
    @State private var ribbon = 0.0
    @State private var mist = 0.0
    @State private var plate = 0.0       // 0 → crystallised
    @State private var sink = 0.0
    @State private var spark = 0.0
    @State private var sweep = 0.0       // wake-check pass: the dawn beam crossing the viewport
    @State private var seal = 0.0        // wake-check pass: the gold Sun-Seal setting into the plate
    @State private var finished = false
    @State private var player: Task<Void, Never>?

    private var labels: [String] {
        let roman = ["I", "II", "III", "IV", "V", "VI", "VII", "VIII"]
        return Array(roman.prefix(max(outcome.steps, 0))) + ["DAWN"]
    }

    /// A wake-up check that just passed (DEBUG: `RiseFinaleWasCheck` previews it).
    private var wasCheck: Bool {
        #if DEBUG
        if DebugScene.active, UserDefaults.standard.bool(forKey: "RiseFinaleWasCheck") { return true }
        #endif
        return outcome.wasCheck
    }

    /// Today's record as the archive will store it, so the plate encodes identically.
    private var record: WakeRecord {
        WakeRecord(configID: UUID(), label: "", missions: [], ringAt: outcome.ringAt, startedAt: nil, doneAt: outcome.doneAt,
                   backupsRung: outcome.backups, outcome: outcome.escaped ? .escaped : .done, checkMinutes: 0,
                   check: wasCheck ? .passed : nil)
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let beamY = h * 0.42
            let plateY = h * 0.64
            ZStack {
                if outcome.escaped {
                    escapedBody(w: w, h: h)
                } else {
                    // Organic caustic ribbons fanning out of the beam across the walls.
                    CausticRibbons(amount: ribbon, origin: CGPoint(x: w * 0.82, y: beamY))
                        .allowsHitTesting(false)
                    // The ribbon of golden morning light punched across the bench.
                    Capsule()
                        .fill(LinearGradient(colors: [CausticPalette.candle.opacity(0.0), CausticPalette.gold, CausticSurfaceMaterial.moltenGold], startPoint: .leading, endPoint: .trailing))
                        .frame(width: w * ribbon, height: 3 + 3 * ribbon)
                        .shadow(color: CausticPalette.gold, radius: 12)
                        .position(x: w * ribbon / 2, y: beamY)
                    // Aligned faceted crystals igniting in sequence.
                    HStack(spacing: 20) {
                        ForEach(labels.indices, id: \.self) { i in
                            let dawn = i == labels.count - 1
                            VStack(spacing: 7) {
                                CausticFacetCrystal(lit: i <= lit ? 1 : 0.08, gold: dawn)
                                    .frame(width: dawn ? 26 : 20, height: dawn ? 36 : 28)
                                    .scaleEffect(i == lit ? 1.15 : 1)
                                Text(labels[i])
                                    .font(CausticType.engraved(7.5))
                                    .projectedLight(i <= lit ? CausticPalette.gold : CausticPalette.brass, bloom: 2)
                            }
                        }
                    }
                    .position(x: w / 2, y: beamY - 2)
                    // Ember fuse dissolving into silent golden mist.
                    CausticMist(amount: mist).frame(height: 80).position(x: w / 2, y: 70)
                    // Morning Quartz Plate crystallising out of light, then sinking.
                    VStack(spacing: 10) {
                        CausticQuartzPlate(record: record, seal: wasCheck ? seal : 1)
                            .frame(width: w - 60, height: 54)
                            .opacity(plate)
                            .scaleEffect(x: 0.7 + 0.3 * plate, y: 1)
                            .blur(radius: (1 - plate) * 6)
                        Text(outcome.telemetry)
                            .font(CausticType.readout(10.5, weight: .medium))
                            .monospacedDigit()
                            .projectedLight(CausticPalette.ivory, bloom: 3)
                            .opacity(plate * (1 - sink))
                    }
                    .position(x: w / 2, y: plateY + sink * h * 0.45)
                    .opacity(1 - sink * 0.85)
                    // Wake-check pass: a broad dawn beam sweeps the whole viewport through the plate.
                    if wasCheck && sweep > 0 && sweep < 1 {
                        CausticDawnSweep()
                            .frame(width: 150, height: h * 1.4)
                            .rotationEffect(.degrees(14))
                            .position(x: -90 + (w + 180) * sweep, y: plateY)
                            .allowsHitTesting(false)
                    }
                    // A calm golden spark drifting toward the distant iris.
                    if outcome.check != nil {
                        let irisX = w - 44
                        Circle().fill(CausticPalette.gold).frame(width: 5, height: 5)
                            .shadow(color: CausticPalette.gold, radius: 6)
                            .position(x: w * 0.62 + (irisX - w * 0.62) * spark, y: beamY - 30 * sin(spark * .pi))
                            .opacity(spark > 0 ? 1 - spark * 0.4 : 0)
                        CausticMiniIris().frame(width: 34, height: 34).position(x: irisX, y: beamY)
                            .opacity(spark > 0 ? 1 : 0)
                    }
                }
                VStack(spacing: 6) {
                    Spacer()
                    Text(footer)
                        .font(CausticType.engraved(8)).tracking(1.4)
                        .multilineTextAlignment(.center)
                        .projectedLight(outcome.escaped ? CausticPalette.slate : CausticPalette.gold, bloom: 3)
                        .opacity(finished ? 1 : 0)
                    Spacer().frame(height: 70)
                }
            }
        }
        .contentShape(Rectangle())
        // A tap mid-sequence fast-forwards to the forged plate; the next one leaves.
        .onTapGesture { if finished { player?.cancel(); onDone() } else { skipToEnd() } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(outcome.escaped ? "Alarm stopped with the shutter" : "Awake. \(outcome.telemetry)")
        .onAppear { if player == nil { player = Task { await play() } } }
        .onDisappear { player?.cancel() }
    }

    private var footer: String {
        if outcome.preview { return "PRACTICE COMPLETE · NOTHING WAS CANCELLED" }
        if outcome.escaped { return "BACKUPS CANCELLED · LOGGED IN THE ARCHIVE" }
        var s = wasCheck ? "CHECK PASSED · SUN-SEAL SET" : "BACKUPS CANCELLED"
        if let check = outcome.check {
            let t = DateFormatter(); t.dateFormat = "HH:mm"
            s += "\nWAKE-UP CHECK AT \(t.string(from: check))"
        }
        return s
    }

    private func play() async {
        if outcome.escaped {
            withAnimation(.easeOut(duration: 1.0)) { plate = 1 }
            guard await pause(1200) else { return }
            finished = true
            guard await pause(DebugScene.active ? 60_000 : 3_200) else { return }
            onDone()
            return
        }
        guard await pause(320) else { return }   // half a breath, taut
        CausticHaptics.shared.dominoChord(count: labels.count - 1)
        for i in labels.indices {
            withAnimation(.spring(response: 0.2, dampingFraction: 0.6)) { lit = i }
            guard await pause(160) else { return }
        }
        withAnimation(.easeOut(duration: 0.45)) { ribbon = 1 }
        withAnimation(.easeOut(duration: 1.4)) { mist = 1 }
        guard await pause(500) else { return }
        withAnimation(.easeOut(duration: 0.8)) { plate = 1 }
        guard await pause(wasCheck ? 900 : 1300) else { return }
        if wasCheck {
            // The dawn beam crosses the whole viewport; as it passes the plate's
            // right edge the gold Sun-Seal sets into the quartz.
            #if DEBUG
            let freeze = UserDefaults.standard.double(forKey: "RiseFinaleSweep")
            if DebugScene.active, freeze > 0 { withAnimation(.easeOut(duration: 0.8)) { sweep = freeze }; return }
            #endif
            withAnimation(.easeInOut(duration: 1.3)) { sweep = 1 }
            guard await pause(900) else { return }
            CausticHaptics.shared.opticalLock()
            withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) { seal = 1 }
            guard await pause(1100) else { return }
        }
        #if DEBUG
        // Design eval: hold the freshly forged plate in view (RiseHoldSolved).
        if UserDefaults.standard.bool(forKey: "RiseHoldSolved") {
            if outcome.check != nil { withAnimation(.easeInOut(duration: 2.4)) { spark = 0.7 } }
            finished = true
            return
        }
        #endif
        if outcome.check != nil { withAnimation(.easeInOut(duration: 2.4)) { spark = 1 } }
        withAnimation(.easeIn(duration: 1.3)) { sink = 1 }
        guard await pause(1200) else { return }
        finished = true
        guard await pause(DebugScene.active ? 60_000 : 3_000) else { return }
        onDone()
    }

    /// Sleeps; false if the sequence was cancelled (skipped or dismissed).
    private func pause(_ ms: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(ms))
        return !Task.isCancelled
    }

    private func skipToEnd() {
        player?.cancel()
        withAnimation(.easeOut(duration: 0.35)) {
            if outcome.escaped {
                plate = 1
            } else {
                lit = labels.count - 1; ribbon = 1; mist = 1; plate = 1
                if wasCheck { sweep = 1; seal = 1 }
                if outcome.check != nil { spark = 1 }
                sink = 1
            }
        }
        finished = true
        player = Task {
            guard await pause(3_000) else { return }
            onDone()
        }
    }

    @ViewBuilder
    private func escapedBody(w: CGFloat, h: CGFloat) -> some View {
        // Cold ash and a plate cracked straight through by an iron seam.
        CausticAsh(amount: 0.8)
        VStack(spacing: 10) {
            CausticQuartzPlate(record: record, seal: 1).frame(width: w - 60, height: 54).opacity(plate)
            Text(outcome.telemetry)
                .font(CausticType.readout(10.5, weight: .medium))
                .projectedLight(CausticPalette.slate, bloom: 2)
                .opacity(plate)
        }
        .position(x: w / 2, y: h * 0.64)
    }
}

/// Today's Morning Quartz Plate, encoded exactly as the Archive Well encodes it
/// (`CausticPlate.encode`): the fused light bar (length = how long it took,
/// focus = needle vs trail), one black echo-notch per backup rung spaced along
/// the bar the same way, the wake-check seal, or the iron fracture.
struct CausticQuartzPlate: View {
    let record: WakeRecord
    /// 0 … 1: how far the Sun-Seal has set (animated on a check pass).
    var seal: Double = 1

    private var plate: CausticPlate { CausticPlate.encode(record) }

    var body: some View {
        let plate = self.plate
        ZStack {
            // A slim slab of smoked quartz with ground, chamfered edges.
            CausticPart(kind: .chamfer, shape: 6, bevel: 6, surface: .glass, base: Color(hex: 0x1A1816), tint: CausticSurfaceMaterial.glassSheen,
                        seed: 151, specular: 1.3)
            Canvas { ctx, size in
                let mid = size.height / 2
                let x0 = 0.0, x1 = size.width
                let barX0 = x0 + 52
                let barMax = (x1 - 34) - barX0
                if plate.fractured {
                    var rng = SplitMix(seed: 17)
                    var crack = Path()
                    crack.move(to: CGPoint(x: x0 + 4, y: mid - 6))
                    var x = x0 + 4
                    while x < x1 - 4 {
                        x += Double.random(in: 8...18, using: &rng)
                        crack.addLine(to: CGPoint(x: min(x, x1 - 4), y: mid + Double.random(in: -9...9, using: &rng)))
                    }
                    ctx.stroke(crack, with: .color(.black), lineWidth: 2.2)
                    ctx.stroke(crack.offsetBy(dx: 0, dy: 1.2), with: .color(CausticPalette.ironEdge), lineWidth: 0.8)
                    ctx.draw(Text("SHUTTER").font(CausticType.engraved(6.5)).foregroundColor(CausticPalette.ivory.opacity(0.6)),
                             at: CGPoint(x: x1 - 44, y: mid + 12))
                } else {
                    let len = barMax * plate.barLength
                    let width = 1.2 + (1 - plate.focus) * 7
                    let col = plate.unfinished ? CausticPalette.ember.opacity(0.5)
                        : Color(hex: plate.focus > 0.6 ? 0xF3C25C : plate.focus > 0.3 ? 0xE0892E : 0xB0643A)
                    var bar = Path(); bar.move(to: CGPoint(x: barX0, y: mid)); bar.addLine(to: CGPoint(x: barX0 + len, y: mid))
                    var glow = ctx
                    glow.addFilter(.blur(radius: 2 + (1 - plate.focus) * 5))
                    glow.stroke(bar, with: .color(col.opacity(0.8)), style: StrokeStyle(lineWidth: width * 1.6, lineCap: .round))
                    ctx.stroke(bar, with: .color(col), style: StrokeStyle(lineWidth: max(0.8, width * plate.focus), lineCap: .round, dash: plate.unfinished ? [2, 3] : []))
                    // Backups: sharp vertical echo-notches slicing across the bar.
                    for n in 0..<plate.notches {
                        let x = barX0 + len * (Double(n) + 1) / Double(plate.notches + 1)
                        var notch = Path(); notch.move(to: CGPoint(x: x, y: mid - 9)); notch.addLine(to: CGPoint(x: x, y: mid + 9))
                        ctx.stroke(notch, with: .color(.black), lineWidth: 1.6)
                    }
                }
                // Wake-up check seal at the right edge.
                let c = CGPoint(x: x1 - 18, y: mid)
                switch plate.seal {
                case .sunRing:
                    let rr = 7.5 * (1 + 0.8 * (1 - seal))
                    let ring = Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2))
                    var glow = ctx
                    glow.addFilter(.blur(radius: 3 + 6 * (1 - seal)))
                    glow.stroke(ring, with: .color(CausticPalette.gold.opacity(0.7 * seal + 0.3 * sin(seal * .pi))), lineWidth: 2)
                    ctx.stroke(ring.trimmedPath(from: 0, to: seal), with: .color(CausticPalette.gold.opacity(seal)), lineWidth: 1.6)
                    // Eight short rays: the sun.
                    for k in 0..<8 where seal > 0.6 {
                        let a = Double(k) / 8 * 2 * .pi
                        var ray = Path()
                        ray.move(to: CGPoint(x: c.x + cos(a) * (rr + 2), y: c.y + sin(a) * (rr + 2)))
                        ray.addLine(to: CGPoint(x: c.x + cos(a) * (rr + 4.5), y: c.y + sin(a) * (rr + 4.5)))
                        ctx.stroke(ray, with: .color(CausticPalette.gold.opacity((seal - 0.6) / 0.4)), lineWidth: 1)
                    }
                case .eclipsed:
                    var half = Path()
                    half.addArc(center: c, radius: 7.5, startAngle: .degrees(100), endAngle: .degrees(330), clockwise: false)
                    ctx.stroke(half, with: .color(CausticPalette.slate), lineWidth: 1.4)
                    var seam = Path()
                    seam.addArc(center: c, radius: 7.5, startAngle: .degrees(330), endAngle: .degrees(460), clockwise: false)
                    ctx.stroke(seam, with: .color(CausticPalette.ember), lineWidth: 1.6)
                case .none:
                    break
                }
                // Date micro-engraved at the plate's left edge.
                let f = DateFormatter(); f.dateFormat = "EEE dd"
                ctx.draw(Text(f.string(from: record.ringAt).uppercased()).font(CausticType.readout(8, weight: .semibold))
                            .foregroundColor(CausticPalette.brassLit.opacity(0.85)),
                         at: CGPoint(x: x0 + 10, y: mid), anchor: .leading)
            }
        }
        .shadow(color: .black.opacity(0.6), radius: 6, y: 4)
        .shadow(color: plate.fractured ? .clear : CausticPalette.candle.opacity(0.35), radius: 8)
    }
}

/// Organic caustic ribbons: curved, tapering fans of focused light filaments
/// spilling from the beam across the chamber walls.
struct CausticRibbons: View {
    var amount: Double
    let origin: CGPoint

    var body: some View {
        Canvas { ctx, size in
            guard amount > 0 else { return }
            var rng = SplitMix(seed: 7)
            let rect = CGRect(origin: .zero, size: size)
            for i in 0..<7 {
                let a = .pi + (Double(i) / 6 - 0.5) * 1.5
                let len = (size.width * 0.9 + rng.unit() * 220) * amount
                let bend = (rng.unit() - 0.5) * 1.1
                let spread = 0.05 + rng.unit() * 0.09
                let tip = CGPoint(x: origin.x + cos(a) * len, y: origin.y + sin(a) * len * 0.8)
                let tipL = CGPoint(x: origin.x + cos(a - spread) * len, y: origin.y + sin(a - spread) * len * 0.8)
                let tipR = CGPoint(x: origin.x + cos(a + spread) * len, y: origin.y + sin(a + spread) * len * 0.8)
                let ctrl = CGPoint(x: origin.x + cos(a + bend) * len * 0.5, y: origin.y + sin(a + bend) * len * 0.5)
                var ribbon = Path()
                ribbon.move(to: origin)
                ribbon.addQuadCurve(to: tipL, control: CGPoint(x: ctrl.x - 6, y: ctrl.y - 6))
                ribbon.addQuadCurve(to: tipR, control: CGPoint(x: tip.x + (rng.unit() - 0.5) * 30, y: tip.y + (rng.unit() - 0.5) * 30))
                ribbon.addQuadCurve(to: origin, control: CGPoint(x: ctrl.x + 6, y: ctrl.y + 6))
                ribbon.closeSubpath()
                var layer = ctx
                layer.opacity = amount * (0.55 + rng.unit() * 0.35)
                // A soft warm body fading toward the far tip …
                layer.fill(ribbon, with: .radialGradient(Gradient(colors: [CausticPalette.gold.opacity(0.22), CausticPalette.candle.opacity(0.08), .clear]),
                                                        center: origin, startRadius: 0, endRadius: len))
                // … woven through with focused caustic filaments.
                layer.clip(to: ribbon)
                layer.fill(Path(rect), with: .shader(CausticPart.caustic(intensity: 1.1, scale: 34 + Double(i) * 6, seed: 3 + Double(i) * 1.9,
                                                                         sharpness: 7, color: CausticPalette.gold, rect: rect)))
            }
        }
        .mask(LinearGradient(colors: [.clear, .white, .white], startPoint: .leading, endPoint: .trailing))
        .blur(radius: 0.6)
    }
}

/// The broad dawn beam that crosses the viewport on a wake-check pass.
struct CausticDawnSweep: View {
    var body: some View {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: CausticPalette.candle.opacity(0.18), location: 0.3),
                               .init(color: CausticSurfaceMaterial.moltenGold.opacity(0.55), location: 0.5),
                               .init(color: CausticPalette.candle.opacity(0.18), location: 0.7), .init(color: .clear, location: 1)],
                       startPoint: .leading, endPoint: .trailing)
            .blendMode(.plusLighter)
            .blur(radius: 6)
    }
}

/// The ember fuse dissolving into silent golden mist.
struct CausticMist: View {
    let amount: Double
    var body: some View {
        Canvas { ctx, size in
            guard amount > 0 else { return }
            var rng = SplitMix(seed: 3)
            for _ in 0..<70 {
                let x = rng.unit() * size.width
                let y = size.height * 0.3 + (rng.unit() - 0.5) * 8 + amount * rng.unit() * 40
                let r = 1.5 + rng.unit() * 4 * amount
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)),
                         with: .color(CausticPalette.gold.opacity(0.45 * (1 - amount) + 0.08)))
            }
        }
        .blur(radius: 1.5)
        .allowsHitTesting(false)
    }
}

/// A tiny distant 12-blade iris (the spark's destination): a knurled brass
/// housing, dark overlapping blades and a gold pupil.
struct CausticMiniIris: View {
    var body: some View {
        ZStack {
            CausticPart(kind: .ring, shape: 0.7, bevel: 2.5, surface: .brass, base: CausticSurfaceMaterial.brassBody, tint: CausticSurfaceMaterial.brassSpec,
                        knurl: 36, seed: 161, specular: 1.1)
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let r = size.width * 0.35, pupil = size.width * 0.1
                for i in 0..<12 {
                    let a = Double(i) / 12 * 2 * .pi
                    var blade = Path()
                    blade.move(to: CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r))
                    blade.addLine(to: CGPoint(x: c.x + cos(a + 0.9) * pupil, y: c.y + sin(a + 0.9) * pupil))
                    blade.addLine(to: CGPoint(x: c.x + cos(a + 0.52) * r, y: c.y + sin(a + 0.52) * r))
                    blade.closeSubpath()
                    ctx.fill(blade, with: .color(Color(hex: i % 2 == 0 ? 0x2A2620 : 0x1E1B17)))
                    ctx.stroke(blade, with: .color(CausticSurfaceMaterial.brassSpec.opacity(0.25)), lineWidth: 0.4)
                }
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - pupil, y: c.y - pupil, width: pupil * 2, height: pupil * 2)), with: .color(CausticPalette.gold.opacity(0.8)))
            }
            .clipShape(Circle().inset(by: 4))
        }
        .shadow(color: CausticPalette.gold.opacity(0.4), radius: 4)
        .accessibilityHidden(true)
    }
}
