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
    /// The camera carried through the slit: 0 = the slit at the contact, 1 = the whole gap.
    @State private var opened: CGFloat = 0
    @FocusState private var phraseFocused: Bool

    private var size: CGSize { sheet.size }
    private var steps: [MissionStep] { sheet.draft?.config.missions ?? [] }
    private var contactY: CGFloat { sheet.draft?.anchor.y ?? size.height / 2 }
    /// The waking face's lower surface and the evening face's upper surface: the space between
    /// them is all the room the layers have.
    private var gapTop: CGFloat { sheet.safeTop + 100 }
    private var gapBottom: CGFloat { plateTop - 58 }
    private var slot: CGFloat { (gapBottom - gapTop) / CGFloat(AlarmConfig.maxMissions) }
    private var plateTop: CGFloat { size.height - sheet.safeBottom - 214 }
    private var top: CGFloat { contactY + (gapTop - contactY) * opened }
    private var bottom: CGFloat { contactY + (gapBottom - contactY) * opened }

    var body: some View {
        ZStack(alignment: .topLeading) {
            faces
            layers
            insertionPoint
            returnFold
            plate
            if let dragKind {
                // The impression pulled off the plate, carried to its insertion point.
                FoilSample(kind: dragKind)
                    .frame(width: 96, height: 30)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(FoilInk.violet).shadow(color: .black.opacity(0.8), radius: 6, y: 4))
                    .position(dragPoint)
                    .allowsHitTesting(false)
            }
        }
        .coordinateSpace(name: "contact")
        .onAppear {
            if DebugScene.is("foil-sample") { sampling = .shake }
            if DebugScene.is("foil-insert") {
                // Capture: the Walk impression carried up from the plate to the insertion point after layer 1.
                sampling = .walk; dragKind = .walk
                dragPoint = CGPoint(x: size.width * 0.62, y: gapTop + slot * 1.05)
            }
            withAnimation(.easeInOut(duration: 0.75)) { opened = 1 }
        }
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

    /// Tomorrow's surface above, tonight's below: two slabs of the same foil, parted at the contact.
    private var faces: some View {
        let time = sheet.draft.map { FoilText.time($0.config.hour, $0.config.minute) } ?? ""
        return ZStack(alignment: .topLeading) {
            // The dark interior between them.
            Rectangle().fill(FoilInk.night).frame(width: size.width, height: max(bottom - top, 0)).position(x: size.width / 2, y: (top + bottom) / 2)
            // Waking face.
            slab(height: top, litEdgeAtBottom: true)
                .frame(width: size.width, height: top).position(x: size.width / 2, y: top / 2)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(time) · you, waking").font(.foil(14, .semibold)).tracking(0.6)
                Text("the first layer under this face runs first").font(.foil(10.5)).opacity(0.75)
            }
            .engraved(FoilInk.boneDim)
            .fixedSize()
            .position(x: 130, y: top - 30)
            .opacity(Double(opened))
            // Evening face.
            slab(height: size.height - bottom, litEdgeAtBottom: false)
                .frame(width: size.width, height: size.height - bottom).position(x: size.width / 2, y: (bottom + size.height) / 2)
            Text("tonight · \(steps.count) of \(AlarmConfig.maxMissions) layers between them")
                .font(.foil(11)).engraved(FoilInk.boneFaint).fixedSize()
                .position(x: 130, y: bottom + 18)
                .opacity(Double(opened))
            Button { sheet.closeChain() } label: {
                Text("Close the contact").font(.foil(13, .semibold)).tracking(0.6).engraved(FoilInk.boneDim).padding(10)
            }
            .buttonStyle(.plain)
            .position(x: size.width - 90, y: sheet.safeTop + 16)
        }
    }

    private func slab(height: CGFloat, litEdgeAtBottom: Bool) -> some View {
        ZStack(alignment: litEdgeAtBottom ? .bottom : .top) {
            LinearGradient(colors: litEdgeAtBottom ? [FoilInk.violetDeep, FoilInk.violet] : [Color(red: 0.25, green: 0.21, blue: 0.31), FoilInk.violetDeep],
                           startPoint: .top, endPoint: .bottom)
            // The grazing highlight on the face's edge, and its contact shadow into the gap.
            Rectangle().fill(FoilInk.bone.opacity(0.4)).frame(height: 0.8)
            Rectangle().fill(LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: litEdgeAtBottom ? .bottom : .top, endPoint: litEdgeAtBottom ? .top : .bottom))
                .frame(height: 10).offset(y: litEdgeAtBottom ? 10 : -10)
        }
        .allowsHitTesting(false)
    }

    // MARK: Layers

    /// Where a dragged plate impression would go, and how far later layers make way for it.
    private var insertion: Int? {
        guard dragKind != nil, dragPoint.y < plateTop - 4, steps.count < AlarmConfig.maxMissions else { return nil }
        return min(max(Int(((dragPoint.y - gapTop) / slot).rounded()), 0), steps.count)
    }

    private func layerTop(_ i: Int) -> CGFloat {
        let made = insertion.map { i >= $0 ? slot * 0.55 : 0 } ?? 0
        return top + CGFloat(i) * slot * opened + made
    }

    @ViewBuilder
    private var layers: some View {
        ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
            let drag = layerDrag?.index == i ? layerDrag!.offset : .zero
            let depthAxis = layerDrag?.index == i && layerDrag?.axis == .horizontal
            let live = depthAxis ? liveStep(step, dx: drag.width) : step
            // Deeper stops sit deeper in the gap: thicker, lower, darker, with a longer shadow.
            let depth = depthAxis ? Double(FoilStop.index(step.difficulty)) + Double(drag.width / 70) : Double(FoilStop.index(step.difficulty))
            layerSlab(step, index: i, live: live, depth: min(max(depth, 0), 2), demonstrating: depthAxis)
                .frame(width: size.width, height: slot)
                .offset(y: depthAxis ? 0 : drag.height)
                .position(x: size.width / 2, y: layerTop(i) + slot / 2)
                .zIndex(layerDrag?.index == i ? 2 : 0)
                .opacity(Double(opened))
                .gesture(layerGesture(i))
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: insertion)
        }
    }

    /// While dragged deeper: the stop under the finger, with its actual consequence.
    private func liveStep(_ step: MissionStep, dx: CGFloat) -> MissionStep {
        var s = step
        s.difficulty = FoilStop.at(FoilStop.index(step.difficulty) + Int((dx / 70).rounded()))
        return s
    }

    private func layerSlab(_ step: MissionStep, index: Int, live: MissionStep, depth: Double, demonstrating: Bool) -> some View {
        let stop = FoilStop.index(live.difficulty)
        let thickness = slot * CGFloat(0.66 + depth * 0.14)
        return ZStack(alignment: .topLeading) {
            // The layer itself: an edge-to-edge sheet of foil occupying its share of the gap.
            Rectangle()
                .fill(LinearGradient(colors: [Color(red: 0.29, green: 0.25, blue: 0.35).opacity(1 - depth * 0.15), FoilInk.violetDeep],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .top) { Rectangle().fill(FoilInk.bone.opacity(0.35)).frame(height: 0.7) }
                .shadow(color: .black.opacity(0.85), radius: 3 + depth * 3, y: 2 + depth * 3)
                .frame(height: thickness)
                .offset(y: (slot - thickness) / 2 + CGFloat(depth) * 3)
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(index + 1) · \(FoilSpec.name(step.kind))").font(.foil(16, .semibold)).engraved()
                    Text(FoilSpec.consequence(live)).font(.foil(12)).engraved(FoilInk.amber)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 4)
                // The layer's opening: its own settings live here, and while it is pushed between
                // stops it demonstrates exactly what that stop asks for.
                ZStack {
                    RoundedRectangle(cornerRadius: 5).fill(FoilInk.night.opacity(0.85))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(LinearGradient(colors: [.black, FoilInk.bone.opacity(0.25)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    if demonstrating {
                        FoilSample(kind: step.kind).padding(4)
                    } else {
                        param(step, index: index).padding(.horizontal, 6)
                    }
                }
                .frame(width: 128, height: max(thickness - 22, 30))
                // Three stops cut at three depths along the layer's edge.
                VStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { k in
                        HStack(spacing: 3) {
                            Rectangle().fill(k == stop ? FoilInk.bone : FoilInk.boneFaint.opacity(0.5))
                                .frame(width: 6 + CGFloat(k) * 4, height: k == stop ? 2 : 1)
                            Text(FoilStop.title(FoilStop.at(k))).font(.foil(8.5, k == stop ? .bold : .regular))
                                .engraved(k == stop ? FoilInk.bone : FoilInk.boneFaint)
                        }
                        .frame(width: 58, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, 16)
            .frame(height: slot)
            .offset(y: CGFloat(depth) * 3)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Layer \(index + 1): \(FoilSpec.name(step.kind)), \(FoilStop.title(step.difficulty)), \(FoilSpec.consequence(step))")
        .accessibilityAdjustableAction { dir in setStop(index, FoilStop.index(step.difficulty) + (dir == .increment ? 1 : -1)) }
        .accessibilityAction(named: "Move earlier") { move(index, to: index - 1) }
        .accessibilityAction(named: "Move later") { move(index, to: index + 1) }
        .accessibilityAction(named: "Lift clear") { remove(index) }
    }

    /// The visible insertion point between layers while an impression is carried in.
    @ViewBuilder
    private var insertionPoint: some View {
        if let i = insertion {
            let y = top + CGFloat(i) * slot + slot * 0.27
            Rectangle().fill(FoilInk.amber.opacity(0.8)).frame(width: size.width - 40, height: 1.5)
                .shadow(color: FoilInk.amber.opacity(0.6), radius: 4)
                .position(x: size.width / 2, y: y)
                .allowsHitTesting(false)
        }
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
                Text("“\(FoilSpec.phrase(step))”\ntouch to rewrite").font(.foil(10)).engraved(FoilInk.boneDim).lineLimit(2)
                    .onTapGesture {
                        phraseText = FoilSpec.phrase(step)
                        editingPhrase = index
                        phraseFocused = true
                    }
            }
        case .walk:
            // Stretch the step count to set an exact target.
            Text("⟷ \(FoilSpec.walkSteps(step)) steps\nstretch").font(.foil(10.5)).multilineTextAlignment(.center).engraved(FoilInk.boneDim)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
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
                    Image(uiImage: img).resizable().scaledToFill().frame(width: 30, height: 24).clipShape(.rect(cornerRadius: 3))
                }
                Text(ref == nil ? "look through to capture" : "look through to replace").font(.foil(10))
            }
            .engraved(ref == nil ? FoilInk.amber : FoilInk.boneDim)
            .onTapGesture { capturing = index }
        case .scan:
            Text(sheet.draft?.config.scanPayload.map { "code \($0.prefix(10))\ntouch to replace" } ?? "any code\ntouch to register")
                .font(.foil(10)).engraved(FoilInk.boneDim).lineLimit(2)
                .onTapGesture { scanning = true }
        default:
            FoilSample(kind: step.kind, live: false).padding(4)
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
                    setStop(i, FoilStop.index(steps[i].difficulty) + Int((v.translation.width / 70).rounded()))
                } else {
                    let y = layerTop(i) + slot / 2 + v.translation.height
                    // Lifted clear of the gap (through either face): removed.
                    if y > gapBottom + 10 || y < gapTop - 10 { remove(i); return }
                    let target = min(max(Int(((y - gapTop) / slot).rounded(.down)), 0), steps.count - 1)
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

    private func insert(_ kind: MissionKind, at index: Int) {
        guard steps.count < AlarmConfig.maxMissions else { FoilHaptics.slip(); return }
        FoilHaptics.knock()
        sheet.updateDraft { $0.config.missions.insert(MissionStep(kind: kind, difficulty: .normal), at: min(max(index, 0), $0.config.missions.count)) }
    }

    // MARK: The wake-up check: a return fold from the last mission's exit face

    private var returnFold: some View {
        let minutes = sheet.draft?.config.wakeCheckMinutes ?? 0
        // The last layer's exit face (its lower surface).
        let exitY = top + CGFloat(max(steps.count, 1)) * slot * opened - slot * 0.12 + (insertion != nil ? slot * 0.55 : 0)
        let pulled = checkDrag ?? FoilWakeCheck.distance(forMinutes: minutes)
        let m = FoilWakeCheck.minutes(forDistance: pulled)
        let h = min(pulled, 220) * 0.3
        let x0 = size.width - 40
        return ZStack(alignment: .topLeading) {
            // The fold grows out of the exit face, curling back toward the waking side.
            Path { p in
                p.move(to: CGPoint(x: x0, y: exitY))
                p.addQuadCurve(to: CGPoint(x: x0 - 14 - h * 1.1, y: exitY + 10 + h), control: CGPoint(x: x0 + 8, y: exitY + 10 + h))
            }
            .stroke(FoilInk.bone.opacity(m > 0 ? 0.7 : 0.25), style: StrokeStyle(lineWidth: m > 0 ? 3 : 1.5, lineCap: .round))
            VStack(alignment: .trailing, spacing: 1) {
                Text(FoilWakeCheck.label(m)).font(.foil(11, .semibold))
                Text(m > 0 ? "push it back to retract" : "pull down 3–30 min for a check").font(.foil(9)).opacity(0.7)
            }
            .engraved(m > 0 ? FoilInk.bone : FoilInk.boneFaint)
            .fixedSize()
            .padding(10)
            .contentShape(.rect)
            .position(x: x0 - 70 - h * 0.6, y: exitY + 20 + h)
            .opacity(Double(opened))
            .gesture(DragGesture(minimumDistance: 1).onChanged { v in
                // Measured along the fold: down/left draws it out, an ordinary reverse drag
                // (up or right) retracts it all the way.
                let along = v.translation.height * 0.85 - v.translation.width * 0.5
                let d = min(max(FoilWakeCheck.distance(forMinutes: minutes) + along, 0), FoilWakeCheck.distance(forMinutes: 30) + 10)
                if FoilWakeCheck.minutes(forDistance: d) != FoilWakeCheck.minutes(forDistance: checkDrag ?? FoilWakeCheck.distance(forMinutes: minutes)) { FoilHaptics.detent() }
                checkDrag = d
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

    // MARK: The inner plate

    private func cellCenter(_ i: Int) -> CGPoint {
        let w = (size.width - 40) / 3, h: CGFloat = 50
        return CGPoint(x: 20 + w * (CGFloat(i % 3) + 0.5), y: plateTop + 34 + h * (CGFloat(i / 3) + 0.5))
    }

    private func cellAt(_ p: CGPoint) -> MissionKind? {
        let w = (size.width - 40) / 3, h: CGFloat = 50
        let col = Int((p.x - 20) / w), row = Int((p.y - plateTop - 34) / h)
        guard (0..<3).contains(col), (0..<3).contains(row) else { return nil }
        return FoilSpec.plate[row * 3 + col]
    }

    /// One plate with the nine working impressions cut into it. Sweep a finger across it to
    /// feel (and see) each one; pull one up off the plate to carry it to an insertion point.
    private var plate: some View {
        let w = (size.width - 40) / 3, h: CGFloat = 50
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(LinearGradient(colors: [Color(red: 0.25, green: 0.21, blue: 0.31), FoilInk.violetDeep], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .top) { Rectangle().fill(FoilInk.bone.opacity(0.35)).frame(height: 0.8) }
                .frame(width: size.width, height: size.height - plateTop)
                .position(x: size.width / 2, y: (plateTop + size.height) / 2)
            Text(steps.count >= AlarmConfig.maxMissions ? "Four layers fill the gap · lift one clear first" : "Sweep across the plate · pull one up into the gap")
                .font(.foil(10)).engraved(FoilInk.boneFaint)
                .position(x: size.width / 2, y: plateTop + 14)
            ForEach(Array(FoilSpec.plate.enumerated()), id: \.element) { i, kind in
                let on = sampling == kind
                // Each impression is a recess in the one plate: shadowed upper lip, lit lower lip.
                ZStack {
                    RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(on ? 0.6 : 0.4))
                    RoundedRectangle(cornerRadius: 4).strokeBorder(LinearGradient(colors: [.black, FoilInk.bone.opacity(0.22)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    VStack(spacing: 0) {
                        FoilSample(kind: kind, live: on).frame(height: 24)
                        Text(FoilSpec.name(kind)).font(.foil(9.5, .medium)).engraved(on ? FoilInk.bone : FoilInk.boneDim)
                    }
                }
                .frame(width: w - 8, height: h - 6)
                .opacity(dragKind == kind ? 0.35 : 1)
                .position(cellCenter(i))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(FoilSpec.name(kind))
                .accessibilityHint("Draws this impression into the gap after the last layer.")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { insert(kind, at: steps.count) }
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("contact"))
            .onChanged { v in
                guard v.startLocation.y > plateTop else { return }
                if dragKind == nil {
                    let k = cellAt(v.location)
                    if k != sampling, k != nil { FoilHaptics.detent() }
                    sampling = k ?? sampling
                    // Pulled up off the plate: it comes away with the finger.
                    if v.location.y < plateTop + 4, let s = sampling { dragKind = s; FoilHaptics.knock() }
                }
                if dragKind != nil { dragPoint = v.location }
            }
            .onEnded { _ in
                if let k = dragKind, let i = insertion { insert(k, at: i) }
                dragKind = nil
                sampling = DebugScene.is("foil-sample") ? .shake : nil
            })
    }

    private func savePhoto(_ image: UIImage, index: Int) async {
        guard let id = await PhotoStore.save(image) else { return }
        sheet.replacePhoto(layer: index, with: id)
    }
}

/// A small sample of each working impression, demonstrated only while a finger is on it.
struct FoilSample: View {
    let kind: MissionKind
    /// Demonstrating (a finger on it); otherwise the impression rests at a fixed frame.
    var live = true
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !live)) { ctx in
            let t = live ? ctx.date.timeIntervalSinceReferenceDate : 1.3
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
                    FoilScanner { v in if let v { done(v.payload) } }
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
