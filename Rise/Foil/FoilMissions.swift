import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreMotion
import SwiftUI
import Vision
import VisionKit

/// One layer of the contact. Each mission is the same foil doing one thing, not a
/// separate minigame: the surrounding ridges run across every target, targets are
/// blisters and hollows in that material, and what happens under the hand is a
/// change in the material (a blister sinks flush, a pattern transfers, a cut closes).
struct FoilMissionLayer: View {
    let step: MissionStep
    let config: AlarmConfig?
    /// Which layer of the chain this is (progress is saved against it).
    let layerIndex: Int
    /// The occurrence's alarm (nil for previews and tests: nothing is saved).
    let configID: UUID?
    /// The occurrence and attempt this layer belongs to: its partial input is written only there.
    var morning: MorningKey? = nil
    @Binding var holdProgress: Double
    let onSolved: () -> Void

    var body: some View {
        let memory = FoilLayerMemory(configID: configID, layer: layerIndex, morning: morning)
        switch Self.resolve(step, config: config) {
        case .math: FoilMath(step: step, memory: memory, onSolved: onSolved)
        case .shake: FoilShake(step: step, memory: memory, onSolved: onSolved)
        case .memory: FoilMemory(step: step, memory: memory, onSolved: onSolved)
        case .typing: FoilTypingLayer(step: step, memory: memory, onSolved: onSolved)
        case .walk: FoilWalk(step: step, memory: memory, onSolved: onSolved)
        case .order: FoilOrder(step: step, memory: memory, onSolved: onSolved)
        case .photo: FoilPhoto(step: step, photoID: step.photoID ?? config?.photoID ?? "", onSolved: onSolved)
        case .scan: FoilScan(step: step, expected: config?.registeredCode(at: layerIndex), onSolved: onSolved)
        case .none: FoilHold(step: step, print: config?.touchPrint, progress: $holdProgress, onSolved: onSolved)
        case .substitute(_, _):
            FoilMath(step: MissionStep(kind: .math, difficulty: step.difficulty), memory: memory, onSolved: onSolved)
        }
    }

    enum Resolved: Equatable { case math, shake, memory, typing, walk, order, photo, scan, none, substitute(MissionKind, String) }

    /// What this layer can actually run here. A substitute is named in the mission heading.
    static func resolve(_ step: MissionStep, config: AlarmConfig?) -> Resolved {
        switch step.kind {
        case .math: return .math
        case .shake:
            return CMMotionManager().isDeviceMotionAvailable || DebugScene.active ? .shake : .substitute(.math, "no motion sensor")
        case .memory: return .memory
        case .typing: return .typing
        case .walk:
            let ok = CMPedometer.isStepCountingAvailable() && CMPedometer.authorizationStatus() != .denied
                && CMPedometer.authorizationStatus() != .restricted
            return ok || DebugScene.active ? .walk : .substitute(.math, "step counting is off")
        case .order: return .order
        case .photo:
            guard (step.photoID ?? config?.photoID) != nil else { return .substitute(.math, "no reference photo") }
            return DarkroomCamera.isAvailable || DebugScene.fakeCamera ? .photo : .substitute(.math, "no camera here")
        case .scan:
            return FoilScanner.isAvailable || DebugScene.fakeCamera || DebugScene.active ? .scan : .substitute(.math, "no code scanner here")
        case .none: return .none
        }
    }

    /// "Photo → Math (no camera here)" for the heading, or the mission's own name.
    static func heading(_ step: MissionStep, config: AlarmConfig?) -> String {
        if case .substitute(let k, let why) = resolve(step, config: config) {
            return "\(FoilSpec.name(step.kind)) → \(FoilSpec.name(k)) · \(why)"
        }
        return FoilSpec.name(step.kind)
    }
}

/// This layer's saved target and partial progress, held by the occurrence (survives relaunch).
@MainActor
struct FoilLayerMemory {
    let configID: UUID?
    let layer: Int
    /// Captured when the layer was built: a queued step count, motion sample or entry that arrives
    /// after this morning restarted (or another morning of the alarm took the screen) lands nowhere.
    var morning: MorningKey? = nil

    var saved: MissionProgress? {
        guard let configID, let p = AlarmStore.shared.progress(for: configID, morning: morning), p.solved == layer else { return nil }
        return p
    }
    var target: String? { saved?.target }
    var partial: Double? { saved?.partial }
    /// What the hand had entered on this layer (digits, the Memory prefix, typed text).
    var entry: String? { saved?.entry }

    func save(target: String?, partial: Double? = nil, entry: String? = nil) {
        guard let configID else { return }
        AlarmStore.shared.saveProgress(for: configID, layer: layer, target: target, partial: partial, entry: entry, morning: morning)
    }

    /// Keeps the entered input without touching the target or partial progress.
    func saveEntry(_ entry: String?) {
        save(target: target, partial: partial, entry: entry)
    }
}

// MARK: The material

/// A raised blister (+), flush (0) or sunk hollow (−) in the ridged foil.
struct FoilBump: Equatable {
    var center: CGPoint
    var radius: CGFloat
    var height: CGFloat
    /// Elliptical/rectangular extent (memory tiles, the equals bar): 1 = round.
    var aspect: CGFloat = 1
    /// Drawn out along a skid (a dragged contact): the bump runs from `center` to `center + skid`.
    var skid: CGVector = .zero
    /// Whether its outline is drawn as a lit/shadowed rim (a skid's grooves have none).
    var rim = true
    /// Carried by the sheet's own rules: only the two or three graduations nearest its spine bend
    /// along it and catch a glint; the surface between them is not displaced, so it never opens a
    /// bore of its own (Hold's skid).
    var carried = false

    /// Distance from (x, y) to the bump's spine in its own (aspect-scaled) radii: squared, and per axis.
    func r2(_ x: CGFloat, _ y: CGFloat) -> (r2: CGFloat, dx: CGFloat, dy: CGFloat) {
        var cx = center.x, cy = center.y
        if skid != .zero {
            let l2 = skid.dx * skid.dx + skid.dy * skid.dy
            let t = max(0, min(1, ((x - center.x) * skid.dx + (y - center.y) * skid.dy) / l2))
            cx += skid.dx * t; cy += skid.dy * t
        }
        let dx = (x - cx) / (radius * aspect), dy = (y - cy) / radius
        return (dx * dx + dy * dy, dx, dy)
    }
}

/// How the sheet's graduations run across the glass behind a mission: the stage's pose maps a
/// point of the waking face (sheet coordinates) to the screen and back. Flat by default.
struct FoilRuling: Equatable {
    var pose = FoilPose()
    var layout = FoilLayout(size: .zero)

    func screen(_ sheet: CGPoint) -> CGPoint { pose.project(SIMD3(sheet.x, sheet.y, 0), layout: layout) }
    func sheet(_ screen: CGPoint) -> CGPoint? { pose.unproject(screen, z: 0, layout: layout) }

    /// The sheet y of graduation `k` (ten minutes of the folded day apart, 00:00 at −44).
    static func rule(_ k: Int) -> CGFloat { -44 + CGFloat(k) * FoilField.sheetPitch }
}

extension EnvironmentValues {
    @Entry var foilRuling = FoilRuling()
    /// Persists the current layer's release at once (the morning's progress moves on), before
    /// its visual release plays: a kill during that animation resumes past this layer.
    @Entry var foilCommitLayer = FoilLayerCommit()
}

/// The commit a layer makes the moment its target is met.
struct FoilLayerCommit {
    var commit: @MainActor () -> Void = {}
    @MainActor func callAsFunction() { commit() }
}

/// The continuous ridged surface every mission is made of: the sheet's own graduations, in the
/// sheet's material coordinates (they run exactly where the foil's lines run behind, at whatever
/// angle the stage holds it), bending over blisters and into hollows, lit from the low light.
struct FoilField: View {
    var bumps: [FoilBump]
    var tint: Color = FoilInk.bone
    /// How far the ridges run past the target area before fading into the sheet's own lines.
    var bleed: CGFloat = 40
    @State private var origin: CGPoint = .zero
    @Environment(\.foilRuling) private var ruling

    static var sheetPitch: CGFloat { (UIScreen.main.bounds.height + 88) / 144 }

    var body: some View {
        Canvas { g, size in
            // Bumps are given in the view's own coordinates; the canvas starts `bleed` earlier.
            let shifted = bumps.map { b -> FoilBump in
                var b = b
                b.center = CGPoint(x: b.center.x + bleed, y: b.center.y + bleed)
                return b
            }
            FoilField.draw(in: &g, size: size, bumps: shifted, tint: tint, ruling: ruling,
                           origin: CGPoint(x: origin.x - bleed, y: origin.y - bleed))
        }
        .padding(-bleed)
        // The ridges fade out over the bleed into the sheet's own lines: no rectangular edge.
        .mask {
            let f = bleed / max(bleed * 2 + 200, 1)
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: f),
                                   .init(color: .black, location: 1 - f), .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .padding(-bleed)
                .mask {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.1),
                                           .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                        .padding(-bleed)
                }
        }
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin = $0 }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// How far the material moves a graduation passing (x, y) across itself, and its light.
    /// Grazing light on the near (lower) lip of a broad rimless hollow: the graduations crossing that
    /// lip catch it, so the hollow's extent reads in a dark room without a drawn outline. 0…1.
    static func lipLight(_ x: CGFloat, _ y: CGFloat, bumps: [FoilBump]) -> CGFloat {
        var out: CGFloat = 0
        for b in bumps where !b.rim && b.radius > 60 && b.height < 0 && b.skid == .zero {
            let (r2, _, dy) = b.r2(x, y)
            let r = sqrt(r2)
            // A band around the lip (r ≈ 0.9…1.05), strongest facing the light (the near side).
            let band = exp(-pow((r - 0.96) / 0.09, 2))
            let facing = max(dy / max(r, 0.001), 0)
            out = max(out, band * facing * min(-b.height * 1.3, 1))
        }
        return min(out, 1)
    }

    static func displacement(_ x: CGFloat, _ y: CGFloat, bumps: [FoilBump]) -> (d: CGFloat, shade: CGFloat) {
        var d: CGFloat = 0, shade: CGFloat = 0
        for b in bumps where b.height != 0 && !b.carried {
            let (r2, dx, ddy) = b.r2(x, y)
            guard r2 < 6 else { continue }
            let e = exp(-r2 * r2 * 0.55)          // flat-topped: a blister, not a bump
            d += b.height * ddy * b.radius * 0.34 * e
            shade += b.height * (-dx * 0.55 - ddy * 0.8) * e * 1.4
        }
        return (d, shade)
    }

    /// How strongly the graduation passing `lineY` (where it crosses the spine's middle) carries a
    /// rule-carried bump: the nearest two or three rules only, fading over about one pitch.
    static func carryWeight(lineY: CGFloat, bump b: FoilBump) -> CGFloat {
        let mid = b.center.y + b.skid.dy / 2
        let u = (lineY - mid) / (sheetPitch * 1.1)
        let w = exp(-u * u)
        return w < 0.05 ? 0 : w
    }

    /// A carrying rule's bend at (x, y) along a rule-carried bump's spine, and its glint. The bend
    /// never exceeds most of one pitch, so neighbouring rules never cross (no dark bore).
    static func carriedDip(_ x: CGFloat, _ y: CGFloat, bump b: FoilBump) -> (d: CGFloat, glint: CGFloat) {
        let l2 = b.skid.dx * b.skid.dx + b.skid.dy * b.skid.dy
        let t = l2 > 0 ? max(0, min(1, ((x - b.center.x) * b.skid.dx + (y - b.center.y) * b.skid.dy) / l2)) : 0
        let qx = b.center.x + b.skid.dx * t, qy = b.center.y + b.skid.dy * t
        let s = hypot(x - qx, y - qy) / max(b.radius, 1)
        let e = exp(-s * s)
        let strength = min(-b.height, 1)
        return (sheetPitch * 0.7 * strength * e, strength * e)
    }

    /// The graduation polylines crossing a canvas whose top-left sits at `origin` on the glass,
    /// in canvas coordinates, before any displacement: each runs along one sheet graduation.
    static func graduations(size: CGSize, ruling: FoilRuling, origin g0: CGPoint) -> [[CGPoint]] {
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height)]
            .compactMap { ruling.sheet(CGPoint(x: g0.x + $0.x, y: g0.y + $0.y)) }
        guard corners.count == 4 else { return [] }
        let sx0 = (corners.map(\.x).min() ?? 0) - 10, sx1 = (corners.map(\.x).max() ?? 0) + 10
        let sy0 = corners.map(\.y).min() ?? 0, sy1 = corners.map(\.y).max() ?? 0
        var out: [[CGPoint]] = []
        var k = Int(((sy0 + 44) / sheetPitch).rounded(.down))
        while FoilRuling.rule(k) <= sy1 {
            let sy = FoilRuling.rule(k)
            k += 1
            guard sy >= sy0 else { continue }
            // About 5 pt of glass per segment along this graduation.
            let a = ruling.screen(CGPoint(x: sx0, y: sy)), b = ruling.screen(CGPoint(x: sx0 + 10, y: sy))
            let step = 50 / max(hypot(b.x - a.x, b.y - a.y), 0.5)
            var line: [CGPoint] = []
            var sx = sx0
            while true {
                let s = ruling.screen(CGPoint(x: sx, y: sy))
                line.append(CGPoint(x: s.x - g0.x, y: s.y - g0.y))
                if sx >= sx1 { break }
                sx = min(sx + step, sx1)
            }
            out.append(line)
        }
        return out
    }

    static func draw(in g: inout GraphicsContext, size: CGSize, bumps: [FoilBump], tint: Color, ruling: FoilRuling, origin: CGPoint) {
        let carried = bumps.filter(\.carried)
        for line in graduations(size: size, ruling: ruling, origin: origin) {
            // Which of the rule-carried bumps this graduation carries, and how strongly.
            let carrying: [(FoilBump, CGFloat)] = carried.compactMap { b in
                let mx = b.center.x + b.skid.dx / 2
                guard let near = line.min(by: { abs($0.x - mx) < abs($1.x - mx) }) else { return nil }
                let w = carryWeight(lineY: near.y, bump: b)
                return w > 0 ? (b, w) : nil
            }
            var prev: CGPoint?
            for (i, p) in line.enumerated() {
                // Displaced across the graduation (its normal on the glass) by the material under it.
                let a = line[max(i - 1, 0)], b = line[min(i + 1, line.count - 1)]
                let len = max(hypot(b.x - a.x, b.y - a.y), 0.001)
                var n = CGPoint(x: -(b.y - a.y) / len, y: (b.x - a.x) / len)
                if n.y < 0 { n = CGPoint(x: -n.x, y: -n.y) }
                let f = displacement(p.x, p.y, bumps: bumps)
                var bend: CGFloat = 0, glint: CGFloat = 0
                for (b, w) in carrying {
                    let c = carriedDip(p.x, p.y, bump: b)
                    // The deepest one wins: overlapping segments never stack past one pitch.
                    bend = max(bend, c.d * w); glint = max(glint, c.glint * w)
                }
                let d = f.d + bend
                let q = CGPoint(x: p.x + n.x * d, y: p.y + n.y * d)
                if let from = prev {
                    var seg = Path()
                    seg.move(to: from)
                    seg.addLine(to: q)
                    let lip = max(lipLight(p.x, p.y, bumps: bumps), glint * 0.9)
                    let o = 0.13 + max(min(f.shade, 1), -1) * 0.16 + lip * 0.55
                    g.stroke(seg, with: .color(tint.opacity(max(o, 0.03))), lineWidth: 0.9 + lip * 0.7)
                }
                prev = q
            }
        }
        // The lit rim and the shadowed rim of each blister or hollow; a rimless hollow (the Hold's
        // broad one) only darkens toward its floor.
        for b in bumps where abs(b.height) > 0.02 && b.skid == .zero && (b.rim || b.radius > 60) {
            let rect = CGRect(x: b.center.x - b.radius * b.aspect, y: b.center.y - b.radius,
                              width: b.radius * 2 * b.aspect, height: b.radius * 2)
            let shape = b.aspect == 1 ? Path(ellipseIn: rect) : Path(roundedRect: rect, cornerRadius: b.radius * 0.45)
            let lit = b.height > 0
            if b.rim {
                g.stroke(shape, with: .linearGradient(
                    Gradient(colors: [tint.opacity(lit ? 0.32 * Double(b.height) : 0), .black.opacity(Double(min(abs(b.height), 1)) * 0.6)]),
                    startPoint: CGPoint(x: rect.minX, y: rect.minY), endPoint: CGPoint(x: rect.maxX, y: rect.maxY)),
                    lineWidth: 1.6)
            }
            // A broad rimless hollow (Hold's) has no dark bore: its lip is read from the light on
            // its graduations alone.
            if !lit, b.rim || b.radius <= 60 {
                g.fill(shape, with: .radialGradient(Gradient(colors: [.black.opacity(Double(min(-b.height, 1.2)) * 0.4), .clear]),
                                                    center: b.center, startRadius: 0, endRadius: b.radius * 1.1))
            }
        }
    }
}

/// The large instruction on its own stable, front-facing plane.
struct FoilInstruction: View {
    let text: String
    var detail: String? = nil
    var body: some View {
        VStack(spacing: 6) {
            Text(text).font(.foil(26, .regular)).multilineTextAlignment(.center).engraved()
            if let detail { Text(detail).font(.foil(14)).engraved(FoilInk.boneDim).multilineTextAlignment(.center) }
        }
        .padding(.horizontal, 24)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// Places a target over the field at a fixed spot; the field itself draws its blister.
private struct Target<Label: View>: View {
    let center: CGPoint
    let size: CGSize
    let label: String
    let action: () -> Void
    @ViewBuilder var content: Label
    var body: some View {
        // 7 pt of invisible margin: a thumb landing in the gap between two blisters still presses the nearer.
        Button(action: action) { content.frame(width: size.width, height: size.height).contentShape(.rect).foilHitSlop(7) }
            .buttonStyle(.plain)
            .position(center)
            .accessibilityLabel(label)
    }
}

// MARK: Math

struct FoilMath: View {
    let step: MissionStep
    let memory: FoilLayerMemory
    let onSolved: () -> Void
    @Environment(\.foilCommitLayer) private var commitLayer
    @State private var eq = FoilEquation(text: "", spoken: "", answer: 0)
    @State private var input = ""
    @State private var meet = false
    @State private var lift = false
    @State private var kicks = 0
    @State private var pressed: Int?
    @State private var released = false
    @State private var area: CGSize = .zero

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 8)
            HStack(spacing: 14) {
                Text(eq.text).font(.system(size: 52, weight: .light).monospacedDigit())
                equals
                Text(input.isEmpty ? " " : input).font(.system(size: 52, weight: .light).monospacedDigit())
                    .frame(minWidth: 70, alignment: .leading)
            }
            .engraved(depth: 1.5)
            .lineLimit(1).minimumScaleFactor(0.5)
            .offset(y: lift ? -60 : 0)
            .opacity(lift ? 0 : 1)
            .modifier(Kick(animatableData: CGFloat(kicks)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(eq.spoken) equals \(input.isEmpty ? "blank" : input)")
            Spacer(minLength: 8)
            // The numerals are blisters in the same ridged foil; a press sinks one and the
            // crease it draws toward last night's touch is pressed into the sheet behind.
            ZStack {
                FoilField(bumps: keys.map { k in
                    FoilBump(center: k.center, radius: k.radius, height: pressed == k.n ? -0.7 : 0.85, aspect: k.aspect)
                })
                ForEach(keys, id: \.n) { k in
                    Target(center: k.center, size: CGSize(width: k.radius * 2 * k.aspect, height: k.radius * 2), label: k.label, action: { tap(k.n) }) {
                        Group {
                            if k.n == 10 { equalsGlyph(gap: 10).frame(width: 30, height: 22) }
                            else if k.n == 11 { Image(systemName: "delete.left").font(.system(size: 17)).engraved(FoilInk.boneDim) }
                            else { Text("\(k.n)").font(.system(size: 30, weight: .light).monospacedDigit()).engraved() }
                        }
                        .offset(y: pressed == k.n ? 2 : 0)
                    }
                }
            }
            .frame(height: 230)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { area = $0 }
            .padding(.bottom, 12)
        }
        .onAppear(perform: load)
        .onChange(of: input) { _, v in memory.saveEntry(v.isEmpty ? nil : v) }
    }

    private struct Key { let n: Int; let center: CGPoint; let radius: CGFloat; var aspect: CGFloat = 1; let label: String }

    private var keys: [Key] {
        let w = max(area.width, 1)
        let pitch = min(w / 5.4, 74)
        let x0 = (w - pitch * 4) / 2
        var out: [Key] = []
        for (row, digits) in [[1, 2, 3, 4, 5], [6, 7, 8, 9, 0]].enumerated() {
            for (i, n) in digits.enumerated() {
                out.append(Key(n: n, center: CGPoint(x: x0 + CGFloat(i) * pitch, y: 34 + CGFloat(row) * 76), radius: 29, label: "\(n)"))
            }
        }
        out.append(Key(n: 11, center: CGPoint(x: x0, y: 34 + 152), radius: 26, label: "Delete"))
        out.append(Key(n: 10, center: CGPoint(x: x0 + pitch * 2.5, y: 34 + 152), radius: 27, aspect: 3.4, label: "Equals"))
        return out
    }

    private var equals: some View { equalsGlyph(gap: meet ? 0 : 12).frame(width: 34, height: 26) }

    private func equalsGlyph(gap: CGFloat) -> some View {
        VStack(spacing: gap) {
            Capsule().frame(height: 3)
            Capsule().frame(height: 3)
        }
        .engraved()
    }

    private func load() {
        if let t = memory.target, let e = FoilEquation(encoded: t) {
            eq = e
            input = memory.entry ?? ""      // the digits entered before leaving
        } else {
            eq = .random(step.difficulty)
            memory.save(target: eq.encoded)
        }
    }

    private func tap(_ n: Int) {
        guard !released else { return }
        withAnimation(.easeOut(duration: 0.08)) { pressed = n }
        Task { try? await Task.sleep(for: .milliseconds(160)); withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { if pressed == n { pressed = nil } } }
        switch n {
        case 10: check()
        case 11: if !input.isEmpty { input.removeLast() }
        default:
            guard input.count < 4 else { return }
            input.append(String(n))
            FoilHaptics.detent()
        }
    }

    private func check() {
        guard Int(input) == eq.answer else {
            FoilHaptics.slip()
            withAnimation(.linear(duration: 0.3)) { kicks += 1 }
            input = ""
            return
        }
        released = true
        // With the correct answer the two bars meet and the equation lifts cleanly out.
        withAnimation(.easeIn(duration: 0.22)) { meet = true }
        withAnimation(.easeIn(duration: 0.35).delay(0.25)) { lift = true }
        commitLayer()
        Task { try? await Task.sleep(for: .milliseconds(620)); onSolved() }
    }
}

extension FoilEquation {
    var encoded: String { "\(text)|\(spoken)|\(answer)" }
    init?(encoded: String) {
        let parts = encoded.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let a = Int(parts[2]) else { return nil }
        self.init(text: parts[0], spoken: parts[1], answer: a)
    }
}

struct FoilPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.93 : 1).brightness(configuration.isPressed ? -0.06 : 0)
    }
}

// MARK: Shake

/// Detects a deliberate out-and-back: a strong push one way along the dominant axis,
/// then a strong reversal the other way within 0.6 s. Pure, so it can be tested.
struct FoilShakeDetector {
    var threshold: Double = 1.3      // g of user acceleration
    var window: TimeInterval = 0.6
    private var out: (axis: Int, sign: Double, at: TimeInterval)?

    /// The default threshold follows the Missions sensitivity slider (1.3 g at 1×).
    init(threshold: Double = 1.3 / FoilTuning.sensitivity(.missions), window: TimeInterval = 0.6) { self.threshold = threshold; self.window = window }

    /// Feed one sample of user acceleration (gravity removed); returns true on a completed cycle.
    mutating func feed(x: Double, y: Double, z: Double, at t: TimeInterval) -> Bool {
        let v = [x, y, z]
        let axis = v.indices.max { abs(v[$0]) < abs(v[$1]) } ?? 0
        let a = v[axis]
        if let o = out, t - o.at > window { out = nil }
        guard abs(a) >= threshold else { return false }
        let sign: Double = a > 0 ? 1 : -1
        if let o = out, o.axis == axis, o.sign != sign {
            out = nil
            return true
        }
        if out == nil || out?.sign == sign { out = (axis, sign, t) }
        return false
    }
}

struct FoilShake: View {
    let step: MissionStep
    let memory: FoilLayerMemory
    let onSolved: () -> Void
    @Environment(\.foilCommitLayer) private var commitLayer
    @State private var count = 0
    @State private var motion = CMMotionManager()
    @State private var detector = FoilShakeDetector()
    @State private var area: CGSize = .zero
    /// Motion is sensed only while Rise is in front; a sample from an earlier session is ignored.
    @State private var gate = FoilForegroundGate()

    private var target: Int { FoilSpec.shakeCycles(step.difficulty) }

    var body: some View {
        VStack(spacing: 28) {
            FoilInstruction(text: "Shake out and back", detail: "\(max(target - count, 0)) to register")
                .padding(.top, 30)
            Spacer()
            // Two offset combs pressed in the foil; each reversal advances them one tooth
            // until every ridge registers with its pair.
            ZStack {
                FoilField(bumps: teeth)
            }
            .frame(height: 150)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { area = $0 }
            .padding(.horizontal, 24)
            .animation(.spring(response: 0.25, dampingFraction: 0.55), value: count)
            .accessibilityElement()
            .accessibilityLabel("\(count) of \(target) shakes")
            Spacer()
            #if DEBUG
            if !motion.isDeviceMotionAvailable {
                Button("Simulate a shake (no motion sensor)") { advance() }.font(.foil(12)).foregroundStyle(FoilInk.boneFaint)
            }
            #endif
        }
        .onAppear {
            count = Int(memory.partial ?? 0)
            if let n = DebugScene.shakeCount { count = min(max(count, n), target - 1) }
            start()
        }
        .onDisappear { motion.stopDeviceMotionUpdates() }
        // Locking the phone need not remove this view: motion stops with the foreground, and
        // nothing delivered after that counts.
        .onForeground { active in
            if active {
                guard !gate.active else { return }
                gate.enter()
                start()
            } else {
                gate.leave()
                motion.stopDeviceMotionUpdates()
                detector = FoilShakeDetector()
            }
        }
    }

    /// Two combs of the same pitch. The lower one starts out to the right of the upper and moves
    /// exactly one tooth left per out-and-back cycle; each tooth that arrives under its pair
    /// registers (sinks). After the last cycle every ridge has its pair.
    private var teeth: [FoilBump] {
        let w = max(area.width, 1)
        let pitch = w / CGFloat(target + 1)
        var out: [FoilBump] = []
        for i in 0..<target {
            out.append(FoilBump(center: CGPoint(x: pitch * (CGFloat(i) + 1), y: 44), radius: 26, height: 0.9, aspect: 0.25))
        }
        let shift = CGFloat(target - count)          // whole teeth still to travel
        for i in 0..<target {
            let x = pitch * (CGFloat(i) + 1 + shift)
            guard x < w + pitch * 0.5 else { continue }
            let registered = x <= pitch * CGFloat(target) + 0.5
            out.append(FoilBump(center: CGPoint(x: x, y: 106), radius: 26, height: registered ? -0.6 : 0.6, aspect: 0.25))
        }
        return out
    }

    private func start() {
        guard motion.isDeviceMotionAvailable, gate.active, count < target else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 60
        let token = gate.session
        motion.startDeviceMotionUpdates(to: .main) { data, _ in
            // A late sample from before Rise left the foreground: rejected.
            guard gate.accepts(token), let a = data?.userAcceleration, let t = data?.timestamp else { return }
            if detector.feed(x: a.x, y: a.y, z: a.z, at: t) { advance() }
        }
    }

    private func advance() {
        guard count < target else { return }
        count += 1
        memory.save(target: nil, partial: Double(count))
        FoilHaptics.tooth()
        if count >= target {
            motion.stopDeviceMotionUpdates()
            commitLayer()
            Task { try? await Task.sleep(for: .milliseconds(350)); onSolved() }
        }
    }
}

// MARK: Memory

struct FoilMemory: View {
    let step: MissionStep
    let memory: FoilLayerMemory
    let onSolved: () -> Void
    @Environment(\.foilCommitLayer) private var commitLayer
    @State private var sequence: [Int] = []
    @State private var lit: Int?
    @State private var playing = true
    @State private var entered = 0
    @State private var transfer = false
    @State private var replay = 0
    @State private var area: CGSize = .zero

    var body: some View {
        VStack(spacing: 24) {
            FoilInstruction(text: playing ? "Watch the tiles" : (transfer ? "Pressed through" : "Repeat the sequence"),
                            detail: "\(FoilSpec.memoryTiles(step.difficulty)) tiles · \(entered) entered")
                .padding(.top, 30)
            Spacer()
            ZStack {
                // Nine flush tiles in the same ridges; the cue is a muted amber, and the finished
                // pattern transfers through the face as sunk impressions in fixed positions.
                FoilField(bumps: (0..<9).map { i in
                    let done = transfer && sequence.contains(i)
                    let pressedIn = !playing && sequence.prefix(entered).contains(i)
                    return FoilBump(center: center(i), radius: tile / 2, height: done ? -0.9 : (pressedIn ? -0.55 : (lit == i ? 0.5 : 0.2)), aspect: 1.0)
                })
                ForEach(0..<9, id: \.self) { i in
                    let order = sequence.firstIndex(of: i)
                    let sunk = (transfer && order != nil) || (!playing && order.map { $0 < entered } == true)
                    ZStack {
                        // Every tile's edge reads before input: a lit lower lip and a shadowed upper one.
                        RoundedRectangle(cornerRadius: tile * 0.22)
                            .strokeBorder(LinearGradient(colors: sunk ? [.black.opacity(0.8), FoilInk.bone.opacity(0.55)]
                                                                     : [FoilInk.bone.opacity(0.42), .black.opacity(0.55)],
                                                         startPoint: .top, endPoint: .bottom), lineWidth: 1.6)
                        RoundedRectangle(cornerRadius: tile * 0.22)
                            .fill(sunk ? Color.black.opacity(0.38) : FoilInk.amber.opacity(lit == i && !transfer ? 0.32 : 0))
                        // The transferred pattern keeps its order pressed into each impression.
                        if sunk, let order {
                            Text("\(order + 1)").font(.foilMono(22, .light)).engraved(FoilInk.boneDim)
                        }
                    }
                    .frame(width: tile, height: tile)
                    .contentShape(.rect)
                    .position(center(i))
                    .onTapGesture { tap(i) }
                    .accessibilityLabel(sunk ? "Tile \(i + 1), pressed \((order ?? 0) + 1)" : "Tile \(i + 1)")
                    .accessibilityAddTraits(.isButton)
                }
            }
            .frame(height: tile * 3 + 40)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { area = $0 }
            .padding(.horizontal, 30)
            Spacer()
        }
        .task(id: replay) { await play() }
    }

    private var tile: CGFloat { min((max(area.width, 240) - 24) / 3, 104) }
    private func center(_ i: Int) -> CGPoint {
        let pitch = tile + 12
        let x0 = max(area.width, 240) / 2 - pitch
        return CGPoint(x: x0 + CGFloat(i % 3) * pitch, y: 20 + tile / 2 + CGFloat(i / 3) * pitch)
    }

    private func play() async {
        if sequence.isEmpty {
            if let t = memory.target {
                sequence = t.split(separator: ",").compactMap { Int($0) }
            }
            if sequence.isEmpty {
                sequence = Array((0..<9).shuffled().prefix(FoilSpec.memoryTiles(step.difficulty)))
                memory.save(target: sequence.map(String.init).joined(separator: ","))
            }
        }
        if DebugScene.held {
            playing = false
            entered = sequence.count
            try? await Task.sleep(for: .milliseconds(300))
            withAnimation(.easeInOut(duration: 0.55)) { transfer = true }
            return
        }
        playing = true
        // The prefix entered before leaving stays entered: the cue replays, then input continues.
        let restored = min(Int(memory.entry ?? "") ?? 0, max(sequence.count - 1, 0))
        entered = 0
        try? await Task.sleep(for: .milliseconds(600))
        for i in sequence {
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.12)) { lit = i }
            try? await Task.sleep(for: .milliseconds(520))
            withAnimation(.easeIn(duration: 0.12)) { lit = nil }
            try? await Task.sleep(for: .milliseconds(180))
        }
        entered = restored
        playing = false
    }

    private func tap(_ i: Int) {
        guard !playing, !transfer, entered < sequence.count else { return }
        if sequence[entered] == i {
            entered += 1
            memory.saveEntry(String(entered))
            lit = i
            FoilHaptics.detent()
            Task { try? await Task.sleep(for: .milliseconds(160)); if lit == i { withAnimation { lit = nil } } }
            if entered == sequence.count {
                withAnimation(.easeInOut(duration: 0.55)) { transfer = true }
                commitLayer()
                Task { try? await Task.sleep(for: .milliseconds(900)); onSolved() }
            }
        } else {
            // A mistake replays this layer's sequence from the start.
            FoilHaptics.slip()
            memory.saveEntry(nil)
            replay += 1
        }
    }
}

// MARK: Typing

struct FoilTypingLayer: View {
    let step: MissionStep
    let memory: FoilLayerMemory
    let onSolved: () -> Void
    @Environment(\.foilCommitLayer) private var commitLayer
    @State private var input = ""
    @State private var sealed = false
    @FocusState private var focused: Bool

    private var phrase: String { FoilSpec.phrase(step) }

    var body: some View {
        let matched = FoilTyping.matched(input, target: phrase, difficulty: step.difficulty)
        let mismatch = input.count > matched ? matched : nil
        VStack(spacing: 18) {
            FoilInstruction(text: "Fill the cut", detail: FoilSpec.consequence(step))
                .padding(.top, 24)
            // The phrase cut into the surface: every unfilled letter has a readable edge,
            // a matched one fills with bone, a mismatch shows where, and the cuts close at the end.
            cut(matched: matched, mismatch: mismatch)
                .padding(.horizontal, 24)
            if let mismatch {
                Text("Letter \(mismatch + 1) doesn’t fit").font(.foil(12)).engraved(FoilInk.amber)
            }
            TextField("", text: $input)
                .focused($focused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .opacity(0.02)
                .frame(height: 1)
                .accessibilityLabel("Type the phrase: \(phrase)")
            Spacer()
        }
        .contentShape(.rect)
        .onTapGesture { focused = true }
        .onAppear {
            focused = true
            input = memory.entry ?? ""     // the text typed before leaving
            if DebugScene.held { input = String(phrase.prefix(7)) + "x" }
        }
        .onChange(of: input) { old, new in
            memory.saveEntry(new.isEmpty ? nil : new)
            let m = FoilTyping.matched(new, target: phrase, difficulty: step.difficulty)
            if m > FoilTyping.matched(old, target: phrase, difficulty: step.difficulty) { FoilHaptics.detent() }
            else if new.count > old.count { FoilHaptics.slip() }
            if FoilTyping.isComplete(new, target: phrase, difficulty: step.difficulty), !sealed {
                withAnimation(.easeInOut(duration: 0.45)) { sealed = true }
                focused = false
                commitLayer()
                Task { try? await Task.sleep(for: .milliseconds(600)); onSolved() }
            }
        }
    }

    private func cut(matched: Int, mismatch: Int?) -> some View {
        var text = AttributedString()
        for (i, c) in phrase.enumerated() {
            var a = AttributedString(String(c))
            if i < matched {
                a.foregroundColor = FoilInk.bone
            } else if i == mismatch {
                a.foregroundColor = FoilInk.amber
                a.underlineStyle = .single
            } else {
                a.foregroundColor = FoilInk.boneDim.opacity(0.95)
            }
            text += a
        }
        return Text(text)
            .font(.system(size: 30, weight: .regular, design: .serif))
            .multilineTextAlignment(.center)
            // The cut's edge: a dark lower lip and a lit upper lip on every letter.
            .shadow(color: .black, radius: 0, x: 0, y: 1.2)
            .shadow(color: FoilInk.bone.opacity(0.35), radius: 0, x: 0, y: -0.8)
            .scaleEffect(y: sealed ? 0.12 : 1, anchor: .center)
            .opacity(sealed ? 0.4 : 1)
    }
}

// MARK: Walk

struct FoilWalk: View {
    let step: MissionStep
    let memory: FoilLayerMemory
    let onSolved: () -> Void
    @Environment(\.foilCommitLayer) private var commitLayer
    @State private var pedometer = CMPedometer()
    @State private var steps = 0
    @State private var counted = 0     // steps counted since this foreground stretch began
    @State private var unavailable = false
    @Environment(\.scenePhase) private var phase

    private var target: Int { FoilSpec.walkSteps(step) }

    var body: some View {
        VStack(spacing: 18) {
            FoilInstruction(text: "Walk", detail: unavailable ? "Step counting isn’t available here" : nil)
                .padding(.top, 24)
            Text("\(max(target - steps, 0))")
                .font(.system(size: 120, weight: .ultraLight).monospacedDigit())
                .engraved(depth: 2)
                .contentTransition(.numericText(countsDown: true))
                .accessibilityLabel("\(max(target - steps, 0)) steps to go")
            // Exactly one tread per step, receding toward the far print; each step carries one flat.
            Canvas { g, size in
                let n = max(target, 1)
                for i in 0..<n {
                    let f = CGFloat(i) / CGFloat(n)
                    let y = size.height * (1 - f)
                    let w = size.width * (1 - f * 0.65)
                    let x = (size.width - w) / 2
                    let rowH = size.height / CGFloat(n)
                    let flat = i < steps
                    let h: CGFloat = flat ? max(rowH * 0.18, 0.5) : max(min(rowH * 0.55, 3.5), 0.6) * (1 - f * 0.4)
                    g.fill(Path(roundedRect: CGRect(x: x, y: y - h, width: w, height: h), cornerRadius: min(h / 2, 1)),
                           with: .color(flat ? FoilInk.boneFaint.opacity(0.35) : FoilInk.bone.opacity(0.75 - Double(f) * 0.4)))
                }
            }
            .frame(height: 220)
            .padding(.horizontal, 30)
            .animation(.easeOut(duration: 0.2), value: steps)
            #if DEBUG
            if unavailable || DebugScene.active {
                Button("Simulate a step (no pedometer)") { add(1) }.font(.foil(12)).foregroundStyle(FoilInk.boneFaint)
            }
            #endif
            Spacer()
        }
        .onAppear {
            steps = Int(memory.partial ?? 0)
            if DebugScene.active, let n = DebugScene.shakeCount { steps = max(steps, n) }
            if phase == .active { start() }
        }
        .onDisappear { pedometer.stopUpdates() }
        // Only steps taken while this layer is on screen and the app is active count: leaving
        // stops the pedometer, and coming back starts a fresh count from that moment, so a
        // cumulative update can never credit time spent away.
        .onChange(of: phase) { _, p in
            if p == .active { start() } else { pedometer.stopUpdates() }
        }
    }

    private func start() {
        pedometer.stopUpdates()
        counted = 0
        guard CMPedometer.isStepCountingAvailable(), CMPedometer.authorizationStatus() != .denied,
              CMPedometer.authorizationStatus() != .restricted else { unavailable = true; return }
        let since = Date()
        pedometer.startUpdates(from: since) { data, error in
            Task { @MainActor in
                if error != nil { unavailable = true; return }
                guard phase == .active, let data, data.startDate >= since.addingTimeInterval(-1),
                      let n = Optional(data.numberOfSteps.intValue) else { return }
                add(n - counted)
            }
        }
    }

    private func add(_ n: Int) {
        guard n > 0, steps < target else { return }
        counted += n
        steps = min(steps + n, target)
        memory.save(target: nil, partial: Double(steps))
        FoilHaptics.detent()
        if steps >= target {
            pedometer.stopUpdates()
            // The last step is the release: committed now, so killing Rise during the 400 ms that
            // follow resumes on the next layer (or finishes), never on a Walk with nothing left.
            commitLayer()
            Task { try? await Task.sleep(for: .milliseconds(400)); onSolved() }
        }
    }
}

// MARK: Tap numbers in order

struct FoilOrder: View {
    let step: MissionStep
    let memory: FoilLayerMemory
    let onSolved: () -> Void
    @Environment(\.foilCommitLayer) private var commitLayer
    @State private var spots: [CGPoint] = []
    @State private var next = 1
    @State private var relaxed = false
    @State private var area: CGSize = .zero

    private var count: Int { FoilSpec.orderCount(step.difficulty) }

    var body: some View {
        VStack(spacing: 8) {
            FoilInstruction(text: "Press them in order", detail: "1 to \(count) · next \(min(next, count))")
                .padding(.top, 24)
            ZStack {
                // Numbered blisters in the field: each correct press sinks flush and stays down
                // until the last one, when the whole field relaxes together.
                FoilField(bumps: spots.enumerated().map { i, p in
                    FoilBump(center: point(p), radius: 31, height: relaxed ? 0 : (i + 1 < next ? -0.15 : 0.9))
                })
                .animation(.spring(response: 0.45, dampingFraction: 0.7), value: relaxed)
                ForEach(Array(spots.enumerated()), id: \.offset) { i, p in
                    let n = i + 1
                    Target(center: point(p), size: CGSize(width: 62, height: 62), label: "\(n)", action: { press(n) }) {
                        Text("\(n)").font(.system(size: 24, weight: .light).monospacedDigit())
                            .engraved(n < next ? FoilInk.boneFaint : FoilInk.bone)
                            .offset(y: n < next && !relaxed ? 1.5 : 0)
                    }
                }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { area = $0 }
            .padding(20)
        }
        .onAppear(perform: load)
    }

    private func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * area.width, y: p.y * area.height) }

    private func load() {
        guard spots.isEmpty else { return }
        if let t = memory.target {
            let v = t.split(separator: ";").compactMap { pair -> CGPoint? in
                let c = pair.split(separator: ",").compactMap { Double($0) }
                return c.count == 2 ? CGPoint(x: c[0], y: c[1]) : nil
            }
            if v.count == count { spots = v; next = Int(memory.partial ?? 0) + 1; return }
        }
        scatter()
        if DebugScene.held { next = count / 2 + 1 }
        memory.save(target: spots.map { String(format: "%.3f,%.3f", $0.x, $0.y) }.joined(separator: ";"), partial: 0)
    }

    /// Widely spaced blisters, scattered once (and kept for this morning).
    private func scatter() {
        var out: [CGPoint] = []
        var tries = 0
        while out.count < count, tries < 4000 {
            tries += 1
            let p = CGPoint(x: .random(in: 0.12...0.88), y: .random(in: 0.08...0.92))
            if out.allSatisfy({ hypot(($0.x - p.x) * 1.0, ($0.y - p.y) * 1.6) > 0.24 }) { out.append(p) }
        }
        while out.count < count { out.append(CGPoint(x: .random(in: 0.1...0.9), y: .random(in: 0.1...0.9))) }
        spots = out
    }

    private func press(_ n: Int) {
        guard n == next, !relaxed else {
            if n >= next { FoilHaptics.slip() }
            return
        }
        withAnimation(.easeOut(duration: 0.12)) { next += 1 }
        memory.save(target: memory.target, partial: Double(next - 1))
        FoilHaptics.tooth()
        if next > count {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.7).delay(0.15)) { relaxed = true }
            commitLayer()
            Task { try? await Task.sleep(for: .milliseconds(700)); onSolved() }
        }
    }
}

// MARK: Hold

/// One hollow in the same ruled foil, where last night's touch rests: put a thumb anywhere in it
/// and the two surfaces approach beneath it, the saved skid drawn through the material toward the
/// thumb. Lifting early (or any interruption) springs that same surface back.
struct FoilHold: View {
    let step: MissionStep
    let print: TouchPrint?
    @Binding var progress: Double
    let onSolved: () -> Void
    @State private var start: Date?
    /// Where the thumb is in the hollow (kept after an early lift, so the skid springs back from there).
    @State private var thumb: CGPoint?
    /// The surface's closure when nothing holds it: animated back to 0 on an early release.
    @State private var resting: Double = 0
    @State private var done = false
    @State private var origin: CGPoint = .zero
    @State private var area: CGSize = .zero
    @State private var frozen: Double?   // debug capture: a hold part-way through

    private var duration: Double { FoilSpec.holdSeconds(step.difficulty) }
    static let hollowRadius: CGFloat = 122

    var body: some View {
        ZStack {
            let c = hollowCenter
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: start == nil)) { ctx in
                let elapsed = frozen ?? start.map { ctx.date.timeIntervalSince($0) } ?? 0
                let held = start != nil || frozen != nil
                let f = held ? min(max(elapsed / duration, 0), 1) : resting
                ZStack {
                    FoilHoldSurface(closing: f, hollow: c, thumb: thumb ?? c, skid: restingSkid)
                    if held, let thumb {
                        // The countdown sits on the flat sheet above the hollow's far rim, over the
                        // thumb's column: never over the deforming surface.
                        Text("\(String(format: "%.1f", max(duration - elapsed, 0))) s")
                            .font(.foilMono(26, .light)).engraved()
                            .position(x: min(max(thumb.x, c.x - 90), c.x + 90), y: c.y - Self.hollowRadius - 30)
                    }
                }
                .onChange(of: elapsed) { _, e in
                    guard start != nil else { return }
                    progress = min(e / duration, 1)
                    if e >= duration, !done { finish() }
                }
            }
            Circle()
                .fill(.clear)
                .frame(width: Self.hollowRadius * 2, height: Self.hollowRadius * 2)
                .contentShape(Circle())
                .position(c)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("hold"))
                    .onChanged { v in
                        thumb = v.location
                        if start == nil, !done { resting = 0; start = Date() }
                    }
                    .onEnded { _ in release() })
                .accessibilityElement()
                .accessibilityLabel("Hollow")
                .accessibilityValue(start == nil ? "\(Int(duration)) seconds" : "holding")
                .accessibilityHint("Double-tap and keep holding for \(Int(duration)) seconds.")
                // VoiceOver: a double-tap-and-hold is a long press; the surfaces still need the full time.
                .onLongPressGesture(minimumDuration: duration, maximumDistance: 40) {
                    if !done { finish() }
                } onPressingChanged: { down in
                    if down { if start == nil, !done { thumb = thumb ?? c; start = Date() } } else { release() }
                }
            VStack {
                FoilInstruction(text: "Put a thumb in the hollow", detail: "\(Int(duration)) seconds")
                    .padding(.top, 24)
                Spacer()
            }
        }
        .coordinateSpace(.named("hold"))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { origin = $0.origin; area = $0.size }
        .onForeground { active in if !active { release() } }
        .onAppear {
            guard DebugScene.held else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                // A thumb pressed off-centre, low and to the left, part-way through.
                thumb = CGPoint(x: hollowCenter.x - 52, y: hollowCenter.y + 40)
                frozen = duration * 0.55
                progress = 0.55
            }
        }
    }

    /// The hollow: broad and central, whatever the print.
    private var hollowCenter: CGPoint { CGPoint(x: area.width / 2, y: area.height * 0.54) }

    /// Last night's skid where it rests (inside the hollow's reach), in this view's coordinates:
    /// the recorded path, ending where the finger left the glass, with its radii.
    private var restingSkid: [FoilHoldSurface.Point] {
        let screen = UIScreen.main.bounds.size
        let c = hollowCenter
        let samples = print?.samples ?? []
        guard let last = samples.last else {
            // No print kept: a short neutral skid.
            return [FoilHoldSurface.Point(at: CGPoint(x: c.x + 54, y: c.y - 30), radius: 20),
                    FoilHoldSurface.Point(at: CGPoint(x: c.x + 40, y: c.y - 24), radius: 18)]
        }
        let anchor = CGPoint(x: last.x * screen.width - origin.x, y: last.y * screen.height - origin.y)
        let d = hypot(anchor.x - c.x, anchor.y - c.y)
        let k = d > 70 ? 70 / d : 1
        let end = CGPoint(x: c.x + (anchor.x - c.x) * k, y: c.y + (anchor.y - c.y) * k)
        var pts = samples.map { s in
            FoilHoldSurface.Point(at: CGPoint(x: end.x + (s.x - last.x) * screen.width, y: end.y + (s.y - last.y) * screen.height),
                                  radius: CGFloat(min(max(s.radius, 10), 30)))
        }
        // A long skid is shortened to fit the hollow, keeping its direction.
        let length = zip(pts, pts.dropFirst()).reduce(CGFloat(0)) { $0 + hypot($1.1.at.x - $1.0.at.x, $1.1.at.y - $1.0.at.y) }
        if length > 70 {
            let s = 70 / length
            pts = pts.map { FoilHoldSurface.Point(at: CGPoint(x: end.x + ($0.at.x - end.x) * s, y: end.y + ($0.at.y - end.y) * s), radius: $0.radius) }
        }
        return pts.count == 1 ? pts + [FoilHoldSurface.Point(at: CGPoint(x: end.x - 6, y: end.y + 4), radius: pts[0].radius)] : pts
    }

    private func release() {
        guard !done, start != nil else { return }
        // Released early: the same surface springs back from where it had closed to.
        resting = progress
        start = nil
        withAnimation(.spring(response: 0.38, dampingFraction: 0.5)) { resting = 0; progress = 0 }
    }

    private func finish() {
        done = true
        start = nil
        resting = 1
        FoilHaptics.knock()   // the two surfaces meet with a soft knock
        onSolved()
    }
}

/// The hollow's material: one ruled surface with the hollow pressed into it, the saved skid as a
/// groove drawn toward the thumb by `closing`, and the thumb's own pressure. Animatable, so an early
/// release springs the surface itself back.
struct FoilHoldSurface: View, Animatable {
    struct Point: Equatable {
        var at: CGPoint
        var radius: CGFloat
    }
    var closing: Double
    let hollow: CGPoint
    let thumb: CGPoint
    let skid: [Point]

    var animatableData: Double {
        get { closing }
        set { closing = newValue }
    }

    var body: some View {
        FoilField(bumps: Self.bumps(closing: closing, hollow: hollow, thumb: thumb, skid: skid))
    }

    /// The skid's end carried toward the thumb as the surfaces close.
    static func skidPoints(closing: Double, thumb: CGPoint, skid: [Point]) -> [Point] {
        guard let end = skid.last?.at else { return skid }
        let f = CGFloat(min(max(closing, 0), 1))
        let d = CGVector(dx: (thumb.x - end.x) * f, dy: (thumb.y - end.y) * f)
        return skid.map { Point(at: CGPoint(x: $0.at.x + d.dx, y: $0.at.y + d.dy), radius: $0.radius) }
    }

    /// Where the one hollow's floor sits: pulled toward the thumb as the surfaces close (the same
    /// surface deforms; there is no second ripple under the thumb).
    static func floor(closing: Double, hollow: CGPoint, thumb: CGPoint) -> CGPoint {
        let f = CGFloat(min(max(closing, 0), 1)) * 0.45
        return CGPoint(x: hollow.x + (thumb.x - hollow.x) * f, y: hollow.y + (thumb.y - hollow.y) * f)
    }

    static func bumps(closing: Double, hollow: CGPoint, thumb: CGPoint, skid: [Point]) -> [FoilBump] {
        let f = CGFloat(min(max(closing, 0), 1))
        var out = [FoilBump(center: floor(closing: closing, hollow: hollow, thumb: thumb), radius: FoilHold.hollowRadius,
                            height: -(0.55 + 0.35 * f), rim: false)]
        let pts = skidPoints(closing: closing, thumb: thumb, skid: skid)
        // Last night's skid is not a groove of its own: the two or three rules nearest it carry its
        // direction as a bend and a glint, toward the thumb as the faces close.
        for (a, b) in zip(pts, pts.dropFirst()) {
            out.append(FoilBump(center: a.at, radius: max(a.radius * 0.6, 8), height: -(0.55 + 0.45 * f),
                                skid: CGVector(dx: b.at.x - a.at.x, dy: b.at.y - a.at.y), rim: false, carried: true))
        }
        return out
    }
}

/// Last night's print as a whorl of pressed rings; it tightens as the surfaces close.
struct FoilOldPrint: View {
    let radius: CGFloat
    let closing: Double

    var body: some View {
        Canvas { g, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            for i in 0..<6 {
                let r = radius * (0.35 + CGFloat(i) * 0.24) * (1 - 0.2 * closing)
                let rect = CGRect(x: c.x - r * 1.1, y: c.y - r, width: r * 2.2, height: r * 2)
                g.stroke(Path(ellipseIn: rect), with: .color(FoilInk.bone.opacity(0.18 + 0.32 * closing)), lineWidth: 1)
            }
        }
        .frame(width: radius * 4, height: radius * 4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: Photo

struct FoilPhoto: View {
    let step: MissionStep
    let photoID: String
    let onSolved: () -> Void
    @Environment(\.foilCommitLayer) private var commitLayer
    @State private var camera = CameraModel()
    @State private var checking = false
    /// The contour has slid onto the frozen frame.
    @State private var aligned = false
    /// Said only once the contour sits in register.
    @State private var registered = false
    @State private var miss: Double?
    /// The last accepted frame could not be registered against the reference.
    @State private var unmeasured = false
    /// The reference, upright and cropped exactly as the opening shows it, and its edges.
    @State private var referenceCrop: CGImage?
    @State private var contour: UIImage?
    /// The accepted camera frame, upright and cropped exactly as the opening shows it.
    @State private var frozen: UIImage?
    /// Where the reference sits on the frozen frame (fraction of the opening).
    @State private var shift: CGSize = .zero
    @State private var box: CGSize = CGSize(width: 350, height: 380)
    /// The camera looks out only while Rise is in front; a capture from an earlier session is void.
    @State private var gate = FoilForegroundGate()
    /// The opening is on screen (between its appearing and disappearing).
    @State private var shown = false
    /// Whether the opening is on screen with nothing presented over it, asked this instant: a cover
    /// revokes its capture like leaving the foreground, and it is asked again right before release.
    @State private var watch = FoilCaptureWatch()
    /// The match is recorded (the layer committed): the remaining steps finish on uncover.
    @State private var committed = false

    var body: some View {
        VStack(spacing: 16) {
            FoilInstruction(text: registered ? "Registered" : "Frame the same place",
                            detail: registered ? nil : (unmeasured ? "Couldn't line it up · frame it again"
                                : (miss.map { "Not yet · \(Int($0 * 100))% alike" } ?? "Press the opening to sample it")))
                .padding(.top, 20)
            ZStack {
                if let frozen {
                    // Already cropped to the opening's aspect: drawn 1:1 with the contour.
                    Image(uiImage: frozen).resizable().frame(width: box.width, height: box.height)
                        .saturation(0.25)
                } else {
                    FoilCameraFeed(camera: camera)
                }
                if let contour {
                    // The reference's edges, in the same upright, cropped coordinates as the frame:
                    // faint while framing, then they slide onto the frozen frame by the measured shift.
                    Image(uiImage: contour).renderingMode(.template).resizable()
                        .frame(width: box.width, height: box.height)
                        .foregroundStyle(registered ? FoilInk.bone : FoilInk.amber)
                        .shadow(color: .black, radius: 0, x: 0.8, y: 0.8)
                        .opacity(frozen != nil ? 0.95 : 0.4)
                        .offset(x: aligned ? shift.width * box.width : 0, y: aligned ? shift.height * box.height : 0)
                }
                if checking { Text("sampling…").font(.foil(13)).engraved() }
            }
            .frame(maxWidth: .infinity)
            .background(FoilCoverProbe(watch: watch) { covered in cover(covered) })
            .onGeometryChange(for: CGSize.self) { $0.size } action: { box = $0 }
            .frame(height: 380)
            .clipShape(.rect(cornerRadius: 26))
            .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(.black.opacity(0.8), lineWidth: 6))
            .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(FoilInk.bone.opacity(registered ? 0.45 : 0.15), lineWidth: 1))
            .padding(.horizontal, 20)
            .onTapGesture { sample() }
            .accessibilityElement()
            .accessibilityLabel("Photo opening")
            .accessibilityValue(registered ? "Registered" : "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { sample() }
            Spacer()
        }
        .onAppear {
            // Shown again (or for the first time): a new session, so nothing begun before counts.
            shown = true
            Self.opening(appeared: true, gate: &gate)
            camera.start()
        }
        .task(id: Int(box.width.rounded())) {
            // The reference as the opening shows it (its aspect-fill crop), and its contour.
            guard box.width > 1, let ref = reference, let up = FoilPhotoFrame.upright(ref),
                  let crop = FoilPhotoFrame.crop(up, toAspect: box.width / box.height) else { return }
            referenceCrop = crop
            contour = await FoilPhotoFrame.contour(crop)
            // Debug: the accepted frame is the stand-in view taken a little off from the reference
            // (a hand never frames twice the same), so the registration has something to measure.
            if DebugScene.held, frozen == nil { await accept(Self.standIn(dx: 14, dy: -10)) }
        }
        .onDisappear {
            // The opening is gone: the camera stops AND a capture or measurement still in flight
            // can no longer be accepted, committed or released.
            shown = false
            Self.opening(appeared: false, gate: &gate)
            camera.stop()
            checking = false
        }
        // Locking the phone need not remove this view: the camera stops with the foreground, and
        // a frame or measurement that arrives after that is rejected.
        .onForeground { active in
            if active {
                // Back in front, the camera returns only to an opening still shown and uncovered.
                guard !gate.active, shown, watch.uncovered else { return }
                gate.enter()
                if FoilPhotoRun.restartsCamera(frozen: frozen != nil, registered: registered, committed: committed) { camera.start() }
            } else {
                gate.leave()
                camera.stop()
                checking = false
                if FoilPhotoRun.clearsFrameOnCover(registered: registered, committed: committed) { frozen = nil; aligned = false }
            }
        }
    }

    /// Something presented over the opening (or taken off it): covered, its session ends exactly
    /// as when Rise leaves the foreground, so a frame or measurement in flight is void; shown again,
    /// the opening looks out afresh.
    private func cover(_ covered: Bool) {
        if covered {
            guard gate.active else { return }
            gate.leave()
            camera.stop()
            checking = false
            if FoilPhotoRun.clearsFrameOnCover(registered: registered, committed: committed) { frozen = nil; aligned = false }
        } else {
            guard shown, !gate.active, UIApplication.shared.applicationState == .active else { return }
            gate.enter()
            if FoilPhotoRun.restartsCamera(frozen: frozen != nil, registered: registered, committed: committed) { camera.start() }
        }
    }

    private func sample() {
        guard !checking, FoilPhotoRun.maySample(registered: registered, committed: committed), gate.active, watch.uncovered else { return }
        checking = true
        let token = gate.session
        camera.capture { image in
            Task { @MainActor in
                // Taken before Rise left the foreground: void.
                guard gate.accepts(token) else { return }
                defer { checking = false }
                #if DEBUG
                if DebugScene.fakeCamera { await accept(image ?? Self.standIn(dx: 14, dy: -10), token: token); return }
                #endif
                guard let image, let d = await PhotoStore.distance(from: photoID, to: image) else { FoilHaptics.slip(); return }
                guard gate.accepts(token) else { return }
                if d <= FoilSpec.photoTolerance(step.difficulty) { await accept(image, token: token) } else {
                    miss = Double(max(0, min(1, 1 - d / 1.2)))
                    FoilHaptics.slip()
                }
            }
        }
    }

    /// The saved reference (the simulator's stand-in view when there is no camera).
    private var reference: UIImage? {
        PhotoStore.thumbnail(photoID) ?? (DebugScene.fakeCamera ? Self.standIn() : nil)
    }

    /// Freeze the accepted frame (upright, cropped as shown), measure where the reference sits on
    /// it in those same coordinates, slide the contour into register, and only then say so.
    private func accept(_ image: UIImage, token: Int? = nil) async {
        let token = token ?? gate.session
        guard gate.accepts(token) else { return }
        camera.stop()
        guard let up = FoilPhotoFrame.upright(image), let crop = FoilPhotoFrame.crop(up, toAspect: box.width / box.height) else { return }
        frozen = UIImage(cgImage: crop)
        // "Registered" is said only for a measured registration: a frame Vision cannot register
        // against the reference (or one off by more than the opening can show) is a miss, and the
        // opening looks out again.
        let measured: CGSize? = await {
            guard let ref = referenceCrop else { return nil }
            return await FoilPhotoFrame.offset(reference: ref, frame: crop)
        }()
        // Measured after Rise left the foreground: void; the opening looks out again on return.
        guard gate.accepts(token) else { frozen = nil; return }
        guard case .registered(let offset) = FoilPhotoFrame.registration(measured) else {
            frozen = nil
            aligned = false
            miss = nil
            unmeasured = true
            FoilHaptics.slip()
            camera.start()
            return
        }
        unmeasured = false
        shift = offset
        let w = watch
        for step in Self.afterRegistration(held: DebugScene.held) {
            switch step {
            case .commit: break
            case .align: try? await Task.sleep(for: .milliseconds(250))
            case .announce: try? await Task.sleep(for: .milliseconds(600))
            case .release: try? await Task.sleep(for: .milliseconds(900))
            }
            // Asked immediately before each step: before the commit, a cover or lost foreground
            // voids the match; once committed, a cover only pauses here (nothing moves and no
            // haptic behind it) and uncovering carries on, so the release happens exactly once;
            // dismissed, nothing more happens.
            while true {
                let d = FoilPhotoRun.decide(step, committed: committed, gateAccepts: gate.accepts(token), dismissed: w.dismissed,
                                            foreground: UIApplication.shared.applicationState == .active, uncovered: w.uncovered)
                if d == .release { break }
                if d == .abandon { return }
                try? await Task.sleep(for: .milliseconds(50))
            }
            switch step {
            case .commit:
                commitLayer()
                committed = true
            case .align:
                withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { aligned = true }
            case .announce:
                withAnimation(.easeOut(duration: 0.2)) { registered = true }
                FoilHaptics.knock()
            case .release:
                onSolved()
            }
        }
    }

    enum AfterRegistration: Equatable { case commit, align, announce, release }

    /// The opening appearing or disappearing. Disappearing ends its session, so a frame captured,
    /// compared or measured for it is void when it arrives; appearing starts a fresh one.
    static func opening(appeared: Bool, gate: inout FoilForegroundGate) {
        if appeared { gate.enter() } else { gate.leave() }
    }

    /// Registration succeeded: the layer (the whole morning, when it is the last) is committed
    /// first, before the contour slides into register, so a kill during the alignment loses
    /// nothing. A held capture frame commits nothing and never releases.
    static func afterRegistration(held: Bool) -> [AfterRegistration] {
        held ? [.align, .announce] : [.commit, .align, .announce, .release]
    }

    static func standIn(dx: CGFloat = 0, dy: CGFloat = 0) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 300, height: 380)).image { ctx in
            UIColor(white: 0.12, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 380))
            UIColor(white: 0.24, alpha: 1).setFill(); ctx.cgContext.fillEllipse(in: CGRect(x: 90 + dx, y: 150 + dy, width: 120, height: 130))
            UIColor(white: 0.18, alpha: 1).setFill(); ctx.fill(CGRect(x: 40 + dx, y: 60 + dy, width: 60, height: 70))
            UIColor(white: 0.08, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 300 + dy, width: 300, height: 80))
        }
    }
}

/// One coordinate system for the Photo layer: every image is made upright (its orientation applied)
/// and cropped exactly as the opening's aspect fill shows it, before it is compared, registered
/// or drawn. Offsets are fractions of that crop, x right and y down.
enum FoilPhotoFrame {
    /// The image with its orientation applied, at most `maxSide` pixels.
    nonisolated static func upright(_ image: UIImage, maxSide: CGFloat = 1024) -> CGImage? {
        let px = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let k = min(1, maxSide / max(px.width, px.height, 1))
        let size = CGSize(width: (px.width * k).rounded(), height: (px.height * k).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }

    /// The centred crop an aspect-fill of `aspect` (width / height) shows.
    nonisolated static func crop(_ cg: CGImage, toAspect aspect: CGFloat) -> CGImage? {
        guard aspect > 0 else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let rect: CGRect = w / h > aspect
            ? CGRect(x: ((w - h * aspect) / 2).rounded(), y: 0, width: (h * aspect).rounded(), height: h)
            : CGRect(x: 0, y: ((h - w / aspect) / 2).rounded(), width: w, height: (w / aspect).rounded())
        return cg.cropping(to: rect)
    }

    /// Where the reference's content sits on the frame: the translation (fraction of the crop,
    /// x right, y down) that carries the reference's features onto the frame's.
    static func offset(reference: CGImage, frame: CGImage) async -> CGSize? {
        await Task.detached {
            let request = VNTranslationalImageRegistrationRequest(targetedCGImage: reference, orientation: .up)
            try? VNImageRequestHandler(cgImage: frame, orientation: .up).perform([request])
            guard let t = (request.results?.first as? VNImageTranslationAlignmentObservation)?.alignmentTransform else { return nil }
            // Vision gives the translation in pixels with y up; flipped to y down, as a fraction of the crop,
            // it is where the reference's features land on the frame.
            let w = CGFloat(frame.width), h = CGFloat(frame.height)
            return CGSize(width: FoilPhotoFrame.sign.x * t.tx / w, height: FoilPhotoFrame.sign.y * t.ty / h)
        }.value
    }

    enum Registration: Equatable { case registered(CGSize), unmeasured }
    /// The largest displacement the opening can show and still be the same place.
    nonisolated static let maxShift: CGFloat = 0.25

    /// Only a measured, plausible displacement registers. No measurement is never "no displacement".
    nonisolated static func registration(_ measured: CGSize?) -> Registration {
        guard let m = measured, m.width.isFinite, m.height.isFinite,
              abs(m.width) <= maxShift, abs(m.height) <= maxShift else { return .unmeasured }
        return .registered(m)
    }
    /// Vision's alignment convention, pinned by the stand-in fixture test.
    nonisolated static let sign = CGPoint(x: 1, y: -1)

    /// A faint edge contour of an (upright, cropped) image, as an alpha mask the same size.
    static func contour(_ cg: CGImage) async -> UIImage? {
        await Task.detached {
            let ci = CIImage(cgImage: cg)
            let context = CIContext(options: [.workingColorSpace: NSNull()])
            let edges = CIFilter.edges()
            edges.inputImage = ci
            edges.intensity = 1
            let thick = CIFilter.morphologyMaximum()
            thick.inputImage = edges.outputImage
            thick.radius = Float(max(ci.extent.width / 300, 1.5))
            // The crop's own border is not an edge of the place: a margin around it is dropped (so
            // it neither shows a frame nor dominates the gain), and the rest fades in from it.
            let margin = max(ci.extent.width, ci.extent.height) * 0.035 + CGFloat(thick.radius) * 2
            guard let raw = thick.outputImage?.cropped(to: ci.extent.insetBy(dx: margin, dy: margin)) else { return nil }
            // Compressed (square root) before it is normalised to the strongest edge, so a
            // low-contrast shape (a dark square on a dark wall) keeps a visible edge beside a bright one.
            let compress = CIFilter.gammaAdjust()
            compress.inputImage = raw
            compress.power = 0.5
            guard let thickOut = compress.outputImage?.cropped(to: raw.extent) else { return nil }
            let peak = CIFilter.areaMaximum()
            peak.inputImage = thickOut
            peak.extent = ci.extent
            var px = [UInt8](repeating: 0, count: 4)
            if let p = peak.outputImage {
                context.render(p, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            }
            let m = max(Float(max(px[0], px[1], px[2])) / 255, 0.004)
            let gain = CIFilter.colorMatrix()
            gain.inputImage = thickOut
            let k = CGFloat(1.4 / m)
            gain.rVector = CIVector(x: k, y: 0, z: 0, w: 0)
            gain.gVector = CIVector(x: 0, y: k, z: 0, w: 0)
            gain.bVector = CIVector(x: 0, y: 0, z: k, w: 0)
            gain.biasVector = CIVector(x: -0.25, y: -0.25, z: -0.25, w: 0)
            let mask = CIFilter.maskToAlpha()
            mask.inputImage = gain.outputImage?.applyingFilter("CIColorClamp")
            guard let out = mask.outputImage, let made = context.createCGImage(out, from: ci.extent) else { return nil }
            return UIImage(cgImage: made)
        }.value
    }
}

/// The live camera seen through an opening in the foil.
struct FoilCameraFeed: View {
    let camera: CameraModel
    var body: some View {
        if DebugScene.fakeCamera || AVCaptureDevice.default(for: .video) == nil {
            // Simulator stand-in: a dim kitchen counter and kettle.
            ZStack {
                LinearGradient(colors: [Color(white: 0.16), Color(white: 0.06)], startPoint: .top, endPoint: .bottom)
                Ellipse().fill(Color(white: 0.22)).frame(width: 120, height: 130).offset(y: 30)
                Capsule().fill(Color(white: 0.2)).frame(width: 60, height: 12).offset(x: 70, y: 0)
                Rectangle().fill(Color(white: 0.1)).frame(height: 80).offset(y: 150)
            }
        } else {
            FoilPreviewLayer(session: camera.session)
        }
    }
}

struct FoilPreviewLayer: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> View {
        let v = View()
        v.preview.session = session
        v.preview.videoGravity = .resizeAspectFill
        return v
    }
    func updateUIView(_ view: View, context: Context) {}
    final class View: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

// MARK: Scan

/// A code seen by the scanner: its payload and symbology, and the modules as the camera saw them
/// (nil until they are read).
struct FoilCode: Equatable {
    var payload: String
    var symbology: VNBarcodeSymbology
    var observed: FoilSymbol.Modules? = nil

    /// The same code (whatever geometry has been read for it so far).
    func sameCode(as other: FoilCode?) -> Bool { other.map { $0.payload == payload && $0.symbology == symbology } ?? false }

    #if DEBUG
    /// The simulator's stand-in code, observed the way a camera would: a QR symbol is drawn, then
    /// Vision reads it back and its modules come from what Vision decoded.
    static func standIn(_ payload: String = "RISE-STAND-IN") -> FoilCode? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(payload.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        let request = VNDetectBarcodesRequest()
        try? VNImageRequestHandler(cgImage: cg, orientation: .up).perform([request])
        if let o = request.results?.first, let p = o.payloadStringValue {
            return FoilCode(payload: p, symbology: o.symbology, observed: FoilSymbol.observed(o, in: cg))
        }
        // No detector in this runtime: the drawn symbol itself is what is in view.
        return FoilCode(payload: payload, symbology: .qr, observed: FoilSymbol.grid(cg, moduleSize: 12))
    }

    /// A linear stand-in (a Code 128 label), its bars sampled from the rendered image the way a
    /// still from the camera is read: observed, not regenerated.
    static func linearStandIn(_ payload: String = "RISE-0643") -> FoilCode? {
        let f = CIFilter.code128BarcodeGenerator()
        f.message = Data(payload.utf8)
        f.quietSpace = 10
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 4, y: 60)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        let request = VNDetectBarcodesRequest()
        try? VNImageRequestHandler(cgImage: cg, orientation: .up).perform([request])
        if let o = request.results?.first, let p = o.payloadStringValue, let m = FoilSymbol.observed(o, in: cg) {
            return FoilCode(payload: p, symbology: o.symbology, observed: m)
        }
        // No detector: sample straight across the drawn bars.
        let y = CGFloat(cg.height) / 2
        return FoilSymbol.sampleBars(cg, from: CGPoint(x: 0, y: y), to: CGPoint(x: CGFloat(cg.width - 1), y: y))
            .map { FoilCode(payload: payload, symbology: .code128, observed: .bars($0)) }
    }

    /// The stand-in for a capture: "bars" a linear code, anything else the QR.
    static func standIn(kind: String) -> FoilCode? { kind == "bars" ? linearStandIn() : standIn() }
    #endif
}

extension AlarmConfig {
    /// The code this alarm requires (nil: any readable code), with its observed modules.
    var registeredCode: FoilCode? {
        guard let p = scanPayload else { return nil }
        return FoilCode(payload: p, symbology: VNBarcodeSymbology(rawValue: scanSymbology ?? VNBarcodeSymbology.qr.rawValue),
                        observed: scanModules.flatMap(FoilSymbol.Modules.init(encoded:)))
    }

    /// Requires exactly this code from now on, keeping the modules as observed (nil: any code).
    mutating func register(_ code: FoilCode?) {
        scanPayload = code?.payload
        scanSymbology = code?.symbology.rawValue
        scanModules = code?.observed?.encoded
    }

    /// The code Scan layer `index` requires (nil: any readable code): its own registration, or the
    /// alarm-wide one an older chain still carries.
    func registeredCode(at index: Int) -> FoilCode? {
        guard missions.indices.contains(index), missions[index].scanOwn else { return registeredCode }
        let s = missions[index]
        guard let p = s.scanPayload else { return nil }
        return FoilCode(payload: p, symbology: VNBarcodeSymbology(rawValue: s.scanSymbology ?? VNBarcodeSymbology.qr.rawValue),
                        observed: s.scanModules.flatMap(FoilSymbol.Modules.init(encoded:)))
    }

    /// Registers `code` on Scan layer `index` only: every other Scan layer keeps the code it
    /// requires now (an older alarm-wide code is first written onto each of them), so editing a
    /// second Scan never replaces the first. The alarm-wide fields mirror the first Scan layer for
    /// older readers.
    mutating func register(_ code: FoilCode?, at index: Int) {
        guard missions.indices.contains(index) else { return }
        for j in missions.indices where j != index && missions[j].kind == .scan && !missions[j].scanOwn {
            let inherited = registeredCode
            missions[j].scanOwn = true
            missions[j].scanPayload = inherited?.payload
            missions[j].scanSymbology = inherited?.symbology.rawValue
            missions[j].scanModules = inherited?.observed?.encoded
        }
        missions[index].scanOwn = true
        missions[index].scanPayload = code?.payload
        missions[index].scanSymbology = code?.symbology.rawValue
        missions[index].scanModules = code?.observed?.encoded
        let first = missions.firstIndex { $0.kind == .scan }.flatMap { registeredCode(at: $0) }
        register(first)
    }
}

/// VisionKit scanner that reports the code currently in view (added, updated, removed), with
/// its modules read from what the camera saw: a 2-D symbol's decoded codewords (version, mask and
/// error correction as observed), a linear symbol's bars sampled from a still of it.
struct FoilScanner: UIViewControllerRepresentable {
    let onValue: (FoilCode?) -> Void
    /// A late reading of a code (its bars read from a still): only refines a code still in view.
    var onLate: ((FoilCode) -> Void)? = nil
    /// The host's word that this opening is the one shown (not covered, replaced or dismissed).
    var visible: Bool = true
    /// Asked synchronously by the host before it releases or saves anything: whether this opening
    /// owns capture right now (never a cached answer).
    var watch: FoilCaptureWatch? = nil
    static var isAvailable: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let s = DataScannerViewController(recognizedDataTypes: [.barcode()], qualityLevel: .balanced,
                                          recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: true,
                                          isHighlightingEnabled: false)
        s.delegate = context.coordinator
        context.coordinator.attach(s, visible: visible)
        return s
    }
    func updateUIViewController(_ c: DataScannerViewController, context: Context) {
        // The host's callbacks carry what owns the camera now (its claim): renewed on every update,
        // so an opening that comes back writes under its new claim, not the one it was made with.
        context.coordinator.renew(onValue: onValue, onLate: onLate)
        context.coordinator.setVisible(visible)
    }
    static func dismantleUIViewController(_ c: DataScannerViewController, coordinator: Coordinator) { coordinator.detach() }
    func makeCoordinator() -> Coordinator { Coordinator(onValue: onValue, onLate: onLate, watch: watch ?? FoilCaptureWatch()) }

    /// Whether `view` is really on screen: in a window, not hidden, and inside the topmost presented
    /// controller's view. A sheet or cover presented over it means it is covered, even though it is
    /// still in a window.
    static func onTop(_ view: UIView?) -> Bool {
        guard let v = view, let w = v.window, !w.isHidden else { return false }
        var a: UIView? = v
        while let u = a {
            if u.isHidden || u.alpha < 0.01 { return false }
            a = u.superview
        }
        var top = w.rootViewController
        while let p = top?.presentedViewController, !p.isBeingDismissed { top = p }
        guard let topView = top?.view else { return false }
        return v.isDescendant(of: topView)
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private(set) var onValue: (FoilCode?) -> Void
        private(set) var onLate: ((FoilCode) -> Void)?
        /// The code in view in this one uninterrupted sighting, and the bars read for it. Any break
        /// (the code leaves view, another code, the opening covered, the app in the background)
        /// ends the sighting and its bars with it.
        private var sighting = FoilSighting()
        private var gate = FoilForegroundGate()
        private var observers: [NSObjectProtocol] = []
        /// The scanner itself, started only while its opening owns capture.
        private weak var scanner: DataScannerViewController?
        private var lifecycle = FoilCaptureLifecycle()
        /// Whether the opening owns capture, asked afresh every time (never cached).
        let watch: FoilCaptureWatch
        /// While attached: every display frame re-checks that nothing has been presented over the
        /// opening, so a cover stops the camera within a frame (Easy Scan completes in 0.3 s).
        private var frames: CADisplayLink?
        init(onValue: @escaping (FoilCode?) -> Void, onLate: ((FoilCode) -> Void)?, watch: FoilCaptureWatch) {
            self.onValue = onValue; self.onLate = onLate; self.watch = watch
            super.init()
            let c = NotificationCenter.default
            observers = [
                c.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.leaveForeground() }
                },
                c.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.leaveForeground() }
                },
                c.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.enterForeground() }
                },
            ]
        }

        func attach(_ s: DataScannerViewController, visible: Bool) {
            scanner = s
            watch.attach(s.view, hostVisible: visible)
            // Not yet in a window when made: it starts on the first frame it is on screen, and stops
            // on the first frame anything covers it.
            let link = CADisplayLink(target: FoilFrameTick { [weak self] in self?.refresh() }, selector: #selector(FoilFrameTick.tick))
            link.add(to: .main, forMode: .common)
            frames = link
        }

        func detach() {
            frames?.invalidate(); frames = nil
            watch.detach()
            revoke()
            apply(lifecycle.show(false))
            scanner = nil
        }

        /// The host's latest callbacks (and with them its latest claim on the camera).
        func renew(onValue: @escaping (FoilCode?) -> Void, onLate: ((FoilCode) -> Void)?) {
            self.onValue = onValue; self.onLate = onLate
        }

        func setVisible(_ v: Bool) {
            guard v != watch.hostVisible else { return }
            // The host's word takes effect now, before any further report.
            watch.setHost(v)
            refresh()
        }

        /// The opening owns capture only while the host shows it and nothing covers it. Losing it
        /// ends the sighting (so a return needs a fresh dwell); regaining it restarts the camera.
        private func refresh() {
            let owns = watch.owns
            if !owns, lifecycle.visible { revoke() }
            apply(lifecycle.show(owns))
        }

        private func enterForeground() {
            gate.enter()
            apply(lifecycle.setForeground(true))
            // Restarted only if this opening is still the one shown.
            refresh()
        }

        private func apply(_ a: FoilCaptureLifecycle.Action) {
            switch a {
            case .start: try? scanner?.startScanning()
            case .stop: scanner?.stopScanning()
            case .none: break
            }
        }
        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        /// Capture revoked: whatever was in view is forgotten, stills in flight are void, and the
        /// next sighting starts from nothing (its own dwell, its own bars).
        private func revoke() {
            sighting.revoke()
            onValue(nil)
        }

        private func leaveForeground() {
            // The camera itself stops, not only its reports.
            apply(lifecycle.setForeground(false))
            gate.leave()
            revoke()
        }

        /// Reports count only from the opening that owns capture now.
        /// Asked afresh (is anything presented over it this instant?), not from the last frame's answer.
        private var owns: Bool { gate.active && lifecycle.running && watch.owns }

        private func report(_ all: [RecognizedItem], in s: DataScannerViewController) {
            guard owns else { refresh(); return }
            let seen = all.compactMap { item -> (FoilCode, VNBarcodeObservation, UUID, [CGPoint])? in
                if case .barcode(let b) = item, let p = b.payloadStringValue {
                    let q = item.bounds
                    return (FoilCode(payload: p, symbology: b.observation.symbology), b.observation, item.id,
                            [q.topLeft, q.topRight, q.bottomRight, q.bottomLeft])
                }
                return nil
            }.first
            guard var (code, observation, track, at) = seen else {
                sighting.see(nil)
                onValue(nil)
                return
            }
            // The physical code: VisionKit keeps one id per tracked item, so a second code with the
            // same value (or the same one lost and found again) is a new sighting with its own bars.
            sighting.see(code, track: track)
            // Bars only from this sighting: the live frame's, or a still read while it lasts.
            code.observed = FoilSymbol.observed(observation, in: nil) ?? sighting.bars
            onValue(code)
            guard code.observed == nil, let asked = sighting.beginReading() else { return }
            let session = gate.session
            let viewSize = s.view.bounds.size
            Task { @MainActor in
                defer { sighting.endReading(asked) }
                guard let still = try? await s.capturePhoto() else { return }
                // Ownership before decoding: the same opening, foreground session and sighting.
                guard owns, gate.session == session, sighting.current(asked) else { return }
                guard let cg = FoilPhotoFrame.upright(still, maxSide: 2048) else { return }
                let request = VNDetectBarcodesRequest()
                try? VNImageRequestHandler(cgImage: cg, orientation: .up).perform([request])
                // The bars of the code being tracked, found where it was tracked: a neighbouring code
                // with the same value is never taken for it.
                let results = request.results ?? []
                // Only a code lying on the tracked label's own footprint, and only one: otherwise the
                // label is not identified in this still and the opening keeps looking.
                guard let footprint = FoilStillMatch.stillRect(at, view: viewSize, still: CGSize(width: cg.width, height: cg.height)),
                      let i = FoilStillMatch.pick(results.map { .init(payload: $0.payloadStringValue, symbology: $0.symbology,
                                                                      bounds: FoilStillMatch.bounds(of: $0)) },
                                                  payload: code.payload, symbology: code.symbology, footprint: footprint),
                      let m = FoilSymbol.observed(results[i], in: cg) else { return }
                // And again before keeping it: still this sighting of this code.
                guard owns, gate.session == session, sighting.store(m, asked: asked) else { return }
                var updated = code
                updated.observed = m
                if let onLate { onLate(updated) } else { onValue(updated) }
            }
        }
        func dataScanner(_ s: DataScannerViewController, didAdd a: [RecognizedItem], allItems: [RecognizedItem]) { report(allItems, in: s) }
        func dataScanner(_ s: DataScannerViewController, didUpdate u: [RecognizedItem], allItems: [RecognizedItem]) { report(allItems, in: s) }
        func dataScanner(_ s: DataScannerViewController, didRemove r: [RecognizedItem], allItems: [RecognizedItem]) { report(allItems, in: s) }
    }
}

/// Whether one camera opening owns capture right now. Asked synchronously, never cached: the host
/// asks before decoding, before saving and before releasing a layer, and every display frame asks,
/// so a sheet presented over the opening revokes capture at once, not on a later poll.
@MainActor
final class FoilCaptureWatch {
    private weak var view: UIView?
    private var attached = false
    private(set) var hostVisible = true

    /// The opening has been dismissed (its view taken down): nothing it began may be saved or released.
    private(set) var dismissed = false

    func attach(_ v: UIView?, hostVisible: Bool) { view = v; attached = true; dismissed = false; self.hostVisible = hostVisible }
    func detach() { view = nil; attached = false; dismissed = true }
    func setHost(_ v: Bool) { hostVisible = v }

    /// The host shows it AND it is on screen with nothing presented over it, this instant.
    var owns: Bool { attached && FoilCaptureOwnership.owns(hostVisible: hostVisible, onTop: FoilScanner.onTop(view)) }

    /// The opening is on screen with nothing presented over it, this instant (whatever the host
    /// says about its camera: a finished opening stops looking but may still be released).
    var uncovered: Bool { attached && FoilScanner.onTop(view) }

    /// Waits until the opening may release its layer, asked again immediately before releasing:
    /// true once it is uncovered with Rise in front, false if it is dismissed first.
    func awaitRelease() async -> Bool {
        while true {
            let foreground = UIApplication.shared.applicationState == .active
            switch FoilReleaseGate.decide(dismissed: dismissed, foreground: foreground, uncovered: uncovered) {
            case .release: return true
            case .abandon: return false
            case .wait: try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}

/// A registered Photo's remaining steps, decided immediately before each one. Until the layer is
/// committed, a step belongs to the capture that found the match (its foreground session): a cover
/// or a lost foreground voids it. Once committed the match is recorded, so a cover only pauses the
/// remaining steps (no motion and no haptic behind it) and uncovering finishes them, the release
/// exactly once; a dismissed opening finishes nothing. Pure, so it can be tested.
enum FoilPhotoRun {
    static func decide(_ step: FoilPhoto.AfterRegistration, committed: Bool, gateAccepts: Bool,
                       dismissed: Bool, foreground: Bool, uncovered: Bool) -> FoilReleaseGate.Decision {
        guard committed else { return gateAccepts ? .release : .abandon }
        return FoilReleaseGate.decide(dismissed: dismissed, foreground: foreground, uncovered: uncovered)
    }

    /// A cover drops the accepted frame only while nothing has been committed from it.
    static func clearsFrameOnCover(registered: Bool, committed: Bool) -> Bool { !registered && !committed }

    /// Shown again, the camera looks out only for a layer not yet matched: a committed layer is
    /// never asked for its photo again.
    static func restartsCamera(frozen: Bool, registered: Bool, committed: Bool) -> Bool {
        !frozen && !registered && !committed
    }

    /// A touch samples only an opening still looking for its match.
    static func maySample(registered: Bool, committed: Bool) -> Bool { !registered && !committed }
}

/// Setup Photo: a picture is kept (saved, then made the reference) only while the opening that
/// took it still holds the lease, still owns the capture and is on screen with nothing over it,
/// asked at that instant. Pure, so it can be tested.
enum FoilSetupCapture {
    static func mayKeep(claimOpening: Int, lease: Int, owns: Bool, uncovered: Bool) -> Bool {
        claimOpening == lease && owns && uncovered
    }
}

/// When a layer whose opening looked out may be released. Asked immediately before releasing, never
/// from an earlier answer: a dismissed opening releases nothing, a covered one (or one while Rise is
/// not in front) waits until it is shown again. Pure, so it can be tested.
enum FoilReleaseGate {
    enum Decision: Equatable { case release, wait, abandon }
    static func decide(dismissed: Bool, foreground: Bool, uncovered: Bool) -> Decision {
        if dismissed { return .abandon }
        return foreground && uncovered ? .release : .wait
    }
}

/// An invisible view inside a camera opening: attaches `watch` to it, and every display frame tells
/// the host when something is presented over the opening (or taken off it again).
struct FoilCoverProbe: UIViewRepresentable {
    let watch: FoilCaptureWatch
    var onCover: (Bool) -> Void = { _ in }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        watch.attach(v, hostVisible: true)
        context.coordinator.start(watch)
        return v
    }
    func updateUIView(_ v: UIView, context: Context) { context.coordinator.onCover = onCover }
    static func dismantleUIView(_ v: UIView, coordinator: Coordinator) { coordinator.stop() }
    func makeCoordinator() -> Coordinator { Coordinator(onCover: onCover) }

    @MainActor
    final class Coordinator {
        var onCover: (Bool) -> Void
        private var link: CADisplayLink?
        private weak var watch: FoilCaptureWatch?
        private var covered: Bool?
        init(onCover: @escaping (Bool) -> Void) { self.onCover = onCover }

        func start(_ w: FoilCaptureWatch) {
            watch = w
            let l = CADisplayLink(target: FoilFrameTick { [weak self] in self?.tick() }, selector: #selector(FoilFrameTick.tick))
            l.add(to: .main, forMode: .common)
            link = l
        }
        private func tick() {
            guard let w = watch else { return }
            let c = !w.uncovered
            // Not yet in a window on its first frames: only a change after it was first seen counts.
            if covered == nil { if !c { covered = false }; return }
            guard c != covered else { return }
            covered = c
            onCover(c)
        }
        func stop() {
            link?.invalidate(); link = nil
            watch?.detach()
        }
    }
}

/// Which code in a still is the one the camera was tracking. Two codes can carry the same value and
/// symbology but different bars; the still's code is the one at the tracked code's position (mapped
/// from the opening, which shows the camera aspect-filled), and none if that is ambiguous or far.
/// Pure, so it can be tested.
enum FoilStillMatch {
    struct Candidate: Equatable {
        let payload: String?
        let symbology: VNBarcodeSymbology
        /// Its footprint in the upright still, as fractions of its width and height (y down).
        let bounds: CGRect
        var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
    }

    /// The tracked label's footprint (its four corners in the opening) in the still it aspect-fills.
    static func stillRect(_ corners: [CGPoint], view: CGSize, still: CGSize) -> CGRect? {
        let pts = corners.compactMap { stillPoint($0, view: view, still: still) }
        guard pts.count == corners.count, let x0 = pts.map(\.x).min(), let x1 = pts.map(\.x).max(),
              let y0 = pts.map(\.y).min(), let y1 = pts.map(\.y).max() else { return nil }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// A point in the opening (view points) as a fraction of the upright still it aspect-fills.
    static func stillPoint(_ p: CGPoint, view: CGSize, still: CGSize) -> CGPoint? {
        guard view.width > 0, view.height > 0, still.width > 0, still.height > 0 else { return nil }
        let k = max(view.width / still.width, view.height / still.height)
        let shown = CGSize(width: view.width / k, height: view.height / k)
        let origin = CGPoint(x: (still.width - shown.width) / 2, y: (still.height - shown.height) / 2)
        let x = origin.x + p.x / view.width * shown.width
        let y = origin.y + p.y / view.height * shown.height
        return CGPoint(x: x / still.width, y: y / still.height)
    }

    /// The one candidate with the tracked code's value that lies on the tracked label's footprint
    /// (most of the smaller of the two covered by the other). None when no same-valued code covers
    /// it (a neighbour beside it does not), or when more than one does: the label is not identified
    /// and the opening keeps looking.
    static func pick(_ candidates: [Candidate], payload: String, symbology: VNBarcodeSymbology, footprint f: CGRect) -> Int? {
        let same = candidates.indices.filter { candidates[$0].payload == payload && candidates[$0].symbology == symbology }
        let on = same.filter { overlap(candidates[$0].bounds, f) >= 0.5 }
        return on.count == 1 ? on[0] : nil
    }

    /// How much of the smaller rectangle the other covers (0…1).
    static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return 0 }
        let small = min(a.width * a.height, b.width * b.height)
        return small > 0 ? i.width * i.height / small : 0
    }

    /// A Vision observation's footprint as fractions of an upright image (Vision's y runs up).
    static func bounds(of o: VNBarcodeObservation) -> CGRect {
        let b = o.boundingBox
        return CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
    }
}

/// One opening's hold on the camera, kept in a reference so it is still answerable after the
/// opening's view is gone: every change of which opening looks out (opened, covered, replaced,
/// dismissed) advances it, and a capture stamped with an older generation is void.
@MainActor
final class FoilOpeningLease {
    private(set) var generation = 0
    func revoke() { generation += 1 }
}

/// A display-link target that does not retain its owner.
final class FoilFrameTick: NSObject {
    let action: @MainActor () -> Void
    init(_ action: @escaping @MainActor () -> Void) { self.action = action }
    @objc func tick() { MainActor.assumeIsolated { action() } }
}

/// When a Scan layer may be released: a live scanner only while its cut owns capture now (the
/// simulator's stand-in has no camera to own).
enum FoilScanRelease {
    static func allowed(scanner: Bool, owns: Bool) -> Bool { !scanner || owns }
}

/// What the setup opening does with a reading. A code is registered only with its geometry as this
/// camera observed it: a linear code whose bars must be read from a still keeps the opening (and its
/// camera) looking out until they arrive. Pure, so it can be tested.
enum FoilScanSetup {
    enum Outcome: Equatable { case ignore, keepLooking, register }
    static func outcome(_ v: FoilCode?, owns: Bool) -> Outcome {
        guard owns, let v else { return .ignore }
        return v.observed == nil && readFromStill(v.symbology) ? .keepLooking : .register
    }

    /// A linear symbology: no decoded descriptor, its bars are sampled from a still of it.
    static func readFromStill(_ s: VNBarcodeSymbology) -> Bool {
        ![.qr, .microQR, .aztec, .pdf417, .microPDF417, .dataMatrix].contains(s)
    }
}

/// Which camera opening owns capture. Pure, so the rules can be tested.
enum FoilCaptureOwnership {
    /// A scanner owns capture only while its host shows it AND nothing is presented over it: being
    /// in a window is not enough.
    static func owns(hostVisible: Bool, onTop: Bool) -> Bool { hostVisible && onTop }

    /// A capture taken by one opening, stamped with what owned the camera when it was taken.
    struct Claim: Equatable {
        let session: Int
        let opening: Int
        let layer: Int
        let step: MissionStep
    }

    /// Whether a capture's claim still holds now: the same foreground session, the same opening
    /// still looking out (not covered, replaced or dismissed since: `opening` counts every change),
    /// and the same layer still holding the same mission. Checked before decoding and before saving.
    static func holds(_ c: Claim, session: Int, foreground: Bool, opening: Int, looking: Int?, steps: [MissionStep]) -> Bool {
        guard foreground, c.session == session, c.opening == opening, looking == c.layer, steps.indices.contains(c.layer) else { return false }
        let now = steps[c.layer]
        return now.kind == c.step.kind && now.photoID == c.step.photoID
    }
}

/// One uninterrupted sighting of a code and the bars read for it. Any break (the code leaves view,
/// a different code, capture revoked) starts a new sighting with no bars: a linear code's bars can
/// differ between two physical codes with the same value, so they never carry over. Pure, so the
/// rules can be tested.
struct FoilSighting: Equatable {
    private(set) var generation = 0
    private(set) var inView: FoilCode?
    /// The physical code in view: the camera's tracking id for it (nil: not tracked).
    private(set) var track: UUID?
    /// Bars read from a still during this sighting.
    private(set) var bars: FoilSymbol.Modules?
    private var reading: Int?

    /// `track` names the physical code: two codes with the same value are two sightings, so the
    /// bars read from one never emboss the other.
    mutating func see(_ code: FoilCode?, track: UUID? = nil) {
        guard let code else {
            if inView != nil { generation += 1 }
            inView = nil; self.track = nil; bars = nil; reading = nil
            return
        }
        if !code.sameCode(as: inView) || track != self.track { generation += 1; bars = nil; reading = nil }
        inView = code
        self.track = track
    }

    /// Capture was revoked: the sighting ends, whatever was in view.
    mutating func revoke() { generation += 1; inView = nil; track = nil; bars = nil; reading = nil }

    /// Starts one still read for this sighting (nil: one is in flight, or its bars are known).
    mutating func beginReading() -> Int? {
        guard inView != nil, bars == nil, reading == nil else { return nil }
        reading = generation
        return generation
    }

    mutating func endReading(_ asked: Int) { if reading == asked { reading = nil } }

    /// The sighting a read was started in is still the one under way.
    func current(_ asked: Int) -> Bool { asked == generation && inView != nil }

    /// Keeps bars read during sighting `asked`, only if that sighting is still under way.
    @discardableResult
    mutating func store(_ m: FoilSymbol.Modules, asked: Int) -> Bool {
        guard current(asked) else { return false }
        bars = m
        return true
    }
}

/// A code's modules: a 2-D grid (QR, Aztec, PDF417, Data Matrix) or a row of bars.
enum FoilSymbol {
    enum Modules: Equatable {
        case grid([[Bool]]), bars([Bool])

        /// "g:" rows of 0/1 separated by "," or "b:" one row.
        var encoded: String {
            switch self {
            case .grid(let rows): return "g:" + rows.map { String($0.map { $0 ? "1" : "0" }) }.joined(separator: ",")
            case .bars(let b): return "b:" + String(b.map { $0 ? "1" : "0" })
            }
        }
        init?(encoded s: String) {
            let body = s.dropFirst(2)
            let rows = body.split(separator: ",").map { $0.map { $0 == "1" } }
            guard !rows.isEmpty, rows.allSatisfy({ !$0.isEmpty }) else { return nil }
            if s.hasPrefix("g:") { self = .grid(rows) } else if s.hasPrefix("b:"), rows.count == 1 { self = .bars(rows[0]) } else { return nil }
        }
    }

    /// What to emboss for a code: the modules as observed, else (for the retail symbologies, whose
    /// bars are fixed by their digits) the symbology's own encoding. Never another symbology.
    static func modules(_ code: FoilCode) -> Modules? {
        if let o = code.observed { return o }
        switch code.symbology {
        case .ean8: return ean8(code.payload).map { .bars($0) }
        case .upce: return upce(code.payload).map { .bars($0) }
        case .ean13: return ean13(code.payload).map { .bars($0) }
        default: return nil
        }
    }

    /// The modules of an observed symbol. A 2-D symbol is regenerated from its decoded descriptor
    /// (the observed codewords, version, mask and correction level, so the same modules); a
    /// linear one is sampled across its bars in `image` (upright, the observation's own frame).
    static func observed(_ o: VNBarcodeObservation, in image: CGImage?) -> Modules? {
        if let d = o.barcodeDescriptor, let f = CIFilter(name: "CIBarcodeGenerator") {
            f.setValue(d, forKey: "inputBarcodeDescriptor")
            guard let out = f.outputImage, let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
            return grid(cg, moduleSize: 1)
        }
        guard let image else { return nil }
        // The bar row through the middle of the code, from its left edge to its right, a little
        // beyond each so the outermost bars are whole.
        let w = CGFloat(image.width), h = CGFloat(image.height)
        func px(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * w, y: (1 - p.y) * h) }
        let l = px(CGPoint(x: (o.topLeft.x + o.bottomLeft.x) / 2, y: (o.topLeft.y + o.bottomLeft.y) / 2))
        let r = px(CGPoint(x: (o.topRight.x + o.bottomRight.x) / 2, y: (o.topRight.y + o.bottomRight.y) / 2))
        let ext = CGVector(dx: (r.x - l.x) * 0.06, dy: (r.y - l.y) * 0.06)
        return sampleBars(image, from: CGPoint(x: l.x - ext.dx, y: l.y - ext.dy), to: CGPoint(x: r.x + ext.dx, y: r.y + ext.dy)).map { .bars($0) }
    }

    /// Luminance sampled along a line across the bars, then read as modules.
    static func sampleBars(_ cg: CGImage, from a: CGPoint, to b: CGPoint) -> [Bool]? {
        let p = pixels(cg)
        let n = max(Int(hypot(b.x - a.x, b.y - a.y) * 2), 64)
        var lum: [UInt8] = []
        for i in 0..<n {
            let t = CGFloat(i) / CGFloat(n - 1)
            let x = Int((a.x + (b.x - a.x) * t).rounded()), y = Int((a.y + (b.y - a.y) * t).rounded())
            guard x >= 0, y >= 0, x < p.w, y < p.h else { continue }
            lum.append(p.lum(x, y))
        }
        return bars(fromLuminance: lum)
    }

    /// Bars from a luminance profile: thresholded halfway between its darkest and lightest, the
    /// light margins dropped, every run measured in units of the narrowest one.
    static func bars(fromLuminance lum: [UInt8]) -> [Bool]? {
        guard let lo = lum.min(), let hi = lum.max(), Int(hi) - Int(lo) > 40 else { return nil }
        let mid = (Int(lo) + Int(hi)) / 2
        let dark = lum.map { Int($0) < mid }
        guard let first = dark.firstIndex(of: true), let last = dark.lastIndex(of: true) else { return nil }
        var runs: [(Bool, Int)] = []
        for d in dark[first...last] {
            if let r = runs.last, r.0 == d { runs[runs.count - 1].1 += 1 } else { runs.append((d, 1)) }
        }
        // One module: the mean of the runs within half a narrowest run of the narrowest (pixel
        // rounding makes single modules alternate between two widths).
        let narrowest = Double(runs.map(\.1).min() ?? 0)
        let singles = runs.map { Double($0.1) }.filter { $0 < narrowest * 1.5 }
        let unit = singles.reduce(0, +) / Double(max(singles.count, 1))
        guard unit > 0 else { return nil }
        var out: [Bool] = []
        for (d, n) in runs { out += Array(repeating: d, count: max(Int((Double(n) / unit).rounded()), 1)) }
        return out
    }

    private static func pixels(_ cg: CGImage) -> (w: Int, h: Int, lum: (Int, Int) -> UInt8) {
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 255, count: w * h)
        let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let copy = buf
        return (w, h, { x, y in copy[y * w + x] })
    }

    /// A rendered 2-D symbol read back as modules (`moduleSize` pixels each), its light margin trimmed.
    static func grid(_ cg: CGImage, moduleSize: Int) -> Modules? {
        let p = pixels(cg)
        let m = max(moduleSize, 1)
        let rows = stride(from: m / 2, to: p.h, by: m).map { y in stride(from: m / 2, to: p.w, by: m).map { x in p.lum(x, y) < 128 } }
        guard let top = rows.firstIndex(where: { $0.contains(true) }), let bottom = rows.lastIndex(where: { $0.contains(true) }) else { return nil }
        let cols = rows[0].indices
        guard let left = cols.first(where: { c in rows.contains { $0[c] } }), let right = cols.last(where: { c in rows.contains { $0[c] } }) else { return nil }
        return .grid(rows[top...bottom].map { Array($0[left...right]) })
    }

    private static let eanL = ["0001101", "0011001", "0010011", "0111101", "0100011", "0110001", "0101111", "0111011", "0110111", "0001011"]
    private static let eanR = ["1110010", "1100110", "1101100", "1000010", "1011100", "1001110", "1010000", "1000100", "1001000", "1110100"]

    /// EAN-8 modules (67): four L-coded digits, centre guard, four R-coded digits.
    static func ean8(_ payload: String) -> [Bool]? {
        let digits = payload.compactMap(\.wholeNumberValue)
        guard digits.count == 8, payload.count == 8 else { return nil }
        var s = "101"
        for i in 0..<4 { s += eanL[digits[i]] }
        s += "01010"
        for i in 4..<8 { s += eanR[digits[i]] }
        s += "101"
        return s.map { $0 == "1" }
    }

    /// UPC-E modules (51): six digits whose odd/even parity carries the number system and check digit.
    static func upce(_ payload: String) -> [Bool]? {
        var digits = payload.compactMap(\.wholeNumberValue)
        guard digits.count == payload.count, (6...8).contains(digits.count) else { return nil }
        if digits.count == 6 { digits.insert(0, at: 0) }
        guard digits.count >= 7 else { return nil }
        let system = digits[0], check = digits.count == 8 ? digits[7] : 0
        guard system <= 1 else { return nil }
        let g = ["0100111", "0110011", "0011011", "0100001", "0011101", "0111001", "0000101", "0010001", "0001001", "0010111"]
        let parity = ["EEEOOO", "EEOEOO", "EEOOEO", "EEOOOE", "EOEEOO", "EOOEEO", "EOOOEE", "EOEOEO", "EOEOOE", "EOOEOE"][check]
        var s = "101"
        for (i, p) in parity.enumerated() {
            let even = (p == "E") != (system == 1)
            s += (even ? g : eanL)[digits[i + 1]]
        }
        s += "010101"
        return s.map { $0 == "1" }
    }

    /// EAN-13 / UPC-A modules (95).
    static func ean13(_ payload: String) -> [Bool]? {
        var digits = payload.compactMap(\.wholeNumberValue)
        if digits.count == 12, payload.count == 12 { digits.insert(0, at: 0) }   // UPC-A
        guard digits.count == 13 else { return nil }
        let g = ["0100111", "0110011", "0011011", "0100001", "0011101", "0111001", "0000101", "0010001", "0001001", "0010111"]
        let parity = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG", "LGGLLG", "LGGGLL", "LGLGLG", "LGLGGL", "LGGLGL"]
        var s = "101"
        for (i, kind) in parity[digits[0]].enumerated() { s += (kind == "L" ? eanL : g)[digits[i + 1]] }
        s += "01010"
        for i in 7..<13 { s += eanR[digits[i]] }
        s += "101"
        return s.map { $0 == "1" }
    }
}

/// How long the same readable code has stayed in the cut. It starts over whenever the code leaves
/// view, a different code replaces it, or Rise leaves the foreground. Pure, so it can be tested.
struct FoilScanDwell {
    let hold: Double
    /// The required payload (nil: any readable code).
    let expected: String?
    private(set) var since: Date?
    private(set) var current: FoilCode?
    private(set) var wrong = false
    /// Rise is not in the foreground: nothing the camera reports counts until it is again.
    private(set) var suspended = false

    init(hold: Double, expected: String?) { self.hold = hold; self.expected = expected }

    mutating func see(_ code: FoilCode?, at t: Date) {
        guard !suspended else { return }
        guard let code else { since = nil; current = nil; return }
        if let expected, code.payload != expected {
            wrong = true; since = nil; current = nil
            return
        }
        wrong = false
        if since == nil || !code.sameCode(as: current) { since = t }
        // The same code with more of its geometry read keeps its dwell.
        current = code
    }

    /// A late reading (a still's bars, decoded after the live frame) only adds geometry to the code
    /// still being held. It never starts a dwell, and is discarded once that code has left view,
    /// been replaced, or Rise has left the foreground.
    @discardableResult
    mutating func refine(_ code: FoilCode) -> Bool {
        guard !suspended, since != nil, let c = current, c.sameCode(as: code) else { return false }
        current = code
        return true
    }

    /// Rise left the foreground: whatever was held must be held again from the start, and nothing
    /// reported meanwhile counts.
    mutating func interrupt() { since = nil; current = nil; suspended = true }

    /// Back in the foreground: a fresh, continuous dwell may begin.
    mutating func resume() { suspended = false }

    /// Whether a still taken at view-generation `asked` still describes what is in view.
    static func stillCurrent(asked: Int, now: Int, inView: String?, payload: String) -> Bool {
        asked == now && inView == payload
    }

    func progress(at t: Date) -> Double {
        guard !suspended else { return 0 }
        return since.map { min(max(t.timeIntervalSince($0) / hold, 0), 1) } ?? 0
    }

    /// Release only on a dwell that is complete now (not one that was complete before an interruption).
    func complete(at t: Date) -> Bool { !suspended && since != nil && progress(at: t) >= 1 }

    /// Released only once the code's geometry is there to emboss: a dwell that completes before a
    /// linear code's bars arrive is kept while that same code stays in view, and releases when they
    /// do. Never an empty rim.
    func releases(at t: Date, hasGeometry: Bool) -> Bool { complete(at: t) && hasGeometry }

    /// Complete, still in view, but its geometry not read yet: a brief blank, not a release.
    func awaitingGeometry(at t: Date, hasGeometry: Bool) -> Bool { complete(at: t) && !hasGeometry }
}

/// A still taken of a code in view: which foreground session and view generation it belongs to,
/// and which code. Pure, so the late-still rules can be tested.
struct FoilStill: Equatable {
    let session: Int
    let generation: Int
    let payload: String
    let symbology: VNBarcodeSymbology

    static func key(_ c: FoilCode) -> String { c.symbology.rawValue + "|" + c.payload }

    /// The still read back the same payload and symbology, in the same foreground session it was
    /// taken in, while Rise is still in front: its bars may be kept for this code.
    func cacheable(session now: Int, foreground: Bool, read: String?, symbology s: VNBarcodeSymbology?) -> Bool {
        foreground && now == session && read == payload && s == symbology
    }

    /// And the same code has stayed in view since the still was taken: its bars may be applied.
    func applies(session now: Int, foreground: Bool, generation g: Int, inView: FoilCode?) -> Bool {
        foreground && now == session && g == generation && inView?.payload == payload && inView?.symbology == symbology
    }
}

/// When a capture session (the Scan opening's scanner, a Photo opening's camera) should run: only
/// while its opening is visible AND Rise is in the foreground. Leaving the foreground stops it;
/// coming back restarts it only if that opening is still the one shown.
struct FoilCaptureLifecycle: Equatable {
    enum Action: Equatable { case start, stop, none }
    private(set) var visible = false
    private(set) var foreground = true
    private(set) var running = false
    /// Something presented over the opening.
    private(set) var covered = false

    mutating func show(_ v: Bool) -> Action { visible = v; return settle() }
    mutating func setForeground(_ f: Bool) -> Action { foreground = f; return settle() }
    /// Covered, the camera stops (as when Rise leaves the foreground); shown again, it restarts.
    mutating func setCovered(_ c: Bool) -> Action { covered = c; return settle() }

    private mutating func settle() -> Action {
        let want = visible && foreground && !covered
        guard want != running else { return .none }
        running = want
        return want ? .start : .stop
    }
}

/// Whether Rise is in the foreground, and which foreground session this is. Anything started in
/// one session (a still, a capture, motion updates) is accepted only in that same session.
struct FoilForegroundGate: Equatable {
    private(set) var session = 0
    private(set) var active = true

    mutating func leave() { if active { active = false; session += 1 } }
    mutating func enter() { if !active { active = true; session += 1 } }

    /// A result started under `token` counts only if Rise has stayed in front since.
    func accepts(_ token: Int) -> Bool { active && token == session }
}

extension View {
    /// Rise entering or leaving the foreground, from both the scene phase and the application's
    /// own notifications (locking the phone need not remove the view).
    func onForeground(_ change: @escaping (Bool) -> Void) -> some View {
        modifier(FoilForegroundWatch(change: change))
    }
}

private struct FoilForegroundWatch: ViewModifier {
    let change: (Bool) -> Void
    @Environment(\.scenePhase) private var phase
    func body(content: Content) -> some View {
        content
            .onChange(of: phase) { _, p in change(p == .active) }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in change(false) }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in change(false) }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in change(true) }
    }
}

struct FoilScan: View {
    let step: MissionStep
    /// The required code (nil: any readable code), with its modules as observed at setup.
    let expected: FoilCode?
    let onSolved: () -> Void
    @Environment(\.foilCommitLayer) private var commitLayer
    @State private var dwell: FoilScanDwell
    @State private var modules: FoilSymbol.Modules?
    @State private var shown: Double?
    @State private var done = false
    /// A capture frozen at the raised instant: never released.
    @State private var frozenInstant = false
    /// Whether the cut owns the camera this instant: asked again before the layer is released.
    @State private var watch = FoilCaptureWatch()
    /// Whether the cut is on screen with nothing over it: asked again immediately before the
    /// layer is released, after the pause that lets "Embossed" be seen (the scanner itself has
    /// stopped by then, so its own watch no longer answers for the cut).
    @State private var releaseWatch = FoilCaptureWatch()

    init(step: MissionStep, expected: FoilCode?, onSolved: @escaping () -> Void) {
        self.step = step
        self.expected = expected
        self.onSolved = onSolved
        _dwell = State(initialValue: FoilScanDwell(hold: FoilSpec.scanHold(step.difficulty), expected: expected?.payload))
    }

    private var hold: Double { FoilSpec.scanHold(step.difficulty) }

    var body: some View {
        content
            .onAppear {
                #if DEBUG
                if DebugScene.held, let code = DebugScene.scanSymbol.map(FoilCode.standIn(kind:)) ?? expected ?? FoilCode.standIn() {
                    // The raised instant, held still for the capture: the code in view, its
                    // observed modules part-way risen from the cut's rim, nothing released.
                    frozenInstant = true
                    dwell.see(code, at: Date())
                    modules = code.observed ?? FoilSymbol.modules(code)
                    shown = 0.7
                }
                #endif
            }
            // Leaving the foreground breaks the dwell, and nothing the camera reports meanwhile
            // counts: back in front, the code must be held again in full.
            .onForeground { active in
                if active { dwell.resume() } else { dwell.interrupt(); if !done, !frozenInstant { modules = nil } }
            }
            // A dwell that completed before a linear code's bars arrived releases when they do.
            .onChange(of: modules) { _, m in if dwell.releases(at: Date(), hasGeometry: m != nil) { finish() } }
    }

    /// Complete, but the bars are still being read from a still: no `Embossed` yet.
    private var awaiting: Bool { !done && dwell.awaitingGeometry(at: Date(), hasGeometry: modules != nil) }

    private var content: some View {
        VStack(spacing: 14) {
            FoilInstruction(text: done ? "Embossed" : "Hold a code in the cut",
                            detail: dwell.wrong ? "A different code" : (done ? nil : (awaiting ? "Keep it there · reading its bars"
                                : (expected == nil ? "Any readable code · keep it readable for \(hold.formatted()) s" : "Keep it readable for \(hold.formatted()) s"))))
                .padding(.top, 20)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: dwell.since == nil)) { ctx in
                let f = dwell.progress(at: ctx.date)
                VStack(spacing: 0) {
                    // The cut, looking out at the code.
                    ZStack {
                        if FoilScanner.isAvailable {
                            FoilScanner(onValue: { see($0) }, onLate: { refine($0) }, visible: !done && !frozenInstant, watch: watch)
                        } else {
                            // Simulator: press and hold the cut to present the stand-in code.
                            Color(white: 0.08)
                                .overlay(Text(dwell.current == nil ? "press and hold: stand-in code" : "stand-in code in view").font(.foil(12)).engraved(FoilInk.boneFaint))
                                .gesture(DragGesture(minimumDistance: 0)
                                    .onChanged { _ in
                                        #if DEBUG
                                        if dwell.current == nil { see(expected ?? FoilCode.standIn()) }
                                        #endif
                                    }
                                    .onEnded { _ in see(nil) })
                        }
                    }
                    .background(FoilCoverProbe(watch: releaseWatch))
                    .frame(height: 150)
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(LinearGradient(colors: [.black, FoilInk.bone.opacity(0.35)], startPoint: .top, endPoint: .bottom), lineWidth: 1.4))
                    .zIndex(1)
                    // The cut's own lower rim: the observed modules rise straight out of it as the
                    // code is held, in the code's own geometry, rows nearest the rim first.
                    Emboss(modules: modules, progress: shown ?? (done ? 1 : f))
                        .frame(height: modules.map { if case .grid = $0 { return 150 } else { return 70 } } ?? 70)
                        .padding(.horizontal, 26)
                        .padding(.top, 2)
                        .padding(.bottom, 12)
                        .background(FoilLipPlate())
                        .padding(.horizontal, 10)
                        .padding(.top, -1)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 32)
                .onChange(of: f >= 1) { _, full in if full, dwell.releases(at: Date(), hasGeometry: modules != nil) { finish() } }
            }
            Spacer()
        }
    }

    /// What rises from the rim for the code in view: what the camera saw in this sighting. A 2-D
    /// code's registered modules may stand in for the same code (its decoded descriptor fixes them);
    /// a linear code's bars can vary for the same payload, so those saved at setup never stand in:
    /// its bars come from this sighting's still (or, for the retail codes, their own digits).
    static func liveModules(seen c: FoilCode, expected: FoilCode?) -> FoilSymbol.Modules? {
        if let o = c.observed { return o }
        if let e = expected, e.sameCode(as: c), case .grid = e.observed { return e.observed }
        return FoilSymbol.modules(c)
    }

    /// A late reading of the code in view: more of its geometry, never a new dwell.
    private func refine(_ v: FoilCode) {
        guard !done, !frozenInstant, dwell.refine(v), let c = dwell.current else { return }
        modules = c.observed ?? modules
    }

    private func see(_ v: FoilCode?) {
        guard !done, !frozenInstant else { return }
        let before = dwell.current
        dwell.see(v, at: Date())
        guard let c = dwell.current else { modules = nil; return }
        modules = Self.liveModules(seen: c, expected: expected)
        if !c.sameCode(as: before) { FoilHaptics.detent() }
    }

    private func finish() {
        // Never released with an empty rim, nor by a cut that has been covered since its last
        // report (a dwell can complete between two display frames).
        guard !done, !frozenInstant, modules != nil,
              FoilScanRelease.allowed(scanner: FoilScanner.isAvailable, owns: watch.owns) else {
            if FoilScanner.isAvailable, !watch.owns { dwell.see(nil, at: Date()); modules = nil }
            return
        }
        done = true
        FoilHaptics.knock()
        commitLayer()
        let w = releaseWatch
        Task {
            try? await Task.sleep(for: .milliseconds(650))
            // Released only by a cut still shown, uncovered, with Rise in front: covered during the
            // pause it waits to be shown again; dismissed, it releases nothing.
            if await w.awaitRelease() { onSolved() }
        }
    }

    /// The lip under the cut: a strip of the same foil, its upper edge the cut's lower lip.
    private struct FoilLipPlate: View {
        var body: some View {
            UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                .fill(LinearGradient(colors: [Color(red: 0.2, green: 0.17, blue: 0.26), Color(red: 0.12, green: 0.1, blue: 0.16)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                    .strokeBorder(LinearGradient(colors: [.black.opacity(0.8), FoilInk.bone.opacity(0.25)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
        }
    }

    /// The observed modules, embossed: a lit top-left lip and a shadowed lower-right lip on each,
    /// rising from the cut's edge outward with the hold.
    private struct Emboss: View {
        let modules: FoilSymbol.Modules?
        let progress: Double
        var body: some View {
            Canvas { g, size in
                // The cut's own lower rim, lit along its edge: everything rises out of it.
                var rim = Path()
                rim.move(to: CGPoint(x: -26, y: 0.5)); rim.addLine(to: CGPoint(x: size.width + 26, y: 0.5))
                g.stroke(rim, with: .color(FoilInk.bone.opacity(0.5)), lineWidth: 1)
                guard let modules else { return }
                func raise(_ r: CGRect, _ h: Double) {
                    // Pressed blind before it rises: the code's geometry is already there.
                    g.stroke(Path(r.insetBy(dx: 0.3, dy: 0.3)), with: .color(Color.black.opacity(0.35)), lineWidth: 0.4)
                    let o = CGFloat(h) * 1.2
                    g.fill(Path(r.offsetBy(dx: o, dy: o)), with: .color(.black.opacity(0.7 * h)))
                    g.fill(Path(r.offsetBy(dx: -o * 0.5, dy: -o * 0.5)), with: .color(FoilInk.bone.opacity(0.45 * h)))
                    g.fill(Path(r), with: .color(FoilInk.violet.opacity(0.2 + 0.6 * h)))
                }
                switch modules {
                case .grid(let rows):
                    let n = max(rows.count, 1), m = max(rows.first?.count ?? 1, 1)
                    let cell = min(size.height / CGFloat(n), size.width / CGFloat(m))
                    let x0 = (size.width - cell * CGFloat(m)) / 2
                    for (y, row) in rows.enumerated() {
                        // Row by row away from the cut's edge.
                        let f = Double(y) / Double(n)
                        let h = max(0, min(1, (progress * 1.3 - f * 0.3)))
                        for (x, dark) in row.enumerated() where dark {
                            raise(CGRect(x: x0 + CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell), h)
                        }
                    }
                case .bars(let b):
                    let w = min(size.width / CGFloat(max(b.count, 1)), 4)
                    let x0 = (size.width - w * CGFloat(b.count)) / 2
                    for (i, dark) in b.enumerated() where dark {
                        let f = Double(i) / Double(b.count)
                        let h = max(0, min(1, (progress * 1.3 - f * 0.3)))
                        raise(CGRect(x: x0 + CGFloat(i) * w, y: 0, width: w, height: size.height), h)
                    }
                }
            }
        }
    }
}
