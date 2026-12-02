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
    @Binding var holdProgress: Double
    let onSolved: () -> Void

    var body: some View {
        let memory = FoilLayerMemory(configID: configID, layer: layerIndex)
        switch Self.resolve(step, config: config) {
        case .math: FoilMath(step: step, memory: memory, onSolved: onSolved)
        case .shake: FoilShake(step: step, memory: memory, onSolved: onSolved)
        case .memory: FoilMemory(step: step, memory: memory, onSolved: onSolved)
        case .typing: FoilTypingLayer(step: step, memory: memory, onSolved: onSolved)
        case .walk: FoilWalk(step: step, memory: memory, onSolved: onSolved)
        case .order: FoilOrder(step: step, memory: memory, onSolved: onSolved)
        case .photo: FoilPhoto(step: step, photoID: step.photoID ?? config?.photoID ?? "", onSolved: onSolved)
        case .scan: FoilScan(step: step, expected: config?.scanPayload,
                             symbology: config?.scanSymbology.map { VNBarcodeSymbology(rawValue: $0) } ?? .qr, onSolved: onSolved)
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

    var saved: MissionProgress? {
        guard let configID, let p = AlarmStore.shared.progress(for: configID), p.solved == layer else { return nil }
        return p
    }
    var target: String? { saved?.target }
    var partial: Double? { saved?.partial }
    /// What the hand had entered on this layer (digits, the Memory prefix, typed text).
    var entry: String? { saved?.entry }

    func save(target: String?, partial: Double? = nil, entry: String? = nil) {
        guard let configID else { return }
        AlarmStore.shared.saveProgress(for: configID, layer: layer, target: target, partial: partial, entry: entry)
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
}

/// The continuous ridged surface every mission is made of: one set of graduations that
/// bends over blisters and into hollows, lit from the low sideways light.
struct FoilField: View {
    var bumps: [FoilBump]
    /// The sheet's own graduation pitch (ten minutes of the folded day), so the field's ridges
    /// are the same lines as the foil around it.
    var spacing: CGFloat = FoilField.sheetPitch
    var tint: Color = FoilInk.bone
    /// How far the ridges run past the target area before fading into the sheet's own lines.
    var bleed: CGFloat = 40
    @State private var origin: CGPoint = .zero

    static var sheetPitch: CGFloat { (UIScreen.main.bounds.height + 88) / 144 }

    var body: some View {
        Canvas { g, size in
            let shifted = bumps.map { b -> FoilBump in
                var b = b
                b.center = CGPoint(x: b.center.x + bleed, y: b.center.y + bleed)
                return b
            }
            func field(_ x: CGFloat, _ y: CGFloat) -> (dy: CGFloat, shade: CGFloat) {
                var dy: CGFloat = 0, shade: CGFloat = 0
                for b in shifted where b.height != 0 {
                    let dx = (x - b.center.x) / (b.radius * b.aspect), ddy = (y - b.center.y) / b.radius
                    let r2 = dx * dx + ddy * ddy
                    guard r2 < 6 else { continue }
                    let e = exp(-r2 * r2 * 0.55)          // flat-topped: a blister, not a bump
                    dy += b.height * (y - b.center.y) * 0.34 * e
                    shade += b.height * (-dx * 0.55 - ddy * 0.8) * e * 1.4
                }
                return (dy, shade)
            }
            let step: CGFloat = 5
            // In phase with the sheet's lines (00:00 sits 44 pt above the glass).
            let top = origin.y - bleed
            var y: CGFloat = ((-44 - top).truncatingRemainder(dividingBy: spacing) + spacing).truncatingRemainder(dividingBy: spacing)
            while y < size.height {
                var x: CGFloat = 0
                var prev = CGPoint(x: 0, y: y + field(0, y).dy)
                while x < size.width {
                    let nx = min(x + step, size.width)
                    let f = field(nx, y)
                    let p = CGPoint(x: nx, y: y + f.dy)
                    var seg = Path()
                    seg.move(to: prev)
                    seg.addLine(to: p)
                    let o = 0.13 + max(min(f.shade, 1), -1) * 0.12
                    g.stroke(seg, with: .color(tint.opacity(max(o, 0.03))), lineWidth: 0.9)
                    prev = p
                    x = nx
                }
                y += spacing
            }
            // The lit rim and the shadowed rim of each blister or hollow.
            for b in shifted where abs(b.height) > 0.02 {
                let rect = CGRect(x: b.center.x - b.radius * b.aspect, y: b.center.y - b.radius,
                                  width: b.radius * 2 * b.aspect, height: b.radius * 2)
                let shape = b.aspect == 1 ? Path(ellipseIn: rect) : Path(roundedRect: rect, cornerRadius: b.radius * 0.45)
                let lit = b.height > 0
                g.stroke(shape, with: .linearGradient(
                    Gradient(colors: [tint.opacity(lit ? 0.32 * Double(b.height) : 0), .black.opacity(Double(abs(b.height)) * 0.6)]),
                    startPoint: CGPoint(x: rect.minX, y: rect.minY), endPoint: CGPoint(x: rect.maxX, y: rect.maxY)),
                    lineWidth: 1.6)
                if !lit {
                    g.fill(shape, with: .radialGradient(Gradient(colors: [.black.opacity(Double(-b.height) * 0.45), .clear]),
                                                        center: b.center, startRadius: 0, endRadius: b.radius * 1.1))
                }
            }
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
        Button(action: action) { content.frame(width: size.width, height: size.height).contentShape(.rect) }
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

    init(threshold: Double = 1.3, window: TimeInterval = 0.6) { self.threshold = threshold; self.window = window }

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
    @State private var count = 0
    @State private var motion = CMMotionManager()
    @State private var detector = FoilShakeDetector()
    @State private var area: CGSize = .zero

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
        guard motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 60
        motion.startDeviceMotionUpdates(to: .main) { data, _ in
            guard let a = data?.userAcceleration, let t = data?.timestamp else { return }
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
            Task { try? await Task.sleep(for: .milliseconds(350)); onSolved() }
        }
    }
}

// MARK: Memory

struct FoilMemory: View {
    let step: MissionStep
    let memory: FoilLayerMemory
    let onSolved: () -> Void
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
            Task { try? await Task.sleep(for: .milliseconds(400)); onSolved() }
        }
    }
}

// MARK: Tap numbers in order

struct FoilOrder: View {
    let step: MissionStep
    let memory: FoilLayerMemory
    let onSolved: () -> Void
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
            Task { try? await Task.sleep(for: .milliseconds(700)); onSolved() }
        }
    }
}

// MARK: Hold

/// One hollow, exactly where last night's touch rises: put the thumb in it and the two
/// surfaces approach beneath it. Lifting (or any interruption) lets them spring apart.
struct FoilHold: View {
    let step: MissionStep
    let print: TouchPrint?
    @Binding var progress: Double
    let onSolved: () -> Void
    @State private var start: Date?
    @State private var thumb = CGPoint(x: 0, y: 0)
    @State private var done = false
    @State private var origin: CGPoint = .zero
    @State private var area: CGSize = .zero
    @State private var frozen: Double?   // debug capture: a hold part-way through
    @Environment(\.scenePhase) private var phase

    private var duration: Double { FoilSpec.holdSeconds(step.difficulty) }

    var body: some View {
        ZStack {
            // One broad central hollow. Last night's print sits where it was left and is drawn
            // toward wherever the thumb lands in the hollow as the surfaces close.
            let c = hollowCenter
            FoilField(bumps: [FoilBump(center: c, radius: 132, height: -0.9 - 0.5 * progress)])
            Circle()
                .strokeBorder(LinearGradient(colors: [.black.opacity(0.75), FoilInk.bone.opacity(0.5)], startPoint: .top, endPoint: .bottom),
                              lineWidth: 2)
                .frame(width: 264, height: 264)
                .position(c)
                .allowsHitTesting(false)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: start == nil)) { ctx in
                let elapsed = frozen ?? start.map { ctx.date.timeIntervalSince($0) } ?? 0
                let held = start != nil || frozen != nil
                let f = min(max(elapsed / duration, 0), 1)
                let goal = held ? thumb : c
                let from = printPoint
                let at = CGPoint(x: from.x + (goal.x - from.x) * f, y: from.y + (goal.y - from.y) * f)
                ZStack {
                    FoilOldPrint(radius: printRadius, closing: f)
                        .position(at)
                    if held {
                        Text("\(String(format: "%.1f", max(duration - elapsed, 0))) s")
                            .font(.foilMono(26, .light)).engraved()
                            .position(x: thumb.x, y: thumb.y - 84)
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
                .frame(width: 264, height: 264)
                .contentShape(Circle())
                .position(c)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("hold"))
                    .onChanged { v in thumb = v.location; if start == nil, !done { start = Date() } }
                    .onEnded { _ in release() })
                .accessibilityElement()
                .accessibilityLabel("Hollow")
                .accessibilityValue(start == nil ? "\(Int(duration)) seconds" : "holding")
                .accessibilityHint("Double-tap and keep holding for \(Int(duration)) seconds.")
                // VoiceOver: a double-tap-and-hold is a long press; the surfaces still need the full time.
                .onLongPressGesture(minimumDuration: duration, maximumDistance: 40) {
                    if !done { finish() }
                } onPressingChanged: { down in
                    if down { if start == nil, !done { start = Date() } } else { release() }
                }
            VStack {
                FoilInstruction(text: "Put a thumb in the hollow", detail: "\(Int(duration)) seconds")
                    .padding(.top, 24)
                Spacer()
            }
        }
        .coordinateSpace(.named("hold"))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { origin = $0.origin; area = $0.size }
        .onChange(of: phase) { _, p in if p != .active { release() } }
        .onAppear {
            guard DebugScene.held else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                frozen = duration * 0.55
                progress = 0.55
                thumb = hollowCenter
            }
        }
    }

    /// The hollow: broad and central, whatever the print.
    private var hollowCenter: CGPoint { CGPoint(x: area.width / 2, y: area.height * 0.54) }

    /// Where last night's touch was left (inside the hollow's reach), and how big it was.
    private var printPoint: CGPoint {
        let screen = UIScreen.main.bounds.size
        let c = hollowCenter
        guard let a = print?.anchor else { return CGPoint(x: c.x + 60, y: c.y - 50) }
        let p = CGPoint(x: a.x * screen.width - origin.x, y: a.y * screen.height - origin.y)
        let d = hypot(p.x - c.x, p.y - c.y)
        let k = d > 100 ? 100 / d : 1
        return CGPoint(x: c.x + (p.x - c.x) * k, y: c.y + (p.y - c.y) * k)
    }
    private var printRadius: CGFloat { CGFloat(min(max(print?.meanRadius ?? 20, 14), 30)) }

    private func release() {
        guard !done, start != nil else { return }
        start = nil
        // Released early: the surfaces spring apart.
        withAnimation(.spring(response: 0.35, dampingFraction: 0.5)) { progress = 0 }
    }

    private func finish() {
        done = true
        start = nil
        FoilHaptics.knock()   // the two surfaces meet with a soft knock
        onSolved()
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
    @State private var camera = CameraModel()
    @State private var checking = false
    @State private var registered = false
    @State private var miss: Double?
    @State private var contour: UIImage?
    /// The accepted camera frame, frozen in the opening once it matched.
    @State private var frozen: UIImage?
    /// Where the reference contour sits relative to the frozen frame before it registers (fraction of size).
    @State private var shift: CGSize = .zero
    @State private var box: CGSize = CGSize(width: 350, height: 380)

    var body: some View {
        VStack(spacing: 16) {
            FoilInstruction(text: registered ? "Registered" : "Frame the same place",
                            detail: registered ? nil : (miss.map { "Not yet · \(Int($0 * 100))% alike" } ?? "Press the opening to sample it"))
                .padding(.top, 20)
            ZStack {
                if let frozen {
                    Image(uiImage: frozen).resizable().scaledToFill().frame(width: box.width, height: box.height)
                        .saturation(0.25)
                } else {
                    FoilCameraFeed(camera: camera)
                }
                if let contour {
                    // The reference's edges: faint while framing, then they slide onto the frozen frame and lock.
                    Image(uiImage: contour).renderingMode(.template).resizable().scaledToFill()
                        .frame(width: box.width, height: box.height)
                        .foregroundStyle(registered ? FoilInk.bone : FoilInk.amber)
                        .shadow(color: .black, radius: 0, x: 0.8, y: 0.8)
                        .opacity(frozen != nil ? 0.95 : 0.4)
                        // It starts where the reference was taken and ends at the measured alignment.
                        .offset(x: registered ? shift.width * box.width : 0, y: registered ? shift.height * box.height : 0)
                }
                if checking { Text("sampling…").font(.foil(13)).engraved() }
            }
            .frame(maxWidth: .infinity)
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
        .task {
            camera.start()
            contour = await Self.contour(reference)
            // Debug: the accepted frame is the stand-in view taken a little off from the reference
            // (a hand never frames twice the same), so the registration has something to measure.
            if DebugScene.held { await accept(Self.standIn(dx: 14, dy: -10)) }
        }
        .onDisappear { camera.stop() }
    }

    private func sample() {
        guard !checking, !registered else { return }
        checking = true
        camera.capture { image in
            Task { @MainActor in
                defer { checking = false }
                #if DEBUG
                if DebugScene.fakeCamera { await accept(image ?? Self.standIn(dx: 14, dy: -10)); return }
                #endif
                guard let image, let d = await PhotoStore.distance(from: photoID, to: image) else { FoilHaptics.slip(); return }
                if d <= FoilSpec.photoTolerance(step.difficulty) { await accept(image) } else {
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

    /// Freeze the accepted frame, find how the reference sits on it, and slide the contour into register.
    private func accept(_ image: UIImage) async {
        frozen = image
        camera.stop()
        // Only a measured displacement moves the contour; an unmeasurable one leaves it where it is.
        shift = await Self.offset(of: reference, onto: image) ?? .zero
        try? await Task.sleep(for: .milliseconds(250))
        withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { registered = true }
        FoilHaptics.knock()
        guard !DebugScene.held else { return }
        try? await Task.sleep(for: .milliseconds(900))
        onSolved()
    }

    /// The translation that aligns the reference onto the accepted frame (as a fraction of its size).
    static func offset(of reference: UIImage?, onto frame: UIImage) async -> CGSize? {
        guard let ref = reference?.cgImage, let cg = frame.cgImage else { return nil }
        return await Task.detached {
            let request = VNTranslationalImageRegistrationRequest(targetedCGImage: ref)
            try? VNImageRequestHandler(cgImage: cg).perform([request])
            guard let t = (request.results?.first as? VNImageTranslationAlignmentObservation)?.alignmentTransform else { return nil }
            let w = CGFloat(cg.width), h = CGFloat(cg.height)
            return CGSize(width: max(min(-t.tx / w, 0.2), -0.2), height: max(min(t.ty / h, 0.2), -0.2))
        }.value
    }

    static func standIn(dx: CGFloat = 0, dy: CGFloat = 0) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 300, height: 380)).image { ctx in
            UIColor(white: 0.12, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 380))
            UIColor(white: 0.24, alpha: 1).setFill(); ctx.cgContext.fillEllipse(in: CGRect(x: 90 + dx, y: 150 + dy, width: 120, height: 130))
            UIColor(white: 0.18, alpha: 1).setFill(); ctx.fill(CGRect(x: 40 + dx, y: 60 + dy, width: 60, height: 70))
            UIColor(white: 0.08, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 300 + dy, width: 300, height: 80))
        }
    }

    /// A faint edge contour of the saved reference.
    static func contour(_ image: UIImage?) async -> UIImage? {
        guard let image, let ci = CIImage(image: image) else { return nil }
        return await Task.detached {
            // Edges as an alpha mask, normalised to the picture's own strongest edge, so the
            // contour can be drawn in bone over any frame.
            let context = CIContext(options: [.workingColorSpace: NSNull()])
            let edges = CIFilter.edges()
            edges.inputImage = ci
            edges.intensity = 1
            let thick = CIFilter.morphologyMaximum()
            thick.inputImage = edges.outputImage
            thick.radius = Float(max(ci.extent.width / 300, 1.5))
            guard let thickOut = thick.outputImage?.cropped(to: ci.extent) else { return nil }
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
            guard let out = mask.outputImage, let cg = context.createCGImage(out, from: ci.extent) else { return nil }
            return UIImage(cgImage: cg)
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

/// A code seen by the scanner: its payload and symbology.
struct FoilCode: Equatable {
    var payload: String
    var symbology: VNBarcodeSymbology
}

/// VisionKit scanner that reports the code currently in view (added, updated, removed).
struct FoilScanner: UIViewControllerRepresentable {
    let onValue: (FoilCode?) -> Void
    static var isAvailable: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let s = DataScannerViewController(recognizedDataTypes: [.barcode()], qualityLevel: .balanced,
                                          recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: true,
                                          isHighlightingEnabled: false)
        s.delegate = context.coordinator
        try? s.startScanning()
        return s
    }
    func updateUIViewController(_ c: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ c: DataScannerViewController, coordinator: Coordinator) { c.stopScanning() }
    func makeCoordinator() -> Coordinator { Coordinator(onValue: onValue) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onValue: (FoilCode?) -> Void
        init(onValue: @escaping (FoilCode?) -> Void) { self.onValue = onValue }
        private func report(_ all: [RecognizedItem]) {
            let v = all.compactMap { item -> FoilCode? in
                if case .barcode(let b) = item, let p = b.payloadStringValue { return FoilCode(payload: p, symbology: b.observation.symbology) }
                return nil
            }.first
            onValue(v)
        }
        func dataScanner(_ s: DataScannerViewController, didAdd a: [RecognizedItem], allItems: [RecognizedItem]) { report(allItems) }
        func dataScanner(_ s: DataScannerViewController, didUpdate u: [RecognizedItem], allItems: [RecognizedItem]) { report(allItems) }
        func dataScanner(_ s: DataScannerViewController, didRemove r: [RecognizedItem], allItems: [RecognizedItem]) { report(allItems) }
    }
}

/// Regenerates a code's actual modules: a 2-D grid (QR, Aztec, PDF417) or a row of bars (Code 128, EAN/UPC).
enum FoilSymbol {
    enum Modules: Equatable { case grid([[Bool]]), bars([Bool]) }

    static func modules(_ code: FoilCode) -> Modules? {
        let data = Data(code.payload.utf8)
        func image(_ f: CIFilter) -> CGImage? {
            guard let out = f.outputImage else { return nil }
            return CIContext().createCGImage(out, from: out.extent)
        }
        switch code.symbology {
        case .qr, .microQR:
            let f = CIFilter.qrCodeGenerator(); f.message = data; f.correctionLevel = "M"
            return image(f).map { .grid(grid($0, quiet: 1)) }
        case .aztec:
            let f = CIFilter.aztecCodeGenerator(); f.message = data
            return image(f).map { .grid(grid($0, quiet: 0)) }
        case .pdf417, .microPDF417:
            let f = CIFilter.pdf417BarcodeGenerator(); f.message = data
            return image(f).map { .grid(grid($0, quiet: 0)) }
        case .ean8:
            return ean8(code.payload).map { .bars($0) }
        case .upce:
            return upce(code.payload).map { .bars($0) }
        case .ean13:
            return ean13(code.payload).map { .bars($0) }
        default:
            let f = CIFilter.code128BarcodeGenerator(); f.message = data; f.quietSpace = 0
            return image(f).map { .bars(bars($0)) }
        }
    }

    /// One module per pixel run of the generator's output.
    private static func pixels(_ cg: CGImage) -> (w: Int, h: Int, dark: (Int, Int) -> Bool) {
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 255, count: w * h)
        let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let copy = buf
        return (w, h, { x, y in copy[y * w + x] < 128 })
    }

    private static func grid(_ cg: CGImage, quiet: Int) -> [[Bool]] {
        let p = pixels(cg)
        // Generators emit one pixel per module; strip the quiet zone.
        let q = p.w > 2 * quiet + 4 ? quiet : 0
        return (q..<(p.h - q)).map { y in (q..<(p.w - q)).map { x in p.dark(x, y) } }
    }

    private static func bars(_ cg: CGImage) -> [Bool] {
        let p = pixels(cg)
        return (0..<p.w).map { p.dark($0, p.h / 2) }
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

    /// EAN-13 / UPC-A modules (95), for retail codes the generators don't cover.
    static func ean13(_ payload: String) -> [Bool]? {
        var digits = payload.compactMap(\.wholeNumberValue)
        if digits.count == 12, payload.count == 12 { digits.insert(0, at: 0) }   // UPC-A
        guard digits.count == 13 else { return nil }
        let l = ["0001101", "0011001", "0010011", "0111101", "0100011", "0110001", "0101111", "0111011", "0110111", "0001011"]
        let g = ["0100111", "0110011", "0011011", "0100001", "0011101", "0111001", "0000101", "0010001", "0001001", "0010111"]
        let r = ["1110010", "1100110", "1101100", "1000010", "1011100", "1001110", "1010000", "1000100", "1001000", "1110100"]
        let parity = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG", "LGGLLG", "LGGGLL", "LGLGLG", "LGLGGL", "LGGLGL"]
        var s = "101"
        for (i, kind) in parity[digits[0]].enumerated() { s += (kind == "L" ? l : g)[digits[i + 1]] }
        s += "01010"
        for i in 7..<13 { s += r[digits[i]] }
        s += "101"
        return s.map { $0 == "1" }
    }
}

struct FoilScan: View {
    let step: MissionStep
    let expected: String?
    /// The symbology the code was registered with (its stand-in is drawn in that geometry).
    var symbology: VNBarcodeSymbology = .qr
    let onSolved: () -> Void
    @State private var value: FoilCode?
    @State private var modules: FoilSymbol.Modules?
    @State private var shown: Double?
    @State private var since: Date?
    @State private var done = false
    @State private var wrong = false

    private var hold: Double { FoilSpec.scanHold(step.difficulty) }

    var body: some View {
        content.onAppear {
            if DebugScene.held {
                let code = FoilCode(payload: expected ?? "RISE-STAND-IN", symbology: symbology)
                value = code; modules = FoilSymbol.modules(code)
                shown = 0.7   // the modules part-way risen, held still for the capture
            }
        }
    }

    private var content: some View {
        VStack(spacing: 14) {
            FoilInstruction(text: done ? "Embossed" : "Hold a code in the cut",
                            detail: wrong ? "A different code" : (done ? nil : "Keep it readable for \(hold.formatted()) s"))
                .padding(.top, 20)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: since == nil)) { ctx in
                let f = since.map { min(ctx.date.timeIntervalSince($0) / hold, 1) } ?? 0
                // The cut, with the observed symbol's own modules rising in its rim as it is held.
                ZStack {
                    Emboss(modules: modules, progress: shown ?? (done ? 1 : f))
                        .mask {
                            // Only the rim: the plate less the cut's opening.
                            Rectangle().overlay(RoundedRectangle(cornerRadius: 8).padding(EdgeInsets(top: 44, leading: 44, bottom: 44, trailing: 44)).blendMode(.destinationOut))
                                .compositingGroup()
                        }
                        .accessibilityHidden(true)
                    ZStack {
                        if FoilScanner.isAvailable {
                            FoilScanner { see($0) }
                        } else {
                            // Simulator: press and hold the cut to present a stand-in of the saved code.
                            Color(white: 0.08)
                                .overlay(Text(value == nil ? "press and hold: stand-in code" : "stand-in code in view").font(.foil(12)).engraved(FoilInk.boneFaint))
                                .gesture(DragGesture(minimumDistance: 0)
                                    .onChanged { _ in if value == nil { see(FoilCode(payload: expected ?? "RISE-STAND-IN", symbology: symbology)) } }
                                    .onEnded { _ in see(nil) })
                        }
                    }
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(LinearGradient(colors: [.black, FoilInk.bone.opacity(0.35)], startPoint: .top, endPoint: .bottom), lineWidth: 1.4))
                    .padding(44)
                }
                .frame(height: 320)
                .padding(.horizontal, 18)
                .onChange(of: f >= 1) { _, full in if full { finish() } }
            }
            Spacer()
        }
    }

    private func see(_ v: FoilCode?) {
        guard !done else { return }
        if let v, let expected, v.payload != expected {
            wrong = true
            value = nil
            since = nil
            return
        }
        wrong = false
        if v != value {
            value = v
            since = v == nil ? nil : Date()
            if let v { modules = FoilSymbol.modules(v); FoilHaptics.detent() }
        }
    }

    private func finish() {
        guard !done else { return }
        done = true
        since = nil
        FoilHaptics.knock()
        Task { try? await Task.sleep(for: .milliseconds(650)); onSolved() }
    }

    /// The actual modules, embossed: a lit top-left lip and a shadowed lower-right lip on each,
    /// rising column by column with the hold.
    private struct Emboss: View {
        let modules: FoilSymbol.Modules?
        let progress: Double
        var body: some View {
            Canvas { g, size in
                guard let modules else { return }
                func raise(_ r: CGRect, _ h: Double) {
                    let o = CGFloat(h) * 1.2
                    g.fill(Path(r.offsetBy(dx: o, dy: o)), with: .color(.black.opacity(0.7 * h)))
                    g.fill(Path(r.offsetBy(dx: -o * 0.5, dy: -o * 0.5)), with: .color(FoilInk.bone.opacity(0.45 * h)))
                    g.fill(Path(r), with: .color(FoilInk.violet.opacity(0.25 + 0.5 * h)))
                }
                switch modules {
                case .grid(let rows):
                    let n = max(rows.count, 1), m = max(rows.first?.count ?? 1, 1)
                    let cell = min(size.height / CGFloat(n), size.width / CGFloat(m))
                    let x0 = (size.width - cell * CGFloat(m)) / 2
                    for (y, row) in rows.enumerated() {
                        for (x, dark) in row.enumerated() where dark {
                            let f = Double(x) / Double(m)
                            let h = max(0, min(1, (progress * 1.3 - f * 0.3)))
                            raise(CGRect(x: x0 + CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell), h)
                        }
                    }
                case .bars(let b):
                    let w = min(size.width / CGFloat(max(b.count, 1)), 4)
                    let x0 = (size.width - w * CGFloat(b.count)) / 2
                    for (i, dark) in b.enumerated() where dark {
                        let f = Double(i) / Double(b.count)
                        let h = max(0, min(1, (progress * 1.3 - f * 0.3)))
                        raise(CGRect(x: x0 + CGFloat(i) * w, y: 10, width: w, height: size.height - 20), h)
                    }
                }
            }
        }
    }
}
