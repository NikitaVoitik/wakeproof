import SwiftUI
import UIKit
import Vision

/// Inside the alarm: the gap between tonight's finger and tomorrow's, magnified
/// until it fills the phone. The way in is through the contact's own crease; the
/// layers keeping the two surfaces apart are the missions; the tooling plate below
/// holds the nine working impressions.
struct FoilChainView: View {
    @Bindable var sheet: FoilSheet
    @State private var sampling: MissionKind?
    @State private var dragKind: MissionKind?
    @State private var dragPoint: CGPoint = .zero
    /// Where the finger last settled on a recess: a lift is measured from here.
    @State private var liftFrom: CGPoint?
    @State private var layerDrag: (index: Int, offset: CGSize, axis: Axis?)?
    @State private var editingPhrase: Int?
    @State private var phraseText = ""
    /// The layer whose opening looks through the camera (Photo) or holds the code (Scan).
    @State private var capturing: Int?
    @State private var scanning: Int?
    @State private var camera = CameraModel()
    @State private var shooting = false
    @State private var checkDrag: CGFloat?
    /// The camera carried through the crease: 0 = the crease at the contact, 1 = the whole gap.
    @State private var opened: CGFloat = 0
    @FocusState private var phraseFocused: Bool

    private var size: CGSize { sheet.size }
    private var steps: [MissionStep] { sheet.draft?.config.missions ?? [] }
    private var contactY: CGFloat { sheet.draft?.anchor.y ?? size.height / 2 }
    private var creaseX: CGFloat { sheet.draft?.anchor.x ?? size.width / 2 }
    /// The waking face's lower surface and the evening face's upper surface: the space between
    /// them is all the room the layers have.
    private var gapTop: CGFloat { sheet.safeTop + 100 }
    private var gapBottom: CGFloat { plateTop - 58 }
    /// Room kept under the last layer for the wake-up check's return fold, so a 30-minute
    /// extension under four layers stays reachable and readable.
    static let foldReserve: CGFloat = 96
    private var slot: CGFloat { (gapBottom - gapTop - Self.foldReserve) / CGFloat(AlarmConfig.maxMissions) }
    private var plateTop: CGFloat { size.height - sheet.safeBottom - sheet.reservedBottom - 214 }
    private var top: CGFloat { contactY + (gapTop - contactY) * opened }
    private var bottom: CGFloat { contactY + (gapBottom - contactY) * opened }
    /// The layer whose opening is looking out (camera or scanner): it takes the room it needs.
    private var looking: Int? { capturing ?? scanning }

    var body: some View {
        ZStack(alignment: .topLeading) {
            faces
            layers
            insertionPoint
            returnFold
            plate
            if let dragKind {
                // The impression lifted off the plate, carried to its insertion point.
                FoilSample(step: MissionStep(kind: dragKind))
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
            if DebugScene.is("foil-chain-photo"), let i = steps.firstIndex(where: { $0.kind == .photo }) { capturing = i }
            // Set was pressed with a reference missing: open straight onto that layer's opening.
            if let i = sheet.needsReference, steps.indices.contains(i) {
                if steps[i].kind == .photo { capturing = i } else { scanning = i }
                sheet.needsReference = nil
            }
            if DebugScene.is("foil-chain-open") { opened = 0.35; return }
            withAnimation(.easeInOut(duration: 0.75)) { opened = 1 }
        }
        .onChange(of: capturing) { _, c in if c != nil { camera.start() } else { camera.stop() } }
        .onDisappear { camera.stop() }
    }

    // MARK: The two surfaces

    /// Tomorrow's surface above, tonight's below: the same foil, parted at the contact. The eye
    /// enters through the contact's own crease: its whorl widens past the glass as the faces part,
    /// and both faces keep the crease's dip where the finger pressed.
    private var faces: some View {
        let time = sheet.draft.map { FoilText.time($0.config.hour, $0.config.minute) } ?? ""
        let dip = 26 - opened * 12
        return ZStack(alignment: .topLeading) {
            // The dark interior between them.
            Rectangle().fill(FoilInk.night)
                .frame(width: size.width, height: max(bottom - top + dip * 2, 0))
                .position(x: size.width / 2, y: (top + bottom) / 2)
            // Evening face: its upper surface carries the evening print as a hollow.
            FoilFaceSlab(edge: bottom, creaseX: creaseX, dip: dip, waking: false)
            // Waking face: its lower surface bulges down into the same crease.
            FoilFaceSlab(edge: top, creaseX: creaseX, dip: dip, waking: true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(time) · you, waking").font(.foil(14, .semibold)).tracking(0.6)
                Text("the first layer under this face runs first").font(.foil(10.5)).opacity(0.75)
            }
            .engraved(FoilInk.boneDim)
            .fixedSize()
            .position(x: 130, y: top - 30)
            .opacity(Double(opened))
            Text("tonight · \(steps.count) of \(AlarmConfig.maxMissions) layers between them")
                .font(.foil(11)).engraved(FoilInk.boneFaint).fixedSize()
                .position(x: 130, y: bottom + 22)
                .opacity(Double(opened))
            // The crease's whorl, passed through on the way in.
            FoilOldPrint(radius: 18, closing: 0)
                .frame(width: 60, height: 60)
                .scaleEffect(1 + opened * 9)
                .opacity(Double(max(0, 1 - opened * 1.4)))
                .position(x: creaseX, y: contactY)
                .allowsHitTesting(false)
            Button { sheet.closeChain() } label: {
                Text("Close the contact").font(.foil(13, .semibold)).tracking(0.6).engraved(FoilInk.boneDim).padding(10)
            }
            .buttonStyle(.plain)
            .position(x: size.width - 90, y: sheet.safeTop + 16)
        }
    }

    // MARK: Layers

    /// Where a carried impression would go, and how far later layers make way for it.
    private var insertion: Int? {
        guard dragKind != nil, dragPoint.y < plateTop - 4, steps.count < AlarmConfig.maxMissions else { return nil }
        return min(max(Int(((dragPoint.y - gapTop) / slot).rounded()), 0), steps.count)
    }

    /// Each layer's share of the gap: a layer looking out through its opening takes the room
    /// of three, the others press thinner around it.
    private func height(_ i: Int) -> CGFloat {
        guard let l = looking else { return slot }
        let thin = slot * 0.62
        return i == l ? slot * CGFloat(steps.count) - thin * CGFloat(steps.count - 1) : thin
    }

    private func layerTop(_ i: Int) -> CGFloat {
        let made = insertion.map { i >= $0 ? slot * 0.55 : 0 } ?? 0
        let above = (0..<i).reduce(CGFloat(0)) { $0 + height($1) }
        return top + above * opened + made
    }

    private func depth(_ i: Int) -> Double {
        let step = steps[i]
        let base = Double(FoilStop.index(step.difficulty))
        guard let d = layerDrag, d.index == i, d.axis == .horizontal else { return base }
        return min(max(base + Double(d.offset.width / 70), 0), 2)
    }

    private func thickness(_ i: Int) -> CGFloat { height(i) * CGFloat(0.7 + depth(i) * 0.12) }

    /// The rendered lower edge of a layer: its slab sinks with its depth.
    private func lowerEdge(_ i: Int) -> CGFloat {
        let h = height(i)
        return layerTop(i) + (h + thickness(i)) / 2 + CGFloat(depth(i)) * 4
    }

    private var layers: some View {
        // Their own stack, so depth ordering stays among the layers.
        ZStack(alignment: .topLeading) {
        ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
            let drag = layerDrag?.index == i ? layerDrag!.offset : .zero
            let depthAxis = layerDrag?.index == i && layerDrag?.axis == .horizontal
            let live = depthAxis ? liveStep(step, dx: drag.width) : step
            let d = depth(i)
            layerSlab(step, index: i, live: live, depth: d, demonstrating: depthAxis)
                .frame(width: size.width, height: height(i))
                .offset(y: depthAxis ? 0 : drag.height)
                .position(x: size.width / 2, y: layerTop(i) + height(i) / 2)
                // Deeper layers sit further back: a shallower neighbour's edge passes in front.
                .zIndex(layerDrag?.index == i && !depthAxis ? 10 : -d)
                .opacity(Double(opened))
                .gesture(layerGesture(i))
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: insertion)
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: looking)
        }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// While dragged deeper: the stop under the finger, with its actual consequence.
    private func liveStep(_ step: MissionStep, dx: CGFloat) -> MissionStep {
        var s = step
        s.difficulty = FoilStop.at(FoilStop.index(step.difficulty) + Int((dx / 70).rounded()))
        return s
    }

    private func layerSlab(_ step: MissionStep, index: Int, live: MissionStep, depth: Double, demonstrating: Bool) -> some View {
        let h = height(index)
        let thick = thickness(index)
        // Perspective: deeper layers are narrower, so their edges pass behind the neighbours'.
        let inset = CGFloat(depth) * 9
        let sink = CGFloat(depth) * 4
        let open = looking == index
        let shade = 1 - depth * 0.16
        return ZStack(alignment: .topLeading) {
            // The layer itself: a sheet of foil with a lit upper lip and a dark lower edge.
            FoilLayerShape(notch: FoilStop.index(live.difficulty), creaseX: creaseX - inset)
                .fill(LinearGradient(colors: [Color(red: 0.31 * shade, green: 0.27 * shade, blue: 0.38 * shade), FoilInk.violetDeep],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(FoilLayerShape(notch: FoilStop.index(live.difficulty), creaseX: creaseX - inset)
                    .stroke(LinearGradient(colors: [FoilInk.bone.opacity(0.45 * shade), .black.opacity(0.7)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.85), radius: 3 + depth * 3, y: 2 + depth * 3)
                .frame(width: size.width - inset * 2, height: thick)
                .offset(x: inset, y: (h - thick) / 2 + sink)
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(index + 1) · \(FoilSpec.name(step.kind))").font(.foil(15, .semibold)).engraved()
                    Text(FoilSpec.consequence(live)).font(.foil(11.5)).engraved(FoilInk.amber)
                        .contentTransition(.numericText())
                    Text(FoilStop.title(live.difficulty)).font(.foil(9.5, .medium)).engraved(FoilInk.boneFaint)
                }
                .fixedSize()
                Spacer(minLength: 4)
                // The layer's opening: what this layer will ask, from its configured step. While
                // pushed between stops it demonstrates exactly what that stop asks for; Photo and
                // Scan look out through it.
                ZStack {
                    RoundedRectangle(cornerRadius: 5).fill(FoilInk.night.opacity(0.9))
                    opening(step, live: live, index: index, demonstrating: demonstrating)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(.rect(cornerRadius: 5))
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(LinearGradient(colors: [.black, FoilInk.bone.opacity(0.28)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
                        .allowsHitTesting(false)
                }
                .frame(width: open ? size.width - 150 - inset * 2 : 140, height: max(thick - 18, 30))
                .clipShape(.rect(cornerRadius: 5))
            }
            .padding(.leading, 16 + inset)
            .padding(.trailing, 22 + inset)
            .frame(width: size.width, height: h)
            .offset(y: sink)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .contain)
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
            let y = (i == 0 ? top : lowerEdge(i - 1)) + slot * 0.27
            Rectangle().fill(FoilInk.amber.opacity(0.8)).frame(width: size.width - 40, height: 1.5)
                .shadow(color: FoilInk.amber.opacity(0.6), radius: 4)
                .position(x: size.width / 2, y: y)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func opening(_ step: MissionStep, live: MissionStep, index: Int, demonstrating: Bool) -> some View {
        if demonstrating {
            FoilSample(step: live).padding(4)
        } else {
            switch step.kind {
            case .typing:
                if editingPhrase == index {
                    TextField("Phrase", text: $phraseText)
                        .font(.foil(12)).foregroundStyle(FoilInk.bone)
                        .padding(.horizontal, 6)
                        .focused($phraseFocused)
                        .submitLabel(.done)
                        .onSubmit { commitPhrase(index) }
                        .onChange(of: phraseFocused) { _, f in if !f { commitPhrase(index) } }
                } else {
                    VStack(spacing: 1) {
                        FoilSample(step: step, live: false).frame(height: 22)
                        Text("touch to rewrite").font(.foil(8.5)).engraved(FoilInk.boneFaint)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                    .onTapGesture {
                        phraseText = FoilSpec.phrase(step)
                        editingPhrase = index
                        phraseFocused = true
                    }
                }
            case .walk:
                // Stretch the step count to set an exact target; the opening shows every step.
                VStack(spacing: 1) {
                    FoilSample(step: step, live: false).frame(height: 24)
                    Text("⟷ stretch").font(.foil(8.5)).engraved(FoilInk.boneFaint)
                }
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
                photoOpening(step, index: index)
            case .scan:
                scanOpening(index: index)
            default:
                FoilSample(step: step, live: sampling == step.kind).padding(4)
            }
        }
    }

    /// Photo: the reference seen through the opening; touch it and the opening looks through the
    /// camera in place, where the picture is taken (or replaced).
    @ViewBuilder
    private func photoOpening(_ step: MissionStep, index: Int) -> some View {
        let ref = step.photoID ?? sheet.draft?.config.photoID
        if capturing == index {
            ZStack(alignment: .bottom) {
                FoilCameraFeed(camera: camera)
                HStack {
                    Button("Keep") { capturing = nil }
                        .font(.foil(12, .semibold)).foregroundStyle(FoilInk.boneDim)
                    Spacer()
                    Button { shoot(index) } label: {
                        Circle().strokeBorder(FoilInk.bone, lineWidth: 2).frame(width: 40, height: 40)
                            .overlay(Circle().fill(FoilInk.bone.opacity(shooting ? 0.2 : 0.8)).padding(6))
                    }
                    .accessibilityLabel(ref == nil ? "Take the reference photo" : "Replace the reference photo")
                    Spacer()
                    Text(ref == nil ? "the place you'll\nphotograph tomorrow" : "replace").font(.foil(9)).multilineTextAlignment(.trailing).engraved(FoilInk.bone)
                }
                .padding(8)
            }
        } else {
            ZStack {
                if let ref, let img = PhotoStore.thumbnail(ref) {
                    Image(uiImage: img).resizable().scaledToFill().opacity(0.7)
                }
                Text(ref == nil ? "look through to capture" : "look through to replace").font(.foil(10, .medium))
                    .engraved(ref == nil ? FoilInk.amber : FoilInk.bone)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .onTapGesture { scanning = nil; capturing = index }
        }
    }

    /// Scan: the registered code's own modules raised in the opening; touch it and the opening
    /// holds the scanner in place.
    @ViewBuilder
    private func scanOpening(index: Int) -> some View {
        let config = sheet.draft?.config
        if scanning == index {
            ZStack(alignment: .bottom) {
                if FoilScanner.isAvailable {
                    FoilScanner { v in
                        guard let v else { return }
                        FoilHaptics.knock()
                        sheet.updateDraft { $0.config.scanPayload = v.payload; $0.config.scanSymbology = v.symbology.rawValue }
                        scanning = nil
                    }
                } else {
                    FoilInk.night
                    #if DEBUG
                    Button("Use a stand-in code") {
                        sheet.updateDraft { $0.config.scanPayload = "RISE-STAND-IN"; $0.config.scanSymbology = VNBarcodeSymbology.qr.rawValue }
                        scanning = nil
                    }
                    .font(.foil(11)).foregroundStyle(FoilInk.amber).frame(maxHeight: .infinity)
                    #endif
                }
                HStack {
                    Text("hold your code in the opening").font(.foil(9)).engraved(FoilInk.bone)
                    Spacer()
                    Button("Close") { scanning = nil }.font(.foil(12, .semibold)).foregroundStyle(FoilInk.boneDim)
                }
                .padding(8)
            }
        } else {
            HStack(spacing: 8) {
                if let payload = config?.scanPayload {
                    FoilRaisedCode(code: FoilCode(payload: payload, symbology: VNBarcodeSymbology(rawValue: config?.scanSymbology ?? VNBarcodeSymbology.qr.rawValue)))
                        .frame(width: 30, height: 26)
                }
                Text(config?.scanPayload == nil ? "any code\ntouch to register" : "touch to replace").font(.foil(9.5)).engraved(FoilInk.boneDim).lineLimit(2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .onTapGesture { capturing = nil; scanning = index }
        }
    }

    private func shoot(_ index: Int) {
        guard !shooting else { return }
        shooting = true
        camera.capture { image in
            Task { @MainActor in
                defer { shooting = false }
                var image = image
                #if DEBUG
                if image == nil, DebugScene.fakeCamera { image = FoilPhoto.standIn() }
                #endif
                guard let image, let id = await PhotoStore.save(image) else { FoilHaptics.slip(); return }
                FoilHaptics.knock()
                sheet.replacePhoto(layer: index, with: id)
                capturing = nil
            }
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
                guard looking == nil else { return }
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
                    let y = layerTop(i) + height(i) / 2 + v.translation.height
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
        capturing = nil; scanning = nil
        sheet.updateDraft { $0.config.missions.remove(at: i) }
    }

    private func insert(_ kind: MissionKind, at index: Int) {
        guard steps.count < AlarmConfig.maxMissions else { FoilHaptics.slip(); return }
        FoilHaptics.knock()
        sheet.updateDraft { $0.config.missions.insert(MissionStep(kind: kind, difficulty: .normal), at: min(max(index, 0), $0.config.missions.count)) }
    }

    // MARK: The wake-up check: a return fold from the last layer's rendered lower edge

    private var returnFold: some View {
        let minutes = sheet.draft?.config.wakeCheckMinutes ?? 0
        // The final layer's lower edge as drawn, at its current depth (or the waking face's
        // lower surface when the gap is empty).
        let exitY = (steps.isEmpty ? top : lowerEdge(steps.count - 1)) + (insertion != nil ? slot * 0.55 : 0)
        let pulled = checkDrag ?? FoilWakeCheck.distance(forMinutes: minutes)
        let m = FoilWakeCheck.minutes(forDistance: pulled)
        // The fold's drop fits the reserved room even at a 30-minute extension.
        let room = max(Self.foldReserve - 30, 20)
        let h = min(pulled / (FoilWakeCheck.distance(forMinutes: 30) + 10), 1) * room
        let inset = steps.isEmpty ? 0 : CGFloat(depth(steps.count - 1)) * 9
        let x0 = size.width - 30 - inset
        return ZStack(alignment: .topLeading) {
            // The fold grows out of the final layer's lower edge, curling back toward the waking side.
            Path { p in
                p.move(to: CGPoint(x: x0, y: exitY))
                p.addQuadCurve(to: CGPoint(x: x0 - 14 - h * 1.1, y: exitY + 8 + h), control: CGPoint(x: x0 + 8, y: exitY + 8 + h))
            }
            .stroke(FoilInk.bone.opacity(m > 0 ? 0.7 : 0.3), style: StrokeStyle(lineWidth: m > 0 ? 3 : 1.5, lineCap: .round))
            VStack(alignment: .trailing, spacing: 1) {
                Text(FoilWakeCheck.label(m)).font(.foil(11, .semibold))
                Text(m > 0 ? "push it back to retract" : "pull down 3–30 min for a check").font(.foil(9)).opacity(0.7)
            }
            .engraved(m > 0 ? FoilInk.bone : FoilInk.boneFaint)
            .fixedSize()
            .padding(10)
            .contentShape(.rect)
            .position(x: x0 - 92 - h * 0.9, y: exitY + 14 + h)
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
        guard (0..<3).contains(col), (0..<3).contains(row), p.x >= 20, p.y >= plateTop + 34 else { return nil }
        return FoilSpec.plate[row * 3 + col]
    }

    /// One plate with the nine working impressions cut into it, each recess shaped by its own
    /// material. Sweep a finger across it to feel (and see) each one; lift one off the plate to
    /// carry it to an insertion point. The impression is chosen the moment it starts lifting.
    private var plate: some View {
        let w = (size.width - 40) / 3, h: CGFloat = 50
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(LinearGradient(colors: [Color(red: 0.25, green: 0.21, blue: 0.31), FoilInk.violetDeep], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .top) { Rectangle().fill(FoilInk.bone.opacity(0.35)).frame(height: 0.8) }
                .frame(width: size.width, height: size.height - plateTop)
                .position(x: size.width / 2, y: (plateTop + size.height) / 2)
            Text(steps.count >= AlarmConfig.maxMissions ? "Four layers fill the gap · lift one clear first" : "Sweep across the plate · lift one up into the gap")
                .font(.foil(10)).engraved(FoilInk.boneFaint)
                .position(x: size.width / 2, y: plateTop + 14)
            ForEach(Array(FoilSpec.plate.enumerated()), id: \.element) { i, kind in
                let on = sampling == kind
                // Each impression is a recess in the one plate, cut to its own material's outline:
                // shadowed upper lip, lit lower lip.
                ZStack {
                    FoilRecess(kind: kind).fill(Color.black.opacity(on ? 0.62 : 0.42))
                    FoilRecess(kind: kind).stroke(LinearGradient(colors: [.black, FoilInk.bone.opacity(on ? 0.4 : 0.22)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    VStack(spacing: 0) {
                        FoilSample(step: MissionStep(kind: kind), live: on).frame(height: 24)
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
                    if let from = liftFrom, FoilChainLift.isLifting(from: from, to: v.location), let s = sampling {
                        // Lifting has started: this impression comes away with the finger, whatever
                        // recesses it passes on the way up.
                        dragKind = s
                        FoilHaptics.knock()
                    } else {
                        let k = cellAt(v.location)
                        if let k, k != sampling { FoilHaptics.detent(); sampling = k; liftFrom = v.location }
                        if liftFrom == nil || v.location.y > (liftFrom?.y ?? 0) { liftFrom = v.location }
                    }
                }
                if dragKind != nil { dragPoint = v.location }
            }
            .onEnded { _ in
                if let k = dragKind, let i = insertion { insert(k, at: i) }
                dragKind = nil
                liftFrom = nil
                sampling = DebugScene.is("foil-sample") ? .shake : nil
            })
    }
}

/// When a sweep across the plate becomes a lift: the finger has risen 12 pt from where it last
/// settled, more upward than sideways.
enum FoilChainLift {
    static func isLifting(from: CGPoint, to: CGPoint) -> Bool {
        let up = from.y - to.y
        return up > 12 && up > abs(to.x - from.x)
    }
}

/// One of the two bounding faces seen edge-on, with the contact's crease kept in its surface.
private struct FoilFaceSlab: View {
    let edge: CGFloat
    let creaseX: CGFloat
    let dip: CGFloat
    let waking: Bool

    var body: some View {
        GeometryReader { geo in
            let shape = FoilCreasedEdge(edge: edge, creaseX: creaseX, dip: dip, fillsAbove: waking)
            ZStack {
                shape.fill(LinearGradient(colors: waking ? [FoilInk.violetDeep, FoilInk.violet] : [Color(red: 0.27, green: 0.23, blue: 0.33), FoilInk.violetDeep],
                                          startPoint: .top, endPoint: .bottom))
                // The grazing highlight along the face's edge, through the crease.
                FoilCreasedEdge(edge: edge, creaseX: creaseX, dip: dip, fillsAbove: waking, lineOnly: true)
                    .stroke(FoilInk.bone.opacity(waking ? 0.5 : 0.32), lineWidth: 0.9)
                // Contact shadow thrown into the gap.
                FoilCreasedEdge(edge: edge + (waking ? 6 : -6), creaseX: creaseX, dip: dip, fillsAbove: waking, lineOnly: true)
                    .stroke(Color.black.opacity(0.5), lineWidth: 10)
                    .blur(radius: 5)
                    .mask(shape.inverse(in: geo.size))
            }
        }
        .allowsHitTesting(false)
    }
}

/// A face's edge across the screen with the crease dipping down at `creaseX`.
private struct FoilCreasedEdge: Shape {
    var edge: CGFloat
    var creaseX: CGFloat
    var dip: CGFloat
    var fillsAbove: Bool
    var lineOnly = false

    func y(_ x: CGFloat) -> CGFloat {
        let u = (x - creaseX) / 70
        return edge + dip * exp(-u * u)
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: y(rect.minX)))
        var x = rect.minX
        while x <= rect.maxX { p.addLine(to: CGPoint(x: x, y: y(x))); x += 4 }
        p.addLine(to: CGPoint(x: rect.maxX, y: y(rect.maxX)))
        guard !lineOnly else { return p }
        p.addLine(to: CGPoint(x: rect.maxX, y: fillsAbove ? rect.minY : rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: fillsAbove ? rect.minY : rect.maxY))
        p.closeSubpath()
        return p
    }

    func inverse(in size: CGSize) -> some View {
        FoilCreasedEdge(edge: edge, creaseX: creaseX, dip: dip, fillsAbove: !fillsAbove).fill(Color.black)
    }
}

/// A layer's outline: a sheet with three stops cut as notches at three depths in its right edge,
/// the current one deepest-lit, and the crease's trace running through it.
private struct FoilLayerShape: Shape {
    let notch: Int
    let creaseX: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = rect.maxX, t = rect.minY, b = rect.maxY
        p.move(to: CGPoint(x: rect.minX, y: t))
        p.addLine(to: CGPoint(x: r, y: t))
        // Three notches down the right edge, cut 3, 6 and 9 pt deep; the chosen one is cut through.
        let h = rect.height
        for k in 0..<3 {
            let y0 = t + h * (0.18 + CGFloat(k) * 0.24), y1 = y0 + h * 0.14
            let depth: CGFloat = k == notch ? 12 : 3 + CGFloat(k) * 3
            p.addLine(to: CGPoint(x: r, y: y0))
            p.addLine(to: CGPoint(x: r - depth, y: y0 + 2))
            p.addLine(to: CGPoint(x: r - depth, y: y1 - 2))
            p.addLine(to: CGPoint(x: r, y: y1))
        }
        p.addLine(to: CGPoint(x: r, y: b))
        p.addLine(to: CGPoint(x: rect.minX, y: b))
        p.closeSubpath()
        return p
    }
}

/// A plate recess cut to its impression's own material outline.
private struct FoilRecess: Shape {
    let kind: MissionKind
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: 1, dy: 1)
        switch kind {
        case .memory:
            // A grid of small tiles: square corners, a stepped rim.
            return Path(roundedRect: r, cornerRadius: 1)
        case .shake:
            // A comb: the lower lip toothed.
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            let n = 9
            for i in (0..<n).reversed() {
                let x0 = r.minX + r.width * CGFloat(i) / CGFloat(n)
                let x1 = x0 + r.width / CGFloat(n) / 2
                p.addLine(to: CGPoint(x: x1 + r.width / CGFloat(n) / 2, y: r.maxY))
                p.addLine(to: CGPoint(x: x1, y: r.maxY - 3))
                p.addLine(to: CGPoint(x: x0, y: r.maxY))
            }
            p.closeSubpath()
            return p
        case .walk:
            // Stacked treads: stepped ends.
            var p = Path()
            p.move(to: CGPoint(x: r.minX + 8, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - 8, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - 8, y: r.midY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.midY))
            p.addLine(to: CGPoint(x: r.minX + 8, y: r.midY))
            p.closeSubpath()
            return p
        case .photo:
            // A lens: an ellipse.
            return Path(ellipseIn: r)
        case .scan:
            // A cut with four corner brackets: chamfered.
            var p = Path()
            let c: CGFloat = 7
            p.move(to: CGPoint(x: r.minX + c, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - c, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + c))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
            p.addLine(to: CGPoint(x: r.maxX - c, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY - c))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
            p.closeSubpath()
            return p
        case .none:
            // Hold: a thumb-shaped hollow.
            return Path(roundedRect: r, cornerRadius: r.height / 2)
        case .typing:
            // A ruled line: a long low slot with a lifted baseline.
            return Path(roundedRect: r, cornerSize: CGSize(width: 10, height: 4))
        case .order:
            // Scattered: a rounded diamond-ish cut.
            var p = Path()
            p.move(to: CGPoint(x: r.minX + 10, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + 4))
            p.addLine(to: CGPoint(x: r.maxX - 10, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY - 4))
            p.closeSubpath()
            return p
        case .math:
            return Path(roundedRect: r, cornerRadius: 4)
        }
    }
}

/// The registered code's own modules, raised.
struct FoilRaisedCode: View {
    let code: FoilCode
    var body: some View {
        Canvas { g, s in
            guard let m = FoilSymbol.modules(code) else { return }
            switch m {
            case .grid(let rows):
                let n = max(rows.count, 1)
                let cell = min(s.width, s.height) / CGFloat(n)
                let ox = (s.width - cell * CGFloat(n)) / 2, oy = (s.height - cell * CGFloat(n)) / 2
                for (y, row) in rows.enumerated() {
                    for (x, on) in row.enumerated() where on {
                        let r = CGRect(x: ox + CGFloat(x) * cell, y: oy + CGFloat(y) * cell, width: cell, height: cell)
                        g.fill(Path(r), with: .color(FoilInk.bone.opacity(0.85)))
                    }
                }
            case .bars(let bars):
                let w = s.width / CGFloat(max(bars.count, 1))
                for (i, on) in bars.enumerated() where on {
                    g.fill(Path(CGRect(x: CGFloat(i) * w, y: 0, width: w, height: s.height)), with: .color(FoilInk.bone.opacity(0.85)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A small sample of each working impression, drawn from its configured step: a 40-step Walk
/// shows forty treads, a seven-tile Memory seven tiles, the actual phrase for Typing.
struct FoilSample: View {
    let step: MissionStep
    /// Demonstrating (a finger on it); otherwise the impression rests at a fixed frame.
    var live = true
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !live)) { ctx in
            let t = live ? ctx.date.timeIntervalSinceReferenceDate : 1.3
            Canvas { g, s in
                FoilSample.draw(step, t: t, in: &g, size: s)
            }
        }
        .accessibilityHidden(true)
    }

    static func draw(_ step: MissionStep, t: Double, in g: inout GraphicsContext, size s: CGSize) {
        let c = FoilInk.bone
        let d = step.difficulty
        switch step.kind {
        case .math:
            let q = ["3 + 4 =", "18 + 7 =", "6 × 4 − 9 ="][FoilStop.index(d)]
            let a = ["7", "25", "15"][FoilStop.index(d)]
            let n = Int(t * 2) % 3
            g.draw(Text(n == 0 ? q : "\(q) \(a.prefix(n))").font(.foilMono(12)).foregroundStyle(c), at: CGPoint(x: s.width / 2, y: s.height / 2))
        case .shake:
            // One tooth per cycle: as many teeth as cycles asked for.
            let n = FoilSpec.shakeCycles(d)
            let pitch = min(10, (s.width - 16) / CGFloat(n))
            let done = Int(t * 2) % (n + 1)
            for i in 0..<n {
                let x = s.width / 2 - pitch * CGFloat(n) / 2 + CGFloat(i) * pitch
                g.fill(Path(CGRect(x: x, y: 2, width: pitch * 0.35, height: 10)), with: .color(c))
                g.fill(Path(CGRect(x: x, y: 14 + (i < done ? 4 : 0), width: pitch * 0.35, height: 10 - (i < done ? 4 : 0))), with: .color(c.opacity(i < done ? 0.3 : 0.6)))
            }
        case .memory:
            let n = FoilSpec.memoryTiles(d)
            let lit = Int(t * 3) % n
            let cols = 4, cw: CGFloat = 13, ch: CGFloat = 8
            let rows = (n + cols - 1) / cols
            let ox = s.width / 2 - CGFloat(min(n, cols)) * cw / 2
            let oy = s.height / 2 - CGFloat(rows) * (ch + 2) / 2
            for i in 0..<n {
                let r = CGRect(x: ox + CGFloat(i % cols) * cw, y: oy + CGFloat(i / cols) * (ch + 2), width: cw - 3, height: ch)
                g.fill(Path(r), with: .color(i == lit ? FoilInk.amber : c.opacity(0.25)))
                g.stroke(Path(r), with: .color(c.opacity(0.4)), lineWidth: 0.5)
            }
        case .typing:
            let phrase = FoilSpec.phrase(step)
            let n = Int(t * 6) % (phrase.count + 4)
            let shown = String(phrase.prefix(n))
            g.draw(Text(shown.isEmpty ? "“\(phrase)”" : shown).font(.foil(10.5)).foregroundStyle(c), at: CGPoint(x: s.width / 2, y: s.height / 2))
        case .walk:
            // Every step as a tread; flattened ones are walked.
            let n = FoilSpec.walkSteps(step)
            let flat = Int(t * 8) % (n + 1)
            let pitch = (s.width - 12) / CGFloat(n)
            for i in 0..<n {
                let x = 6 + CGFloat(i) * pitch
                let h: CGFloat = i < flat ? 3 : s.height * 0.5
                g.fill(Path(CGRect(x: x, y: s.height * 0.75 - h, width: max(pitch * 0.55, 0.6), height: h)), with: .color(c.opacity(i < flat ? 0.3 : 0.8)))
            }
            g.draw(Text("\(n)").font(.foilMono(8)).foregroundStyle(c.opacity(0.8)), at: CGPoint(x: s.width - 10, y: s.height - 4))
        case .order:
            let n = FoilSpec.orderCount(d)
            let k = Int(t * 3) % (n + 1)
            for i in 0..<n {
                let x = 8 + (s.width - 16) * CGFloat((i * 7 + 3) % n) / CGFloat(max(n - 1, 1))
                let y = 6 + (s.height - 12) * CGFloat((i * 5 + 1) % 3) / 2
                g.draw(Text("\(i + 1)").font(.foilMono(9)).foregroundStyle(i < k ? c.opacity(0.3) : c), at: CGPoint(x: x, y: y))
            }
        case .photo:
            let f = (sin(t * 2) + 1) / 2
            let tight = [16.0, 11, 7][FoilStop.index(d)]
            g.stroke(Path(ellipseIn: CGRect(x: s.width / 2 - 10 + tight * f, y: 4, width: 20, height: 18)), with: .color(c.opacity(0.5)))
            g.stroke(Path(ellipseIn: CGRect(x: s.width / 2 - 10, y: 4, width: 20, height: 18)), with: .color(c))
        case .scan:
            let n = Int(t * 20) % 30
            for i in 0..<n { g.fill(Path(CGRect(x: 8 + CGFloat(i) * 2.4, y: 4, width: i % 3 == 0 ? 1.6 : 0.8, height: 18)), with: .color(c)) }
        case .none:
            let secs = Int(FoilSpec.holdSeconds(d))
            let f = (sin(t * 2.5) + 1) / 2
            g.fill(Path(ellipseIn: CGRect(x: s.width / 2 - 14, y: 2, width: 28, height: 22)), with: .color(Color.black.opacity(0.3 + 0.5 * f)))
            g.draw(Text("\(secs - Int(t) % (secs + 1)) s").font(.foilMono(10)).foregroundStyle(c), at: CGPoint(x: s.width / 2, y: s.height / 2))
        }
    }
}
