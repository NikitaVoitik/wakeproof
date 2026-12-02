import SwiftUI
import UIKit

/// Inside the alarm: the gap between tonight's finger and tomorrow's, magnified
/// until it fills the phone. The layers keeping the two surfaces apart are the
/// missions; the tooling plate below holds the nine working impressions.
struct FoilChainView: View {
    @Bindable var sheet: FoilSheet
    @State private var sampling: MissionKind?
    @State private var dragKind: MissionKind?
    @State private var dragPoint: CGPoint = .zero
    @State private var layerDrag: (index: Int, offset: CGSize, axis: Axis?)?
    @State private var editingPhrase: Int?
    @State private var phraseText = ""
    @State private var capturing: Int?
    @State private var scanning = false
    @State private var checkDrag: CGFloat?
    @FocusState private var phraseFocused: Bool

    private let layerHeight: CGFloat = 78
    private var size: CGSize { sheet.size }
    private var steps: [MissionStep] { sheet.draft?.config.missions ?? [] }
    private var gapTop: CGFloat { sheet.safeTop + 74 }
    private var plateTop: CGFloat { size.height - sheet.safeBottom - 236 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            surfaces
            layers
            returnFold
            plate
            if let dragKind {
                plateCell(dragKind, active: true)
                    .frame(width: 96, height: 62)
                    .position(dragPoint)
                    .allowsHitTesting(false)
            }
        }
        .coordinateSpace(name: "contact")
        .onAppear { if DebugScene.is("foil-sample") { sampling = .shake } }
        .fullScreenCover(item: Binding(get: { capturing.map { CaptureRequest(index: $0) } }, set: { capturing = $0?.index })) { req in
            DarkroomCamera(title: "The place you'll photograph tomorrow") { image in
                capturing = nil
                if let image { Task { await savePhoto(image, index: req.index) } }
            }
        }
        .fullScreenCover(isPresented: $scanning) {
            FoilRegisterCode { code in
                scanning = false
                if let code { sheet.updateDraft { $0.config.scanPayload = code } }
            }
        }
    }

    private struct CaptureRequest: Identifiable { let index: Int; var id: Int { index } }

    // MARK: The two surfaces

    private var surfaces: some View {
        let bottom = gapTop + CGFloat(max(steps.count, 1)) * layerHeight + 18
        return ZStack(alignment: .topLeading) {
            // Tomorrow's surface: the waking finger meets the first layer first.
            VStack(alignment: .leading, spacing: 2) {
                Text("\(sheet.draft.map { FoilText.time($0.config.hour, $0.config.minute) } ?? "") · you, waking")
                    .font(.foil(13, .semibold)).tracking(0.6)
                Text("first layer runs first").font(.foil(10)).opacity(0.7)
            }
            .engraved(FoilInk.boneDim)
            .position(x: 110, y: gapTop - 34)
            Rectangle().fill(LinearGradient(colors: [FoilInk.carbon, .clear], startPoint: .top, endPoint: .bottom))
                .frame(width: size.width, height: 18).position(x: size.width / 2, y: gapTop - 9)
            // Tonight's surface, below the last layer.
            Rectangle().fill(LinearGradient(colors: [.clear, FoilInk.violet.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                .frame(width: size.width, height: 14).position(x: size.width / 2, y: bottom + 52)
            Text("tonight · \(steps.count) of 4 layers")
                .font(.foil(11)).engraved(FoilInk.boneFaint)
                .position(x: 90, y: bottom + 70)
            Button { sheet.closeChain() } label: {
                Text("Close the contact").font(.foil(13, .semibold)).tracking(0.6).engraved(FoilInk.boneDim).padding(10)
            }
            .buttonStyle(.plain)
            .position(x: size.width - 90, y: sheet.safeTop + 16)
        }
    }

    // MARK: Layers

    private func layerY(_ i: Int) -> CGFloat { gapTop + CGFloat(i) * layerHeight + layerHeight / 2 }

    @ViewBuilder
    private var layers: some View {
        ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
            let drag = layerDrag?.index == i ? layerDrag!.offset : .zero
            let depthAxis = layerDrag?.index == i && layerDrag?.axis == .horizontal
            layerPlate(step, index: i, live: depthAxis ? liveStep(step, dx: drag.width) : step)
                .frame(width: size.width - 36, height: layerHeight - 8)
                .offset(x: depthAxis ? 0 : drag.width, y: depthAxis ? 0 : drag.height)
                .position(x: size.width / 2, y: layerY(i))
                .zIndex(layerDrag?.index == i ? 2 : 0)
                .gesture(layerGesture(i))
        }
    }

    /// While dragged deeper: the stop under the finger, with its actual consequence.
    private func liveStep(_ step: MissionStep, dx: CGFloat) -> MissionStep {
        var s = step
        s.difficulty = FoilStop.at(FoilStop.index(step.difficulty) + Int((dx / 70).rounded()))
        return s
    }

    private func layerPlate(_ step: MissionStep, index: Int, live: MissionStep) -> some View {
        let stop = FoilStop.index(live.difficulty)
        return HStack(spacing: 12) {
            Image(systemName: step.kind.systemImage).font(.system(size: 20, weight: .light)).engraved()
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(FoilSpec.name(step.kind)).font(.foil(16, .semibold)).engraved()
                Text(FoilSpec.consequence(live)).font(.foil(12)).engraved(FoilInk.amber)
                    .contentTransition(.numericText())
                param(step, index: index)
            }
            Spacer(minLength: 4)
            // Three labelled stops: dragging the impression deeper into the foil.
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { k in
                    VStack(spacing: 2) {
                        Circle().fill(k <= stop ? FoilInk.bone.opacity(0.85) : FoilInk.boneFaint.opacity(0.4))
                            .frame(width: 7 + CGFloat(k) * 3, height: 7 + CGFloat(k) * 3)
                        Text(FoilStop.title(FoilStop.at(k))).font(.foil(8.5, k == stop ? .bold : .regular))
                            .engraved(k == stop ? FoilInk.bone : FoilInk.boneFaint)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(LinearGradient(colors: [FoilInk.violet.opacity(0.95 - Double(stop) * 0.15), FoilInk.violetDeep],
                                     startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.75), radius: 4 + CGFloat(stop) * 2, y: 3)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Layer \(index + 1): \(FoilSpec.name(step.kind)), \(FoilStop.title(step.difficulty)), \(FoilSpec.consequence(step))")
        .accessibilityAdjustableAction { dir in setStop(index, FoilStop.index(step.difficulty) + (dir == .increment ? 1 : -1)) }
        .accessibilityAction(named: "Move earlier") { move(index, to: index - 1) }
        .accessibilityAction(named: "Move later") { move(index, to: index + 1) }
        .accessibilityAction(named: "Lift clear") { remove(index) }
    }

    @ViewBuilder
    private func param(_ step: MissionStep, index: Int) -> some View {
        switch step.kind {
        case .typing:
            if editingPhrase == index {
                TextField("Phrase", text: $phraseText)
                    .font(.foil(12)).foregroundStyle(FoilInk.bone)
                    .focused($phraseFocused)
                    .submitLabel(.done)
                    .onSubmit { commitPhrase(index) }
                    .onChange(of: phraseFocused) { _, f in if !f { commitPhrase(index) } }
            } else {
                Text("“\(FoilSpec.phrase(step))” · touch to rewrite").font(.foil(10.5)).engraved(FoilInk.boneDim).lineLimit(1)
                    .onTapGesture {
                        phraseText = FoilSpec.phrase(step)
                        editingPhrase = index
                        phraseFocused = true
                    }
            }
        case .walk:
            // Stretch the step count to set an exact target.
            Text("stretch: \(FoilSpec.walkSteps(step)) steps ⟷").font(.foil(10.5)).engraved(FoilInk.boneDim)
                .padding(.vertical, 2)
                .gesture(DragGesture(minimumDistance: 2).onChanged { v in
                    let base = sheet.draft?.config.missions[index].steps ?? FoilSpec.walkPreset(step.difficulty)
                    let n = min(max(base + Int(v.translation.width / 4), FoilSpec.walkRange.lowerBound), FoilSpec.walkRange.upperBound)
                    if n != FoilSpec.walkSteps(step) {
                        FoilHaptics.detent()
                        sheet.updateDraft { $0.config.missions[index].steps = n }
                    }
                })
                .accessibilityAdjustableAction { dir in
                    sheet.updateDraft { $0.config.missions[index].steps = FoilSpec.walkSteps(step) + (dir == .increment ? 5 : -5) }
                }
        case .photo:
            let ref = step.photoID ?? sheet.draft?.config.photoID
            HStack(spacing: 6) {
                if let ref, let img = PhotoStore.thumbnail(ref) {
                    Image(uiImage: img).resizable().scaledToFill().frame(width: 22, height: 16).clipShape(.rect(cornerRadius: 3))
                }
                Text(ref == nil ? "look through the opening to capture" : "look through to replace").font(.foil(10.5))
            }
            .engraved(ref == nil ? FoilInk.amber : FoilInk.boneDim)
            .onTapGesture { capturing = index }
        case .scan:
            Text(sheet.draft?.config.scanPayload.map { "code \($0.prefix(12)) · touch to replace" } ?? "any code · touch to register yours")
                .font(.foil(10.5)).engraved(FoilInk.boneDim).lineLimit(1)
                .onTapGesture { scanning = true }
        default:
            EmptyView()
        }
    }

    private func commitPhrase(_ index: Int) {
        let p = phraseText.trimmingCharacters(in: .whitespaces)
        sheet.updateDraft { $0.config.missions[index].phrase = p.isEmpty ? nil : p }
        editingPhrase = nil
    }

    private func layerGesture(_ i: Int) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("contact"))
            .onChanged { v in
                var axis = layerDrag?.axis
                if axis == nil { axis = abs(v.translation.width) > abs(v.translation.height) ? .horizontal : .vertical }
                let old = layerDrag?.offset.width ?? 0
                if axis == .horizontal, Int((old / 70).rounded()) != Int((v.translation.width / 70).rounded()) { FoilHaptics.detent() }
                layerDrag = (i, v.translation, axis)
            }
            .onEnded { v in
                defer { withAnimation(.snappy) { layerDrag = nil } }
                guard let axis = layerDrag?.axis else { return }
                if axis == .horizontal {
                    // Released at a stop: Easy, Medium or Hard.
                    if abs(v.translation.width) > size.width * 0.7, v.translation.width < 0 { remove(i); return }
                    setStop(i, FoilStop.index(steps[i].difficulty) + Int((v.translation.width / 70).rounded()))
                } else {
                    let y = layerY(i) + v.translation.height
                    // Lifted clear of the gap: removed.
                    if y > plateTop - 10 || y < gapTop - 60 { remove(i); return }
                    let target = min(max(Int(((y - gapTop) / layerHeight).rounded(.down)), 0), steps.count - 1)
                    move(i, to: target)
                }
            }
    }

    private func setStop(_ i: Int, _ k: Int) {
        sheet.updateDraft { $0.config.missions[i].difficulty = FoilStop.at(k) }
    }

    private func move(_ i: Int, to j: Int) {
        guard steps.indices.contains(i), steps.indices.contains(j), i != j else { return }
        FoilHaptics.knock()
        sheet.updateDraft { d in
            let s = d.config.missions.remove(at: i)
            d.config.missions.insert(s, at: j)
        }
    }

    private func remove(_ i: Int) {
        guard steps.indices.contains(i) else { return }
        FoilHaptics.slip()
        sheet.updateDraft { $0.config.missions.remove(at: i) }
    }

    private func insert(_ kind: MissionKind, at y: CGFloat) {
        guard steps.count < AlarmConfig.maxMissions else { FoilHaptics.slip(); return }
        let index = min(max(Int(((y - gapTop) / layerHeight).rounded()), 0), steps.count)
        FoilHaptics.knock()
        sheet.updateDraft { $0.config.missions.insert(MissionStep(kind: kind, difficulty: .normal), at: index) }
    }

    // MARK: The wake-up check: a return fold from the last mission's exit face

    private var returnFold: some View {
        let minutes = sheet.draft?.config.wakeCheckMinutes ?? 0
        let base = gapTop + CGFloat(max(steps.count, 1)) * layerHeight - 4
        let pulled = checkDrag ?? FoilWakeCheck.distance(forMinutes: minutes)
        let m = FoilWakeCheck.minutes(forDistance: pulled)
        let h = min(pulled, 220) * 0.28 + 8
        return ZStack(alignment: .topLeading) {
            Path { p in
                p.move(to: CGPoint(x: size.width - 60, y: base))
                p.addQuadCurve(to: CGPoint(x: size.width - 60 - h * 1.2, y: base + h), control: CGPoint(x: size.width - 40, y: base + h))
            }
            .stroke(FoilInk.bone.opacity(m > 0 ? 0.6 : 0.2), lineWidth: 2)
            VStack(alignment: .trailing, spacing: 1) {
                Text(FoilWakeCheck.label(m)).font(.foil(11, .semibold))
                Text(m > 0 ? "tuck flush to turn it off" : "pull out 3–30 min for a check").font(.foil(9)).opacity(0.7)
            }
            .engraved(m > 0 ? FoilInk.bone : FoilInk.boneFaint)
            .fixedSize()
            .padding(8)
            .contentShape(.rect)
            .position(x: size.width - 150, y: base + 22 + h * 0.4)
            .gesture(DragGesture(minimumDistance: 1).onChanged { v in
                let d = max(FoilWakeCheck.distance(forMinutes: minutes) + max(v.translation.width * -1, v.translation.height), 0)
                if FoilWakeCheck.minutes(forDistance: d) != FoilWakeCheck.minutes(forDistance: checkDrag ?? 0) { FoilHaptics.detent() }
                checkDrag = min(d, FoilWakeCheck.distance(forMinutes: 30) + 10)
            }.onEnded { _ in
                let m = FoilWakeCheck.minutes(forDistance: checkDrag ?? 0)
                sheet.updateDraft { $0.config.wakeCheckMinutes = m }
                checkDrag = nil
            })
            .accessibilityLabel("Wake-up check")
            .accessibilityValue(FoilWakeCheck.label(minutes))
            .accessibilityAdjustableAction { dir in
                let next = minutes == 0 ? (dir == .increment ? 3 : 0) : min(max(minutes + (dir == .increment ? 1 : -1), 0), 30)
                sheet.updateDraft { $0.config.wakeCheckMinutes = next < 3 ? 0 : next }
            }
        }
    }

    // MARK: The tooling plate

    private var plate: some View {
        let cols = 3
        let w = (size.width - 48) / CGFloat(cols), h: CGFloat = 62
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 16)
                .fill(LinearGradient(colors: [FoilInk.violetDeep, Color.black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(FoilInk.bone.opacity(0.08)))
                .frame(width: size.width - 24, height: h * 3 + 40)
                .position(x: size.width / 2, y: plateTop + (h * 3 + 40) / 2)
            Text(steps.count >= 4 ? "Four layers fill the gap" : "Run a finger over one · draw it into the gap")
                .font(.foil(10)).engraved(FoilInk.boneFaint)
                .position(x: size.width / 2, y: plateTop + 12)
            ForEach(Array(FoilSpec.plate.enumerated()), id: \.element) { i, kind in
                let p = CGPoint(x: 24 + w * (CGFloat(i % cols) + 0.5), y: plateTop + 30 + h * (CGFloat(i / cols) + 0.5))
                plateCell(kind, active: sampling == kind)
                    .frame(width: w - 8, height: h - 8)
                    .position(p)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("contact"))
                        .onChanged { v in
                            sampling = kind
                            if hypot(v.translation.width, v.translation.height) > 14 {
                                dragKind = kind
                                dragPoint = v.location
                            }
                        }
                        .onEnded { v in
                            if dragKind != nil, v.location.y < plateTop - 4 { insert(kind, at: v.location.y) }
                            dragKind = nil
                            sampling = nil
                        })
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(FoilSpec.name(kind))
                    .accessibilityHint("Draws this impression into the gap.")
                    .accessibilityAction { insert(kind, at: gapTop + CGFloat(steps.count) * layerHeight) }
            }
        }
    }

    private func plateCell(_ kind: MissionKind, active: Bool) -> some View {
        VStack(spacing: 3) {
            if active {
                FoilSample(kind: kind).frame(height: 26)
            } else {
                Image(systemName: kind.systemImage).font(.system(size: 18, weight: .light)).engraved(FoilInk.bone)
                    .frame(height: 26)
            }
            Text(FoilSpec.name(kind)).font(.foil(10.5, .medium)).engraved(FoilInk.boneDim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(active ? 0.55 : 0.35)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.black.opacity(0.8), lineWidth: 1))
    }

    private func savePhoto(_ image: UIImage, index: Int) async {
        guard let id = await PhotoStore.save(image) else { return }
        sheet.updateDraft { d in
            if let old = d.config.missions[index].photoID { PhotoStore.delete(old) }
            d.config.missions[index].photoID = id
            if d.config.photoID == nil { d.config.photoID = id }
        }
    }
}

/// A small sample of each working impression, demonstrated only while a finger is on it.
struct FoilSample: View {
    let kind: MissionKind
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            Canvas { g, s in
                let c = FoilInk.bone
                switch kind {
                case .math:
                    let n = Int(t * 2) % 3
                    g.draw(Text(["18 + 7 =", "18 + 7 = 2", "18 + 7 = 25"][n]).font(.foilMono(13)).foregroundStyle(c), at: CGPoint(x: s.width / 2, y: s.height / 2))
                case .shake:
                    let off = CGFloat(sin(t * 10)) * 4
                    for i in 0..<6 {
                        let x = CGFloat(i) * 10 + 12
                        g.fill(Path(CGRect(x: x, y: 2, width: 3, height: 10)), with: .color(c))
                        g.fill(Path(CGRect(x: x + off, y: 14, width: 3, height: 10)), with: .color(c.opacity(0.6)))
                    }
                case .memory:
                    let lit = Int(t * 3) % 9
                    for i in 0..<9 {
                        let r = CGRect(x: s.width / 2 - 20 + CGFloat(i % 3) * 14, y: CGFloat(i / 3) * 9, width: 11, height: 7)
                        g.fill(Path(r), with: .color(i == lit ? FoilInk.amber : c.opacity(0.25)))
                    }
                case .typing:
                    let n = Int(t * 6) % 12
                    g.draw(Text(String("Good morning".prefix(n))).font(.foil(12)).foregroundStyle(c), at: CGPoint(x: s.width / 2, y: s.height / 2))
                case .walk:
                    let flat = Int(t * 4) % 8
                    for i in 0..<8 {
                        let y = s.height - CGFloat(i) * 3.2
                        g.fill(Path(CGRect(x: s.width / 2 - 26 + CGFloat(i) * 2, y: y - 2, width: 52 - CGFloat(i) * 4, height: i < flat ? 0.6 : 1.8)), with: .color(c.opacity(i < flat ? 0.3 : 0.8)))
                    }
                case .order:
                    let k = Int(t * 2) % 4
                    for i in 0..<4 {
                        g.draw(Text("\(i + 1)").font(.foilMono(11)).foregroundStyle(i < k ? c.opacity(0.3) : c),
                               at: CGPoint(x: CGFloat([14, 52, 30, 70][i]), y: CGFloat([6, 18, 20, 7][i])))
                    }
                case .photo:
                    let f = (sin(t * 2) + 1) / 2
                    g.stroke(Path(ellipseIn: CGRect(x: s.width / 2 - 12 + 8 * f, y: 4, width: 20, height: 18)), with: .color(c.opacity(0.5)))
                    g.stroke(Path(ellipseIn: CGRect(x: s.width / 2 - 8, y: 4, width: 20, height: 18)), with: .color(c))
                case .scan:
                    let n = Int(t * 20) % 30
                    for i in 0..<n { g.fill(Path(CGRect(x: 8 + CGFloat(i) * 2.4, y: 4, width: i % 3 == 0 ? 1.6 : 0.8, height: 18)), with: .color(c)) }
                case .none:
                    let f = (sin(t * 2.5) + 1) / 2
                    g.fill(Path(ellipseIn: CGRect(x: s.width / 2 - 14, y: 2, width: 28, height: 22)), with: .color(Color.black.opacity(0.3 + 0.5 * f)))
                    g.draw(Text("\(3 - Int(t) % 4) s").font(.foilMono(10)).foregroundStyle(c), at: CGPoint(x: s.width / 2, y: s.height / 2))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Registering the code the Scan mission will ask for: hold it in the cut.
struct FoilRegisterCode: View {
    let done: (String?) -> Void
    var body: some View {
        ZStack {
            FoilInk.night.ignoresSafeArea()
            VStack(spacing: 18) {
                Text("Hold your code in the cut").font(.foil(22)).engraved().padding(.top, 30)
                if FoilScanner.isAvailable {
                    FoilScanner { v in if let v { done(v) } }
                        .frame(height: 260).clipShape(.rect(cornerRadius: 8)).padding(.horizontal, 20)
                } else {
                    Text("No scanner on this device").font(.foil(14)).engraved(FoilInk.boneDim)
                    #if DEBUG
                    Button("Use a stand-in code") { done("RISE-STAND-IN") }.foregroundStyle(FoilInk.amber)
                    #endif
                }
                Button("Close") { done(nil) }.font(.foil(15, .semibold)).foregroundStyle(FoilInk.boneDim)
                Spacer()
            }
        }
        .preferredColorScheme(.dark)
    }
}
