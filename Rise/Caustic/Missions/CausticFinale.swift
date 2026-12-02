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
    @State private var finished = false

    private var labels: [String] {
        let roman = ["I", "II", "III", "IV", "V", "VI", "VII", "VIII"]
        return Array(roman.prefix(max(outcome.steps, 0))) + ["DAWN"]
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let beamY = h * 0.42
            ZStack {
                if outcome.escaped {
                    escapedBody(w: w, h: h)
                } else {
                    // Refracted caustics fanning across the walls.
                    Canvas { ctx, size in
                        guard ribbon > 0 else { return }
                        var rng = SplitMix(seed: 7)
                        for i in 0..<14 {
                            let a = (Double(i) / 13 - 0.5) * 1.3
                            var p = Path()
                            let o = CGPoint(x: size.width * 0.82, y: beamY)
                            p.move(to: o)
                            p.addLine(to: CGPoint(x: o.x + cos(.pi + a) * 900, y: o.y + sin(.pi + a) * 900 * (0.6 + rng.unit() * 0.5)))
                            ctx.stroke(p, with: .color(CausticPalette.gold.opacity(0.10 * ribbon * (0.4 + rng.unit()))), lineWidth: 1 + rng.unit() * 6)
                        }
                    }
                    .blur(radius: 3)
                    // The ribbon of golden morning light punched across the bench.
                    Capsule()
                        .fill(LinearGradient(colors: [CausticPalette.candle.opacity(0.0), CausticPalette.gold, CausticPalette.ivory], startPoint: .leading, endPoint: .trailing))
                        .frame(width: w * ribbon, height: 3 + 3 * ribbon)
                        .shadow(color: CausticPalette.gold, radius: 12)
                        .position(x: w * ribbon / 2, y: beamY)
                    // Aligned crystals igniting in sequence.
                    HStack(spacing: 22) {
                        ForEach(labels.indices, id: \.self) { i in
                            VStack(spacing: 6) {
                                CausticDiamond()
                                    .fill(i <= lit ? (i == labels.count - 1 ? CausticPalette.gold : CausticPalette.candle) : CausticPalette.brass.opacity(0.15))
                                    .frame(width: i == labels.count - 1 ? 22 : 16, height: i == labels.count - 1 ? 30 : 22)
                                    .shadow(color: i <= lit ? CausticPalette.gold : .clear, radius: 8)
                                    .scaleEffect(i == lit ? 1.18 : 1)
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
                        CausticQuartzPlate(outcome: outcome)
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
                    .position(x: w / 2, y: h * 0.64 + sink * h * 0.45)
                    .opacity(1 - sink * 0.85)
                    // A calm golden spark drifting toward the distant iris.
                    if outcome.check != nil {
                        Circle().fill(CausticPalette.gold).frame(width: 5, height: 5)
                            .shadow(color: CausticPalette.gold, radius: 6)
                            .position(x: w * (0.62 + 0.33 * spark), y: beamY - 30 * sin(spark * .pi))
                            .opacity(spark > 0 ? 1 - spark * 0.4 : 0)
                        CausticMiniIris().frame(width: 26, height: 26).position(x: w * 0.95, y: beamY)
                            .opacity(spark > 0 ? 0.9 : 0)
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
        .onTapGesture { if finished { onDone() } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(outcome.escaped ? "Alarm stopped with the shutter" : "Awake. \(outcome.telemetry)")
        .task { await play() }
    }

    private var footer: String {
        if outcome.preview { return "PRACTICE COMPLETE · NOTHING WAS CANCELLED" }
        if outcome.escaped { return "BACKUPS CANCELLED · LOGGED IN THE ARCHIVE" }
        var s = outcome.wasCheck ? "CHECK PASSED · SUN-SEAL SET" : "BACKUPS CANCELLED"
        if let check = outcome.check {
            let t = DateFormatter(); t.dateFormat = "HH:mm"
            s += "\nWAKE-UP CHECK AT \(t.string(from: check))"
        }
        return s
    }

    private func play() async {
        if outcome.escaped {
            withAnimation(.easeOut(duration: 1.0)) { plate = 1 }
            try? await Task.sleep(for: .milliseconds(1200))
            finished = true
            try? await Task.sleep(for: .milliseconds(DebugScene.active ? 60_000 : 3_200))
            onDone()
            return
        }
        try? await Task.sleep(for: .milliseconds(320))   // half a breath, taut
        CausticHaptics.shared.dominoChord(count: labels.count - 1)
        for i in labels.indices {
            withAnimation(.spring(response: 0.2, dampingFraction: 0.6)) { lit = i }
            try? await Task.sleep(for: .milliseconds(160))
        }
        withAnimation(.easeOut(duration: 0.45)) { ribbon = 1 }
        withAnimation(.easeOut(duration: 1.4)) { mist = 1 }
        try? await Task.sleep(for: .milliseconds(500))
        withAnimation(.easeOut(duration: 0.8)) { plate = 1 }
        try? await Task.sleep(for: .milliseconds(1300))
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
        try? await Task.sleep(for: .milliseconds(1200))
        finished = true
        try? await Task.sleep(for: .milliseconds(DebugScene.active ? 60_000 : 3_000))
        onDone()
    }

    @ViewBuilder
    private func escapedBody(w: CGFloat, h: CGFloat) -> some View {
        // Cold ash and a plate cracked straight through by an iron seam.
        CausticAsh(amount: 0.8)
        VStack(spacing: 10) {
            CausticQuartzPlate(outcome: outcome).frame(width: w - 60, height: 54).opacity(plate)
            Text(outcome.telemetry)
                .font(CausticType.readout(10.5, weight: .medium))
                .projectedLight(CausticPalette.slate, bloom: 2)
                .opacity(plate)
        }
        .position(x: w / 2, y: h * 0.64)
    }
}

/// Today's slim smoked-quartz plate with its fused light bar (or iron fracture).
struct CausticQuartzPlate: View {
    let outcome: CausticFinale.Outcome

    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
            let glass = Path(roundedRect: rect, cornerRadius: 3)
            ctx.fill(glass, with: .linearGradient(Gradient(colors: [Color(white: 0.16).opacity(0.85), Color(white: 0.06).opacity(0.85)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(glass, with: .color(Color.white.opacity(0.16)), lineWidth: 0.8)
            let up = outcome.doneAt.timeIntervalSince(outcome.ringAt)
            let x = max(0, min(1, (log(max(up, 20)) - log(20)) / (log(15 * 60) - log(20))))
            let mid = size.height / 2
            if outcome.escaped {
                // Jagged iron fracture seam, zero warm amber.
                var crack = Path()
                crack.move(to: CGPoint(x: 0, y: mid))
                var rng = SplitMix(seed: 99)
                var px = 0.0
                while px < size.width {
                    px += 8 + rng.unit() * 14
                    crack.addLine(to: CGPoint(x: px, y: mid + (rng.unit() - 0.5) * 18))
                }
                ctx.stroke(crack, with: .color(Color.black), lineWidth: 2.2)
                ctx.stroke(crack.offsetBy(dx: 0, dy: 1), with: .color(CausticPalette.ironEdge), lineWidth: 0.8)
            } else {
                // Sharp golden needle for a brisk morning, a wide copper trail for a slow one.
                let len = size.width * (0.18 + 0.7 * x)
                let thick = 1.5 + 9 * x
                let bar = Path(roundedRect: CGRect(x: 14, y: mid - thick / 2, width: len, height: thick), cornerRadius: thick / 2)
                ctx.addFilter(.blur(radius: 1 + 4 * x))
                ctx.fill(bar, with: .color(x < 0.4 ? CausticPalette.gold : CausticPalette.vermilionGold))
            }
            if outcome.wasCheck {
                let c = CGPoint(x: size.width - 22, y: mid)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)), with: .color(CausticPalette.gold))
            }
        }
        .shadow(color: outcome.escaped ? .clear : CausticPalette.candle.opacity(0.4), radius: 8)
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

/// A tiny distant 12-blade iris (the spark's destination).
struct CausticMiniIris: View {
    var body: some View {
        ZStack {
            Circle().strokeBorder(CausticPalette.brassLit, lineWidth: 2)
            ForEach(0..<12, id: \.self) { i in
                Rectangle().fill(CausticPalette.brass).frame(width: 1, height: 7).offset(y: -6).rotationEffect(.degrees(Double(i) * 30 + 12))
            }
            Circle().fill(CausticPalette.gold.opacity(0.6)).frame(width: 6, height: 6)
        }
    }
}
