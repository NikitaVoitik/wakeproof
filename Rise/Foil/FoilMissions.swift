import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreMotion
import SwiftUI
import VisionKit

/// One layer of the contact. Each mission is the same foil doing one thing, not a
/// separate minigame: impressions you press, ridges that register, cuts that fill.
struct FoilMissionLayer: View {
    let step: MissionStep
    let config: AlarmConfig?
    @Binding var holdProgress: Double
    let onSolved: () -> Void

    var body: some View {
        switch step.kind {
        case .math: FoilMath(step: step, onSolved: onSolved)
        case .shake: FoilShake(step: step, onSolved: onSolved)
        case .memory: FoilMemory(step: step, onSolved: onSolved)
        case .typing: FoilTypingLayer(step: step, onSolved: onSolved)
        case .walk: FoilWalk(step: step, onSolved: onSolved)
        case .order: FoilOrder(step: step, onSolved: onSolved)
        case .photo:
            if let photo = step.photoID ?? config?.photoID, DarkroomCamera.isAvailable {
                FoilPhoto(step: step, photoID: photo, onSolved: onSolved)
            } else {
                fallback("No reference photo or camera here", onSolved: onSolved)
            }
        case .scan:
            if FoilScanner.isAvailable || DebugScene.fakeCamera {
                FoilScan(step: step, expected: config?.scanPayload, onSolved: onSolved)
            } else {
                fallback("No code scanner here", onSolved: onSolved)
            }
        case .none: FoilHold(step: step, progress: $holdProgress, onSolved: onSolved)
        }
    }

    private func fallback(_ why: String, onSolved: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Text("\(why) · Math instead").font(.foil(12)).engraved(FoilInk.amberDim).padding(.top, 8)
            FoilMath(step: MissionStep(kind: .math, difficulty: step.difficulty), onSolved: onSolved)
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

/// A round impression pressed into the foil.
struct FoilImpression<Label: View>: View {
    var pressed = false
    var sunk = false
    @ViewBuilder var label: Label
    var body: some View {
        ZStack {
            Circle().fill(
                RadialGradient(colors: sunk ? [FoilInk.carbon, FoilInk.violetDeep] : [FoilInk.violet.opacity(0.95), FoilInk.violetDeep],
                               center: UnitPoint(x: 0.35, y: 0.3), startRadius: 2, endRadius: 60))
            Circle().strokeBorder(LinearGradient(colors: [.black.opacity(0.7), FoilInk.bone.opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
            label
        }
        .scaleEffect(pressed ? 0.94 : 1)
        .shadow(color: .black.opacity(sunk ? 0 : 0.5), radius: sunk ? 0 : 4, x: 1, y: 2)
    }
}

// MARK: Math

struct FoilMath: View {
    let step: MissionStep
    let onSolved: () -> Void
    @State private var eq = FoilEquation.random(.normal)
    @State private var input = ""
    @State private var meet = false
    @State private var lift = false
    @State private var kicks = 0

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
            // Ten large numeral impressions.
            VStack(spacing: 12) {
                ForEach([[1, 2, 3, 4, 5], [6, 7, 8, 9, 0]], id: \.self) { row in
                    HStack(spacing: 12) {
                        ForEach(row, id: \.self) { n in
                            Button { digit(n) } label: {
                                FoilImpression { Text("\(n)").font(.system(size: 30, weight: .light).monospacedDigit()).engraved() }
                                    .frame(width: 60, height: 60)
                            }
                            .buttonStyle(FoilPressStyle())
                            .accessibilityLabel("\(n)")
                        }
                    }
                }
                HStack(spacing: 12) {
                    Button { if !input.isEmpty { input.removeLast() } } label: {
                        FoilImpression { Image(systemName: "delete.left").font(.system(size: 18)).engraved(FoilInk.boneDim) }.frame(width: 60, height: 60)
                    }
                    .buttonStyle(FoilPressStyle()).accessibilityLabel("Delete")
                    Button(action: check) {
                        FoilImpression { equalsGlyph(gap: 10).frame(width: 30, height: 22) }.frame(width: 192, height: 60)
                    }
                    .buttonStyle(FoilPressStyle()).accessibilityLabel("Equals")
                }
            }
            .padding(.bottom, 12)
        }
        .onAppear { eq = .random(step.difficulty) }
    }

    private var equals: some View { equalsGlyph(gap: meet ? 0 : 12).frame(width: 34, height: 26) }

    private func equalsGlyph(gap: CGFloat) -> some View {
        VStack(spacing: gap) {
            Capsule().frame(height: 3)
            Capsule().frame(height: 3)
        }
        .engraved()
    }

    private func digit(_ n: Int) {
        guard input.count < 4 else { return }
        input.append(String(n))
        FoilHaptics.detent()
    }

    private func check() {
        guard Int(input) == eq.answer else {
            FoilHaptics.slip()
            withAnimation(.linear(duration: 0.3)) { kicks += 1 }
            input = ""
            return
        }
        // With the correct answer the two bars meet and the equation lifts cleanly out.
        withAnimation(.easeIn(duration: 0.22)) { meet = true }
        withAnimation(.easeIn(duration: 0.35).delay(0.25)) { lift = true }
        Task { try? await Task.sleep(for: .milliseconds(620)); onSolved() }
    }
}

struct FoilPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.93 : 1).brightness(configuration.isPressed ? -0.06 : 0)
    }
}

// MARK: Shake

struct FoilShake: View {
    let step: MissionStep
    let onSolved: () -> Void
    @State private var count = 0
    @State private var motion = CMMotionManager()
    @State private var phase = 0   // 0 rest, 1 went out
    @State private var outAt = Date.distantPast

    private var target: Int { FoilSpec.shakeCycles(step.difficulty) }

    var body: some View {
        VStack(spacing: 28) {
            FoilInstruction(text: "Shake out and back", detail: "\(max(target - count, 0)) to register")
                .padding(.top, 30)
            Spacer()
            // Two offset sets of ridges; each shake advances them one tooth.
            Canvas { g, size in
                let teeth = target
                let pitch = size.width / CGFloat(teeth + 1)
                let offset = pitch / 2 * CGFloat(1 - min(Double(count) / Double(target), 1))
                for i in 0..<teeth {
                    let x = pitch * (CGFloat(i) + 1)
                    g.fill(Path(roundedRect: CGRect(x: x - 3, y: size.height / 2 - 46, width: 6, height: 42), cornerRadius: 3),
                           with: .color(FoilInk.bone.opacity(0.8)))
                    g.fill(Path(roundedRect: CGRect(x: x - 3 + offset, y: size.height / 2 + 4, width: 6, height: 42), cornerRadius: 3),
                           with: .color(FoilInk.boneDim))
                }
            }
            .frame(height: 120)
            .padding(.horizontal, 30)
            .animation(.spring(response: 0.25, dampingFraction: 0.55), value: count)
            .accessibilityLabel("\(count) of \(target) shakes")
            Spacer()
            #if DEBUG
            if !motion.isAccelerometerAvailable {
                Button("Simulate a shake (no accelerometer)") { advance() }.font(.foil(12)).foregroundStyle(FoilInk.boneFaint)
            }
            #endif
        }
        .onAppear {
            count = min(DebugScene.shakeCount ?? 0, target - 1)
            start()
        }
        .onDisappear { motion.stopAccelerometerUpdates() }
    }

    private func start() {
        guard motion.isAccelerometerAvailable else { return }
        motion.accelerometerUpdateInterval = 1.0 / 50
        motion.startAccelerometerUpdates(to: .main) { data, _ in
            guard let a = data?.acceleration else { return }
            let g = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
            // A deliberate out-and-back: a hard peak, then a return toward rest within 0.7 s.
            if phase == 0, g > 2.0 { phase = 1; outAt = Date() }
            else if phase == 1, g < 1.25 {
                phase = 0
                if Date().timeIntervalSince(outAt) < 0.7 { advance() }
            }
        }
    }

    private func advance() {
        guard count < target else { return }
        count += 1
        FoilHaptics.tooth()
        if count >= target {
            motion.stopAccelerometerUpdates()
            Task { try? await Task.sleep(for: .milliseconds(350)); onSolved() }
        }
    }
}

// MARK: Memory

struct FoilMemory: View {
    let step: MissionStep
    let onSolved: () -> Void
    @State private var sequence: [Int] = []
    @State private var lit: Int?
    @State private var playing = true
    @State private var entered = 0
    @State private var transfer = false
    @State private var replay = 0

    var body: some View {
        VStack(spacing: 24) {
            FoilInstruction(text: playing ? "Watch the tiles" : "Repeat the sequence",
                            detail: "\(FoilSpec.memoryTiles(step.difficulty)) tiles · \(entered) entered")
                .padding(.top, 30)
            Spacer()
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(0..<9, id: \.self) { i in
                    let on = lit == i || (transfer && sequence.contains(i))
                    RoundedRectangle(cornerRadius: 14)
                        .fill(on ? (transfer ? FoilInk.carbonInk.opacity(0.7) : FoilInk.amber.opacity(0.75)) : FoilInk.violetDeep)
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.black.opacity(0.6), lineWidth: 1))
                        .aspectRatio(1, contentMode: .fit)
                        .shadow(color: .black.opacity(0.5), radius: 3, y: 2)
                        .onTapGesture { tap(i) }
                        .accessibilityLabel("Tile \(i + 1)")
                        .accessibilityAddTraits(.isButton)
                }
            }
            .padding(.horizontal, 36)
            Spacer()
        }
        .task(id: replay) { await play() }
    }

    private func play() async {
        if sequence.isEmpty { sequence = Array((0..<9).shuffled().prefix(FoilSpec.memoryTiles(step.difficulty))) }
        playing = true
        entered = 0
        try? await Task.sleep(for: .milliseconds(600))
        for i in sequence {
            guard !Task.isCancelled else { return }
            lit = i
            try? await Task.sleep(for: .milliseconds(520))
            lit = nil
            try? await Task.sleep(for: .milliseconds(180))
        }
        playing = false
    }

    private func tap(_ i: Int) {
        guard !playing, !transfer else { return }
        if sequence[entered] == i {
            entered += 1
            lit = i
            FoilHaptics.detent()
            Task { try? await Task.sleep(for: .milliseconds(160)); if lit == i { lit = nil } }
            if entered == sequence.count {
                // The last correct touch transfers the complete pattern through the sheet.
                withAnimation(.easeInOut(duration: 0.5)) { transfer = true }
                Task { try? await Task.sleep(for: .milliseconds(750)); onSolved() }
            }
        } else {
            // A mistake replays this layer's sequence.
            FoilHaptics.slip()
            replay += 1
        }
    }
}

// MARK: Typing

struct FoilTypingLayer: View {
    let step: MissionStep
    let onSolved: () -> Void
    @State private var input = ""
    @State private var sealed = false
    @FocusState private var focused: Bool

    private var phrase: String { FoilSpec.phrase(step) }

    var body: some View {
        let matched = FoilTyping.matched(input, target: phrase, difficulty: step.difficulty)
        VStack(spacing: 18) {
            FoilInstruction(text: "Fill the cut", detail: FoilSpec.consequence(step))
                .padding(.top, 24)
            // The phrase cut into the surface: each matching character fills its cut.
            cut(matched: matched)
                .padding(.horizontal, 24)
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
        .onAppear { focused = true }
        .onChange(of: input) { old, new in
            let m = FoilTyping.matched(new, target: phrase, difficulty: step.difficulty)
            if m > FoilTyping.matched(old, target: phrase, difficulty: step.difficulty) { FoilHaptics.detent() }
            if m >= phrase.count, !sealed {
                withAnimation(.easeInOut(duration: 0.4)) { sealed = true }
                focused = false
                Task { try? await Task.sleep(for: .milliseconds(500)); onSolved() }
            }
        }
    }

    private func cut(matched: Int) -> some View {
        var text = AttributedString()
        for (i, c) in phrase.enumerated() {
            var a = AttributedString(String(c))
            a.foregroundColor = i < matched ? FoilInk.bone : FoilInk.boneFaint.opacity(0.5)
            text += a
        }
        return Text(text)
            .font(.system(size: 30, weight: .regular, design: .serif))
            .multilineTextAlignment(.center)
            .shadow(color: .black.opacity(0.9), radius: 0, x: 0, y: -1)
            .overlay(alignment: .bottom) {
                // The seam: closes when the last character matches.
                Rectangle().fill(FoilInk.bone.opacity(sealed ? 0.0 : 0.25)).frame(height: sealed ? 0 : 1).offset(y: 6)
            }
            .scaleEffect(y: sealed ? 0.96 : 1)
    }
}

// MARK: Walk

struct FoilWalk: View {
    let step: MissionStep
    let onSolved: () -> Void
    @State private var pedometer = CMPedometer()
    @State private var steps = 0
    @State private var unavailable = false

    private var target: Int { FoilSpec.walkSteps(step) }

    var body: some View {
        if unavailable && !DebugScene.active {
            VStack {
                Text("Step counting is off · Math instead").font(.foil(12)).engraved(FoilInk.amberDim).padding(.top, 8)
                FoilMath(step: MissionStep(kind: .math, difficulty: step.difficulty), onSolved: onSolved)
            }
        } else {
            VStack(spacing: 18) {
                FoilInstruction(text: "Walk")
                    .padding(.top, 24)
                Text("\(max(target - steps, 0))")
                    .font(.system(size: 120, weight: .ultraLight).monospacedDigit())
                    .engraved(depth: 2)
                    .contentTransition(.numericText(countsDown: true))
                    .accessibilityLabel("\(max(target - steps, 0)) steps to go")
                // A compressed strip extending toward the far print; each step flattens one tread.
                Canvas { g, size in
                    let n = min(target, 60)
                    let flat = Int(Double(steps) / Double(target) * Double(n))
                    for i in 0..<n {
                        let f = CGFloat(i) / CGFloat(n)
                        let y = size.height * (1 - f)
                        let w = size.width * (1 - f * 0.65)
                        let x = (size.width - w) / 2
                        let h: CGFloat = i < flat ? 1 : 3.5 * (1 - f * 0.5)
                        g.fill(Path(roundedRect: CGRect(x: x, y: y - h, width: w, height: h), cornerRadius: 1),
                               with: .color(i < flat ? FoilInk.boneFaint.opacity(0.35) : FoilInk.bone.opacity(0.7 - Double(f) * 0.4)))
                    }
                }
                .frame(height: 220)
                .padding(.horizontal, 30)
                .animation(.easeOut(duration: 0.2), value: steps)
                #if DEBUG
                if unavailable {
                    Button("Simulate a step (no pedometer)") { add(1) }.font(.foil(12)).foregroundStyle(FoilInk.boneFaint)
                }
                #endif
                Spacer()
            }
            .onAppear(perform: start)
            .onDisappear { pedometer.stopUpdates() }
        }
    }

    private func start() {
        if DebugScene.active, let n = DebugScene.shakeCount { steps = n }
        guard CMPedometer.isStepCountingAvailable(), CMPedometer.authorizationStatus() != .denied,
              CMPedometer.authorizationStatus() != .restricted else { unavailable = true; return }
        pedometer.startUpdates(from: Date()) { data, error in
            Task { @MainActor in
                if error != nil { unavailable = true; return }
                guard let n = data?.numberOfSteps.intValue else { return }
                add(n - steps)
            }
        }
    }

    private func add(_ n: Int) {
        guard n > 0, steps < target else { return }
        steps += n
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
    let onSolved: () -> Void
    @State private var spots: [CGPoint] = []
    @State private var next = 1
    @State private var released = false

    private var count: Int { FoilSpec.orderCount(step.difficulty) }

    var body: some View {
        VStack(spacing: 8) {
            FoilInstruction(text: "Press them in order", detail: "1 to \(count) · next \(min(next, count))")
                .padding(.top, 24)
            GeometryReader { geo in
                ZStack {
                    ForEach(Array(spots.enumerated()), id: \.offset) { i, p in
                        let n = i + 1
                        Button { press(n) } label: {
                            FoilImpression(sunk: n < next) {
                                Text("\(n)").font(.system(size: 24, weight: .light).monospacedDigit()).engraved(n < next ? FoilInk.boneFaint : FoilInk.bone)
                            }
                            .frame(width: 62, height: 62)
                            .scaleEffect(released ? 0.92 : (n < next ? 0.9 : 1))
                        }
                        .buttonStyle(FoilPressStyle())
                        .position(x: p.x * geo.size.width, y: p.y * geo.size.height)
                        .accessibilityLabel("\(n)")
                    }
                }
            }
            .padding(20)
        }
        .onAppear { if spots.isEmpty { scatter() } }
    }

    /// Widely spaced blisters, scattered once.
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
        guard n == next else {
            if n >= next { FoilHaptics.slip() }
            return
        }
        next += 1
        FoilHaptics.tooth()
        if next > count {
            // The last releases the tension in the entire field.
            withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) { released = true }
            Task { try? await Task.sleep(for: .milliseconds(500)); onSolved() }
        }
    }
}

// MARK: Hold

struct FoilHold: View {
    let step: MissionStep
    @Binding var progress: Double
    let onSolved: () -> Void
    @State private var start: Date?
    @State private var thumb = CGPoint(x: 0, y: 0)
    @State private var done = false

    private var duration: Double { FoilSpec.holdSeconds(step.difficulty) }

    var body: some View {
        VStack {
            FoilInstruction(text: "Put a thumb in the hollow", detail: "\(Int(duration)) seconds")
                .padding(.top, 24)
            Spacer()
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: start == nil)) { ctx in
                let elapsed = start.map { ctx.date.timeIntervalSince($0) } ?? 0
                ZStack {
                    Ellipse()
                        .fill(RadialGradient(colors: [.black.opacity(0.55 + 0.3 * progress), FoilInk.violetDeep.opacity(0.4), .clear],
                                             center: .center, startRadius: 6, endRadius: 150))
                        .frame(width: 290, height: 250)
                    if start != nil {
                        Text("\(String(format: "%.1f", max(duration - elapsed, 0))) s")
                            .font(.foilMono(26, .light)).engraved()
                            .position(x: thumb.x, y: thumb.y - 70)
                    } else if !done {
                        Text("hold").font(.foil(14)).engraved(FoilInk.boneFaint)
                    }
                }
                .frame(width: 300, height: 280)
                .onChange(of: elapsed) { _, e in
                    guard start != nil else { return }
                    progress = min(e / duration, 1)
                    if e >= duration, !done {
                        done = true
                        start = nil
                        FoilHaptics.knock()   // the two surfaces meet with a soft knock
                        onSolved()
                    }
                }
            }
            .contentShape(Ellipse())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in thumb = v.location; if start == nil, !done { start = Date() } }
                .onEnded { _ in
                    guard !done else { return }
                    start = nil
                    // Released early: it springs back.
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.5)) { progress = 0 }
                })
            .accessibilityElement()
            .accessibilityLabel("Hollow")
            .accessibilityHint("Touch and hold for \(Int(duration)) seconds.")
            .accessibilityAction { onSolved() }
            Spacer()
        }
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

    var body: some View {
        VStack(spacing: 16) {
            FoilInstruction(text: "Frame the same place", detail: miss.map { "Not yet · \(Int($0 * 100))% alike" } ?? "Press the opening to sample it")
                .padding(.top, 20)
            ZStack {
                FoilCameraFeed(camera: camera)
                if let contour {
                    Image(uiImage: contour).resizable().scaledToFill().opacity(registered ? 0.9 : 0.32).blendMode(.screen)
                }
                if registered, let ref = PhotoStore.thumbnail(photoID) {
                    // The two views register into one quiet photographic impression.
                    Image(uiImage: ref).resizable().scaledToFill().saturation(0).opacity(0.55).blendMode(.multiply)
                }
                if checking { Text("sampling…").font(.foil(13)).engraved() }
            }
            .frame(height: 380)
            .clipShape(.rect(cornerRadius: 26))
            .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(.black.opacity(0.8), lineWidth: 6))
            .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(FoilInk.bone.opacity(0.15), lineWidth: 1))
            .padding(.horizontal, 20)
            .onTapGesture { sample() }
            .accessibilityElement()
            .accessibilityLabel("Photo opening")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { sample() }
            Spacer()
        }
        .task {
            camera.start()
            contour = await Self.contour(PhotoStore.thumbnail(photoID))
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
                if DebugScene.fakeCamera { succeed(); return }
                #endif
                guard let image, let d = await PhotoStore.distance(from: photoID, to: image) else { FoilHaptics.slip(); return }
                if d <= FoilSpec.photoTolerance(step.difficulty) { succeed() } else {
                    miss = Double(max(0, min(1, 1 - d / 1.2)))
                    FoilHaptics.slip()
                }
            }
        }
    }

    private func succeed() {
        withAnimation(.easeInOut(duration: 0.6)) { registered = true }
        Task { try? await Task.sleep(for: .milliseconds(800)); onSolved() }
    }

    /// A faint edge contour of the saved reference.
    static func contour(_ image: UIImage?) async -> UIImage? {
        guard let image, let ci = CIImage(image: image) else { return nil }
        return await Task.detached {
            let edges = CIFilter.edges()
            edges.inputImage = ci
            edges.intensity = 4
            guard let out = edges.outputImage, let cg = CIContext().createCGImage(out, from: ci.extent) else { return nil }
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

/// VisionKit scanner that reports the value currently in view (added, updated, removed).
struct FoilScanner: UIViewControllerRepresentable {
    let onValue: (String?) -> Void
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
        let onValue: (String?) -> Void
        init(onValue: @escaping (String?) -> Void) { self.onValue = onValue }
        private func report(_ all: [RecognizedItem]) {
            let v = all.compactMap { item -> String? in
                if case .barcode(let b) = item { return b.payloadStringValue }
                return nil
            }.first
            onValue(v)
        }
        func dataScanner(_ s: DataScannerViewController, didAdd a: [RecognizedItem], allItems: [RecognizedItem]) { report(allItems) }
        func dataScanner(_ s: DataScannerViewController, didUpdate u: [RecognizedItem], allItems: [RecognizedItem]) { report(allItems) }
        func dataScanner(_ s: DataScannerViewController, didRemove r: [RecognizedItem], allItems: [RecognizedItem]) { report(allItems) }
    }
}

struct FoilScan: View {
    let step: MissionStep
    let expected: String?
    let onSolved: () -> Void
    @State private var value: String?
    @State private var since: Date?
    @State private var done = false
    @State private var wrong = false

    private var hold: Double { FoilSpec.scanHold(step.difficulty) }

    var body: some View {
        VStack(spacing: 14) {
            FoilInstruction(text: "Hold a code in the cut",
                            detail: wrong ? "A different code" : "Keep it readable for \(hold.formatted()) s")
                .padding(.top, 20)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: since == nil)) { ctx in
                let f = since.map { min(ctx.date.timeIntervalSince($0) / hold, 1) } ?? 0
                ZStack {
                    if FoilScanner.isAvailable {
                        FoilScanner { see($0) }
                    } else {
                        // Simulator: press and hold the cut to present a stand-in code.
                        Color(white: 0.08)
                            .overlay(Text(value == nil ? "press and hold: stand-in code" : "stand-in code in view").font(.foil(12)).engraved(FoilInk.boneFaint))
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { _ in if value == nil { see(expected ?? "RISE-STAND-IN") } }
                                .onEnded { _ in see(nil) })
                    }
                }
                .frame(height: 230)
                .clipShape(.rect(cornerRadius: 8))
                // The decoded bars emboss themselves into the rim as it holds.
                .overlay {
                    RimBars(payload: value ?? "", progress: done ? 1 : f)
                        .allowsHitTesting(false)
                }
                .padding(.horizontal, 18)
                .onChange(of: f >= 1) { _, full in if full { finish() } }
            }
            Spacer()
        }
    }

    private func see(_ v: String?) {
        guard !done else { return }
        if let v, let expected, v != expected {
            wrong = true
            value = nil
            since = nil
            return
        }
        wrong = false
        if v != value {
            value = v
            since = v == nil ? nil : Date()
            if v != nil { FoilHaptics.detent() }
        }
    }

    private func finish() {
        guard !done else { return }
        done = true
        since = nil
        Task { try? await Task.sleep(for: .milliseconds(450)); onSolved() }
    }

    private struct RimBars: View {
        let payload: String
        let progress: Double
        var body: some View {
            Canvas { g, size in
                guard !payload.isEmpty else { return }
                let bytes = Array(payload.utf8)
                let n = Int(Double(64) * progress)
                for i in 0..<n {
                    let b = bytes[i % bytes.count] &+ UInt8(i)
                    let w: CGFloat = b % 3 == 0 ? 3 : 1.4
                    let x = CGFloat(i) / 64 * size.width
                    g.fill(Path(CGRect(x: x, y: -10, width: w, height: 7)), with: .color(FoilInk.bone.opacity(0.75)))
                    g.fill(Path(CGRect(x: size.width - x, y: size.height + 3, width: w, height: 7)), with: .color(FoilInk.bone.opacity(0.75)))
                }
            }
        }
    }
}
